#!/usr/bin/env python3
"""canary_listen.py - idle listen for canary events on both boards, bring-up bitstream, no traffic.

For each profile in turn: both boards to that profile, (canary, RX re-sends, RX err, TX err) before and after,
every C line (failed canary check) and K line (radio re-initialised) with its host time, decoded:
  C rules {rssi,opmode} same int_us rx_us tx_us; rules = {re-init, loss, OpMode not RX, RSSI range, RSSI identical}
  (loss = RegPaConfig or the profile register not as written -> NRESET re-init, counted in canary).
A progress line every 240 s goes to <progress file> (one line, for the 4-min poll); <progress file>.done at the end.
    python3 tools/canary_listen.py <minutes per profile> <profiles e.g. sf7,fsk> <report.md> <progress file>
"""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bringup as bu  # noqa: E402
from meas_rx_entry import status, switch  # noqa: E402

mins, profs, rep, prog = float(sys.argv[1]), sys.argv[2].split(","), sys.argv[3], sys.argv[4]
bs = bu.open_boards()
if set(bs) != {"A", "B"}:
    bs = bu.open_boards()
assert set(bs) == {"A", "B"}, sorted(bs)
RULE = ["RSSI identical", "RSSI range", "OpMode not RX", "loss", "re-init"]


def prog_line(s):
    with open(prog, "a") as fh:
        fh.write(time.strftime("%H:%M:%S ") + s + "\n")


def ev(b, m, t0):
    out = []
    for t, s in b.lines[m:]:
        if s[0] == "K":
            out.append(f"+{t - t0:.2f} s K canary_count {bu.fields(s)[0]}")
        elif s[0] == "C":
            f = bu.fields(s)
            rules = ", ".join(RULE[i] for i in range(5) if f[0] >> i & 1)
            out.append(f"+{t - t0:.2f} s C [{rules}] OpMode 0x{f[1] & 0xFF:02X} RSSI raw {f[1] >> 8} same {f[2]} "
                       f"int {f[3]} us, since rx {f[4]} us, since tx {f[5]} us")
    return out


lines = [f"\n## Idle canary listen ({time.strftime('%Y-%m-%d %H:%M')}), {mins:g} min per profile, no traffic\n",
         "HW-MEASURED, bring-up bitstream (tag paper-build-20261127, md5 18ed8794 A / c3360bfa B); nobody touches the "
         "boards during the listen.\n"]
T0 = time.time()
for p in profs:
    for b in bs.values():
        switch(b, bu.PROF[p])
    s0 = {k: status(b) for k, b in sorted(bs.items())}
    ms = {k: b.mark() for k, b in bs.items()}
    t0 = time.time(); nxt = t0 + 240
    while time.time() - t0 < mins * 60:
        time.sleep(1)
        if time.time() >= nxt:
            nxt += 240
            n = {k: sum(1 for _, s in b.lines[ms[k]:] if s[0] in "KC") for k, b in bs.items()}
            prog_line(f"{p} {(time.time() - t0) / 60:.1f}/{mins:g} min, K/C lines A {n['A']} B {n['B']}")
    s1 = {k: status(b) for k, b in sorted(bs.items())}
    lines.append(f"### {bu.PNAME[int(bu.PROF[p])]}, {mins:g} min")
    for k in sorted(bs):
        a, c = s0[k], s1[k]
        lines.append(f"- {k}: canary {a['canary']} -> {c['canary']}, RX re-sends {a['rearm']} -> {c['rearm']}, "
                     f"RX err {a['rxerr']} -> {c['rxerr']}, TX err {a['txerr']} -> {c['txerr']}")
        e = ev(bs[k], ms[k], t0)
        lines += [f"  - {x}" for x in e] if e else ["  - no C/K lines"]
    prog_line(f"{p} done: A canary {s0['A']['canary']}->{s1['A']['canary']}, B canary {s0['B']['canary']}->{s1['B']['canary']}")
with open(rep, "a") as fh:
    fh.write("\n".join(lines) + "\n")
stem = os.path.splitext(os.path.basename(rep))[0]
os.makedirs(os.path.join(bu.RES, "hw_logs"), exist_ok=True)
for k, b in bs.items():
    with open(os.path.join(bu.RES, "hw_logs", f"{stem}_{k}.log"), "w") as fh:
        fh.writelines(f"{t - T0:.3f} {s}\n" for t, s in b.lines)
    b.stop = True
print("\n".join(lines))
open(prog + ".done", "w").write(time.strftime("%H:%M:%S\n"))
