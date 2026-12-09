"""Shared look for every generated figure: GitHub-dark card, one accent + two supporting colours, Inter."""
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

def setup():
    mpl.rcParams.update({
        "font.family": ["Inter", "DejaVu Sans"],
        "font.size": 13,
        "figure.facecolor": BG, "axes.facecolor": BG, "savefig.facecolor": BG,
        "axes.edgecolor": GRID, "axes.labelcolor": MUTED, "axes.titlecolor": TEXT,
        "xtick.color": MUTED, "ytick.color": MUTED, "text.color": TEXT,
        "axes.spines.top": False, "axes.spines.right": False,
        "axes.grid": False, "grid.color": GRID, "grid.linewidth": 0.8,
        "axes.titleweight": "semibold", "axes.titlesize": 15, "axes.titlelocation": "left",
        "legend.frameon": False, "legend.labelcolor": TEXT,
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
