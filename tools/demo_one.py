#!/usr/bin/env python3
"""demo_one.py - run ONE case of tools/demo.py (same trial and summary code) and append it to a report, so the
switches can be changed between cases with the operator. Adds per-trial detail: decision time, relay command
(S line, state OPENING) -> LOCKOUT sent (L line), relay command -> ACK (A line), attempts, all from the boards' own
microsecond counters (HW-MEASURED).
    python3 tools/demo_one.py <case 1-4> <trials> <report.md>
Raw lines: sim/results/hw_logs/demo_<report stem>_case<k>_<A|B>.log
Env: DEMO_HOLD_S = extra pause after each trial's rearm (s, default 0) so an operator can count board A's lamp;
DEMO_NOTE = text added to the report header (set-up) when a new report is started.
"""
import os
import statistics as st
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import demo as dm  # noqa: E402

k, n, rep = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
name, setup, trip = dm.CASES[k - 1]
boards = dm.open_boards()
if set(boards) != {"A", "B"}:
    sys.exit(f"need board A (pole 1) and board B (pole 2): {sorted(boards)}")
def vline():
    v = {}
    for nm, bd in sorted(boards.items()):
        m = bd.mark(); bd.cmd("S"); bd.wait(m, "V", 1, 2.0)
        f = dm.fields(bd.since(m, "V")[-1])
        v[nm] = f"pole {f[2]}, SW12..SW5 {f[3]:08b}, radio_ok {f[0]}, profile {f[1]}, W {f[4]} us"
    return v


v0 = vline()
for b in boards.values():
    b.cmd("U")
time.sleep(0.5)
hold = float(os.environ.get("DEMO_HOLD_S", "0"))
res = []
for _ in range(n):
    res.append(dm.trial(boards))
    time.sleep(hold)
v1 = vline()
out = []
if not os.path.exists(rep):
    out.append(f"# Two-board protection demo ({time.strftime('%Y-%m-%d %H:%M')}), demo bitstreams of tag "
               "paper-build-20261127 (md5 2465113d A / aebbc12b B)\n")
    out.append("All numbers are HW-MEASURED with each board's own microsecond counter (fpga/demo, read over the "
               "USB-UART by tools/demo_one.py, which runs the trials of tools/demo.py one case at a time). Detection = "
               "rising edge of the shared fault strobe (wired, so the detection skew between the boards is a few ns, "
               "not the field skew). Load: 12 V bench supply with the lamp (no mains)." + " " + os.environ.get("DEMO_NOTE", ""))
dm.summarise(f"Case {k}: {name}", trip, res, out)
# per-trial detail for the tripping pole
lko_ofs, rows = [], []
for i, r in enumerate(res):
    t = r[trip]
    d = t["D"][0] if t["D"] else None
    op = [s for s in t["S"] if s[1] == 3]                # state OPENING = relay command
    ls = t["L"]
    a = t["A"][0] if t["A"] else None
    ofs = (ls[0][0] - op[0][0]) if (op and ls) else None
    if ofs is not None:
        lko_ofs.append(ofs)
    rows.append(f"| {i + 1} | {d[1] / 1000:.3f} | {d[2]} | {d[3]} | " if d else f"| {i + 1} | - | - | - | ")
    rows[-1] += (f"{ofs / 1000:.3f} | " if ofs is not None else "- | ") + \
                (f"{a[1] / 1000:.3f} | {a[3]} | {a[2]} |" if a else "- | - | - |")
if lko_ofs:
    out.append(f"- relay command -> first LOCKOUT sent: mean {st.mean(lko_ofs) / 1000:.3f} ms "
               f"(min {min(lko_ofs) / 1000:.3f}, max {max(lko_ofs) / 1000:.3f})")
out.append(f"- switches: {setup}")
out.append(f"- status read back before: {v0}; after: {v1}\n")
out.append(f"| trial | {trip} decision (ms) | cause | BLOCK seen | relay cmd -> LOCKOUT sent (ms) | relay cmd -> ACK (ms) "
           "| attempts | ACK status |")
out.append("|---|---|---|---|---|---|---|---|")
out += rows
with open(rep, "a") as fh:
    fh.write("\n".join(out) + "\n")
stem = os.path.splitext(os.path.basename(rep))[0]
os.makedirs(os.path.join(dm.RES, "hw_logs"), exist_ok=True)
for nm, b in boards.items():
    with open(os.path.join(dm.RES, "hw_logs", f"demo_{stem}_case{k}_{nm}.log"), "w") as fh:
        fh.writelines(f"{t:.3f} {s}\n" for t, s in b.lines)
    b.stop = True
print(f"report: {rep}")
