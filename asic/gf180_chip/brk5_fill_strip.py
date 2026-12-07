# brk5_fill_strip.py - KLayout (klayout -b -r): strips of gf180mcu_fd_io cells to test the filler order next to a brk5
# against the PDK KLayout deck without a flow run (5 Dec 2026, before run full16). Each strip:
#   in_c | <west fillers> | brk5 | fill10 fill10 fill5 fill1 fill1 fill1 | dvss      (top cell "strip", origin 0)
# Usage: S=<outdir> V='{"name": [10, 10, 5, 1, 1, 1], ...}' klayout -b -r brk5_fill_strip.py
#   then per strip: asic/gf180_chip/klayout_drc.sh <outdir>/<name>.gds strip <drcdir> main 4
# Result (sim/results/brk5_fill_strip.txt): only fill5 fill1 fill1 fill1 | brk5 (the full15 order) gives M1.2b.
import pya, json, os
V = json.loads(os.environ["V"])          # {name: [west fills], ...}; east fills fixed
lib = pya.Layout(); lib.read(os.environ.get("PDK_ROOT", "/opt/pdk") + "/gf180mcuD/libs.ref/gf180mcu_fd_io/gds/gf180mcu_fd_io.gds")
W = {"fill10":10,"fill5":5,"fill1":1,"brk5":5,"in_c":75,"dvss":75}
for name, west in V.items():
    ly = pya.Layout(); ly.dbu = lib.dbu
    top = ly.create_cell("strip")
    seq = ["in_c"] + west + ["brk5"] + [10,10,5,1,1,1] + ["dvss"]
    seq = [s if isinstance(s,str) else f"fill{s}" for s in seq]
    x = 0.0
    for c in seq:
        src = lib.cell(f"gf180mcu_fd_io__{c}")
        ci = ly.cell(f"gf180mcu_fd_io__{c}")
        if ci is None:
            ci = ly.create_cell(f"gf180mcu_fd_io__{c}"); ci.copy_tree(src)
        top.insert(pya.DCellInstArray(ci.cell_index(), pya.DTrans(x, 0)))
        x += W[c]
    ly.write(f"{os.environ['S']}/{name}.gds")
    print(name, " ".join(seq), "width", x)
