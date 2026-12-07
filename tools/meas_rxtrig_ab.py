#!/usr/bin/env python3
"""
meas_rxtrig_ab.py - A/B test of RegRxConfig RxTrigger on the FSK RX entry (bring-up bitstream,
measurement mode SW11 = 1 on both boards).

UART commands a / b / c select RxTrigger 110 (PreambleDetect, the design value) / 000 (none) /
001 (Rssi interrupt) from the next profile load (AgcAutoOn = 1, AFC off, Restart bits 0 in all three).
Per board and setting: n LoRa -> FSK switches (case 0), 200 FSK test frames (case 1), n FSK re-requests
(case 2), then an RSSI liveness check in the waiting state: RSSI monitor (RegRssiValue) with the partner
silent, then while the partner sends LoRa SF6 continuously (same channel n + 4 as FSK, no FSK preamble),
with the canary log (N lines) giving RegOpMode meanwhile.

    python3 tools/meas_rxtrig_ab.py [n]     # default n = 50
Report: sim/results/hw_rxtrig_ab_<stamp>.md (HW-MEASURED), raw lines in sim/results/hw_logs/.
"""
import collections
import os
import statistics as st
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bringup as bu  # noqa: E402
from meas_rx_entry import CASES, NEVER, parse_m, stats, status, switch  # noqa: E402

SET = {"a": "110 PreambleDetect (design)", "b": "000 none", "c": "001 Rssi interrupt"}


def q_lines(b, m):
    return [bu.fields(x) for x in b.since(m, "Q")]


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 50
    boards = bu.open_boards()
    if set(boards) != {"A", "B"}:
        boards = bu.open_boards()
    print("boards:", {k: b.port for k, b in boards.items()})
    if set(boards) != {"A", "B"}:
        sys.exit("need boards A and B")
    s0 = {k: status(b) for k, b in boards.items()}
    if not all(s["meas"] for s in s0.values()):
        sys.exit(f"SW11 (measurement mode) must be 1 on both boards: {s0}")
    r = bu.Report()
    r.h("RxTrigger A/B test, FSK RX entry (measurement mode)")
    r.p("Same method as hw_rx_entry_20261126_2147.md (20 us polls, 200 ms timeout). RSSI in dBm = -raw/2. "
        "RSSI check: RSSI monitor (128 reads of RegRssiValue per Q line, 10 ms apart) with the partner silent "
        "and with the partner sending LoRa SF6 continuously on the FSK channel; N lines = canary reads with "
        "RegOpMode != 0x0D (log only).\n")
    for k in ("A", "B"):
        b = boards[k]
        o = boards["B" if k == "A" else "A"]
        for cset in ("a", "b", "c"):
            for x in (b, o):
                x.cmd(cset)
            time.sleep(0.1)
            switch(o, "1")
            switch(b, "0")
            mk = b.mark()
            for _ in range(n):
                switch(b, "0"); switch(b, "1")
            b.cmd("R"); time.sleep(0.2)
            mt = b.mark(); t_t0 = time.time(); b.cmd("T"); b.wait(mt, "E", 1, 70); t_t1 = time.time() + 0.5
            for _ in range(n):
                switch(b, "1")
            time.sleep(0.5)
            ms = [parse_m(x) for x in b.since(mk, "M")]
            tl = [bu.fields(x) for x in b.since(mt, "T")]
            with o.lock:                                      # partner lines by time (indices differ per board)
                rxo = [x for t, x in o.lines if t_t0 <= t <= t_t1 and x[0] == "X"]
            # RSSI liveness: fresh RX entry, no traffic, then partner SF6 continuous
            switch(b, "1")
            mq = b.mark(); b.cmd("M"); b.wait(mq, "Q", 3, 8.0); b.cmd("M")
            idle_q, idle_n = q_lines(b, mq), b.since(mq, "N")
            switch(o, "2")
            mo = o.mark(); o.cmd("C"); time.sleep(0.5)
            mq2 = b.mark(); b.cmd("M"); b.wait(mq2, "Q", 3, 8.0); b.cmd("M")
            o.cmd("C"); o.wait(mo, "E", 1, 3.0)
            tx_q, tx_n = q_lines(b, mq2), b.since(mq2, "N")
            tx_x = b.since(mq2, "X")
            switch(o, "1")
            r.h(f"Board {k}, RxTrigger {SET[cset]}")
            r.p("| case | entries | RX reached | timeouts | PllLock us | ModeReady us | RxReady us | "
                "state at timeout (OpMode,IrqFlags1: n) | regs reset-default / not as written |")
            r.p("|---|---|---|---|---|---|---|---|---|")
            for c in (0, 1, 2, 3):
                e = [m for m in ms if m["case"] == c]
                if not e:
                    continue
                to = collections.Counter((m["opm"], m["irq"]) for m in e if m["flags"] & 2)
                r.p(f"| {c} {CASES[c]} | {len(e)} | {sum(1 for m in e if m['flags'] & 1)} | "
                    f"{sum(1 for m in e if m['flags'] & 2)} | {stats([m['pll'] for m in e])} | "
                    f"{stats([m['mrdy'] for m in e])} | {stats([m['rrdy'] for m in e])} | "
                    f"{', '.join(f'{a:02X},{i:02X}: {c2}' for (a, i), c2 in sorted(to.items())) or '-'} | "
                    f"{sum(1 for m in e if m['flags'] & 8)} / {sum(1 for m in e if m['flags'] & 16)} |")
            done = [m for m in ms if m["flags"] & 1]
            if done:
                fin = collections.Counter((m["opm"], m["irq"]) for m in done)
                r.p("- state when RX reached (OpMode,IrqFlags1: n): "
                    + ", ".join(f"{a:02X},{i:02X}: {c2}" for (a, i), c2 in sorted(fin.items())))
            err = sum(1 for t in tl if t[1])
            r.p(f"- case 1: {len(tl)} frames, {err} without PacketSent; partner {o.node} received "
                f"{sum(1 for x in rxo if bu.fields(x)[3] == 1)} good / {sum(1 for x in rxo if bu.fields(x)[3] != 1)} bad")

            def qs(q):
                if not q:
                    return "no Q lines"
                return ", ".join(f"avg {-x[2] / 2:.1f} (min {-x[1] / 2:.1f}, max {-x[0] / 2:.1f})" for x in q)
            opn = collections.Counter(x.split()[1] for x in idle_n)
            opt = collections.Counter(x.split()[1] for x in tx_n)
            r.p(f"- RSSI, partner silent: {qs(idle_q)} dBm; canary N lines {len(idle_n)} (OpMode {dict(opn)})")
            r.p(f"- RSSI, partner SF6 continuous TX: {qs(tx_q)} dBm; canary N lines {len(tx_n)} "
                f"(OpMode {dict(opt)}); FSK frames received meanwhile {len(tx_x)}")
    for x in boards.values():
        x.cmd("a")
    s1 = {k: status(b) for k, b in boards.items()}
    r.p("\n- status after (RxTrigger set back to 110 for the next profile load): "
        + "; ".join(f"{k}: {v}" for k, v in sorted(s1.items())))
    path = os.path.join(bu.RES, f"hw_rxtrig_ab_{bu.STAMP}.md")
    os.makedirs(os.path.join(bu.RES, "hw_logs"), exist_ok=True)
    with open(path, "w") as fh:
        fh.write(f"# RxTrigger A/B test, two Basys 3 + Ra-02 ({time.strftime('%Y-%m-%d %H:%M')})\n\n")
        fh.write("All numbers HW-MEASURED (bring-up bitstream, measurement mode, tools/meas_rxtrig_ab.py).\n")
        fh.write("\n".join(r.out) + "\n")
    for k, b in boards.items():
        with open(os.path.join(bu.RES, "hw_logs", f"{bu.STAMP}_rxtrig_{k}.log"), "w") as fh:
            for t, s in b.lines:
                fh.write(f"{t:.3f} {s}\n")
        b.stop = True
    print(f"\nreport: {path}")
    _ = (NEVER, st)


if __name__ == "__main__":
    main()
