#!/usr/bin/env python3
"""meas_txsb.py - FSK TX Standby re-writes (cnt_txsb) per TX type, normal mode (SW11 = 0), bring-up bitstream.
Program both boards first (fresh counters). Prints (txsb, rearm, canary, txerr) per board after: switch to FSK,
200 test frames from A (TX from the RX wait state), 200 pings with B echoing at d = 1000 us, A continuous TX.
    python3 tools/meas_txsb.py
"""
import sys, time
sys.path.insert(0, __import__("os").path.dirname(__import__("os").path.abspath(__file__)))
import bringup as bu
from meas_rx_entry import status, switch
bs = bu.open_boards()
if set(bs) != {"A", "B"}: bs = bu.open_boards()
A, B = bs["A"], bs["B"]
def st(tag):
    s = {k: status(b) for k, b in bs.items()}
    print(tag, {k: (v["txsb"], v["rearm"], v["canary"], v["txerr"]) for k, v in s.items()}, flush=True)
    return s
time.sleep(1); st("boot (txsb, rearm, canary, txerr)")
for b in (A, B): b.cmd("a"); switch(b, "1")
s0 = st("FSK")
# 1: A sends 50 test frames from the RX wait state (B silent)
A.cmd("R"); time.sleep(0.2); m = A.mark(); A.cmd("T"); A.wait(m, "E", 1, 60)
n = len(A.since(m, "T")); s1 = st(f"A sent {n} test frames")
# 2: echo, B echoes A's pings at d=1000
B.cmd("e"); B.cmd("j"); time.sleep(0.1)
A.cmd("R"); time.sleep(0.2); m = A.mark(); mb = B.mark(); A.cmd("T"); A.wait(m, "E", 1, 60); time.sleep(0.5)
nz = len(B.since(mb, "Z")); s2 = st(f"A pinged 200, B echoed {nz}")
B.cmd("e")
# 3: A continuous TX ~0.5 s
m = A.mark(); A.cmd("C"); time.sleep(0.5); A.cmd("C"); A.wait(m, "E", 1, 3.0)
e = A.since(m, "E"); s3 = st(f"A continuous: {e[-1] if e else 'no E'}")
for b in bs.values(): b.stop = True
