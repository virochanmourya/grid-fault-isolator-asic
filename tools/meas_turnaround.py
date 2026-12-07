#!/usr/bin/env python3
"""
meas_turnaround.py - FSK TX -> RX turnaround on hardware: how soon after its own PacketSent a board catches the
partner's preamble. Bring-up bitstream, SW11 = 1 (measurement mode) on both boards, RxTrigger 110 (design value).

The echo board answers every good test frame from the pinger with the same frame d us after its rx_done
(the same reference as the ACK delay: rx_done -> TX request). The pinger sends 200 FSK test frames (20 ms apart)
per d and logs, for each echo received, PacketSent -> echo rx_done (Y line); its measurement record of the RX entry
after PacketSent gives RX command -> RxReady, i.e. when the AGC triggered on the echo's preamble. The echo board's
Z line gives the delay it actually waited and its TX command -> PacketSent time.

Runs: A pings / B echoes, TX -> RX direct and TX -> Standby -> RX; B pings / A echoes, direct.
    python3 tools/meas_turnaround.py            # SW11 = 1 on both boards (measurement mode)
    python3 tools/meas_turnaround.py normal     # SW11 = 0: normal controller (canary active); direct
                                                # TX -> RX only, no RX-entry records
Report: sim/results/hw_turnaround_<stamp>.md (HW-MEASURED; the 'preamble start' column is a calculation).
"""
import os
import statistics as st
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bringup as bu  # noqa: E402
from meas_rx_entry import parse_m, status, switch  # noqa: E402

DELAYS = [("f", 0), ("g", 250), ("h", 500), ("i", 750), ("j", 1000), ("k", 1500), ("l", 2000), ("m", 3000)]
PRE_B = 5                   # FSK preamble bytes (4 until 27 Nov)
TOA_US = (PRE_B + 22) * 8 * 20   # FSK 50 kb/s: preamble + 3 B sync + length + 16 B + 2 B CRC
RD_US = 40                  # length byte + 16-byte FIFO burst read at SCK 5 MHz, about 40 us (RTL-SIM order)


def mmm(v, f=lambda x: x):
    if not v:
        return "-"
    return f"{f(min(v))} / {f(int(st.median(v)))} / {f(max(v))}"


def run(r, ping, echo, mode):
    ping.cmd(mode)                                           # n = direct, o = via Standby (pinger side)
    echo.cmd("n")
    echo.cmd("e")
    time.sleep(0.1)
    r.h(f"{ping.node} pings, {echo.node} echoes; pinger TX -> {'RX direct' if mode == 'n' else 'Standby -> RX'}")
    r.p("| d (us) | echoes received / 200 | PacketSent -> echo rx_done us min/typ/max | echo preamble start after "
        "PacketSent us (calc) | RX cmd -> RxReady us min/typ/max | pinger RX-entry timeouts | echo board waited us "
        "min/max | echo TX cmd -> PacketSent us | pings received by echo board |")
    r.p("|---|---|---|---|---|---|---|---|---|")
    rows = {}
    for c, d in DELAYS:
        echo.cmd(c)
        ping.cmd("R"); time.sleep(0.2)
        mp, me = ping.mark(), echo.mark()
        ping.cmd("T")
        ping.wait(mp, "E", 1, 200 * 0.25 + 30)
        time.sleep(0.5)
        y = [bu.fields(x) for x in ping.since(mp, "Y")]
        ys = {v[0] for v in y}
        yus = [v[1] for v in y]
        m1 = [parse_m(x) for x in ping.since(mp, "M")]
        m1 = [m for m in m1 if m["case"] == 1]
        rr = [m["rrdy"] for m in m1 if m["flags"] & 1]
        to = sum(1 for m in m1 if m["flags"] & 2)
        z = [bu.fields(x) for x in echo.since(me, "Z")]
        zd = [v[1] for v in z]
        ztx = [v[2] for v in z if v[2] != 0x3FFFF]
        xs = [bu.fields(x) for x in echo.since(me, "X")]
        pr = len({v[0] for v in xs if v[3] == 1})
        pre = [u - TOA_US - RD_US for u in yus]
        rows[d] = len(ys)
        r.p(f"| {d} | {len(ys)} | {mmm(yus)} | {mmm(pre)} | {mmm(rr)} | {to} | {mmm(zd) if zd else '-'} | "
            f"{mmm(ztx)} | {pr} |")
    echo.cmd("e")                                            # echo off
    ping.cmd("n")
    return rows


def main():
    boards = bu.open_boards()
    if set(boards) != {"A", "B"}:
        boards = bu.open_boards()
    print("boards:", {k: b.port for k, b in boards.items()})
    normal = len(sys.argv) > 1 and sys.argv[1] == "normal"
    s0 = {k: status(b) for k, b in boards.items()}
    if set(boards) != {"A", "B"} or any(s["meas"] == normal for s in s0.values()):
        sys.exit(f"need boards A and B with SW11 = {0 if normal else 1}: {s0}")
    for b in boards.values():
        if s0[b.node]["prof"] != 1 or True:
            b.cmd("a")                                       # RxTrigger 110 at the next profile load
        switch(b, "1")
    r = bu.Report()
    r.h(f"FSK TX -> RX turnaround ({'normal mode, SW11 = 0' if normal else 'measurement mode'}, RxTrigger 110)")
    r.p("- status before: " + "; ".join(f"{k}: {v}" for k, v in sorted(s0.items())))
    r.p(f"d = delay from the echo board's rx_done to its TX request (same reference as the ACK delay). Echo frame "
        f"time on air {TOA_US} us (MODEL: 26 B at 50 kb/s). 'Echo preamble start after PacketSent' = "
        f"(PacketSent -> echo rx_done) - {TOA_US} us - {RD_US} us FIFO read: calculation, not a direct measurement. "
        f"Preamble {PRE_B} B = {PRE_B * 160} us, PreambleDetectorSize 2 B = 320 us (RegPreambleDetect 0xAA).\n")
    A, B = boards["A"], boards["B"]
    res = {}
    res["A direct"] = run(r, A, B, "n")
    if not normal:
        res["A standby"] = run(r, A, B, "o")
    res["B direct"] = run(r, B, A, "n")
    r.h("Shortest delay with 200/200")
    for k, rows in res.items():
        ok = [d for d, n in sorted(rows.items()) if n == 200]
        allok = [d for d in sorted(rows) if all(rows[e] == 200 for e in rows if e >= d)]
        r.p(f"- {k}: 200/200 at d = {ok if ok else 'none'}; 200/200 for every d >= {allok[0] if allok else '-'} us")
    s1 = {k: status(b) for k, b in boards.items()}
    r.p("\n- status after: " + "; ".join(f"{k}: {v}" for k, v in sorted(s1.items())))
    path = os.path.join(bu.RES, f"hw_turnaround_{bu.STAMP}.md")
    os.makedirs(os.path.join(bu.RES, "hw_logs"), exist_ok=True)
    with open(path, "w") as fh:
        fh.write(f"# FSK TX -> RX turnaround, two Basys 3 + Ra-02 ({time.strftime('%Y-%m-%d %H:%M')})\n\n")
        fh.write("All numbers HW-MEASURED (bring-up bitstream, measurement mode, tools/meas_turnaround.py) except "
                 "the column marked calc.\n")
        fh.write("\n".join(r.out) + "\n")
    for k, b in boards.items():
        with open(os.path.join(bu.RES, "hw_logs", f"{bu.STAMP}_turn_{k}.log"), "w") as fh:
            for t, s in b.lines:
                fh.write(f"{t:.3f} {s}\n")
        b.stop = True
    print(f"\nreport: {path}")


if __name__ == "__main__":
    main()
