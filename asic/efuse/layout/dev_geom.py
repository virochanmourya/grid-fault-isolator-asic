# KLayout (pya) batch script: Metal1 shapes and bounding box of each phase-1 device cell -> devgeom.json.
# Run: W=<dir> klayout -b -r dev_geom.py
import pya, os, glob, json
W = os.environ["W"]
out = {}
for f in sorted(glob.glob(os.path.join(W, "dv_*.gds"))):
    ly = pya.Layout(); ly.read(f)
    name = os.path.basename(f)[:-4]
    top = [c for c in ly.top_cells() if c.name == name][0]
    bb = top.dbbox()
    def shapes(l, d):
        return [[round(v, 3) for v in (p.bbox().left*ly.dbu, p.bbox().bottom*ly.dbu, p.bbox().right*ly.dbu, p.bbox().top*ly.dbu)]
                for p in pya.Region(top.begin_shapes_rec(ly.layer(l, d))).merged().each()]
    out[name] = {"bbox": [round(bb.left, 3), round(bb.bottom, 3), round(bb.right, 3), round(bb.top, 3)],
                 "m1": shapes(34, 0), "nw": shapes(21, 0), "dualgate": shapes(55, 0)}
json.dump(out, open(os.path.join(W, "devgeom.json"), "w"), indent=0)
print(len(out), "cells")
