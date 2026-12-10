"""Build the KiCad board with the pcbnew Python API from the spec that make_pcb3d.py writes. Runs inside KiCad's own
Python (the Flatpak: flatpak run --command=python3 org.kicad.KiCad build_board.py SPEC.json OUT.kicad_pcb).

Nothing is placed by hand here: every pad, track, footprint position, model and text comes from the spec, which
make_pcb3d.py derives from the Gerber / drill files and docs/assets/src/data/*.csv. After saving, the board is
reloaded and every pad is checked against the spec (0.001 mm).
"""
import json
import sys

import pcbnew

mm = pcbnew.FromMM


def V(x, y):
    return pcbnew.VECTOR2I(mm(x), mm(y))


def main(spec_path, out):
    spec = json.load(open(spec_path))
    b = pcbnew.BOARD()
    ds = b.GetDesignSettings()
    ds.SetBoardThickness(mm(spec["board"]["thickness"]))
    b.SetCopperLayerCount(2)

    for x0, y0, x1, y1 in spec["outline"]:
        s = pcbnew.PCB_SHAPE(b)
        s.SetShape(pcbnew.SHAPE_T_SEGMENT)
        s.SetStart(V(x0, y0)); s.SetEnd(V(x1, y1))
        s.SetLayer(pcbnew.Edge_Cuts); s.SetWidth(mm(0.1))
        b.Add(s)

    nets = {}
    for name in spec["nets"]:
        n = pcbnew.NETINFO_ITEM(b, name)
        b.Add(n)
        nets[name] = n

    shapes = {"C": pcbnew.PAD_SHAPE_CIRCLE, "R": pcbnew.PAD_SHAPE_RECTANGLE, "O": pcbnew.PAD_SHAPE_OVAL}
    for f in spec["footprints"]:
        fp = pcbnew.FOOTPRINT(b)
        fp.SetReference(f["ref"]); fp.SetValue(f["value"])
        fp.SetPosition(V(*f["pos"]))
        fp.SetOrientationDegrees(f["orient"])
        for fld in (fp.Reference(), fp.Value()):
            fld.SetLayer(pcbnew.F_Fab); fld.SetVisible(False)
        attrs = pcbnew.FP_THROUGH_HOLE if f["pads"] else 0
        if f.get("board_only"): attrs |= pcbnew.FP_BOARD_ONLY | pcbnew.FP_EXCLUDE_FROM_BOM | pcbnew.FP_EXCLUDE_FROM_POS_FILES
        if f.get("dnp"): attrs |= pcbnew.FP_DNP
        fp.SetAttributes(attrs)
        if f.get("description"): fp.SetLibDescription(f["description"])
        for p in f["pads"]:
            pad = pcbnew.PAD(fp)
            # The drill file's holes are all non-plated, but KiCad 10 drops the number and net of an NPTH pad when it
            # loads a board: so these are through-hole pads with copper on B.Cu only (no top copper, no mask).
            pad.SetAttribute(pcbnew.PAD_ATTRIB_PTH)
            pad.SetNumber(p["num"])
            pad.SetShape(shapes[p["shape"]])
            pad.SetSize(V(p["w"], p["h"]))
            pad.SetDrillSize(V(p["drill"], p["drill"]))
            ls = pcbnew.LSET(); ls.AddLayer(pcbnew.B_Cu)         # copper on the bottom only, no mask (milled board)
            pad.SetLayerSet(ls)
            fp.Add(pad)
            pad.SetPosition(V(p["x"], p["y"]))                   # absolute position
            pad.SetOrientationDegrees(0)                         # absolute: the Gerber's pad shapes are axis-aligned
            if any(p.get("off", (0, 0))):                        # copper centred off the hole (as in the Gerber)
                try: pad.SetOffset(pcbnew.B_Cu, V(*p["off"]))
                except TypeError: pad.SetOffset(V(*p["off"]))
            if p.get("net") in nets: pad.SetNet(nets[p["net"]])
        for m in f["models"]:
            mod = pcbnew.FP_3DMODEL()
            mod.m_Filename = m["file"]
            mod.m_Offset = pcbnew.VECTOR3D(*m["offset"])
            mod.m_Rotation = pcbnew.VECTOR3D(*m["rot"])
            fp.Models().push_back(mod)
        b.Add(fp)

    for t in spec["tracks"]:
        tr = pcbnew.PCB_TRACK(b)
        tr.SetStart(V(t[0], t[1])); tr.SetEnd(V(t[2], t[3])); tr.SetWidth(mm(t[4]))
        tr.SetLayer(pcbnew.B_Cu)
        b.Add(tr)

    for t in spec["texts"]:
        g = pcbnew.PCB_TEXT(b)
        g.SetText(t["text"]); g.SetLayer(pcbnew.F_SilkS)
        g.SetTextSize(V(t["size"], t["size"])); g.SetTextThickness(mm(t["size"] * 0.15))
        g.SetBold(t.get("bold", True))
        g.SetHorizJustify({"start": pcbnew.GR_TEXT_H_ALIGN_LEFT, "middle": pcbnew.GR_TEXT_H_ALIGN_CENTER,
                           "end": pcbnew.GR_TEXT_H_ALIGN_RIGHT}[t["anchor"]])
        g.SetVertJustify(pcbnew.GR_TEXT_V_ALIGN_BOTTOM)          # the drawing's y is the text baseline
        g.SetTextAngleDegrees(t["angle"])
        g.SetPosition(V(t["x"], t["y"]))
        b.Add(g)

    for x0, y0, x1, y1, w in spec["silk_lines"]:
        s = pcbnew.PCB_SHAPE(b)
        s.SetShape(pcbnew.SHAPE_T_SEGMENT); s.SetStart(V(x0, y0)); s.SetEnd(V(x1, y1))
        s.SetLayer(pcbnew.F_SilkS); s.SetWidth(mm(w))
        b.Add(s)
    for x, y, r, w, filled in spec["silk_circles"]:
        s = pcbnew.PCB_SHAPE(b)
        s.SetShape(pcbnew.SHAPE_T_CIRCLE); s.SetCenter(V(x, y)); s.SetEnd(V(x + r, y))
        s.SetLayer(pcbnew.F_SilkS); s.SetWidth(mm(w)); s.SetFilled(bool(filled))
        b.Add(s)
    for pts in spec["silk_polys"]:
        s = pcbnew.PCB_SHAPE(b)
        s.SetShape(pcbnew.SHAPE_T_POLY)
        s.SetPolyPoints([V(x, y) for x, y in pts])
        s.SetLayer(pcbnew.F_SilkS); s.SetWidth(0); s.SetFilled(True)
        b.Add(s)

    b.Save(out)

    # check: reload and compare every pad with the spec
    r = pcbnew.LoadBoard(out)
    want = {(f["ref"], p["num"]): (p["x"], p["y"]) for f in spec["footprints"] for p in f["pads"]}
    got = {}
    for fp in r.GetFootprints():
        for pad in fp.Pads():
            q = pad.GetPosition()
            got[(fp.GetReference(), pad.GetNumber())] = (pcbnew.ToMM(q.x), pcbnew.ToMM(q.y))
    bad = [k for k in want if k not in got or abs(got[k][0] - want[k][0]) > 1e-3 or abs(got[k][1] - want[k][1]) > 1e-3]
    if bad or len(got) != len(want):
        sys.exit(f"pad check failed: {bad[:5]} ({len(got)} pads on the board, {len(want)} in the spec)")
    print(f"board saved: {len(want)} pads checked, {len(spec['tracks'])} tracks, {len(spec['footprints'])} footprints, "
          f"{len(spec['texts'])} texts")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
