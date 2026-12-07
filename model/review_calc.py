#!/usr/bin/env python3
# review_calc.py - MODEL numbers for the 20 Nov design review (profiles, windows, grading, UPS).
# Datasheet: Semtech SX1276/77/78/79 Rev.4 (TS_OSC 250 us, TS_FS 60 us, TS_TR 4.2.5.1, TS_RE Table 23).
# All timing inputs not from the datasheet are ASSUMPTIONS (skew, relay 15 ms, CTI 50 ms, UPS battery).
import math, sys
import os
# Packet model of spec v0.2 (time on air): LORA_SPEC_DIR, default model/spec_v0.2
sys.path.insert(0, os.environ.get("LORA_SPEC_DIR", os.path.join(os.path.dirname(os.path.abspath(__file__)), "spec_v0.2")))
from lora_pkt_model import toa_ms
# FSK frame: preamble P (5 B since 27 Nov) + sync 3 + length 1 + payload + CRC 2 (radio adds all but payload)
def fsk_ms(pl, br, pre=5, sync=3, lenb=1, crc=2): return (pre+sync+lenb+pl+crc)*8/br*1e3
def ts_tr_us(br, paramp_us=40): return 5 + 1.25*paramp_us + 0.5e6/br       # datasheet 4.2.5.1
SW_FSK_US = 250 + 60 + 71 + 30   # TS_OSC + TS_FS + TS_RE(125k) + ~10 SPI writes: Sleep-only LoRa<->FSK switch (estimate)
def slot(ta, skew=3.0, turn=0.5, margin=2.0): return math.ceil(ta + skew + turn + margin)
rows = [("SF7 expl (brief)", toa_ms(3,"SF7-EXPL-BLOCK"), toa_ms(8)),
        ("SF6 impl (v0.2)",  toa_ms(3,"P-FAULT"),        toa_ms(8)),
        ("FSK 50k/Fdev25k",  fsk_ms(3,50e3)+ts_tr_us(50e3)/1e3,  fsk_ms(8,50e3)+ts_tr_us(50e3)/1e3),
        ("FSK 100k/Fdev25k", fsk_ms(3,100e3)+ts_tr_us(100e3)/1e3, fsk_ms(8,100e3)+ts_tr_us(100e3)/1e3)]
print(f"{'profile':18s} {'BLOCK ms':>8s} {'8B ms':>7s} | skew3: slot W1 W2 | skew0.5,m1: slot W1 W2")
for n, tb, t8 in rows:
    s3 = slot(tb); s05 = slot(tb, 0.5, 0.5, 1.0)
    print(f"{n:18s} {tb:8.3f} {t8:7.3f} | {s3:5d} {4+4*s3:4d} {4+8*s3:4d} | {s05:5d} {4+4*s05:4d} {4+8*s05:4d}")
print("LoRa<->FSK switch estimate us:", SW_FSK_US)
# CAD tone at SF6: 2-symbol preamble + CAD ~ (2^SF+32)/BW
tone = 2*0.512 + (64+32)/125e3*1e3
print(f"SF6 CAD tone ~{tone:.2f} ms -> slot {slot(tone)} W1 {4+4*slot(tone)}")
# link budget at 433 MHz
for d in (30, 50, 200, 1000):
    fspl = 20*math.log10(4*math.pi*d/(3e8/433.4e6)); print(f"FSPL {d:5d} m = {fspl:5.1f} dB -> Rx at +2 dBm = {2-fspl:6.1f} dBm")
# co-turn SIR in a line, free space: wanted 1 span, interferer N_TURNS-1 spans away
for nt in (4,5,6): print(f"NT={nt}: co-turn SIR (free space) = {20*math.log10(nt-1):.1f} dB")
# definite-time grading vs blocking
Tmin, CTI = 20, 50
print("N poles: time-graded worst clearing (ms) | SF6 W1+15 | FSK50 W1+15 / W2+15")
for N in (2,3,5,10,25): print(f"  {N:3d}: {Tmin+(N-1)*CTI+15:5d} | {76+15} | {36+15} / {68+15}")
# backup base check: W + relay + cancel latency (OC_DROP 20 + SOC linger 40)
for W in (36, 68, 76, 148): print(f"W={W}: earliest safe T_BK_BASE ~ {W+15+60+10} ms (v0.2 uses 200)")
# UPS runtime, 1x18650 2500 mAh, 80% usable, 85% boost (v0.2 model assumptions)
E = 2.5*3.6*0.8*0.85
for name,p in (("pole A: Basys3+coil+Teensy+radio", 1.75+5*0.071+0.5+0.04), ("pole B: Basys3+coil+radio", 1.75+5*0.071+0.04)):
    print(f"{name}: {p:.2f} W -> {E/p:.1f} h; holdup C for 10 ms gap, 0.5 V droop = {p/5*0.010/0.5*1e3:.1f} mF")
