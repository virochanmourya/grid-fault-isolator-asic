#!/usr/bin/env python3
"""sealring.py - LibreLane KLAYOUT_SEALRING_SCRIPT for GF180MCU (gf180mcuD): adds the PDK seal ring
(libs.tech/klayout/tech/pymacros/sealring_cells, draw_sealring, 16 um wide, bonding type, top metal Metal5 = GDS 81)
around the die, origin (0, 0) to (die width, die height). The pads sit PAD_EDGE_SPACING = 26 um inside the die edge.
    python3 sealring.py --input in.gds --output out.gds --die-width W --die-height H   (PDK_ROOT, PDK in the env)
"""
import argparse
import os
import sys

try:
    import pya
except ImportError:
    import klayout.db as pya  # noqa: F401

ap = argparse.ArgumentParser()
ap.add_argument("--input", required=True)
ap.add_argument("--output", required=True)
ap.add_argument("--die-width", type=float, required=True)
ap.add_argument("--die-height", type=float, required=True)
a = ap.parse_args()
pdk = os.path.join(os.environ["PDK_ROOT"], os.environ["PDK"])
sys.path.insert(0, os.path.join(pdk, "libs.tech", "klayout", "tech", "pymacros"))
from sealring_cells.draw_sealring import draw_sealring  # noqa: E402

ly = pya.Layout()
ly.read(a.input)
top = ly.top_cell()
sr = draw_sealring(ly, a.die_width, a.die_height, "Metal5", "bonding")
top.insert(pya.DCellInstArray(sr.cell_index(), pya.DTrans()))
ly.write(a.output)
print(f"sealring: {sr.name} bbox {sr.dbbox()} added to {top.name} -> {a.output}")
