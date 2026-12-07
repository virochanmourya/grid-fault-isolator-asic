# add_prbound.py - KLayout (klayout -b -r): add the place-and-route boundary to the efuse_bank24 GDS, in place.
# LibreLane's Magic.StreamOut reads a macro's FIXED_BBOX from the GDS PR-boundary layer (gf180mcuD Magic tech:
# PRBNDRY = GDS 0/0) and stops without it (run full14, 4 Dec 2026). The boundary is the LEF footprint
# (abstract.tcl / views/efuse_bank24.lef: origin 0 0, SIZE W x H); the script checks that all shapes lie inside it.
# Usage: GDS=<file> W=<um> H=<um> klayout -b -r add_prbound.py
import os
import pya

gds, w, h = os.environ["GDS"], float(os.environ["W"]), float(os.environ["H"])
ly = pya.Layout()
ly.read(gds)
top = ly.cell("efuse_bank24")
li = ly.layer(0, 0)
if not top.shapes(li).is_empty():
    raise SystemExit("efuse_bank24 already has shapes on 0/0")
bb = top.dbbox()
if bb.left < -1e-6 or bb.bottom < -1e-6 or bb.right > w + 1e-6 or bb.top > h + 1e-6:
    raise SystemExit(f"layout bbox {bb} is outside the LEF footprint 0 0 {w} {h}")
top.shapes(li).insert(pya.DBox(0, 0, w, h))
ly.write(gds)
print(f"PRBOUND 0/0 0 0 {w} {h} added to {gds} (layout bbox {bb})")
