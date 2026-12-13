#!/usr/bin/env python3
"""Plot the calculated full16 silicon-layer grid for GitHub light and dark."""
from pathlib import Path
import json
import sys

import matplotlib.pyplot as plt
from matplotlib import colors, patheffects
from matplotlib.patches import Rectangle
from matplotlib.ticker import FormatStrFormatter
import numpy as np

HERE = Path(__file__).resolve().parent
ASSETS = HERE.parents[1] / "docs/assets"
sys.path.insert(0, str(ASSETS / "src"))
from style import save, setup  # noqa: E402

PALETTES = {
    "dark": ("#0d1117", "#161b22", "#30363d", "#e6edf3", "#8b949e"),
    "light": ("#ffffff", "#f6f8fa", "#d0d7de", "#1f2328", "#59636e"),
}


def bounds_box(ax, limits, label=None):
    x0, y0, x1, y1 = np.asarray(limits) / 1000
    ax.add_patch(Rectangle((x0, y0), x1-x0, y1-y0, facecolor="none", edgecolor="#e6edf3",
                           linewidth=0.85, linestyle=(0, (4, 3)), alpha=0.9))
    if label:
        ax.text((x0+x1)/2, (y0+y1)/2, label, ha="center", va="center", color="#ffffff",
                fontsize=11, bbox={"facecolor": "#0d1117", "edgecolor": "none",
                                  "alpha": 0.86, "boxstyle": "round,pad=0.26"})


def draw(theme, values, geometry, result):
    bg, panel, border, text, muted = PALETTES[theme]
    ambient = result["ambient_K"] - 273.15
    power = result["power_W"] * 1000
    average = result["mean_die_K"] - 273.15
    minimum = result["minimum_die_K"] - 273.15
    peak = result["peak_die_K"] - 273.15
    spread = result["peak_to_minimum_K"]

    fig = plt.figure(figsize=(12.8, 8), facecolor=bg)
    fig.text(0.055, 0.933, "LTGFI-180 die temperature", fontsize=24, color=text, weight="semibold")
    fig.text(0.055, 0.885, f"Calculated steady state · {ambient:.0f} °C ambient · "
             f"{power:.2f} mW (ff, simulated activity)", fontsize=14, color=muted)

    xmax, ymax = np.array(geometry["die_bounds_um"][2:]) / 1000
    ax = fig.add_axes([0.085, 0.135, 0.60, 0.680], anchor="W", facecolor=bg)
    norm = colors.Normalize(vmin=minimum, vmax=peak)
    image = ax.imshow(values, extent=(0, xmax, 0, ymax), origin="upper",
                      cmap="magma", norm=norm, interpolation="bicubic", interpolation_stage="data")
    rows, cols = values.shape
    x = (np.arange(cols) + 0.5) * xmax / cols
    y = (rows - np.arange(rows) - 0.5) * ymax / rows
    ticks = np.linspace(minimum, peak, 5)
    isotherms = ax.contour(x, y, values, levels=ticks[1:-1].round(2),
                          colors=[(1, 1, 1, 0.48)], linewidths=0.65)
    labels = ax.clabel(isotherms, fmt="%.2f °C", fontsize=9, colors="#ffffff", inline_spacing=4)
    for label in labels:
        label.set_path_effects([patheffects.withStroke(linewidth=2, foreground="#24212a")])
    ax.set_xlim(0, xmax)
    ax.set_ylim(0, ymax)
    ax.set_xticks([0, 0.5, 1.0, 1.5, 2.0])
    ax.set_yticks([0, 0.5, 1.0, 1.5, 2.0])
    ax.tick_params(colors=muted, length=3)
    ax.set_xlabel("Die x (mm)", color=muted)
    ax.set_ylabel("Die y (mm)", color=muted)
    for spine in ax.spines.values():
        spine.set_visible(False)
    bounds_box(ax, geometry["core_row_bounds_um"])
    bounds_box(ax, geometry["efuse_bounds_um"], "eFuse bank")
    bounds_box(ax, geometry["vpp_bounds_um"], "VPP")
    marker_x, marker_y = np.asarray(result["peak_marker_um"]) / 1000
    ax.scatter(marker_x, marker_y, s=65, c="#0d1117", edgecolors="#ffffff", linewidths=1.2, zorder=5)

    cax = fig.add_axes([0.551, 0.135, 0.017, 0.680])
    colourbar = fig.colorbar(image, cax=cax, ticks=ticks, format=FormatStrFormatter("%.2f"))
    colourbar.outline.set_edgecolor(border)
    cax.tick_params(colors=muted, labelsize=12)
    cax.set_title("°C", color=text, fontsize=13, pad=9)

    metrics = fig.add_axes([0.674, 0.194, 0.272, 0.560], facecolor=panel)
    metrics.set_xticks([])
    metrics.set_yticks([])
    for spine in metrics.spines.values():
        spine.set_visible(True)
        spine.set_color(border)
    for i, (label, value, unit) in enumerate([
        ("Peak", peak, "°C"), ("Die mean", average, "°C"),
        ("Minimum", minimum, "°C"), ("Peak-to-minimum", spread, "K"),
    ]):
        y = 0.833 - i * 0.220
        metrics.text(0.10, y + 0.04, label, transform=metrics.transAxes, fontsize=12, color=muted)
        metrics.text(0.10, y - 0.065, f"{value:.3f} {unit}", transform=metrics.transAxes,
                     fontsize=21, color=text, weight="semibold")
        if i != 3:
            metrics.plot([0.10, 0.90], [y-0.118]*2, color=border, lw=0.8, transform=metrics.transAxes)

    fig.text(0.674, 0.135, f"Solver grid {cols} x {rows}, shown interpolated", fontsize=11, color=muted)
    fig.text(0.055, 0.047, "QFN-40 package proxy · chip signed off, not fabricated", fontsize=11.5, color=muted)
    suffix = "_light" if theme == "light" else ""
    with plt.rc_context({"savefig.facecolor": bg}):
        save(fig, ASSETS / f"chip_thermal_map{suffix}.png", dpi=150)


def main():
    setup()
    geometry = json.loads((HERE / "model/mapping.json").read_text())
    reports = HERE / "reports"
    result = json.loads((reports / "hotspot_summary.json").read_text())
    grid = np.loadtxt(reports / "hotspot_die_grid_K.csv", delimiter=",") - 273.15
    if grid.shape != (result["grid_rows"], result["grid_cols"]):
        raise ValueError("Saved temperature grid shape does not match the report")
    for theme in PALETTES:
        draw(theme, grid, geometry, result)


if __name__ == "__main__":
    main()
