"""Chip renders from the signed-off GDS (run full16): full chip with labels, eFuse bank zoom, 5 V VPP section zoom.

    python3 docs/assets/src/render_chip.py            (run from the repository root; needs KLayout on PATH)

KLayout draws one white-on-black mask per layer; the masks are alpha-blended here with the GF180MCU
layer colours of the PDK's gf180mcu.lyp on the GitHub-dark background. The GDS is unpacked to a temp dir.
"""
import gzip, os, shutil, subprocess, sys, tempfile
import numpy as np
from PIL import Image
import matplotlib.pyplot as plt
from matplotlib.patches import Rectangle
sys.path.insert(0, os.path.dirname(__file__))
from style import *

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "../../.."))
OUT = os.path.join(ROOT, "docs/assets")
GDS_GZ = f"{ROOT}/asic/gf180_chip/signoff/full16/final/gds/lora_pole_chip.gds.gz"
# layer, PDK colour, alpha (bottom -> top)
STACK = [("21/0", "#f9946b", 0.10, "Nwell"), ("22/0", "#bd74bd", 0.55, "COMP"), ("30/0", "#2e9521", 0.65, "Poly2"),
         ("34/0", "#eddd07", 0.20, "Metal1"), ("36/0", "#ccf338", 0.20, "Metal2"), ("42/0", "#97b91b", 0.26, "Metal3"),
         ("46/0", "#b04aa9", 0.40, "Metal4"), ("81/0", "#cdc16b", 0.20, "Metal5"), ("53/0", "#b1dd9c", 0.16, "MetalTop"),
         ("37/0", "#c0563f", 0.55, "Pad")]
DIE = 2001.0
# instance boxes (um) read from the GDS: efuse_bank24, and the south 5 V section brk5 .. brk5
EFUSE = (565.5, 442.0, 1338.44, 503.99)
VPP = (517.84, 26.0, 865.16, 376.0)

def compose(gds, tmp, name, w, h, box=None):
    d = os.path.join(tmp, name); os.makedirs(d, exist_ok=True)
    cmd = ["klayout", "-zz", "-r", f"{HERE}/klayout_masks.py", "-rd", f"gds={gds}", "-rd", f"outdir={d}",
           "-rd", f"w={w}", "-rd", f"h={h}", "-rd", "layers=" + ",".join(s[0] for s in STACK)]
    if box: cmd += ["-rd", "box=" + ",".join(str(v) for v in box)]
    subprocess.run(cmd, check=True, capture_output=True)
    img = np.ones((h, w, 3), np.float32) * np.array([13, 17, 23], np.float32)
    for src, col, a, _ in STACK:
        m = np.asarray(Image.open(f"{d}/{src.replace('/', '_')}.png").convert("L"), np.float32) / 255
        c = np.array([int(col[i:i + 2], 16) for i in (1, 3, 5)], np.float32)
        k = (m * a)[..., None]; img = img * (1 - k) + c * k
    return np.clip(img, 0, 255).astype(np.uint8)

def framed(img, extent, path, title, sub, boxes=(), notes=(), figw=12.8):
    h, w = img.shape[:2]
    fig = plt.figure(figsize=(figw, figw * h / w + 1.25))
    H = figw * h / w + 1.25
    ax = fig.add_axes([0.03, 0.03 * figw / H, 0.94, (figw * 0.94 * h / w) / H])
    ax.imshow(img, extent=extent, interpolation="lanczos"); ax.axis("off")
    fig.text(0.03, 1 - 0.45 / H, title, fontsize=19, weight="semibold")
    fig.text(0.03, 1 - 0.80 / H, sub, fontsize=11.5, color=MUTED)
    for (x1, y1, x2, y2), label, pos in boxes:
        ax.add_patch(Rectangle((x1, y1), x2 - x1, y2 - y1, fill=False, ec=TEXT, lw=1.6, ls=(0, (4, 3))))
    for x, y, label, tx, ty in notes:
        ax.annotate(label, xy=(x, y), xytext=(tx, ty), color=TEXT, fontsize=12.5, weight="semibold", ha="center", va="center",
                    bbox=dict(boxstyle="round,pad=0.4", fc=BG, ec=GRID, alpha=0.92),
                    arrowprops=dict(arrowstyle="-", color=TEXT, lw=1.2, shrinkA=0, shrinkB=3))
    save(fig, path, dpi=112)

def main():
    setup()
    tmp = tempfile.mkdtemp(prefix="chip_render_")
    try:
        gds = os.path.join(tmp, "chip.gds")
        with gzip.open(GDS_GZ) as fi, open(gds, "wb") as fo: shutil.copyfileobj(fi, fo)
        m = 15.0
        full = compose(gds, tmp, "full", 2000, 2000)
        Image.fromarray(full).save(f"{tmp}/full.png")
        shutil.copy(f"{tmp}/full.png", os.path.join(OUT, "src", "_chip_full_raw.png")) if os.environ.get("KEEP_RAW") else None
        ext = (-m, DIE + m, -m, DIE + m)
        framed(full, ext, f"{OUT}/chip_layout.png", "lora_pole_chip: GF180MCU, 2.001 × 2.001 mm, 20 MHz",
               "Signed-off GDS of run full16 (asic/gf180_chip/signoff/full16). Rendered with the PDK layer colours.",
               boxes=[(EFUSE, "", ""), (VPP, "", "")],
               notes=[(1000, 1100, "digital core\n34 875 standard cells", 1000, 1100),
                      (DIE / 2 + 100, 1800, "3.3 V pad ring (gf180mcu_fd_io)", 1000, 1830),
                      ((EFUSE[0] + EFUSE[2]) / 2 + 250, EFUSE[3], "eFuse ID bank (24 fuses)", 1240, 640),
                      (VPP[0] + 40, VPP[3] - 30, "5 V VPP section", 330, 560)],
               figw=10.0)
        fz = compose(gds, tmp, "efuse", 2400, 400, box=(550, 420, 1350, 553.33))
        framed(fz, (550, 1350, 420, 553.33), f"{OUT}/chip_efuse_bank.png", "eFuse ID bank: 24 fuses, own layout",
               "efuse_bank24 macro inside the core, south edge. Read at reset; programmed only through a UART command sequence.")
        vz = compose(gds, tmp, "vpp", 1600, 1600, box=(470, 10, 910, 450))
        framed(vz, (470, 910, 10, 450), f"{OUT}/chip_vpp_section.png", "5 V VPP pad section",
               "brk5 | DVSS | asig_5p0 (VPP) | DVDD5 | brk5: the break cells isolate a 5 V net from the 3.3 V ring.",
               notes=[(519, 200, "brk5", 519, 300), (588.5, 200, "DVSS", 588.5, 300), (691.5, 200, "VPP\n(asig_5p0)", 691.5, 300),
                      (794.5, 200, "DVDD5", 794.5, 300), (862.5, 200, "brk5", 862.5, 300)],
               figw=8.0)
    finally:
        shutil.rmtree(tmp)

if __name__ == "__main__":
    main()
