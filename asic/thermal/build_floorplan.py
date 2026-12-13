#!/usr/bin/env python3
"""Tile the full16 DEF die and map the ff VCD instance power to HotSpot."""
import argparse
from collections import Counter, defaultdict
import csv
from dataclasses import dataclass
import gzip
import json
from math import fsum, isclose
from pathlib import Path

HERE = Path(__file__).resolve().parent
CORNER = "nom_ff_n40C_3v60"
CORE_GRID = 32


@dataclass(frozen=True)
class Rect:
    x0: int
    y0: int
    x1: int
    y1: int

    @property
    def area(self):
        return max(0, self.x1 - self.x0) * max(0, self.y1 - self.y0)

    @property
    def centre2(self):
        # Twice the centre in integer DEF units, retaining half-DBU positions.
        return self.x0 + self.x1, self.y0 + self.y1

    def contains_centre2(self, x2, y2):
        return 2 * self.x0 <= x2 < 2 * self.x1 and 2 * self.y0 <= y2 < 2 * self.y1

    def intersection(self, other):
        return Rect(max(self.x0, other.x0), max(self.y0, other.y0),
                    min(self.x1, other.x1), min(self.y1, other.y1))

    def bounds(self):
        return (self.x0, self.y0, self.x1, self.y1)


def enclosing(rects):
    boxes = list(rects)
    return Rect(min(r.x0 for r in boxes), min(r.y0 for r in boxes),
                max(r.x1 for r in boxes), max(r.y1 for r in boxes))


def outside(rect, cut, *, columns_first=False):
    """Partition the rectangular difference without overlaps."""
    common = rect.intersection(cut)
    if not common.area:
        return {"": rect}
    x0, x1 = (common.x0, common.x1) if columns_first else (rect.x0, rect.x1)
    y0, y1 = (rect.y0, rect.y1) if columns_first else (common.y0, common.y1)
    candidates = {
        "_s": Rect(x0, rect.y0, x1, common.y0),
        "_n": Rect(x0, common.y1, x1, rect.y1),
        "_w": Rect(rect.x0, y0, common.x0, y1),
        "_e": Rect(common.x1, y0, rect.x1, y1),
    }
    return {suffix: box for suffix, box in candidates.items() if box.area}


def read_geometry(path):
    units, die = None, None
    rows, instances = [], {}
    for line in path.read_text().splitlines():
        tag, *fields = line.split("\t")
        if tag == "dbu_per_um":
            units = int(fields[0])
        elif tag == "die":
            die = Rect(*map(int, fields))
        elif tag == "row":
            rows.append(Rect(*map(int, fields[1:])))
        elif tag == "inst":
            name, master, *coords = fields
            if name in instances:
                raise ValueError(f"Repeated DEF instance {name}")
            instances[name] = (master, Rect(*map(int, coords)))
        else:
            raise ValueError(f"Unknown geometry record {tag}")
    if not units or not die or not rows:
        raise ValueError("Incomplete DEF geometry")
    return units, die, enclosing(rows), instances


def tile(die, core, pads, instances):
    ring = {side: enclosing(instances[name][1] for name in pins) for side, pins in pads.items()}
    # Inner ring edges come from the active pad outlines. Full-width strips
    # assign the four corner regions to the north and south sides.
    inner = Rect(ring["PAD_WEST"].x1, ring["PAD_SOUTH"].y1,
                 ring["PAD_EAST"].x0, ring["PAD_NORTH"].y0)
    if inner.intersection(core) != core:
        raise ValueError("The standard-cell row envelope crosses the pad ring")
    vpp = Rect(instances["u_pad_brk5_a"][1].x0, die.y0,
               instances["u_pad_brk5_b"][1].x1, inner.y0)
    south = Rect(die.x0, die.y0, die.x1, inner.y0)
    if south.intersection(vpp) != vpp or not vpp.area:
        raise ValueError("VPP section outside the south pad ring")

    tiles = {"pad_north": Rect(die.x0, inner.y1, die.x1, die.y1),
             "pad_east": Rect(inner.x1, inner.y0, die.x1, inner.y1),
             "pad_west": Rect(die.x0, inner.y0, inner.x0, inner.y1),
             "vpp_5v": vpp}
    tiles.update({f"pad_south{side}": box for side, box in outside(south, vpp).items()})
    tiles.update({f"periphery{side}": box for side, box in outside(inner, core).items()})

    xs = [core.x0 + (core.x1 - core.x0) * i // CORE_GRID for i in range(CORE_GRID + 1)]
    ys = [core.y0 + (core.y1 - core.y0) * i // CORE_GRID for i in range(CORE_GRID + 1)]
    for y, (y0, y1) in enumerate(zip(ys, ys[1:])):
        for x, (x0, x1) in enumerate(zip(xs, xs[1:])):
            tiles[f"core_r{y:02d}_c{x:02d}"] = Rect(x0, y0, x1, y1)

    efuse = instances["u_efuse"][1]
    if inner.intersection(efuse) != efuse:
        raise ValueError("The eFuse footprint crosses the pad ring")
    # The macro extends just south of the row envelope. Cut both the core
    # tiles and any intersecting peripheral strip before inserting its box.
    # In the south strip, cut the columns first to absorb the two 0.96 µm
    # strips beside the macro into the full-height west and east sections.
    blocks = {name + suffix: part for name, box in tiles.items()
              for suffix, part in outside(box, efuse, columns_first=name == "periphery_s").items()}
    blocks["efuse_bank"] = efuse
    if sum(b.area for b in blocks.values()) != die.area:
        raise ValueError("Thermal blocks do not cover the die exactly")
    for i, (name, box) in enumerate(blocks.items()):
        if box.intersection(die) != box or not box.area:
            raise ValueError(f"Invalid block {name}")
        for other in list(blocks.values())[:i]:
            if box.intersection(other).area:
                raise ValueError(f"Thermal block overlap at {name}")
    return blocks


def read_power(report):
    with gzip.open(report, "rt") as stream:
        for _ in range(3):
            next(stream)
        seen = set()
        for line in stream:
            _, _, _, total, name = line.split()
            if name in seen:
                raise ValueError(f"Repeated power instance {name}")
            seen.add(name)
            yield name, float(total)


def map_power(blocks, instances, report, total):
    powers = defaultdict(list)
    pad_powers = defaultdict(list)
    counts = Counter()
    names = set()
    for name, watts in read_power(report):
        names.add(name)
        master, shape = instances[name]
        centre = shape.centre2
        region = next((name for name, box in blocks.items() if box.contains_centre2(*centre)), None)
        if region is None:
            raise ValueError(f"DEF instance centre is outside the thermal tiles: {name}")
        powers[region].append(watts)
        counts[region] += 1
        if master.startswith("gf180mcu_fd_io__"):
            pad_powers[region].append(watts)
    if names != instances.keys():
        raise ValueError(f"{len(instances.keys() - names)} placed instances lack power rows")
    raw_watts = fsum(fsum(items) for items in powers.values())
    if not isclose(raw_watts, total, rel_tol=2e-5):
        raise ValueError("Per-instance sum does not agree with the OpenSTA group total")
    scale = total / raw_watts
    return powers, pad_powers, counts, raw_watts, scale


def generate(geometry, output):
    units, die, core, instances = read_geometry(geometry)
    pads = json.loads((HERE.parent / "gf180_chip/pads.json").read_text())
    blocks = tile(die, core, pads, instances)
    with (HERE / "reports/summary.csv").open(newline="") as stream:
        summary = next(row for row in csv.DictReader(stream)
                       if row["corner"] == CORNER and row["mode"] == "activity")
    target = float(summary["total_W"])
    report = HERE / "reports" / f"{CORNER}_instances.rpt.gz"
    powers, pad_powers, counts, raw, scale = map_power(blocks, instances, report, target)

    metre_per_dbu = 1e-6 / units

    def flp_line(name, box):
        dims = (box.x1 - box.x0, box.y1 - box.y0, box.x0 - die.x0, box.y0 - die.y0)
        return "\t".join([name, *(f"{value * metre_per_dbu:.12f}" for value in dims)]) + "\n"

    output.mkdir(parents=True, exist_ok=True)
    header = "# name\twidth_m\theight_m\tleft_m\tbottom_m\n"
    (output / "full16.flp").write_text(header + "".join(flp_line(n, b) for n, b in blocks.items()))
    (output / "attach.flp").write_text(header + flp_line("attach", die))
    watts = {name: fsum(powers[name]) * scale for name in blocks}
    ptrace_row = "\t".join(f"{value:.14g}" for value in watts.values())
    if not isclose(fsum(map(float, ptrace_row.split())), target, abs_tol=1e-12):
        raise ValueError("Power trace lost precision")
    (output / "full16_ff.ptrace").write_text("\t".join(blocks) + "\n" + ptrace_row + "\n")

    with (output / "blocks.csv").open("w", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(("block", "x_min_um", "y_min_um", "x_max_um", "y_max_um",
                         "instances", "raw_W", "normalized_W", "io_cells_W"))
        for name, box in blocks.items():
            writer.writerow((name, *(val / units for val in box.bounds()), counts[name],
                             f"{fsum(powers[name]):.14g}", f"{watts[name]:.14g}",
                             f"{fsum(pad_powers[name]) * scale:.14g}"))
    metadata = {
        "corner": CORNER,
        "def_dbu_per_um": units,
        "die_area_mm2": die.area / (1000 * units) ** 2,
        "block_area_mm2": sum(r.area for r in blocks.values()) / (1000 * units) ** 2,
        "die_bounds_um": [x / units for x in die.bounds()],
        "core_row_bounds_um": [x / units for x in core.bounds()],
        "vpp_bounds_um": [x / units for x in blocks["vpp_5v"].bounds()],
        "efuse_bounds_um": [x / units for x in blocks["efuse_bank"].bounds()],
        "base_core_grid": [CORE_GRID, CORE_GRID],
        "powered_layer_blocks": len(blocks),
        "placed_instances": len(instances),
        "raw_instance_sum_W": raw,
        "applied_scale": scale,
        "trace_total_W": fsum(map(float, ptrace_row.split())),
        "io_cells_W": fsum(fsum(items) for items in pad_powers.values()) * scale,
    }
    (output / "mapping.json").write_text(json.dumps(metadata, indent=2) + "\n")
    print(json.dumps(metadata, indent=2))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("geometry", type=Path, help="Geometry TSV from read_geometry.tcl")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    generate(args.geometry, args.output)


if __name__ == "__main__":
    main()
