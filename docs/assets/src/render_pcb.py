"""Render the single-sided smart-meter PCB (bottom copper + drill + outline) as a milled board.

    python3 render_pcb.py <copper.GBL> <drill.DRL> <out.png>

The board is isolation-milled: copper is left everywhere except a 0.2 mm groove around each net,
so tracks and pads are drawn bright and the leftover copper duller. View: copper side up.
The Gerber/drill files are not part of this repository (they are the lab files of the board).
"""
import re, sys
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

GBL, DRL, OUT = sys.argv[1:4]
PX = 16                      # pixels per mm while drawing (downsampled at the end)
W_MM, H_MM, MARGIN = 130.0, 100.0, 6.0
BG = (13, 17, 23)            # GitHub dark
FR4 = (96, 78, 38)           # groove / substrate seen through the isolation cut
CU_FIELD = (128, 92, 58)     # leftover copper
CU = (222, 148, 92)          # net copper (accent copper)
HOLE = (13, 17, 23)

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
import os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from style import setup, save, MUTED
import matplotlib.pyplot as plt
setup()
bw, bh = board_img.size
fig = plt.figure(figsize=(12.8, 12.8 * bh / bw + 1.0))
Hh = 12.8 * bh / bw + 1.0
ax = fig.add_axes([0.0, 0.0, 1.0, 12.8 * bh / bw / Hh]); ax.imshow(board_img); ax.axis("off")
fig.text(0.03, 1 - 0.42 / Hh, "Smart-meter PCB (board A): copper side, v5 design", fontsize=19, weight="semibold")
fig.text(0.03, 1 - 0.74 / Hh, "130 x 100 mm, single-sided FR4, isolation-milled; rendered from the v5 lab Gerber and drill files "
         "(200 holes)", fontsize=11.5, color=MUTED)
save(fig, OUT, dpi=160)  # about 2050 px: at least 2x the README display width
