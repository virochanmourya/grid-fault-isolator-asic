#!/usr/bin/env python3
"""soak.py - unattended soak test, bring-up bitstream on both boards, normal mode (SW11 = 0).
One cycle: FSK 200 frames A->B and B->A, switch both boards to SF7 (command '0'), SF7 200 frames A->B and B->A,
switch both back to FSK ('1'). Repeats for MINUTES. Logs per cycle: frames received with a good payload, canary
re-sends / re-inits (status counters), C lines (failed canary checks), K lines (re-inits), W/U/G lines (profile
switch requests with source, radio profile changes, unknown UART bytes) and any profile found wrong.
    SOAK_BUILD="<build description>" python3 tools/soak.py [MINUTES]          (default 120)
Report: sim/results/hw_soak_<stamp>.md (HW-MEASURED), rewritten after every cycle; raw lines in sim/results/hw_logs/.
"""
import json, os, statistics, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bringup as bu
from meas_rx_entry import status, switch

MIN = float(sys.argv[1]) if len(sys.argv) > 1 else 120.0
# build under test, written into the report header (SOAK_BUILD="..." to describe it; the default only says what
# soak.py cannot know)
BUILD = os.environ.get("SOAK_BUILD", "build not stated: set SOAK_BUILD")
stamp = os.environ.get("SOAK_STAMP") or time.strftime("%Y%m%d_%H%M")
REP = os.path.join(bu.RES, f"hw_soak_{stamp}.md")
# one JSON line per cycle (good frames, mean packet RSSI per direction, status counters, classified events), for a
# watcher (tools/soak_watch.py); the run stops after the current cycle when the file SOAK_STOP names exists
JL = os.path.join(bu.RES, "hw_logs", f"soak_{stamp}_cycles.jsonl")
STOP = os.environ.get("SOAK_STOP", "")
os.makedirs(os.path.join(bu.RES, "hw_logs"), exist_ok=True)
PN = {0: "SF7", 1: "FSK", 2: "SF6"}


def open_both():
    bs = bu.open_boards()
    if set(bs) != {"A", "B"}:
        time.sleep(30); bs = bu.open_boards()
    return bs


bs = open_both()
assert set(bs) == {"A", "B"}, f"boards found: {sorted(bs)}"
A, B = bs["A"], bs["B"]
for b in bs.values():
    b.cmd("a"); switch(b, "1")
time.sleep(0.5)
st0 = {k: status(b) for k, b in bs.items()}
t_start = time.time()
rows, events, tot, rssi = [], [], {}, {}


def test(tx, rx, prof):
    mt, mr = tx.mark(), rx.mark()
    tx.cmd("T")
    done = tx.wait(mt, "E", 1, 150)
    time.sleep(0.3)
    xl = [bu.fields(x) for x in rx.since(mr, "X")]
    good = len({f[0] for f in xl if f[3] == 1})
    key = f"{prof} {tx.node}->{rx.node}"
    rs = [f[1] for f in xl if f[3] == 1]
    conv = bu.fsk_dbm if prof == "FSK" else bu.lora_dbm
    rssi[key] = round(conv(statistics.mean(rs)), 2) if rs else None
    s, g = tot.get(key, (0, 0))
    tot[key] = (s + 200, g + good)
    return good if done else -good - 1


def save(final=False):
    el = (time.time() - t_start) / 60
    st = {k: status(b) for k, b in bs.items()}
    L = [f"# Soak test, two Basys 3 + Ra-02, bring-up bitstream ({time.strftime('%Y-%m-%d %H:%M')})\n",
         f"HW-MEASURED: bring-up bitstream ({BUILD}), normal mode "
         "(SW11 = 0). One cycle = 200 FSK frames each way, both boards to SF7, 200 SF7 frames each way, both back to "
         "FSK. Good = distinct frames received with a correct payload.\n",
         f"- {'finished' if final else 'running'}: {len(rows)} cycles in {el:.1f} min",
         f"- status at start: A {st0['A']}; B {st0['B']}",
         f"- status now: A {st['A']}; B {st['B']}",
         "- canary re-inits during the soak: " + ", ".join(f"{k} {st[k]['canary'] - st0[k]['canary']}" for k in st) +
         "; RX re-sends: " + ", ".join(f"{k} {st[k]['rearm'] - st0[k]['rearm']}" for k in st), "",
         "| direction | frames sent | good | PER |", "|---|---|---|---|"]
    for k, (s, g) in sorted(tot.items()):
        L.append(f"| {k} | {s} | {g} | {100 * (s - g) / max(s, 1):.3f} % |")
    L += ["", "## Events (C = failed canary check, K = re-init, W = profile request, U = radio profile change, "
          "G = unknown UART byte, PROF = profile wrong after a switch, TEST = test without end line)", ""]
    L += [f"- {e}" for e in events] or ["- none"]
    L += ["", "## Cycles", "", "| cycle | min | FSK A->B | FSK B->A | SF7 A->B | SF7 B->A |", "|---|---|---|---|---|---|"]
    L += rows
    with open(REP, "w") as fh:
        fh.write("\n".join(L) + "\n")


n = 0
print(f"soak {stamp}: {MIN:.0f} min, report {REP}, cycles {JL}", flush=True)
with open(JL, "a") as fh:
    fh.write(json.dumps({"start": time.strftime("%Y-%m-%d %H:%M:%S"), "build": BUILD, "minutes": MIN, "status": st0}) + "\n")
while (time.time() - t_start) / 60 < MIN and not (STOP and os.path.exists(STOP)):
    n += 1
    ev0 = len(events)
    m = {k: b.mark() for k, b in bs.items()}
    r = [test(A, B, "FSK"), test(B, A, "FSK")]
    for b in bs.values():
        if not switch(b, "0"): events.append(f"cycle {n}: {b.node} no P line after '0'")
    p = {k: status(b)["prof"] for k, b in bs.items()}
    if any(v != 0 for v in p.values()): events.append(f"cycle {n} PROF after '0': {p}")
    r += [test(A, B, "SF7"), test(B, A, "SF7")]
    for b in bs.values():
        if not switch(b, "1"): events.append(f"cycle {n}: {b.node} no P line after '1'")
    p = {k: status(b)["prof"] for k, b in bs.items()}
    if any(v != 1 for v in p.values()): events.append(f"cycle {n} PROF after '1': {p}")
    for k, b in bs.items():
        for x in b.since(m[k]):
            f = bu.fields(x) if x[0] in "WU" else None
            # expected: W from our own command bytes (f0 = 3) and U with a request pending (f2 = 1)
            if x[0] in "CKG" or (x[0] == "W" and f[0] != 3) or (x[0] == "U" and f[2] != 1):
                events.append(f"cycle {n} {k}: {x}")
    for i, v in enumerate(r):
        if v < 0: events.append(f"cycle {n}: TEST {i} no E line ({-v - 1} good)")
    rows.append(f"| {n} | {(time.time() - t_start) / 60:.1f} | " + " | ".join(str(abs(v)) for v in r) + " |")
    save()
    keys = ["FSK A->B", "FSK B->A", "SF7 A->B", "SF7 B->A"]
    with open(JL, "a") as fh:
        fh.write(json.dumps({"cycle": n, "t_min": round((time.time() - t_start) / 60, 2), "wall": time.strftime("%H:%M:%S"),
                             "good": dict(zip(keys, (abs(v) for v in r))), "rssi": {k: rssi.get(k) for k in keys},
                             "status": {k: status(b) for k, b in bs.items()}, "events": events[ev0:]}) + "\n")
save(final=True)
os.makedirs(os.path.join(bu.RES, "hw_logs"), exist_ok=True)
for k, b in bs.items():
    with b.lock, open(os.path.join(bu.RES, "hw_logs", f"soak_{stamp}_{k}.log"), "w") as fh:
        fh.write("\n".join(f"{t:.3f} {s}" for t, s in b.lines) + "\n")
print("saved", REP)
for b in bs.values():
    b.stop = True
