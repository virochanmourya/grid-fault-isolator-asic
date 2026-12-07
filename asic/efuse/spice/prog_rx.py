#!/usr/bin/env python3
"""Program-path check of efuse_bank24 with WIRING RESISTANCE (chip integration, 4 Dec 2026).

The schematic check (read_corners.py, prog) drives the fuse bus with an ideal 5.0 V and an ideal VSS. On the chip
the program current flows VPP pad -> pad metal -> top-level strap -> VPP band -> fuse k -> MPk -> VSS band -> feed
column -> strap -> dvss pad. This script uses the Magic R+C extraction of the flattened block (extresist, labels at
the strap landing points: VPP at x 104-148 um, VSS at the top of the feed column; layout/rx_extract.sh) and adds the
outside resistances as lumped resistors:
  R_EXT_VPP = 1.2 ohm  asig_5p0 pad: 8 metal-2 strips 2.54 x 215.6 um in parallel = 0.96 ohm, + ~0.1 ohm to the
                       bond-pad area, + strap 44 x 66 um metal 2 = 0.13 ohm (ESTIMATED from the PDK GDS, 0.09 ohm/sq)
  R_EXT_VSS = 0.5 ohm  dvss pad metal-2 plate ~72 x 280 um = 0.35 ohm + strap 0.13 ohm (ESTIMATED; the chip VSS grid
                       and the other DVSS pads are in parallel and are ignored: conservative)
VPP = 5.0 V at the pad (ASSUMED programming supply). Fuses 0, 12, 23 (both ends and the middle of the array; the VPP
strap lands above fuses 2-4). Corners: MOS typical/ss/ff/fs/sf x -40/27/125 C x VDD 3.0/3.3/3.6 V (gate drive).
Target: I_fuse >= 20 mA in every corner. Usage: [VPP=5.0] prog_rx.py <efuse_rx.spice> <outdir>
The extraction includes the PDK fuse cell's own head / contact resistance (5.44 ohm on the 'in' side, ~3.4 ohm on
the 'out' side, identical for every fuse); the PDK model's 200 ohm may already contain it (conservative).
"""
import itertools, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import read_corners as rc

R_EXT_VPP, R_EXT_VSS = 1.2, 0.5
VPP = float(os.environ.get("VPP", "5.0"))
src, od = sys.argv[1], sys.argv[2]
os.makedirs(od, exist_ok=True)
t = open(src).read()
hdr = re.search(r"^\.subckt efuse_flat ((?:.*\n\+.*)+|.*)", t, re.M).group(1)
pins = hdr.replace("\n+", " ").split()
fails, cur, byvdd = 0, {}, {}
for k, mos, temp, vdd in itertools.product([0, 12, 23], rc.MOS, rc.TEMP, rc.VDD):
    conn = {p: p for p in pins}
    conn["VPP"], conn["VSS"] = "vpp_in", "vss_in"
    src_lines = [f"V{p} {p} 0 {vdd if p == f'PGM{k}' else 0}" for p in pins
                 if p.startswith(("PGM", "RD_SEL")) or p in ("RD_EN", "RD_LATCH")]
    deck = (rc.header(mos, "res_typical", temp, 0) + t + f"""
.option rshunt=1e12
VDDS VDD 0 {vdd}
VVPP vpp_pad 0 {VPP}
RXP vpp_pad vpp_in {R_EXT_VPP}
RXS vss_in 0 {R_EXT_VSS}
XB {' '.join(conn[p] for p in pins)} efuse_flat
""" + "\n".join(src_lines) + """
.op
.control
op
print -i(VVPP) v(vpp_in) v(vss_in)
.endc
.end
""")
    path = os.path.join(od, f"prx_f{k}_{mos}_{temp}_{vdd}.sp")
    open(path, "w").write(deck)
    out = rc.subprocess.run([rc.NGSPICE, "-b", path], capture_output=True, text=True, timeout=600).stdout
    open(path[:-3] + ".log", "w").write(out)
    vals = dict(re.findall(r"^(\S+)\s+=\s+(\S+)", out, re.M))
    try:
        i = float(vals["-i(vvpp)"]) * 1e3
        vin, vss = float(vals["v(vpp_in)"]), float(vals["v(vss_in)"])
    except (KeyError, ValueError):
        print(f"ERROR f{k} {mos} {temp} {vdd}: no result (see {path[:-3]}.log)", flush=True)
        fails += 1
        continue
    ok = i >= 20.0
    fails += not ok
    cur.setdefault(k, []).append(i)
    byvdd.setdefault(vdd, []).append(i)
    print(f"{'PASS' if ok else 'FAIL'} fuse{k} {mos} {temp}C VDD {vdd}: I_fuse {i:.2f} mA, VPP at block {vin:.3f} V,"
          f" VSS at block {vss * 1e3:.1f} mV", flush=True)
n = sum(len(v) for v in cur.values())
print(f"SUMMARY prog_rx: {n - sum(1 for v in cur.values() for i in v if i < 20.0)}/{3 * 45} PASS, errors {fails - sum(1 for v in cur.values() for i in v if i < 20.0)}; "
      + "; ".join(f"fuse{k} {min(v):.2f}-{max(v):.2f} mA" for k, v in sorted(cur.items()))
      + "; by VDD: " + ", ".join(f"{v} V min {min(x):.2f} mA" for v, x in sorted(byvdd.items()))
      + f"; R_EXT_VPP {R_EXT_VPP} ohm, R_EXT_VSS {R_EXT_VSS} ohm (ESTIMATED), VPP {VPP} V at the pad (ASSUMED)")
sys.exit(1 if fails else 0)
