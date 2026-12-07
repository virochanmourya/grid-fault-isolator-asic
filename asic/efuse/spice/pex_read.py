#!/usr/bin/env python3
"""Post-layout read check of efuse_bank24: the Magic extraction with parasitic capacitances (ext2spice cthresh 0.01 fF,
no wire resistance; 1 Tohm shunt on every node for the DC solution of
the extracted netlist) instead of the schematic, same stimulus and measurements as read_corners.py (no offset source:
the comparator inputs are compared directly). Fuse 5 programmed by giving its tile a copy of the fuse cell with
pblow=1. Usage: pex_read.py <efuse_bank24_pex.spice> <outdir>
"""
import os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import read_corners as rc

src, od = sys.argv[1], sys.argv[2]
os.makedirs(od, exist_ok=True)
t = open(src).read()
cell = t[t.index(".subckt efuse_cell "):t.index(".ends", t.index(".subckt efuse_cell ")) + 5]
fz = t[t.index(".subckt dv_fuse "):t.index(".ends", t.index(".subckt dv_fuse ")) + 5]
t = t.replace(cell, cell + "\n" + cell.replace("efuse_cell", "efuse_cell_p").replace(" efuse\n", " efuse pblow=1\n"))
t = t.replace(fz, fz + "\n" + fz.replace("dv_fuse", "dv_fuse_p").replace(" efuse_cell\n", " efuse_cell_p\n"))
n = len(re.findall(r"^(Xf5 .*) dv_fuse$", t, re.M))
assert n == 1, n
t = re.sub(r"^(Xf5 .*) dv_fuse$", r"\1 dv_fuse_p", t, flags=re.M)
hdr = re.search(r"^\.subckt efuse_bank24 ((?:.*\n\+.*)+|.*)", t, re.M).group(1)
pins = " ".join(hdr.replace("\n+", " ").split())
CORNERS = [("typical", "res_typical", 27, 3.3), ("ss", "res_ss", -40, 3.0), ("ss", "res_ss", 125, 3.0),
           ("ff", "res_ff", -40, 3.6), ("ff", "res_ff", 125, 3.6), ("fs", "res_typical", 27, 3.3),
           ("sf", "res_typical", 27, 3.3), ("ss", "res_ff", 125, 3.0), ("ff", "res_ss", -40, 3.6)]
fails = 0
for mos, res, temp, vdd in CORNERS:
    on = {"RD_EN": f"PWL(0 0 0.5u 0 0.52u {vdd})",
          "RD_SEL4": rc.pwl(vdd, [(0.5, 3.5), (7.5, 10.5)]), "RD_SEL5": rc.pwl(vdd, [(4.0, 7.0)]),
          "RD_LATCH": rc.pwl(vdd, [(3.0, 3.5), (6.5, 7.0), (10.0, 10.5)])}
    deck = rc.header(mos, res, temp, 0) + t + f"""
VDD VDD 0 {vdd}
XB {pins.replace('VDD', 'VDD').replace(' VSS', ' 0')} efuse_bank24
RPAD VPP 0 1e9
CPAD VPP 0 2p
{rc.ports(vdd, on)}
.option rshunt=1e12
.tran 0.1n 11u 0 {rc.TMAX}
.meas tran vsns0 FIND v(XB.SNS) AT=2.9u
.meas tran vref0 FIND v(XB.REF) AT=2.9u
.meas tran vsns1 FIND v(XB.SNS) AT=6.4u
.meas tran vref1 FIND v(XB.REF) AT=6.4u
.meas tran dset1 FIND par('v(XB.SNS)-v(XB.REF)') AT=5.0u
.meas tran dset0 FIND par('v(XB.REF)-v(XB.SNS)') AT=8.5u
.meas tran q1 FIND v(Q) AT=3.8u
.meas tran q2 FIND v(Q) AT=7.3u
.meas tran q3 FIND v(Q) AT=10.8u
.end
"""
    m = rc.run(deck, os.path.join(od, f"pex_{mos}_{res}_{temp}_{vdd}.sp"))
    need = ["q1", "q2", "q3", "vsns0", "vref0", "vsns1", "vref1"]
    if any(k not in m for k in need):
        print(f"FAIL pex_{mos}_{res}_{temp}_{vdd}: measurement missing"); fails += 1; continue
    ok = m["q1"] < vdd / 2 and m["q2"] > vdd / 2 and m["q3"] < vdd / 2
    fails += not ok
    print(f"{'PASS' if ok else 'FAIL'} pex_{mos}_{res}_{temp}_{vdd}: Q {m['q1']:.2f}/{m['q2']:.2f}/{m['q3']:.2f} V,"
          f" intact SNS/REF {m['vsns0']*1e3:.0f}/{m['vref0']*1e3:.0f} mV (margin {(m['vref0']-m['vsns0'])*1e3:.0f}),"
          f" programmed {m['vsns1']*1e3:.0f}/{m['vref1']*1e3:.0f} mV (margin {(m['vsns1']-m['vref1'])*1e3:.0f}),"
          f" 1.0 us after select {m.get('dset0',0)*1e3:.0f}/{m.get('dset1',0)*1e3:.0f} mV", flush=True)
print(f"SUMMARY pex: {len(CORNERS) - fails}/{len(CORNERS)} PASS")
sys.exit(1 if fails else 0)
