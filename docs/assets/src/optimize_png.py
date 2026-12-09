"""Shrink README figures: 256-colour quantisation with dithering (libimagequant), then lossless oxipng.

    python3 docs/assets/src/optimize_png.py docs/assets/chip_layout.png ...
needs: pip install --user imagequant pyoxipng. Only used where a lossless PNG would be over about 2 MB.
"""
import os, sys
import imagequant, oxipng
from PIL import Image

for path in sys.argv[1:]:
    before = os.path.getsize(path)
    im = Image.open(path).convert("RGBA")
    q = imagequant.quantize_pil_image(im, dithering_level=1.0, max_quality=95, min_quality=70, max_colors=256)
    q.save(path, optimize=True)
    oxipng.optimize(path, level=4, strip=oxipng.StripChunks.safe())
    print(f"{path}: {before / 1e6:.2f} -> {os.path.getsize(path) / 1e6:.2f} MB")
