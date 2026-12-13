"""Render the single-sided smart-meter PCB (bottom copper + drill + outline) as a milled board.

    python3 docs/assets/src/render_pcb.py hardware/pcb/gerber/grid_fault_isolator_pcb_bottom_copper.gbl \
        hardware/pcb/gerber/grid_fault_isolator_pcb_drill.drl hardware/pcb/gerber/grid_fault_isolator_pcb_outline.gko \
        docs/assets/pcb_copper.png

Append --theme light to write the _light.png variant of the output path.

The board is isolation-milled: copper is left everywhere except a 0.2 mm groove around each net,
so tracks and pads are drawn bright and the leftover copper duller.
View: the copper side, viewed from below, as the milled board looks turned copper side up. The lab files are already
mirrored for the mill (copper as seen copper side up), so they are drawn as they are, with no mirroring here.
The dimension lines take the board size from the outline Gerber.
"""
import argparse
import re
import numpy as np
from PIL import Image, ImageColor, ImageDraw, ImageFilter
import matplotlib.pyplot as plt
from style import THEMES, save, setup, themed_path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("copper")
parser.add_argument("drill")
parser.add_argument("outline")
parser.add_argument("output")
parser.add_argument("--theme", choices=THEMES, default="dark")
args = parser.parse_args()
GBL, DRL, GKO = args.copper, args.drill, args.outline
palette = THEMES[args.theme]
PX = 16                      # pixels per mm while drawing (downsampled at the end)
MARGIN = 6.0


def outline_size(path):
    """Board width and height (mm) from the outline Gerber: the extent of its drawn line centres."""
    txt = open(path).read()
    dec = int(re.search(r"%FSLAX\d(\d)Y", txt).group(1))
    pts = [(int(x) / 10 ** dec, int(y) / 10 ** dec) for x, y in re.findall(r"X(-?\d+)Y(-?\d+)D0[12]", txt)]
    xs, ys = [p[0] for p in pts], [p[1] for p in pts]
    return max(xs) - min(xs), max(ys) - min(ys)


W_MM, H_MM = outline_size(GKO)
BG = ImageColor.getrgb(palette.bg)
FR4 = (96, 78, 38)           # groove / substrate seen through the isolation cut
CU_FIELD = (128, 92, 58)     # leftover copper
CU = (222, 148, 92)          # net copper (accent copper)
HOLE = BG
if args.theme == "light":
    FR4 = (98, 65, 32)
    CU_FIELD = (157, 108, 70)
    CU = (240, 167, 107)

def to_px(x, y):
    return ((x + MARGIN) * PX, (H_MM - y + MARGIN) * PX)

W = int((W_MM + 2 * MARGIN) * PX); H = int((H_MM + 2 * MARGIN) * PX)
cu = Image.new("L", (W, H), 0); d = ImageDraw.Draw(cu)

aps, cur, pos = {}, None, (0.0, 0.0)
for raw in open(GBL).read().replace("\n", "").split("*"):
    s = raw.strip("%")
    m = re.match(r"ADD(\d+)([CRO]),([\d.]+)(?:X([\d.]+))?", s)
    if m:
        a, b = float(m.group(3)), float(m.group(4) or m.group(3))
        aps[int(m.group(1))] = (m.group(2), a, b); continue
    m = re.fullmatch(r"D(\d\d+)", s)
    if m and int(m.group(1)) >= 10:
        cur = aps[int(m.group(1))]; continue
    m = re.fullmatch(r"X(-?\d+)Y(-?\d+)D0([123])", s)
    if not m: continue
    x, y, op = int(m.group(1)) / 1e5, int(m.group(2)) / 1e5, m.group(3)
    t, a, b = cur
    if op == "1":                                    # linear draw, round aperture
        r = a / 2 * PX
        p0, p1 = to_px(*pos), to_px(x, y)
        d.line([p0, p1], fill=255, width=int(round(a * PX)))
        for px_, py_ in (p0, p1): d.ellipse([px_ - r, py_ - r, px_ + r, py_ + r], fill=255)
    elif op == "3":                                  # flash
        cx, cy = to_px(x, y); hx, hy = a / 2 * PX, b / 2 * PX
        if t == "C": d.ellipse([cx - hx, cy - hx, cx + hx, cy + hx], fill=255)
        elif t == "R": d.rectangle([cx - hx, cy - hy, cx + hx, cy + hy], fill=255)
        else: d.rounded_rectangle([cx - hx, cy - hy, cx + hx, cy + hy], radius=min(hx, hy), fill=255)
    pos = (x, y)

groove = cu.filter(ImageFilter.MaxFilter(2 * int(0.2 * PX) + 1))   # 0.2 mm isolation cut around copper
img = Image.new("RGB", (W, H), BG)
board = Image.new("L", (W, H), 0)
ImageDraw.Draw(board).rounded_rectangle([*to_px(0, H_MM), *to_px(W_MM, 0)], radius=1.2 * PX, fill=255)
img.paste(Image.new("RGB", (W, H), CU_FIELD), mask=board)
img.paste(Image.new("RGB", (W, H), FR4), mask=Image.fromarray(np.minimum(np.asarray(groove), np.asarray(board))))
# subtle brushed-copper shading on the nets
yy = np.linspace(0, 1, H)[:, None] * np.ones((1, W))
shade = (np.array(CU)[None, None, :] * (1.05 - 0.12 * yy)[..., None]).clip(0, 255).astype(np.uint8)
img.paste(Image.fromarray(shade), mask=cu)

dd = ImageDraw.Draw(img)
tools, scale = {}, 1.0
for line in open(DRL):
    line = line.strip()
    m = re.match(r"T(\d+)C([\d.]+)", line)
    if m: tools[m.group(1)] = float(m.group(2)); continue
    m = re.fullmatch(r"T(\d+)", line)
    if m: dia = tools.get(m.group(1)); continue
    m = re.fullmatch(r"X(\d+)Y(\d+)", line)
    if m:                                            # METRIC,LZ 3:3
        cx, cy = to_px(int(m.group(1)) / 1000, int(m.group(2)) / 1000); r = dia / 2 * PX
        dd.ellipse([cx - r, cy - r, cx + r, cy + r], fill=HOLE)

board_img = img.resize((1500, H * 1500 // W), Image.LANCZOS)
setup(args.theme)
bw, bh = board_img.size
# board image in mm coordinates, with room below and to the right for engineering-style dimension lines
ext = (-MARGIN, W_MM + MARGIN, -MARGIN, H_MM + MARGIN)
xlo, xhi, ylo, yhi = -MARGIN, W_MM + MARGIN + 16, -MARGIN - 15, H_MM + MARGIN
figw = 12.8
axh = figw * (yhi - ylo) / (xhi - xlo)
Hh = axh + 1.0
fig = plt.figure(figsize=(figw, Hh))
ax = fig.add_axes([0.0, 0.0, 1.0, axh / Hh]); ax.imshow(board_img, extent=ext); ax.axis("off")
ax.set_xlim(xlo, xhi); ax.set_ylim(ylo, yhi)
DIM = "#c9d1d9" if args.theme == "dark" else palette.muted
arrow = dict(arrowstyle="<|-|>", color=DIM, lw=1.4, mutation_scale=16, shrinkA=0, shrinkB=0)
ext_kw = dict(color=DIM, lw=0.9)
yd = -MARGIN - 7                                       # width: below the board
for x in (0, W_MM): ax.plot([x, x], [-1.5, yd - 2.5], **ext_kw)
ax.annotate("", xy=(0, yd), xytext=(W_MM, yd), arrowprops=arrow)
ax.text(W_MM / 2, yd, f"{W_MM:g} mm", ha="center", va="center", fontsize=17, weight="semibold", color=DIM,
        bbox=dict(boxstyle="square,pad=0.35", fc=palette.bg, ec="none"))
xd = W_MM + MARGIN + 7                                 # height: right of the board
for y in (0, H_MM): ax.plot([W_MM + 1.5, xd + 2.5], [y, y], **ext_kw)
ax.annotate("", xy=(xd, 0), xytext=(xd, H_MM), arrowprops=arrow)
ax.text(xd, H_MM / 2, f"{H_MM:g} mm", ha="center", va="center", rotation=90, fontsize=17, weight="semibold", color=DIM,
        bbox=dict(boxstyle="square,pad=0.35", fc=palette.bg, ec="none"))
fig.text(0.03, 1 - 0.42 / Hh, "Smart-meter PCB (board A): copper side, viewed from below, as milled", fontsize=19, weight="semibold")
fig.text(0.03, 1 - 0.74 / Hh, f"{W_MM:g} x {H_MM:g} mm, single-sided FR4, isolation-milled; rendered from the lab Gerber and drill "
         "files of the milled board (200 holes)", fontsize=11.5, color=palette.muted)
save(fig, themed_path(args.output, args.theme), dpi=160)  # about 2050 px: at least 2x the README display width
