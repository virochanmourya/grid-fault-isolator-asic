#!/usr/bin/env python3
"""rearm_check.py - rearm after a trip and back to normal monitoring, demo bitstream, two boards.

Switches are set by the operator before the run (case 2: A trips on a fault between A and B; or the over-trip case:
case 1 switches plus A LOSS (SW8 = 1), so A drops B's BLOCK and over-trips). Per trial:
  1. 'F' on A (injected fault strobe), 1.5 s; both poles must be LOCKED (S lines, state 6).
  2. rearm B ('U'), wait for its S line ARMED (state 1, relay command closed); then 'U' and 'F' back to back on A:
     A's S line ARMED and its F line (strobe edge seen) give, on A's own microsecond counter, how soon after the
     rearm a new fault was taken; its D line shows whether the window ran normally (decision at W).
  3. 1.5 s, rearm both again, hold DEMO_HOLD_S (lamp ON for the operator).
Host times ('U' written -> S line ARMED received) include the USB-UART latency: an upper bound of the rearm time.
    python3 tools/rearm_check.py <trials> <report.md> "<case label>"
"""
import os
import statistics as st
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import demo as dm  # noqa: E402
from bringup import fields  # noqa: E402

n, rep, label = int(sys.argv[1]), sys.argv[2], sys.argv[3]
hold = float(os.environ.get("DEMO_HOLD_S", "3"))
bs = dm.open_boards()
assert set(bs) == {"A", "B"}, sorted(bs)
A, B = bs["A"], bs["B"]


def vline():
    v = {}
    for nm, bd in sorted(bs.items()):
        m = bd.mark(); bd.cmd("S"); bd.wait(m, "V", 1, 2.0)
        f = dm.fields(bd.since(m, "V")[-1])
        v[nm] = f"pole {f[2]}, SW12..SW5 {f[3]:08b}, radio_ok {f[0]}, profile {f[1]}, W {f[4]} us"
    return v


def s_after(b, m, state):
    for t, s in b.lines[m:]:
        if s[0] == "S":
            f = fields(s)
            if f[1] == state:
                return t, f
    return None, None


def last_state(b, m):
    ss = [fields(s) for _, s in b.lines[m:] if s[0] == "S"]
    return ss[-1][1] if ss else None


v0 = vline()
for b in bs.values():
    b.cmd("U")
time.sleep(0.5)
rows, lat_a, lat_b, gap = [], [], [], []
for i in range(n):
    mA, mB = A.mark(), B.mark()
    A.cmd("F"); time.sleep(1.5)
    a_st, b_st = last_state(A, mA), last_state(B, mB)
    d1 = [fields(s) for _, s in A.lines[mA:] if s[0] == "D"]
    mB2 = B.mark(); tb = time.time(); B.cmd("U")
    B.wait(mB2, "S", 1, 2.0)
    tB, fB = s_after(B, mB2, 1)
    mA2 = A.mark(); ta = time.time(); A.cmd("U"); A.cmd("F")
    time.sleep(1.5)
    tA, fA = s_after(A, mA2, 1)
    fl = [fields(s) for _, s in A.lines[mA2:] if s[0] == "F"]
    d2 = [fields(s) for _, s in A.lines[mA2:] if s[0] == "D"]
    ak = [fields(s) for _, s in A.lines[mA2:] if s[0] == "A"]
    a2 = last_state(A, mA2)
    if tB: lat_b.append((tB - tb) * 1000)
    if tA: lat_a.append((tA - ta) * 1000)
    g = ((fl[0][0] - fA[0]) % (1 << 24)) if (fA and fl) else None   # 24-bit us counters
    if g is not None: gap.append(g)
    rows.append(f"| {i + 1} | {a_st} / {b_st} | {d1[0][1] / 1000:.3f} | " if d1 else f"| {i + 1} | {a_st} / {b_st} | - | ")
    rows[-1] += (f"{(tB - tb) * 1000:.1f} | " if tB else "no ARMED | ") + (f"{(tA - ta) * 1000:.1f} | " if tA else "no ARMED | ")
    rows[-1] += (f"{g} | " if g is not None else "- | ") + (f"{d2[0][1] / 1000:.3f} | " if d2 else "- | ")
    rows[-1] += (f"{ak[0][1] / 1000:.3f} ({ak[0][3]} att) | " if ak else "- | ") + f"{a2} |"
    for b in (B, A):
        b.cmd("U")
    time.sleep(0.3 + hold)
v1 = vline()
out = [f"\n## Rearm check: {label} ({time.strftime('%Y-%m-%d %H:%M')}), {n} trials\n",
       "HW-MEASURED, demo bitstreams of tag paper-build-20261127 (md5 2465113d A / aebbc12b B), fault injected ('F' on A "
       "-> JC1 strobe -> JC2 of both boards; SW13 = 1 on both, the PCB does not sense). States: 1 ARMED, 6 LOCKED. "
       "Host latency = 'U' written -> S line ARMED (relay command closed) received, includes the USB-UART path. "
       "'U' and 'F' are sent back to back to A; 'ARMED -> F edge' is on A's own microsecond counter.\n",
       f"- switches read back before: {v0}; after: {v1}",
       f"- host 'U' -> ARMED: A mean {st.mean(lat_a):.1f} ms (max {max(lat_a):.1f}), B mean {st.mean(lat_b):.1f} ms "
       f"(max {max(lat_b):.1f})" if lat_a and lat_b else "- host 'U' -> ARMED: missing",
       f"- A: ARMED -> next fault edge taken: {min(gap)}-{max(gap)} us" if gap else "- A: no F line after the rearm",
       "", "| trial | A / B state after trip | A decision (ms) | host U->ARMED B (ms) | host U->ARMED A (ms) "
       "| A ARMED -> F edge (us) | A decision after rearm (ms) | ACK after rearm (ms) | A state after |",
       "|---|---|---|---|---|---|---|---|---|"] + rows
with open(rep, "a") as fh:
    fh.write("\n".join(out) + "\n")
stem = os.path.splitext(os.path.basename(rep))[0]
for nm, b in bs.items():
    with open(os.path.join(dm.RES, "hw_logs", f"{stem}_{nm}.log"), "w") as fh:
        fh.writelines(f"{t:.3f} {s}\n" for t, s in b.lines)
    b.stop = True
print("\n".join(out))
