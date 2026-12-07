#!/usr/bin/env python3
"""soak_watch.py - watch a running soak (tools/soak.py) through its per-cycle JSON lines and check fixed criteria.
Every INTERVAL s it prints one timestamped line (cumulative PER per direction, latest packet RSSI, largest RSSI step,
canary re-inits, unplanned switches) and appends it to LOG; every STATUS_S s it also appends a progress line to the
status file. The pass criteria are fixed here before the run:
  FSK loss <= 0.05 % in each direction, SF7 PER <= 0.5 % in each direction (both over the whole run),
  0 canary re-inits (counter delta and K lines), 0 unplanned profile switches (W not from the UART command,
  U without a request, profile wrong after a switch), no step > 10 dB between consecutive cycles in the mean packet
  RSSI of any direction.
An event criterion (re-init, unplanned switch, RSSI step) fails at once: the watcher prints FAIL, creates the stop
file (soak.py ends after the current cycle and saves its report) and exits. The PER criteria are judged on the
whole run when the soak process has ended.
    python3 tools/soak_watch.py <cycles.jsonl> <soak pid> <stop file> <log> <status file> [INTERVAL] [STATUS_S]
"""
import json, os, sys, time

JL, PID, STOP, LOG, STATUS = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5]
INTERVAL = float(sys.argv[6]) if len(sys.argv) > 6 else 240.0
STATUS_S = float(sys.argv[7]) if len(sys.argv) > 7 else 1800.0
LIM = {"FSK": 0.05, "SF7": 0.5}           # % per direction
STEP_DB = 10.0
KEYS = ["FSK A->B", "FSK B->A", "SF7 A->B", "SF7 B->A"]


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def evaluate():
    head, cyc = None, []
    if os.path.exists(JL):
        for line in open(JL):
            line = line.strip()
            if not line:
                continue
            try:
                d = json.loads(line)
            except ValueError:
                continue                 # line being written
            if "start" in d:
                head = d
            else:
                cyc.append(d)
    r = {"n": len(cyc), "t": cyc[-1]["t_min"] if cyc else 0.0, "fails": []}
    if head is None or not cyc:
        return r
    sent = {k: 200 * len(cyc) for k in KEYS}
    good = {k: sum(c["good"][k] for c in cyc) for k in KEYS}
    r["per"] = {k: 100.0 * (sent[k] - good[k]) / sent[k] for k in KEYS}
    r["lost"] = {k: sent[k] - good[k] for k in KEYS}
    r["rssi"] = cyc[-1]["rssi"]
    step, where = 0.0, ""
    for a, b in zip(cyc, cyc[1:]):
        for k in KEYS:
            if a["rssi"][k] is not None and b["rssi"][k] is not None and abs(b["rssi"][k] - a["rssi"][k]) > step:
                step, where = abs(b["rssi"][k] - a["rssi"][k]), f"{k} cycle {b['cycle']}"
    r["step"], r["step_at"] = step, where
    s0, s1 = head["status"], cyc[-1]["status"]
    r["reinit"] = {k: s1[k]["canary"] - s0[k]["canary"] for k in s0}
    ev = [e for c in cyc for e in c["events"]]
    r["k"] = sum(1 for e in ev if ": K " in e)
    r["c"] = sum(1 for e in ev if ": C " in e)
    r["unpl"] = sum(1 for e in ev if ": W " in e or ": U " in e or "PROF after" in e)
    r["other"] = [e for e in ev if not (": K " in e or ": C " in e or ": W " in e or ": U " in e or "PROF after" in e)]
    if any(v != 0 for v in r["reinit"].values()) or r["k"]:
        r["fails"].append(f"canary re-init (counter delta {r['reinit']}, K lines {r['k']})")
    if r["unpl"]:
        r["fails"].append(f"{r['unpl']} unplanned profile switch event(s)")
    if step > STEP_DB:
        r["fails"].append(f"RSSI step {step:.1f} dB at {where}")
    return r


def line(r, tag):
    if not r.get("per"):
        return f"{time.strftime('%H:%M:%S')} soak {tag}: no cycle yet"
    p, q = r["per"], r["rssi"]
    f = lambda v: "-" if v is None else f"{v:.1f}"
    return (f"{time.strftime('%H:%M:%S')} soak {tag}: {r['n']} cycles {r['t']:.1f} min | loss FSK A>B {p['FSK A->B']:.3f}% "
            f"B>A {p['FSK B->A']:.3f}% SF7 A>B {p['SF7 A->B']:.3f}% B>A {p['SF7 B->A']:.3f}% (lost "
            f"{'/'.join(str(r['lost'][k]) for k in KEYS)}) | RSSI dBm FSK {f(q['FSK A->B'])}/{f(q['FSK B->A'])} SF7 "
            f"{f(q['SF7 A->B'])}/{f(q['SF7 B->A'])}, max step {r['step']:.1f} dB | re-init A {r['reinit']['A']} "
            f"B {r['reinit']['B']}, unplanned {r['unpl']}, C {r['c']}, other {len(r['other'])} | "
            + ("FAIL: " + "; ".join(r["fails"]) if r["fails"] else "OK"))


def out(s, status=False):
    print(s, flush=True)
    with open(LOG, "a") as fh:
        fh.write(s + "\n")
    if status:
        with open(STATUS, "a") as fh:
            fh.write(f"- {s}\n")


t_status = time.time()
while True:
    done = not alive(PID)
    r = evaluate()
    if done:
        pf = [f"{k} {r['per'][k]:.3f} % > {LIM[k[:3]]} %" for k in KEYS if r.get("per") and r["per"][k] > LIM[k[:3]]]
        r["fails"] += pf
        out(line(r, "END") + (f" | PER: {'; '.join(pf)}" if pf else ""), status=True)
        out(f"{time.strftime('%H:%M:%S')} soak VERDICT: {'FAIL' if r['fails'] else 'PASS'}"
            + (" (" + "; ".join(r["fails"]) + ")" if r["fails"] else "") + f"; other events: {r.get('other', [])[:5]}",
            status=True)
        break
    if r["fails"]:
        out(line(r, "STOPPING"), status=True)
        open(STOP, "w").close()
        while alive(PID):
            time.sleep(2)
        continue                         # next pass prints END and the verdict
    st = time.time() - t_status >= STATUS_S
    if st:
        t_status = time.time()
    out(line(r, "progress"), status=st)
    t_end = time.time() + INTERVAL
    while time.time() < t_end and alive(PID):
        time.sleep(2)
