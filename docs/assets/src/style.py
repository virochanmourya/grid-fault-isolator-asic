"""Shared GitHub figure palettes and Inter typography."""
from dataclasses import dataclass
from pathlib import Path
import matplotlib as mpl
import matplotlib.pyplot as plt
import numpy as np
from PIL import Image, ImageDraw

BG = "#0d1117"        # GitHub dark canvas
PANEL = "#161b22"     # raised surface
GRID = "#30363d"      # hairlines
TEXT = "#e6edf3"      # primary text
MUTED = "#8b949e"     # secondary text
ACCENT = "#2fbfae"    # teal: the project accent (pass / healthy / signal)
WARM = "#f0883e"      # orange: fault / trip
COOL = "#79a8ff"      # blue: radio / supporting series

@dataclass(frozen=True)
class Palette:
    bg: str
    panel: str
    border: str
    text: str
    muted: str
    accent: str
    warm: str
    cool: str


THEMES = {
    "dark": Palette(BG, PANEL, GRID, TEXT, MUTED, ACCENT, WARM, COOL),
    "light": Palette(
        bg="#ffffff", panel="#f6f8fa", border="#d0d7de", text="#1f2328",
        muted="#59636e", accent="#007267", warm="#a8460c", cool="#285baa",
    ),
}


def themed_path(path, theme):
    path = Path(path)
    return path.with_stem(f"{path.stem}_light") if theme == "light" else path


def setup(theme="dark"):
    palette = THEMES[theme]
    mpl.rcParams.update({
        "font.family": ["Inter", "DejaVu Sans"],
        "font.size": 13,
        "figure.facecolor": palette.bg, "axes.facecolor": palette.bg, "savefig.facecolor": palette.bg,
        "axes.edgecolor": palette.border, "axes.labelcolor": palette.muted, "axes.titlecolor": palette.text,
        "xtick.color": palette.muted, "ytick.color": palette.muted, "text.color": palette.text,
        "axes.spines.top": False, "axes.spines.right": False,
        "axes.grid": False, "grid.color": palette.border, "grid.linewidth": 0.8,
        "axes.titleweight": "semibold", "axes.titlesize": 15, "axes.titlelocation": "left",
        "legend.frameon": False, "legend.labelcolor": palette.text,
    })

def round_corners(path, radius=22):
    """Make the card corners transparent so the image sits cleanly on GitHub light and dark."""
    im = Image.open(path).convert("RGBA")
    mask = Image.new("L", im.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, im.size[0] - 1, im.size[1] - 1], radius=radius, fill=255)
    im.putalpha(mask)
    im.save(path, optimize=True)

def save(fig, path, dpi=160):
    fig.savefig(path, dpi=dpi)
    plt.close(fig)
    round_corners(path)
    print("wrote", path)
