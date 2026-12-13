"""Build the labelled LTGFI-180 stills and the 3D viewer's generated assets.

    python3 docs/assets/src/make_package_blender.py preview
    python3 docs/assets/src/make_package_blender.py stills --device OPTIX
    python3 docs/assets/src/make_package_blender.py stills --view hero --device OPTIX

Uses Blender 5.1 and Pillow. Set BLENDER to the executable path when Blender
is outside PATH. Previews and the working .blend stay under .notes/.
"""

import argparse
from io import BytesIO
import json
import os
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

from PIL import Image, ImageDraw, ImageFont, ImageOps

ROOT = Path(__file__).resolve().parents[3]
PACKAGE = ROOT / "asic/package"
ASSETS = ROOT / "docs/assets"
VIEWER = ROOT / "docs/chip3d"
WORK = ROOT / ".notes/package"
STATUS = "Concept package render: chip signed off, not fabricated"
TITLES = {
    "hero": "LTGFI-180 · QFN-40",
    "bottom": "LTGFI-180 · Exposed pad and leads",
    "cutaway": "LTGFI-180 · Die and bond wires",
}
NORMALS = {"W": (-1, 0), "S": (0, -1), "E": (1, 0), "N": (0, 1)}


def pin_metadata():
    data = json.loads((PACKAGE / "bonding.json").read_text())
    # Stage 1 emits the signal and electrical direction from the die pin table.
    rows = {}
    for line in (PACKAGE / "pinout.md").read_text().splitlines():
        cells = [cell.strip() for cell in line.strip("|").split("|")]
        if len(cells) == 6 and cells[0].isdigit():
            pin, side, pad, signal, direction, notes = cells
            rows[int(pin)] = (side, pad.strip("`"), signal, direction, notes.replace("**", ""))
    result = []
    for terminal in data["terminals"]:
        number = terminal["pin"]
        side, pad, signal, direction, notes = rows[number]
        if (side, pad) != (terminal["side"], terminal["pad_instance"] or "—"):
            raise ValueError(f"Stage 1 pinout and bonding coordinates disagree for pin {number}")
        x, y = terminal["lead_tip_mm"]
        nx, ny = NORMALS[side]
        length = data["dimensions"]["lead_length_mm"]
        # Anchor at the terminal's outer edge. Blender Z-up becomes glTF Y-up.
        position = [(x + nx * length) / 1000, 0.00008, -(y + ny * length) / 1000]
        result.append({"pin": number, "side": side, "signal": signal,
                       "direction": "Unconnected" if direction == "—" else direction,
                       "notes": "" if notes == "—" else notes,
                       "position": [round(coordinate, 7) for coordinate in position]})
    if [row["pin"] for row in result] != list(range(1, 41)):
        raise ValueError("Expected the complete QFN-40 pin sequence")
    inside_ep = (data["dimensions"]["ep_mm"] / 2 - 0.16) / 1000
    down_bonds = sum(wire["pin"] == "EP" for wire in data["wires"])
    # Anchor on the near corner of the EP top, at the scene's METAL_TOP height.
    result.append({"pin": "EP", "signal": "GND", "direction": "Ground",
                   "notes": f"Exposed pad = GND; {down_bonds} DVSS pads down-bonded here",
                   "position": [round(inside_ep, 7), 0.00016, round(inside_ep, 7)]})
    (VIEWER / "pins.json").write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")


def labelled(image, title=None, preview=False):
    image = image.convert("RGBA")
    layer = Image.new("RGBA", image.size)
    draw = ImageDraw.Draw(layer)
    width, height = image.size
    margin = round(width * 0.025)
    font = ImageFont.truetype("DejaVuSans.ttf", round(width * 0.0185))
    bold = ImageFont.truetype("DejaVuSans-Bold.ttf", round(width * 0.026))
    if title:
        draw.text((margin, margin), title, font=bold, fill="#edeff2")
    box_width = round(draw.textlength(STATUS, font=font)) + margin
    draw.rounded_rectangle((margin, height - 2.7 * margin, margin + box_width, height - margin),
                           radius=round(margin / 4), fill=(9, 13, 19, 224))
    draw.text((margin * 1.5, height - 1.85 * margin), STATUS, font=font,
              anchor="lm", fill="#f2f4f8")
    if preview:
        draw.text((width - margin, height - 1.85 * margin), "Preview", font=font,
                  anchor="rm", fill="#e3e6eb")
    return Image.alpha_composite(image, layer).convert("RGB")


def save_jpeg(image, path, quality):
    with BytesIO() as stream:
        image.save(stream, format="JPEG", quality=quality, optimize=True)
        data = stream.getvalue()
    # Pillow writes a JFIF application marker even for a fresh image.
    if data[2:4] == b"\xff\xe0" and data[6:11] == b"JFIF\0":
        data = data[:2] + data[4 + int.from_bytes(data[4:6], "big"):]
    path.write_bytes(data)


def finish(raw, preview, view):
    destination = WORK / "preview" if preview else ASSETS
    destination.mkdir(parents=True, exist_ok=True)
    chosen = (view,) if view else tuple(TITLES)
    for name in chosen:
        with Image.open(raw / f"{name}.png") as image:
            file = f"{name}.png" if preview else f"chip_package_{name}.png"
            labelled(image, TITLES[name], preview).save(destination / file, optimize=True)
    if preview and not view:
        with Image.open(raw / "downbonds.png") as image:
            labelled(image, "DVSS down-bonds · Exposed pad", preview=True).save(destination / "downbonds.png")
    if "hero" not in chosen:
        return
    viewer_images = destination if preview else VIEWER
    with Image.open(raw / "hero.png") as hero:
        poster = ImageOps.contain(hero, (1200, 800), Image.Resampling.LANCZOS)
        og = ImageOps.fit(hero, (1200, 627), Image.Resampling.LANCZOS)
        save_jpeg(labelled(poster, preview=preview), viewer_images / "poster.jpg", quality=88)
        save_jpeg(labelled(og, TITLES["hero"], preview=preview), viewer_images / "og.jpg", quality=89)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("task", choices=("preview", "stills"))
    parser.add_argument("--device", choices=("CPU", "OPTIX", "CUDA"))
    parser.add_argument("--view", choices=tuple(TITLES), help="Update one view without exporting a model or pin data")
    args = parser.parse_args()
    preview = args.task == "preview"
    device = args.device or ("CPU" if preview else "OPTIX")
    raw = WORK / ("raw-preview" if preview else "raw-final")
    VIEWER.mkdir(parents=True, exist_ok=True)
    blender = os.environ.get("BLENDER") or shutil.which("blender")
    if not blender:
        parser.error("Set BLENDER to the Blender 5.1 executable")
    command = [blender, "-b", "--factory-startup", "--python-exit-code", "1"]
    if preview:
        command += ["-t", "8"]
    command += ["-P", str(ASSETS / "src/blender_package_scene.py"), "--", str(raw)]
    if preview:
        command += ["--device", device, "--width", "1200", "--height", "800", "--samples", "24"]
    else:
        command += ["--device", device, "--width", "2400", "--height", "1600", "--samples", "128"]
    if args.view:
        command += ["--view", args.view]
    elif preview:
        command += ["--detail", "--glb", str(raw / "package.glb")]
    else:
        command += ["--glb", str(VIEWER / "package.glb")]
    with TemporaryDirectory(prefix="ltgfi-blender-") as blender_user:
        env = {**os.environ, "BLENDER_USER_RESOURCES": blender_user}
        subprocess.run(command, check=True, cwd=ROOT, env=env)
    if not preview and not args.view:
        pin_metadata()
    finish(raw, preview, args.view)


if __name__ == "__main__":
    main()
