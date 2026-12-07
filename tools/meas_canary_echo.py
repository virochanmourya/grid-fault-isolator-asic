#!/usr/bin/env python3
"""meas_canary_echo.py - canary RX re-sends / re-inits on the echo board, normal mode (SW11 = 0), bring-up bitstream.
B pings / A echoes, then A pings / B echoes, at d = 1500, 2000, 3000 us (200 pings each); prints pings and echoes
received, (rearm, canary) before -> after and the K lines (s after the run start).
    python3 tools/meas_canary_echo.py
"""
import sys, time
sys.path.insert(0, __import__("os").path.dirname(__import__("os").path.abspath(__file__)))
import bringup as bu
from meas_rx_entry import status, switch
bs = bu.open_boards()
if set(bs) != {"A", "B"}: bs = bu.open_boards()
def st():
    return {k: (status(b)["rearm"], status(b)["canary"]) for k, b in bs.items()}
for b in bs.values(): b.cmd("a"); switch(b, "1")
for ping, echo in (("B", "A"), ("A", "B")):
    P, E = bs[ping], bs[echo]
    E.cmd("e")
    for c, d in (("k", 1500), ("l", 2000), ("m", 3000)):
        E.cmd(c); s0 = st()
        P.cmd("R"); time.sleep(0.2); mp, me = P.mark(), E.mark(); t0 = time.time()
        P.cmd("T"); P.wait(mp, "E", 1, 80); time.sleep(0.5)
        k = [(round(t - t0, 3), x) for t, x in E.lines[me:] if x[0] == "K"] if hasattr(E, "lines") else []
        print(f"{ping} pings {echo} echoes d={d}: pings rx {len({bu.fields(x)[0] for x in E.since(me,'X') if bu.fields(x)[3]==1})}, "
              f"echoes {len({bu.fields(x)[0] for x in P.since(mp,'Y')})}, (rearm,canary) {s0} -> {st()}, K {k}", flush=True)
    E.cmd("e")
for b in bs.values(): b.stop = True
