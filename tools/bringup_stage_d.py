#!/usr/bin/env python3
# Bring-up stage 4d for one profile: 200 frames each way (bringup.do_test), plus the last-frame SNR
# (RegPktSnrValue 0x19, LoRa only) and RegPktRssi read from the receiver after each run.
# usage: python3 tools/bringup_stage_d.py tools sf7|fsk   (bring-up stage 4d for one profile)
import sys, time
sys.path.insert(0, sys.argv[1])
import bringup as bu

prof = sys.argv[2]
boards = bu.open_boards()
if set(boards) != {"A", "B"}:
    boards = bu.open_boards()
print("boards:", {n: b.port for n, b in boards.items()})
assert set(boards) == {"A", "B"}
r = bu.Report()


def regs(b):
    m = b.mark(); b.cmd("D"); b.wait(m, "R", 66, 5.0)
    return {f[0]: f[1] for f in map(bu.fields, b.since(m, "R")[-66:])}


def status():
    out = {}
    for n in sorted(boards):
        b = boards[n]; m = b.mark(); b.cmd("S"); b.wait(m, "V", 1, 2.0)
        f = bu.fields(b.since(m, "V")[-1]); out[n] = (f[2], f[5] >> 16, (f[5] >> 8) & 0xFF, f[5] & 0xFF)
    r.p("- status: " + ", ".join(f"{n}: profile {bu.PNAME.get(p, p)}, canary {c}, RX err {x}, TX err {t}"
                                  for n, (p, c, x, t) in out.items()))


bu.set_prof(boards, prof)
r.h(f"Stage 4d: {bu.N_TEST} frames each way, {bu.PNAME[int(bu.PROF[prof])]}")
status()
if prof == "fsk":
    bu.do_dump(r, boards, "FSK")
    for tx in ("A", "B"):
        bu.do_rssi(r, boards, "fsk", tx)
for tx in ("A", "B"):
    rx = "B" if tx == "A" else "A"
    bu.do_test(r, boards, prof, tx)
    if prof != "fsk":
        g = regs(boards[rx])
        snr = g[0x19] - 256 if g[0x19] > 127 else g[0x19]
        r.p(f"- last-frame SNR on {rx} (RegPktSnrValue 0x19 read after the run): {snr / 4:+.2f} dB "
            f"(raw 0x{g[0x19]:02X}); last-frame RSSI (0x1A) {-164 + g[0x1A]} dBm")
status()
r.save(boards)
for b in boards.values():
    b.stop = True
