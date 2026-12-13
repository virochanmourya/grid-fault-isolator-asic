"""Chip renders from the signed-off GDS (run full16): full chip with labels and a 30 um core inset, eFuse bank in two
halves, 5 V VPP section zoom.

    python3 docs/assets/src/render_chip.py            (run from the repository root; needs KLayout on PATH)

Use --theme light to render the same GDS views to the _light.png files.

KLayout (batch mode, full hierarchy) draws one white-on-black mask per layer; the masks are alpha-blended here on the
selected background in a palette based on the PDK's gf180mcu.lyp colours (Nwell, COMP, Poly2 and MetalTop as in the
.lyp; Metal1-5 and Pad recoloured for contrast), then lightly sharpened. A plain KLayout view with the .lyp as shipped:
render_chip_raw.py. The GDS is unpacked to a temp dir.
"""
import argparse
import gzip, os, shutil, subprocess, sys, tempfile
import numpy as np
from PIL import Image, ImageChops, ImageFilter
import matplotlib.pyplot as plt
from matplotlib.patches import Rectangle
sys.path.insert(0, os.path.dirname(__file__))
from style import THEMES, save, setup, themed_path

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "../../.."))
OUT = os.path.join(ROOT, "docs/assets")
GDS_GZ = f"{ROOT}/asic/gf180_chip/signoff/full16/final/gds/lora_pole_chip.gds.gz"
# layer, colour, alpha (bottom -> top). Diffusion, poly and the lower metals are kept faint so the dense core does
# not blend into one flat colour; Metal1 (the cell-row rails) and the Metal4 / Metal5 power straps are stronger.
STACK = [("21/0", "#f9946b", 0.05, "Nwell"), ("22/0", "#bd74bd", 0.18, "COMP"), ("30/0", "#2e9521", 0.16, "Poly2"),
         ("34/0", "#5b8def", 0.34, "Metal1"), ("36/0", "#9fd14a", 0.16, "Metal2"), ("42/0", "#3fb5b0", 0.18, "Metal3"),
         ("46/0", "#e0b050", 0.42, "Metal4"), ("81/0", "#e8d27a", 0.30, "Metal5"), ("53/0", "#b1dd9c", 0.10, "MetalTop"),
         ("37/0", "#c0563f", 0.60, "Pad")]
# Keep the dense lower routing distinct and tint the large upper-metal areas on white.
LIGHT_LAYERS = {
    "Nwell": ("#a3481e", 0.12), "COMP": ("#86218d", 0.30), "Poly2": ("#14702c", 0.30),
    "Metal1": ("#194c98", 0.65), "Metal2": ("#588b15", 0.34), "Metal3": ("#007267", 0.43),
    "Metal4": ("#d8b65a", 0.22), "Metal5": ("#e3cf94", 0.18), "MetalTop": ("#357329", 0.11),
    "Pad": ("#c56a3a", 0.45),
}
LIGHT_OUTLINES = {"Metal4": "#715017", "Metal5": "#73541f", "Pad": "#984625"}
DIE = 2001.0
# instance boxes (um) read from the GDS: efuse_bank24, and the south 5 V section brk5 .. brk5
EFUSE = (565.5, 442.0, 1338.44, 503.99)
VPP = (517.84, 26.0, 865.16, 376.0)

def blend(img, mask, colour, opacity):
    coverage = np.asarray(mask, np.float32) / 255
    ink = np.array([int(colour[i:i + 2], 16) for i in (1, 3, 5)], np.float32)
    alpha = (coverage * opacity)[..., None]
    return img * (1 - alpha) + ink * alpha


def compose(gds, tmp, name, w, h, box=None, theme="dark"):
    d = os.path.join(tmp, name); os.makedirs(d, exist_ok=True)
    cmd = ["klayout", "-zz", "-r", f"{HERE}/klayout_masks.py", "-rd", f"gds={gds}", "-rd", f"outdir={d}",
           "-rd", f"w={w}", "-rd", f"h={h}", "-rd", "layers=" + ",".join(s[0] for s in STACK)]
    if box: cmd += ["-rd", "box=" + ",".join(str(v) for v in box)]
    subprocess.run(cmd, check=True, capture_output=True)
    bg = THEMES[theme].bg
    img = np.ones((h, w, 3), np.float32) * np.array([int(bg[i:i + 2], 16) for i in (1, 3, 5)], np.float32)
    for src, col, a, label in STACK:
        if theme == "light":
            col, a = LIGHT_LAYERS[label]
        with Image.open(f"{d}/{src.replace('/', '_')}.png") as layer:
            mask = layer.convert("L")
        if theme == "light" and label == "Metal4":
            # A broad upper-metal sheet obscures the underlying colours. Narrow routes
            # and gaps retain the lower-layer detail.
            coverage = np.asarray(mask.filter(ImageFilter.BoxBlur(7)), np.float32) / 255
            fade = 0.68 * np.clip((coverage - 0.70) / 0.30, 0, 1)
            img += (255 - img) * fade[..., None]
        img = blend(img, mask, col, a)
        if theme == "light" and label in LIGHT_OUTLINES:
            # Erode by two mask pixels, giving a 1–2 px inner edge in the final figures.
            edge = ImageChops.subtract(mask, mask.filter(ImageFilter.MinFilter(5)))
            img = blend(img, edge, LIGHT_OUTLINES[label], 0.60)
    img = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8))
    return np.asarray(img.filter(ImageFilter.UnsharpMask(radius=2.5, percent=120, threshold=0)))

def framed(img, extent, path, title, sub, boxes=(), notes=(), figw=12.8, dpi=112, fs=1.0, theme="dark"):
    palette = THEMES[theme]
    h, w = img.shape[:2]
    fig = plt.figure(figsize=(figw, figw * h / w + 1.25))
    H = figw * h / w + 1.25
    ax = fig.add_axes([0.03, 0.03 * figw / H, 0.94, (figw * 0.94 * h / w) / H])
    ax.imshow(img, extent=extent, interpolation="lanczos"); ax.axis("off")
    fig.text(0.03, 1 - 0.45 / H, title, fontsize=19 * fs, weight="semibold")
    fig.text(0.03, 1 - 0.80 / H * fs, sub, fontsize=11.5 * fs, color=palette.muted)
    for (x1, y1, x2, y2), label, pos in boxes:
        ax.add_patch(Rectangle((x1, y1), x2 - x1, y2 - y1, fill=False, ec=palette.text, lw=1.6, ls=(0, (4, 3))))
    for x, y, label, tx, ty in notes:
        ax.annotate(label, xy=(x, y), xytext=(tx, ty), color=palette.text, fontsize=12.5 * fs, weight="semibold", ha="center", va="center",
                    bbox=dict(boxstyle="round,pad=0.4", fc=palette.bg, ec=palette.border, alpha=0.92),
                    arrowprops=dict(arrowstyle="-", color=palette.text, lw=1.2, shrinkA=0, shrinkB=3))
    save(fig, path, dpi=dpi)

INSET = (985.0, 985.0, 1015.0, 1015.0)   # 30 x 30 um of the digital core


def chip_with_inset(full, zoom, path, theme="dark"):
    """Full chip on the left, a 30 um square of the core magnified on the right, joined by callout lines."""
    palette = THEMES[theme]
    m = 15.0
    fig = plt.figure(figsize=(14.6, 9.6))
    W, H = 14.6, 9.6
    fig.text(0.025, 1 - 0.46 / H, "lora_pole_chip: GF180MCU, 2.001 × 2.001 mm, 20 MHz", fontsize=23, weight="semibold")
    fig.text(0.025, 1 - 0.88 / H, "Signed-off GDS of run full16 (asic/gf180_chip/signoff/full16). Metal layers drawn "
             "semi-transparent; right: 30 × 30 µm of the core.", fontsize=14.5, color=palette.muted)
    s = 8.3 / H
    ax = fig.add_axes([0.02, 0.035, s * H / W, s])
    ax.imshow(full, extent=(-m, DIE + m, -m, DIE + m), interpolation="lanczos"); ax.axis("off")
    for (x1, y1, x2, y2) in (EFUSE, VPP):
        ax.add_patch(Rectangle((x1, y1), x2 - x1, y2 - y1, fill=False, ec=palette.text, lw=1.4, ls=(0, (4, 3))))
    for x, y, label, tx, ty in [(1000, 1300, "digital core\n34 875 standard cells", 1000, 1300),
                                (DIE / 2 + 100, 1800, "3.3 V pad ring (gf180mcu_fd_io)", 1000, 1830),
                                ((EFUSE[0] + EFUSE[2]) / 2 + 250, EFUSE[3], "eFuse ID bank (24 fuses)", 1240, 640),
                                (VPP[0] + 40, VPP[3] - 30, "5 V VPP section", 330, 560)]:
        ax.annotate(label, xy=(x, y), xytext=(tx, ty), color=palette.text, fontsize=15, weight="semibold", ha="center", va="center",
                    bbox=dict(boxstyle="round,pad=0.4", fc=palette.bg, ec=palette.border, alpha=0.92),
                    arrowprops=dict(arrowstyle="-", color=palette.text, lw=1.2, shrinkA=0, shrinkB=3))
    # magnify a box around the inset area on the chip so it is visible at full-chip scale
    c = 40.0
    bx = (INSET[0] - c, INSET[1] - c, INSET[2] + c, INSET[3] + c)
    ax.add_patch(Rectangle((bx[0], bx[1]), bx[2] - bx[0], bx[3] - bx[1], fill=False, ec=palette.warm, lw=2.2))
    zs = 4.7 / H
    zx = 0.02 + s * H / W + 0.04
    axz = fig.add_axes([zx, 0.5 - zs / 2 - 0.02, zs * H / W, zs])
    axz.imshow(zoom, extent=(INSET[0], INSET[2], INSET[1], INSET[3]), interpolation="lanczos")
    axz.set_xticks([]); axz.set_yticks([])
    for sp_ in axz.spines.values():
        sp_.set_edgecolor(palette.warm); sp_.set_linewidth(2.4); sp_.set_visible(True)
    axz.set_title("30 × 30 µm of the core", fontsize=16, color=palette.text, loc="left", pad=9)
    axz.text(0.0, -0.06, "Cell rows (blue rails), cells and the routing above", transform=axz.transAxes,
             fontsize=13.5, color=palette.muted, va="top")
    from matplotlib.patches import ConnectionPatch
    for (xa, ya), (xb, yb) in (((bx[2], bx[3]), (INSET[0], INSET[3])), ((bx[2], bx[1]), (INSET[0], INSET[1]))):
        fig.add_artist(ConnectionPatch(xyA=(xa, ya), coordsA=ax.transData, xyB=(xb, yb), coordsB=axz.transData,
                                       color=palette.warm, lw=1.4, alpha=0.9))
    save(fig, path, dpi=220)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--theme", choices=THEMES, default="dark")
    theme = parser.parse_args().theme
    setup(theme)
    tmp = tempfile.mkdtemp(prefix="chip_render_")
    try:
        gds = os.path.join(tmp, "chip.gds")
        with gzip.open(GDS_GZ) as fi, open(gds, "wb") as fo: shutil.copyfileobj(fi, fo)
        full = compose(gds, tmp, "full", 2600, 2600, theme=theme)
        zoom = compose(gds, tmp, "inset", 1400, 1400, box=INSET, theme=theme)
        chip_with_inset(full, zoom, themed_path(f"{OUT}/chip_layout.png", theme), theme=theme)
        # eFuse bank: two stacked halves with a strip of core above each, so the fuse cells are large
        x0, x1, y0, y1 = 556.0, 1348.0, 432.0, 540.0
        xm = (x0 + x1) / 2
        halves = [compose(gds, tmp, f"efuse{k}", 3000, int(3000 * (y1 - y0) / (xm - x0)), box=(a, y0, b, y1), theme=theme)
                  for k, (a, b) in enumerate(((x0, xm), (xm, x1)))]
        efuse_rows(halves, (x0, xm, x1, y0, y1), themed_path(f"{OUT}/chip_efuse_bank.png", theme), theme=theme)
        vz = compose(gds, tmp, "vpp", 1900, 1900, box=(470, 10, 910, 450), theme=theme)
        framed(vz, (470, 910, 10, 450), themed_path(f"{OUT}/chip_vpp_section.png", theme), "5 V VPP pad section",
               "The brk5 break cells isolate a 5 V net from the 3.3 V ring.",
               notes=[(519, 200, "brk5", 519, 300), (588.5, 200, "DVSS", 588.5, 300), (691.5, 200, "VPP\n(asig_5p0)", 691.5, 300),
                      (794.5, 200, "DVDD5", 794.5, 300), (862.5, 200, "brk5", 862.5, 300)],
               figw=8.0, dpi=240, fs=1.15, theme=theme)
    finally:
        shutil.rmtree(tmp)


def efuse_rows(halves, geom, path, theme="dark"):
    palette = THEMES[theme]
    x0, xm, x1, y0, y1 = geom
    h, w = halves[0].shape[:2]
    figw = 13.6
    imh = figw * 0.95 * h / w
    H = 1.45 + 2 * imh + 0.75
    fig = plt.figure(figsize=(figw, H))
    fig.text(0.025, 1 - 0.45 / H, "eFuse ID bank: 24 fuses, own layout", fontsize=23, weight="semibold")
    fig.text(0.025, 1 - 0.92 / H, "efuse_bank24 in two halves, core cells above. Read at reset; programmed only by a UART command.", fontsize=14.5, color=palette.muted)
    for k, (img, (a, b)) in enumerate(zip(halves, ((x0, xm), (xm, x1)))):
        top = 1 - (1.45 + k * (imh + 0.35)) / H
        ax = fig.add_axes([0.025, top - imh / H, 0.95, imh / H])
        ax.imshow(img, extent=(a, b, y0, y1), interpolation="lanczos"); ax.axis("off")
        ax.add_patch(Rectangle((max(a, EFUSE[0]), EFUSE[1]), min(b, EFUSE[2]) - max(a, EFUSE[0]), EFUSE[3] - EFUSE[1],
                               fill=False, ec=palette.text, lw=1.3, ls=(0, (4, 3))))
        ax.text(a + 4, y1 - 4, f"x = {a:.0f} to {b:.0f} µm", fontsize=14.5, color=palette.text, va="top",
                bbox=dict(boxstyle="round,pad=0.3", fc=palette.bg, ec=palette.border, alpha=0.9))
    save(fig, path, dpi=230)


if __name__ == "__main__":
    main()
