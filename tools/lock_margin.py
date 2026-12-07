#!/usr/bin/env python3
"""lock_margin.py - FSK preamble lock margin from a meas_turnaround.py run (SW11 = 1), frame by frame.
For every ping the pinger logs one M record (RX entry after PacketSent: RX command -> first poll with RxReady,
20 us poll period) and then one Y line (own tx_done -> echo rx_done). They are paired by order (M then Y), so no
host timestamps are used. RxReady after the echo's preamble start = rrdy - (Y - TOA - RD), with TOA the echo's time
on air (MODEL, 27 B at 50 kb/s) and RD the FIFO read (RTL-SIM order). Margin = preamble (PRE) - the latest of these.
    python3 tools/lock_margin.py <stamp>       e.g. 20261127_1451 (raw logs sim/results/hw_logs/<stamp>_turn_A|B.log)
"""
import sys, statistics as st
sys.path.insert(0, "tools")
import bringup as bu
from meas_rx_entry import parse_m
STAMP = sys.argv[1]
TOA, RD, PRE = (5 + 22) * 160, 40, 5 * 160
res = {}
for node in ("A", "B"):
    lines = []
    for l in open(f"sim/results/hw_logs/{STAMP}_turn_{node}.log"):
        t, s = l.split(" ", 1); lines.append((float(t), s.strip()))
    lastm = None; xs = []; unpaired = 0
    for t, s in lines:
        if s.startswith("M "):
            m = parse_m(s)
            lastm = (t, m) if m["case"] == 1 else None
        elif s.startswith("Y "):
            f = bu.fields(s)
            if lastm and lastm[1]["flags"] & 1:
                pre = f[1] - TOA - RD
                xs.append((lastm[1]["rrdy"] - pre, f[1]))
            else:
                unpaired += 1
            lastm = None
    res[node] = (xs, unpaired)
    x = [v for v, _ in xs]
    print(f"pinger {node}: pairs {len(x)}, unpaired Y {unpaired}; RxReady after preamble start us min/median/p99/max "
          f"{min(x)} / {st.median(x):.0f} / {sorted(x)[int(0.99*len(x))-1]} / {max(x)}; margin = {PRE} - max = {PRE - max(x)} us")
allx = [v for n in res for v, _ in res[n][0]]
print(f"all: n {len(allx)}, max {max(allx)} -> margin {PRE - max(allx)} us; min margin with poll quantization accounted "
      f"(RxReady up to 20 us earlier) {PRE - max(allx)} .. {PRE - max(allx) + 20} us; RX cmd after tx_done 4-8 us -> subtract")
# by delay band (Y us roughly d + 4700)
import collections
b = collections.defaultdict(list)
for n in res:
    for v, y in res[n][0]:
        b[round((y - 4810) / 250) * 250 if y > 4900 else 0].append(v)
for d in sorted(b): print(f"  d~{d}: n {len(b[d])}, max {max(b[d])}, median {st.median(b[d]):.0f}")
