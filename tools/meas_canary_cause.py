#!/usr/bin/env python3
"""meas_canary_cause.py - which canary rule fires on the echo board under periodic traffic (bring-up bitstream,
normal mode SW11 = 0, FSK). Every failed canary check prints a C line (bu_harness):
    C rules {opmode,rssi} same int_us rx_us tx_us
rules = {re-init, loss, OpMode, RSSI range, RSSI identical}. Runs, each with RUNS x 200 pings (20 ms period):
  idle (no traffic, 10 s) on both boards; B pings / A echoes at d = 2000 and 3000 us; A pings / B echoes at d = 3000 us.
Report: sim/results/hw_canary_cause_<stamp>.md (HW-MEASURED), raw lines in sim/results/hw_logs/.
    python3 tools/meas_canary_cause.py [RUNS]
"""
import os, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bringup as bu
from meas_rx_entry import status, switch

RUNS = int(sys.argv[1]) if len(sys.argv) > 1 else 3
RULES = ("RSSI identical", "RSSI range", "OpMode", "loss")


def dec(s):
    f = bu.fields(s)
    r = f[0]
    return {"reinit": bool(r & 16), "rules": [n for i, n in enumerate(RULES) if r >> i & 1],
            "opm": f[1] & 0xFF, "rssi": f[1] >> 8, "same": f[2], "int": f[3], "rx": f[4], "tx": f[5]}


def fmt(d):
    rx = "-" if d["rx"] > 1_000_000 else d["rx"]
    tx = "-" if d["tx"] > 1_000_000 else d["tx"]
    return (f"| {'re-init' if d['reinit'] else 'RX re-sent'} | {', '.join(d['rules'])} | 0x{d['opm']:02X} | "
            f"{d['rssi']} ({-d['rssi'] / 2:.1f} dBm) | {d['same']} | {d['int']} | {rx} | {tx} |")


out = []
def p(s=""):
    out.append(s); print(s, flush=True)


bs = bu.open_boards()
if set(bs) != {"A", "B"}:
    bs = bu.open_boards()
assert set(bs) == {"A", "B"}, f"boards found: {sorted(bs)}"
for b in bs.values():
    b.cmd("a"); switch(b, "1"); b.cmd("R")
time.sleep(0.5)
p(f"# Canary failing rule under periodic FSK traffic ({time.strftime('%Y-%m-%d %H:%M')})\n")
p("HW-MEASURED: bring-up bitstream with the canary diagnostic (C line), normal mode (SW11 = 0), FSK, both boards "
  "programmed fresh. Columns: action, rule(s) that failed, RegOpMode, RegRssiValue, identical-RSSI count at this "
  "check (rule fires at >= 31), us since the previous check (canary period 10 000 us), us since the last rx_done "
  "and the last tx_done of this board ('-' = none for > 1 s).\n")
p(f"- status before: A {status(bs['A'])}; B {status(bs['B'])}")
HDR = "| action | rule | OpMode | RSSI | same | int us | since rx_done us | since tx_done us |\n|---|---|---|---|---|---|---|---|"

# idle, no traffic
m = {k: b.mark() for k, b in bs.items()}
time.sleep(10)
for k, b in bs.items():
    c = b.since(m[k], "C")
    p(f"- idle 10 s, board {k}: {len(c)} failed checks")
    if c:
        p(HDR); [p(fmt(dec(x))) for x in c]

for ping, echo, d, cd in (("B", "A", 2000, "l"), ("B", "A", 3000, "m"), ("A", "B", 3000, "m")):
    P, E = bs[ping], bs[echo]
    E.cmd("e"); E.cmd(cd); s0 = status(E)
    me, mp = E.mark(), P.mark()
    t0 = time.time()
    for _ in range(RUNS):
        m1 = P.mark(); P.cmd("T"); P.wait(m1, "E", 1, 80)
    time.sleep(0.5)
    s1 = status(E)
    c = E.since(me, "C")
    rx = len([x for x in E.since(me, "X") if bu.fields(x)[3] == 1])
    ec = len(P.since(mp, "Y"))
    p(f"\n## {ping} pings, {echo} echoes, d = {d} us, {RUNS} x 200 pings\n")
    p(f"- pings received by {echo}: {rx} / {RUNS * 200}; echoes received by {ping}: {ec}")
    pl = {k: b.since(me if b is E else mp, "P") for k, b in ((echo, E), (ping, P))}
    p(f"- profile at the end: {echo} {s1['prof']}, {ping} {status(P)['prof']} (1 = FSK); "
      f"profile switches during the run: {pl if any(pl.values()) else 'none'}")
    p(f"- {echo} (rearm, canary): ({s0['rearm']}, {s0['canary']}) -> ({s1['rearm']}, {s1['canary']}); "
      f"failed checks (C lines): {len(c)}; K lines: {len(E.since(me, 'K'))}")
    with E.lock:
        tl = [(round(t - t0, 3), s) for t, s in E.lines[me:] if s[0] in "CK"]
    if c:
        p("\n" + HDR); [p(fmt(dec(x))) for x in c]
        p("\n- C/K times (s after start): " + ", ".join(f"{t} {s[0]}" for t, s in tl))
    E.cmd("e")

os.makedirs(os.path.join(bu.RES, "hw_logs"), exist_ok=True)
stamp = time.strftime("%Y%m%d_%H%M")
for k, b in bs.items():
    with b.lock, open(os.path.join(bu.RES, "hw_logs", f"canary_cause_{stamp}_{k}.log"), "w") as fh:
        fh.write("\n".join(f"{t:.3f} {s}" for t, s in b.lines) + "\n")
with open(os.path.join(bu.RES, f"hw_canary_cause_{stamp}.md"), "w") as fh:
    fh.write("\n".join(out) + "\n")
print("saved", f"hw_canary_cause_{stamp}.md")
for b in bs.values():
    b.stop = True
