#!/usr/bin/env python3
"""
meas_rssi_jitter.py - single-read statistics of FSK RegRssiValue (0x11) in the receive wait state, to size the
canary's "RSSI stuck" rule (same value for N consecutive checks). Bring-up bitstream, SW11 = 1 on both boards.

Each register dump ('D') gives one RegRssiValue read (about 130 ms apart, so the reads are independent: the RSSI
smoothing settles in microseconds). Per board: n reads with the partner silent and n reads while the partner sends
LoRa SF6 continuously on the FSK channel (strong, steady signal, no FSK preamble: worst case for repeats).

    python3 tools/meas_rssi_jitter.py [n]      # default 500
Report: sim/results/hw_rssi_jitter_<stamp>.md (HW-MEASURED).
"""
import collections
import math
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bringup as bu  # noqa: E402
from meas_rx_entry import status, switch  # noqa: E402


def reads(b, n):
    out = []
    while len(out) < n:
        m = b.mark(); b.cmd("D")
        if not b.wait(m, "R", 66, 3.0):
            continue
        g = {f[0]: f[1] for f in map(bu.fields, b.since(m, "R")[-66:])}
        out.append((g[0x11], g[0x01]))
    return out


def summary(v):
    c = collections.Counter(v)
    n = len(v)
    p_eq = sum((k / n) ** 2 for k in c.values())                  # P(two independent reads equal)
    rep = sum(1 for a, b in zip(v, v[1:]) if a == b) / max(1, n - 1)  # observed consecutive repeats
    return c, p_eq, rep


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 500
    boards = bu.open_boards()
    if set(boards) != {"A", "B"}:
        boards = bu.open_boards()
    if set(boards) != {"A", "B"} or not all(status(b)["meas"] for b in boards.values()):
        sys.exit("need boards A and B with SW11 = 1")
    r = bu.Report()
    r.h("FSK RegRssiValue single-read statistics in the receive wait state (RxTrigger 110)")
    r.p("RSSI dBm = -raw/2 (0.5 dB steps). P_eq = sum of squared value frequencies = probability that two "
        "independent reads are equal; 'repeats' = fraction of consecutive reads that were equal.\n")
    res = {}
    for k in ("A", "B"):
        b, o = boards[k], boards["B" if k == "A" else "A"]
        for x in (b, o):
            x.cmd("a")
        switch(o, "1"); switch(b, "1")
        idle = reads(b, n)
        switch(o, "2"); mo = o.mark(); o.cmd("C"); time.sleep(0.5)
        tx = reads(b, n)
        o.cmd("C"); o.wait(mo, "E", 1, 3.0); switch(o, "1")
        for name, v in (("partner silent", idle), ("partner SF6 continuous", tx)):
            rs = [a for a, _ in v]
            opm = collections.Counter(m for _, m in v)
            c, p_eq, rep = summary(rs)
            res[(k, name)] = p_eq
            top = ", ".join(f"{-a / 2:.1f}: {cnt}" for a, cnt in c.most_common(5))
            r.p(f"- board {k}, {name}: n {len(rs)}, mean {-sum(rs) / len(rs) / 2:.1f} dBm, min {-max(rs) / 2:.1f}, "
                f"max {-min(rs) / 2:.1f}, distinct values {len(c)}, most common (dBm: n) {top}; "
                f"P_eq {p_eq:.3f}, observed repeats {rep:.3f}; RegOpMode {dict((f'{a:02X}', x) for a, x in opm.items())}; "
                f"raw 0x00 reads {c.get(0, 0)}")
    r.h("False-trigger estimate for 'same value N consecutive checks' (checks every 10 ms)")
    for k, name in sorted(res):
        p = res[(k, name)]
        row = []
        for N in (4, 8, 16, 32, 64):
            pf = p ** (N - 1)
            rate = pf * 100.0                                       # per second, one check every 10 ms
            row.append(f"N={N}: {pf:.1e} per check, mean time between false triggers "
                       f"{(1 / rate / 86400 if rate > 0 else math.inf):.2g} days")
        r.p(f"- board {k}, {name}: " + "; ".join(row))
    path = os.path.join(bu.RES, f"hw_rssi_jitter_{bu.STAMP}.md")
    with open(path, "w") as fh:
        fh.write(f"# FSK RSSI single-read statistics ({time.strftime('%Y-%m-%d %H:%M')})\n\n")
        fh.write("All numbers HW-MEASURED (bring-up bitstream, measurement mode, tools/meas_rssi_jitter.py); the "
                 "false-trigger lines are a calculation from them, assuming independent reads.\n")
        fh.write("\n".join(r.out) + "\n")
    for b in boards.values():
        b.stop = True
    print(f"\nreport: {path}")


if __name__ == "__main__":
    main()
