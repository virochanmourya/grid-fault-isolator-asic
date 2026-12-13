"""Add the interactive viewer badge to a separate README hero image.

    python3 docs/assets/src/add_3d_label.py INPUT OUTPUT --target pcb
    python3 docs/assets/src/add_3d_label.py INPUT OUTPUT --target chip
"""

import argparse
from math import cos, radians, sin
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

FONT_DIR = Path.home() / ".local/share/fonts/inter"
TEAL = "#2fbfae"
DARK = (13, 17, 23)
SCALE = 4
SUBTITLE = {
    "pcb": "Drag to rotate · tap a part for its value",
    "chip": "Drag to rotate · tap a pin for its signal",
}


def badge_layer(width, height, subtitle):
    """Draw the dark pill, rotation icon and shadow at four times output scale."""
    def px(value):
        return round(value * width * SCALE / 624)

    def font(weight, size):
        return ImageFont.truetype(str(FONT_DIR / f"Inter-{weight}.ttf"), px(size))

    w, h = width * SCALE, height * SCALE
    margin = px(15)
    size = (w + 2 * margin, h + 2 * margin)
    outline = (margin, margin, margin + w - 1, margin + h - 1)
    shadow = Image.new("L", size)
    offset = px(4)
    ImageDraw.Draw(shadow).rounded_rectangle(
        (outline[0], outline[1] + offset, outline[2], outline[3] + offset), radius=h // 2, fill=115,
    )
    layer = Image.new("RGBA", size)
    layer.putalpha(shadow.filter(ImageFilter.GaussianBlur(px(3.2))))

    pill = Image.new("RGBA", size)
    draw = ImageDraw.Draw(pill)
    draw.rounded_rectangle(outline, radius=h // 2, fill=(*DARK, 224), outline=TEAL, width=px(2.5))
    x, y = margin + px(57), margin + h / 2
    radius = px(35)
    draw.ellipse((x - radius, y - radius, x + radius, y + radius), fill=TEAL)

    arc_radius = px(25)
    start, end = -120, 170
    draw.arc((x - arc_radius, y - arc_radius, x + arc_radius, y + arc_radius), start, end,
             fill=DARK, width=px(2.8))
    angle = radians(end)
    radial = (cos(angle), sin(angle))
    tangent = (-radial[1], radial[0])
    end_x, end_y = x + arc_radius * radial[0], y + arc_radius * radial[1]
    tip = (end_x + px(4) * tangent[0], end_y + px(4) * tangent[1])
    back = (end_x - px(6) * tangent[0], end_y - px(6) * tangent[1])
    draw.polygon([tip, (back[0] + px(4) * radial[0], back[1] + px(4) * radial[1]),
                  (back[0] - px(4) * radial[0], back[1] - px(4) * radial[1])], fill=DARK)
    draw.text((x, y), "3D", font=font("Bold", 22), fill=DARK, anchor="mm")

    x_text = margin + px(112)
    draw.text((x_text, margin + px(38)), "Explore in 3D", font=font("SemiBold", 38.4), fill="white", anchor="lm")
    draw.text((x_text, margin + px(72)), subtitle, font=font("Regular", 23), fill="#bac4d0", anchor="lm")
    layer.alpha_composite(pill)
    return layer.resize((round(size[0] / SCALE), round(size[1] / SCALE)), Image.Resampling.LANCZOS), round(margin / SCALE)


def make_image(source, output, target):
    with Image.open(source) as original:
        image = original.convert("RGBA")
    width, height = image.size
    pill_width = round(width * 0.39)
    pill_height = round(width * 0.065)
    # The PCB badge sits above the existing footer. The package badge shares its footer baseline.
    right_inset, bottom_inset = (0.013125, 0.049375) if target == "pcb" else (0.025, 0.025)
    right = width - round(width * right_inset)
    bottom = height - round(width * bottom_inset)
    box = (right - pill_width, bottom - pill_height, right, bottom)
    patch, pad = badge_layer(pill_width, pill_height, SUBTITLE[target])
    image.alpha_composite(patch, (box[0] - pad, box[1] - pad))
    output.parent.mkdir(parents=True, exist_ok=True)
    image.info.clear()
    # Keep alpha for the PCB's rounded corners. Use RGB for opaque inputs.
    if image.getchannel("A").getextrema() == (255, 255):
        image = image.convert("RGB")
    image.save(output, format="PNG", optimize=True)
    print(f"{output}: bottom-right pill {box}, {output.stat().st_size:,} bytes")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--target", choices=tuple(SUBTITLE), required=True)
    args = parser.parse_args()
    if args.source.resolve() == args.output.resolve():
        parser.error("The output must be a separate image")
    make_image(args.source, args.output, args.target)


if __name__ == "__main__":
    main()
