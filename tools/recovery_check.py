#!/usr/bin/env python3
"""recovery_check.py - link recovery after a reset (BTND) of one board while ping traffic runs, bring-up bitstream, FSK.

The watcher board pings (repeated 'T' bursts of N_TEST test frames, no 'R' so the counters are kept), the other
board echoes ('e', d = 1500 us). The operator presses BTND once on the reset board while the pings run. A reset
board comes back with its switch profile (SW1:0 = 00 -> LoRa SF7) and echo off (power-on state of the bring-up
harness), so the script re-sends the FSK profile and the echo mode as soon as that board's post-init V line
arrives (the only host action in the recovery). All times are host receive times of the boards' UART lines
(HW-MEASURED, resolution ~ the USB-UART latency, a few ms).
Reported: last echo before the reset, the reset board's post-init V line (RegVersion, init_ok), first echo after;
the watcher's own timestamps (T lines keep counting, profile stays FSK, no V line) show it did not reset;
(canary, RX re-sends, RX err, TX err) before -> after on both boards; K lines (canary re-inits).
    python3 tools/recovery_check.py <reset board A|B> <max wait s> <report.md>
"""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bringup as bu  # noqa: E402
from meas_rx_entry import status, switch  # noqa: E402

rb, tmax, rep = sys.argv[1].upper(), float(sys.argv[2]), sys.argv[3]
wb = "A" if rb == "B" else "B"
bs = bu.open_boards()
if set(bs) != {"A", "B"}:
    bs = bu.open_boards()
assert set(bs) == {"A", "B"}, sorted(bs)
R, W = bs[rb], bs[wb]


def echo_on(b):
    m = b.mark(); b.cmd("S"); b.wait(m, "V", 1, 2.0)
    return bool(bu.fields(b.since(m, "V")[-1])[3] & 0x20)


def setup_echo(b):
    switch(b, "1")
    if not echo_on(b):
        b.cmd("e")
    b.cmd("k")
    time.sleep(0.1)
    return echo_on(b)


st0 = {k: status(b) for k, b in sorted(bs.items())}
switch(W, "1")
# the watcher must not echo: a watcher left in echo mode (e.g. by the previous run, where it was the reset board)
# answers the echoes as test frames (Z lines) and never logs them as its own echoes (Y lines)
if echo_on(W):
    W.cmd("e")
    time.sleep(0.1)
w_echo_off = not echo_on(W)
ok0 = setup_echo(R)
p_w0 = status(W)["prof"]
time.sleep(0.3)
mR, mW = R.mark(), W.mark()
t0 = time.time()
t_v = t_cfg = None
cfg_ok = None
bursts = 0
mb = W.mark(); W.cmd("T"); bursts += 1
while True:
    now = time.time()
    if W.since(mb, "E"):
        mb = W.mark(); W.cmd("T"); bursts += 1
    if t_v is None:
        vs = [(t, s) for t, s in R.lines[mR:] if s.startswith("V")]
        if vs:
            t_v = vs[0][0]
            cfg_ok = setup_echo(R)
            t_cfg = time.time()
    if t_v is not None and now - t_v > 10.0:
        break
    if t_v is None and now - t0 > tmax:
        break
    time.sleep(0.01)
W.wait(mb, "E", 1, 15.0)
time.sleep(0.5)
mW_end, mR_end = W.mark(), R.mark()
st1 = {k: status(b) for k, b in sorted(bs.items())}

ys = [(t, bu.fields(s)) for t, s in W.lines[mW:] if s.startswith("Y")]
w_v = [s for t, s in W.lines[mW:mW_end] if s.startswith("V")]
kl = {k: [(round(t - t0, 3), s) for t, s in b.lines[(mR if k == rb else mW):] if s.startswith("K")] for k, b in bs.items()}
out = [f"\n## Reset of board {rb} while {wb} pings ({time.strftime('%Y-%m-%d %H:%M')})\n",
       "HW-MEASURED, bring-up bitstream (tag paper-build-20261127, md5 18ed8794 A / c3360bfa B), FSK 50 kb/s, "
       f"{wb} pings (bursts of {bu.N_TEST} test frames), {rb} echoes after d = 1500 us; host receive times.\n"]
out.append(f"- echo set up before the run: {ok0}; watcher {wb} echo off: {w_echo_off}; {wb} ping bursts sent: {bursts}; echoes received: {len(ys)}")
if t_v is None:
    out.append(f"- NO post-reset V line from {rb} within {tmax:.0f} s (no reset seen)")
else:
    before = [t for t, _ in ys if t < t_v]
    after = [t for t, _ in ys if t > t_v]
    vline = [s for t, s in R.lines[mR:] if s.startswith("V")][0]
    vf = bu.fields(vline)
    out.append(f"- {rb} post-reset V line at +{t_v - t0:.3f} s: RegVersion 0x{vf[0]:02X}, init_ok {vf[1]}, "
               f"profile {bu.PNAME.get(vf[2], vf[2])} (switch default), echo {'on' if vf[3] & 0x20 else 'off'}")
    if before:
        out.append(f"- last echo before the reset at +{before[-1] - t0:.3f} s; {rb} V line "
                   f"{(t_v - before[-1]) * 1000:.0f} ms later (includes how long BTND was held)")
    out.append(f"- host re-sent FSK + echo at +{t_cfg - t0:.3f} s (echo on: {cfg_ok})")
    if after:
        out.append(f"- first echo after the reset at +{after[0] - t0:.3f} s: {(after[0] - t_v) * 1000:.0f} ms after "
                   f"{rb}'s V line" + (f", outage (last echo -> first echo) {(after[0] - before[-1]) * 1000:.0f} ms"
                                       if before else ""))
        out.append(f"- echoes after the reset: {len(after)} in {after[-1] - after[0]:.1f} s")
    else:
        out.append("- NO echo after the reset: link NOT back")
out.append(f"- watcher {wb}: V lines during the run (a reset prints one): {len(w_v)}; profile before/after "
           f"{bu.PNAME.get(p_w0)} / {bu.PNAME.get(st1[wb]['prof'])}")
for k in sorted(bs):
    a, b = st0[k], st1[k]
    out.append(f"- {k}: canary {a['canary']} -> {b['canary']}, RX re-sends {a['rearm']} -> {b['rearm']}, "
               f"RX err {a['rxerr']} -> {b['rxerr']}, TX err {a['txerr']} -> {b['txerr']}; K lines {kl[k]}")
out.append(f"- note: a reset clears the reset board's own counters, so its 'after' values count from the reset")
with open(rep, "a") as fh:
    fh.write("\n".join(out) + "\n")
stem = os.path.splitext(os.path.basename(rep))[0]
os.makedirs(os.path.join(bu.RES, "hw_logs"), exist_ok=True)
for k, b in bs.items():
    with open(os.path.join(bu.RES, "hw_logs", f"{stem}_reset{rb}_{k}.log"), "w") as fh:
        fh.writelines(f"{t - t0:.3f} {s}\n" for t, s in b.lines)
    b.stop = True
print("\n".join(out))
