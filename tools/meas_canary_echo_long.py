#!/usr/bin/env python3
"""meas_canary_echo_long.py - canary check of the fix under periodic FSK traffic (bring-up bitstream, normal mode
SW11 = 0). For each case (pinger, echo board, d) RUNS x 200 pings at the 20 ms FSK test period; the echo board
answers every ping d us after rx_done. Pass = 0 canary re-inits (K lines / cnt_canary) on both boards.
Also lists C lines (failed checks), W/U/G lines (profile-switch diagnostic) and pings / echoes received.
    python3 tools/meas_canary_echo_long.py [RUNS]          (default 15 -> 3000 pings per case)
Report: sim/results/hw_canary_fix_<stamp>.md (HW-MEASURED); raw lines in sim/results/hw_logs/.
"""
import os, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bringup as bu
from meas_rx_entry import status, switch

RUNS = int(sys.argv[1]) if len(sys.argv) > 1 else 15
CASES = (("B", "A", 2000, "l"), ("B", "A", 3000, "m"), ("A", "B", 2000, "l"), ("A", "B", 3000, "m"))
out = []


def p(s=""):
    out.append(s); print(s, flush=True)


bs = bu.open_boards()
if set(bs) != {"A", "B"}:
    time.sleep(30); bs = bu.open_boards()
assert set(bs) == {"A", "B"}, f"boards found: {sorted(bs)}"
for b in bs.values():
    b.cmd("a"); switch(b, "1")
time.sleep(0.5)
stamp = time.strftime("%Y%m%d_%H%M")
p(f"# Canary fix under periodic FSK traffic ({time.strftime('%Y-%m-%d %H:%M')})\n")
p("HW-MEASURED: bring-up bitstream (canary fix), normal mode (SW11 = 0), FSK, test period 20 ms, echo d us after "
  "the echo board's rx_done. Pass = 0 canary re-inits on both boards.\n")
p("| pinger | echo | d us | pings sent | pings rx by echo | echoes rx by pinger | echo board re-sends | echo board re-inits | pinger re-inits | C lines | W/U/G lines | result |")
p("|---|---|---|---|---|---|---|---|---|---|---|---|")
allok = True
details = []
for ping, echo, d, cd in CASES:
    P, E = bs[ping], bs[echo]
    E.cmd("e"); E.cmd(cd)
    sE0, sP0 = status(E), status(P)
    me, mp = E.mark(), P.mark()
    sent = 0
    for _ in range(RUNS):
        m1 = P.mark(); P.cmd("T")
        if P.wait(m1, "E", 1, 80):
            sent += 200                         # one E line = one test of N_TEST = 200 frames
    time.sleep(0.5)
    E.cmd("e")
    sE1, sP1 = status(E), status(P)
    rx = len([x for x in E.since(me, "X") if bu.fields(x)[3] == 1])
    ec = len(P.since(mp, "Y"))
    c = E.since(me, "C") + P.since(mp, "C")
    diag = [f"{echo}: {x}" for x in E.since(me) if x[0] in "WUG"] + [f"{ping}: {x}" for x in P.since(mp) if x[0] in "WUG"]
    reE, reP = sE1["canary"] - sE0["canary"], sP1["canary"] - sP0["canary"]
    ok = reE == 0 and reP == 0 and sE1["prof"] == 1 and sP1["prof"] == 1
    allok &= ok
    p(f"| {ping} | {echo} | {d} | {sent} | {rx} | {ec} | {sE1['rearm'] - sE0['rearm']} | {reE} | {reP} | {len(c)} | "
      f"{len(diag)} | {'PASS' if ok else 'FAIL'} |")
    if c or diag:
        details.append((f"{ping} pings / {echo} echoes, d = {d}", c, diag))
for name, c, diag in details:
    p(f"\n## {name}\n")
    for x in c: p(f"- C {x}")
    for x in diag: p(f"- {x}")
p(f"\n**Result: {'PASS' if allok else 'FAIL'}** (status after: A {status(bs['A'])}; B {status(bs['B'])})")
os.makedirs(os.path.join(bu.RES, "hw_logs"), exist_ok=True)
for k, b in bs.items():
    with b.lock, open(os.path.join(bu.RES, "hw_logs", f"canary_fix_{stamp}_{k}.log"), "w") as fh:
        fh.write("\n".join(f"{t:.3f} {s}" for t, s in b.lines) + "\n")
with open(os.path.join(bu.RES, f"hw_canary_fix_{stamp}.md"), "w") as fh:
    fh.write("\n".join(out) + "\n")
print("saved", f"hw_canary_fix_{stamp}.md")
for b in bs.values():
    b.stop = True
sys.exit(0 if allok else 1)
