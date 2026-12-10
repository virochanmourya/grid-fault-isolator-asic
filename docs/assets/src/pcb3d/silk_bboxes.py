"""Dump the bounding box of every silkscreen text of the board (KiCad's own text geometry, Inter outline font).
Runs inside KiCad's Python: silk_bboxes.py BOARD OUT.json"""
import json, sys
import pcbnew
b = pcbnew.LoadBoard(sys.argv[1])
out = []
for d in b.GetDrawings():
    if d.GetClass() == "PCB_TEXT" and d.GetLayer() == pcbnew.F_SilkS:
        bb = d.GetBoundingBox()
        out.append(dict(text=d.GetText(), x0=pcbnew.ToMM(bb.GetLeft()), y0=pcbnew.ToMM(bb.GetTop()),
                        x1=pcbnew.ToMM(bb.GetRight()), y1=pcbnew.ToMM(bb.GetBottom()), font=d.GetFontName()))
json.dump(out, open(sys.argv[2], "w"), indent=0)
print(len(out), "texts")
