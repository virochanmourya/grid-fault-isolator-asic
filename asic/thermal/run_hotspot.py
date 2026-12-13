#!/usr/bin/env python3
"""Fit the effective board boundary and record the calculated silicon grid."""
import argparse
import csv
import json
from pathlib import Path
from statistics import fmean
import subprocess
from tempfile import TemporaryDirectory

import numpy as np

HERE = Path(__file__).resolve().parent
MODEL = HERE / "model"
THETA_JA = 29.4  # K/W, TI SLUS868H p. 20, UCD3028 RHA column
FIT_TOLERANCE_K = 1e-5


def configuration():
    path = MODEL / "hotspot.config"
    return dict(line.split(maxsplit=1) for line in path.read_text().splitlines() if line.startswith("-"))


def read_grid(path, rows, cols):
    """Read the powered Layer 0. HotSpot writes north-to-south rows in kelvin."""
    with path.open() as stream:
        if next(stream).strip() != "Layer 0:":
            raise ValueError("Expected the silicon as HotSpot layer 0")
        values = []
        for index, line in enumerate(stream):
            if line.startswith("Layer "):
                break
            cell, kelvin = line.split()
            if int(cell) != index:
                raise ValueError("Unexpected order in HotSpot grid")
            if len(kelvin.partition(".")[2]) < 6:
                raise ValueError("HotSpot grid requires the six-decimal output patch")
            values.append(float(kelvin))
    if len(values) != rows * cols:
        raise ValueError("Unexpected grid size")
    return values


def run_case(exe, scratch, resistance, rows, cols):
    grid = scratch / "die.grid"
    if grid.exists():
        grid.unlink()
    args = [str(exe), "-c", "hotspot.config", "-p", "full16_ff.ptrace",
            "-r_convec", f"{resistance:.6f}", "-grid_steady_file", str(grid)]
    subprocess.run(args, cwd=MODEL, check=True, capture_output=True, text=True, timeout=60)
    return read_grid(grid, rows, cols)


def fit_boundary(exe, scratch, rows, cols, ambient, target):
    samples = []

    def evaluate(resistance):
        resistance = round(resistance, 6)
        grid = run_case(exe, scratch, resistance, rows, cols)
        rise = fmean(grid) - ambient
        samples.append((resistance, rise))
        return rise

    lower, upper = 0.1, 2 * THETA_JA
    if not evaluate(lower) <= target <= evaluate(upper):
        raise ValueError("No convection-only solution in the configured bracket")
    for _ in range(24):
        centre = (lower + upper) / 2
        rise = evaluate(centre)
        if abs(rise - target) < FIT_TOLERANCE_K:
            break
        if rise < target:
            lower = centre
        else:
            upper = centre
    resistance, rise = min(samples, key=lambda pair: abs(pair[1] - target))
    if abs(rise - target) >= FIT_TOLERANCE_K:
        raise ValueError("Convection fit did not reach the requested mean-rise tolerance")
    return resistance, samples


def grid_statistics(grid, rows, cols, die_meta):
    matrix = np.array(grid).reshape(rows, cols)
    _, _, xmax_um, ymax_um = die_meta["die_bounds_um"]
    # Derivatives use centred interior differences and one-sided edge differences.
    grad_y, grad_x = np.gradient(matrix, ymax_um / (1000 * rows), xmax_um / (1000 * cols))
    peak_k = float(matrix.max())
    peak_cells = np.argwhere(matrix == peak_k)
    # Use a grid cell closest to the centre of a tied peak, rather than a
    # synthetic position between cells.
    centre = peak_cells.mean(axis=0)
    row, col = map(int, min(peak_cells, key=lambda p: np.sum((p - centre) ** 2)))

    def xy_for(r, c):
        return (c + 0.5) * xmax_um / cols, (rows - r - 0.5) * ymax_um / rows

    peak_blocks = set()
    with (MODEL / "blocks.csv").open(newline="") as stream:
        blocks = list(csv.DictReader(stream))
    for r, c in peak_cells:
        x, y = xy_for(r, c)
        names = [b["block"] for b in blocks
                 if float(b["x_min_um"]) <= x < float(b["x_max_um"])
                 and float(b["y_min_um"]) <= y < float(b["y_max_um"])]
        if len(names) != 1:
            raise ValueError("Expected a unique floorplan block at each peak cell")
        peak_blocks.update(names)
    return {
        "mean_die_K": fmean(grid),
        "peak_die_K": peak_k,
        "minimum_die_K": min(grid),
        "peak_to_minimum_K": peak_k - min(grid),
        "max_gradient_K_per_mm": float(np.hypot(grad_x, grad_y).max()),
        "peak_cell_count": len(peak_cells),
        "peak_blocks": sorted(peak_blocks),
        "peak_marker_um": xy_for(row, col),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--hotspot", type=Path, default=Path.home() / "tools/HotSpot/hotspot")
    parser.add_argument("--fit", action="store_true", help="Fit r_convec only. Leaves the config file intact")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    meta = json.loads((MODEL / "mapping.json").read_text())
    config = configuration()
    rows, cols = int(config["-grid_rows"]), int(config["-grid_cols"])
    ambient = float(config["-ambient"])
    resistance = float(config["-r_convec"])
    target = meta["trace_total_W"] * THETA_JA
    with TemporaryDirectory(prefix="full16-hotspot-") as tmp:
        if args.fit:
            resistance, samples = fit_boundary(args.hotspot.resolve(), Path(tmp), rows, cols, ambient, target)
        grid = run_case(args.hotspot.resolve(), Path(tmp), resistance, rows, cols)

    stats = grid_statistics(grid, rows, cols, meta)
    rise = stats["mean_die_K"] - ambient
    error_percent = 100 * (rise - target) / target
    if abs(error_percent) > 2:
        raise ValueError(f"Mean rise differs from the package target by {error_percent:.2f}%")
    summary = {"ambient_K": ambient, "power_W": meta["trace_total_W"], "theta_JA_K_per_W": THETA_JA,
               "s_spreader_m": float(config["-s_spreader"]),
               "t_spreader_m": float(config["-t_spreader"]),
               "s_sink_m": float(config["-s_sink"]), "t_sink_m": float(config["-t_sink"]),
               "r_convec_K_per_W": resistance, "target_mean_rise_K": target,
               "hotspot_mean_rise_K": rise, "difference_percent": error_percent,
               "grid_rows": rows, "grid_cols": cols, **stats}
    args.output.mkdir(parents=True, exist_ok=True)
    (args.output / "hotspot_summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    with (args.output / "hotspot_die_grid_K.csv").open("w") as stream:
        for row in range(rows):
            print(",".join(f"{v:.6f}" for v in grid[row * cols:(row + 1) * cols]), file=stream)
    if args.fit:
        with (args.output / "hotspot_calibration.csv").open("w", newline="") as stream:
            writer = csv.writer(stream, lineterminator="\n")
            writer.writerow(("r_convec_K_per_W", "mean_die_rise_K"))
            writer.writerows((f"{r:.6f}", f"{rise:.9f}") for r, rise in samples)
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
