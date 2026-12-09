"""Hero banner (1280x400) and GitHub social preview (1280x640): name, pitch and the chip layout.

    python3 docs/assets/src/make_banner.py            (run from the repository root; needs KLayout)
"""
import gzip, os, shutil, sys, tempfile
import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter
sys.path.insert(0, os.path.dirname(__file__))
from render_chip import compose, GDS_GZ, OUT
from style import BG, TEXT, MUTED, ACCENT, WARM, GRID, PANEL

def font(weight, size):
    for p in (f"~/.local/share/fonts/inter/Inter-{weight}.ttf", "/usr/share/fonts/dejavu/DejaVuSans.ttf"):
        p = os.path.expanduser(p)
        if os.path.exists(p): return ImageFont.truetype(p, size)
    return ImageFont.load_default()

def hexrgb(h): return tuple(int(h[i:i + 2], 16) for i in (1, 3, 5))

def chip_tile(chip, size):
    t = Image.fromarray(chip).resize((size, size), Image.LANCZOS).convert("RGBA")
    return t

def card(W, H, chip, title, pitch, chips, stats=None, path=None):
    S = 2  # supersample
    im = Image.new("RGBA", (W * S, H * S), hexrgb(BG) + (255,))
    # chip on the right, fading into the background on its left edge
    size = int(H * S * (0.86 if stats is None else 0.52))
    tile = chip_tile(chip, size)
    x0 = W * S - size - int(0.045 * W * S); y0 = (H * S - size) // 2 if stats is None else int(0.09 * H * S)
    fade = Image.new("L", (size, size), 255)
    g = np.linspace(0, 1, size // 3)
    a = np.ones((size, size), np.float32); a[:, :len(g)] = g[None, :] ** 1.3
    tile.putalpha(Image.fromarray((a * 255).astype(np.uint8)))
    im.alpha_composite(tile, (x0, y0))
    d = ImageDraw.Draw(im)
    L = int(0.055 * W * S)
    ty = int((0.23 if stats is None else 0.16) * H * S)
    d.text((L, ty), title, font=font("Bold", 64 * S), fill=hexrgb(TEXT))
    d.rectangle([L, ty + 92 * S, L + 70 * S, ty + 97 * S], fill=hexrgb(ACCENT))
    y = ty + 122 * S
    for line in pitch:
        d.text((L, y), line, font=font("Regular", 25 * S), fill=hexrgb(TEXT)); y += 36 * S
    y += 16 * S; x = L
    for c in chips:
        f = font("Medium", 17 * S); w = d.textlength(c, font=f)
        d.rounded_rectangle([x, y, x + w + 26 * S, y + 34 * S], radius=17 * S, fill=hexrgb(PANEL), outline=hexrgb(GRID), width=S)
        d.text((x + 13 * S, y + 7 * S), c, font=f, fill=hexrgb(MUTED)); x += w + 36 * S
    if stats:
        y = int(0.74 * H * S); x = L; colw = int((W * S - 2 * L) / len(stats))
        d.line([L, y - 22 * S, W * S - L, y - 22 * S], fill=hexrgb(GRID), width=S)
        for big, small in stats:
            d.text((x, y), big, font=font("SemiBold", 40 * S), fill=hexrgb(ACCENT))
            d.text((x, y + 54 * S), small, font=font("Regular", 18 * S), fill=hexrgb(MUTED)); x += colw
    out = im.resize((W, H), Image.LANCZOS)
    mask = Image.new("L", (W, H), 0); ImageDraw.Draw(mask).rounded_rectangle([0, 0, W - 1, H - 1], radius=18, fill=255)
    if stats is None: out.putalpha(mask)
    out.save(path, optimize=True); print("wrote", path, out.size, os.path.getsize(path))

def main():
    tmp = tempfile.mkdtemp(prefix="banner_")
    try:
        gds = os.path.join(tmp, "chip.gds")
        with gzip.open(GDS_GZ) as fi, open(gds, "wb") as fo: shutil.copyfileobj(fi, fo)
        chip = compose(gds, tmp, "full", 1400, 1400)
    finally:
        shutil.rmtree(tmp)
    title = "LoRa Pole Node"
    pitch = ["Selective fault isolation for low-voltage distribution poles:",
             "neighbouring poles agree who trips over an SX1278 LoRa radio, in 36 ms."]
    chips = ["SystemVerilog RTL", "2× Basys 3 + SX1278", "GF180MCU chip, signed off"]
    card(1280, 400, chip, title, pitch, chips, path=f"{OUT}/banner.png")
    card(1280, 640, chip, title, pitch, chips, path=f"{OUT}/social_preview.png", stats=STATS)

# Social-preview numbers, verbatim from the result files (see the README "Highlights" sources)
STATS = [("36.000 ms", "selective trip decision (HW)"), ("0 / 28 200", "FSK frames lost each way, 2 h"),
         ("9 / 9", "timing corners met, 20 MHz")]

if __name__ == "__main__":
    main()
