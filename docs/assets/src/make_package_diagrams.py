"""Generate LTGFI-180 Stage 1 pinout, bond geometry and top-view figures.

    QT_QPA_PLATFORM=offscreen klayout -b -r docs/assets/src/make_package_diagrams.py

Uses KLayout's Python interface and rsvg-convert. The die image comes from the
full16 GDS. Package dimensions and their sources are emitted with the pinout.
"""
import base64
from collections import Counter, defaultdict
from dataclasses import dataclass
import gzip
from html import escape
import json
import math
from pathlib import Path
import shutil
import subprocess
import tempfile

import pya

ROOT = Path(__file__).resolve().parents[3]
CHIP = ROOT / "asic/gf180_chip"
GDS = CHIP / "signoff/full16/final/gds/lora_pole_chip.gds.gz"
OUT = ROOT / "asic/package"
TI_DRAWING = "https://www.ti.com/cn/lit/ml/qfnd047r/qfnd047r.pdf"
STATUS = "Concept package: chip signed off, not fabricated"
FIGURE_STATUS = "Concept package render: chip signed off, not fabricated"
BODY, PITCH, LEAD_WIDTH, EP = 6.0, 0.5, 0.22, 4.15
LEAD_LENGTH, BASELINE_LENGTH = 0.35, 0.40
EP_LANDING_FROM_DIE = 0.25
LENGTH_LIMIT, ANGLE_LIMIT = 2.5, 45
NORMAL = {"W": (-1, 0), "S": (0, -1), "E": (1, 0), "N": (0, 1)}
TANGENT = {"W": (0, -1), "S": (1, 0), "E": (0, 1), "N": (-1, 0)}
SIDE_NAMES = {"W": "WEST", "S": "SOUTH", "E": "EAST", "N": "NORTH"}
GROUND = {"u_pad_dvss_w", "u_pad_dvss_s", "u_pad_dvss_e", "u_pad_dvss_n", "u_pad_dvss_vpp"}
SIDE_COUNTS = {"S": 11, "W": 9, "E": 8, "N": 8}


@dataclass
class Pad:
    name: str
    side: str
    centre: tuple
    signal: str
    direction: str
    pull: str


def require(condition, detail):
    if not condition:
        raise ValueError(detail)


def dot(a, b):
    return a[0] * b[0] + a[1] * b[1]


def point(side, radial, tangential):
    n, t = NORMAL[side], TANGENT[side]
    return tuple(round(radial * axis + tangential * sweep, 6) for axis, sweep in zip(n, t))


def read_die(layout):
    """Match layer 37/0 openings to the pad cells verified against the side lists."""
    top = layout.cell("lora_pole_chip")
    die = top.bbox(layout.find_layer(81, 0))
    um = layout.dbu
    require(die == top.bbox() and (die.width() * um, die.height() * um) == (2001, 2001),
            f"Unexpected die bounds {die}")
    rows = {}
    for line in (CHIP / "pin_table.md").read_text().splitlines():
        if line.startswith(("| WEST", "| SOUTH", "| EAST", "| NORTH")):
            side, pos, name, cell, signal, direction, pull = map(str.strip, line.strip("|").split("|"))
            rows[name] = side, int(pos), cell, signal, direction, pull
    placement = json.loads((CHIP / "pads.json").read_text())
    pad_masters = {row[2] for row in rows.values()}
    instances = defaultdict(list)
    for inst in top.each_inst():
        master = inst.cell.name
        if master not in pad_masters:
            continue
        b = inst.bbox()
        distances = {"W": b.left - die.left, "S": b.bottom - die.bottom,
                     "E": die.right - b.right, "N": die.top - b.top}
        side = min(distances, key=distances.get)
        instances[side].append((master, b))

    openings = []
    layer = layout.find_layer(37, 0)
    for shape in top.begin_shapes_rec(layer).each():
        if shape.cell().name == "Bondpad_5LM":
            source = shape.shape()
            require(source.is_box(), "Bond-pad opening is not rectangular")
            box = source.box.transformed(shape.trans())
            require((box.width() * um, box.height() * um) == (60, 60), f"Unexpected opening {box}")
            openings.append(box)

    # South is verified first. The signed-off side lists run in increasing GDS x or y.
    pads, ring, consumed, breaks = [], [], set(), []
    for side, count in SIDE_COUNTS.items():
        side_name = SIDE_NAMES[side]
        names = placement["PAD_" + side_name]
        axis = side in ("E", "W")
        actual = sorted(instances[side], key=lambda instance: instance[1].center().y if axis else instance[1].center().x)
        require(len(actual) == len(names), f"{side} cell count")
        for index, (name, (master, box)) in enumerate(zip(names, actual), 1):
            table_side, pos, cell, signal, direction, pull = rows[name]
            require((table_side, pos, cell) == (side_name, index, master), f"Cell order mismatch at {name}")
            ring.append((name, box))
            hits = [(i, pad_box) for i, pad_box in enumerate(openings) if box.contains(pad_box.center())]
            if master.endswith("__brk5"):
                require(not hits, f"Unexpected opening in {name}")
                breaks.append(name)
                continue
            require(len(hits) == 1, f"{name} matches {len(hits)} openings")
            i, pad_box = hits[0]
            require(i not in consumed, f"Duplicate opening at {name}")
            consumed.add(i)
            c = pad_box.center()
            centre = tuple(round((v - mid) * um / 1000, 6) for v, mid in zip(
                (c.x, c.y), (die.center().x, die.center().y)))
            require(math.isclose(1.0005 - dot(centre, NORMAL[side]), 0.058), f"{name} opening inset")
            pads.append(Pad(name, side, centre, signal, direction, pull))
        require(sum(pad.side == side for pad in pads) == count, f"{side} opening count")
    require(len(consumed) == len(openings) == 36 and set(breaks) == {"u_pad_brk5_a", "u_pad_brk5_b"},
            "Unexpected bond-pad or break-cell count")
    return pads, ring, die, breaks


def wire(pad, target, pin):
    delta = tuple(b - a for a, b in zip(pad.centre, target))
    length = math.hypot(*delta)
    angle = math.degrees(math.atan2(abs(dot(delta, TANGENT[pad.side])), dot(delta, NORMAL[pad.side])))
    flags = [label for label, passed in (("length > 2.5 mm", length > LENGTH_LIMIT),
                                        ("angle > 45°", angle > ANGLE_LIMIT)) if passed]
    return {"pad_instance": pad.name, "side": pad.side, "signal": pad.signal, "pin": pin,
            "start_mm": pad.centre, "end_mm": target, "length_mm": length, "angle_deg": angle, "flags": flags}


def perimeter(pads, lead_length):
    terminals, wires = [], []
    for side in SIDE_COUNTS:  # south first
        side_pads = sorted((pad for pad in pads if pad.side == side and pad.name not in GROUND),
                           key=lambda pad: dot(pad.centre, TANGENT[side]))
        first = tuple(NORMAL).index(side) * 10 + 1
        slots = [(i - 4.5) * PITCH for i in range(10)]
        tips = [point(side, BODY / 2 - lead_length, offset) for offset in slots]
        count = len(side_pads)
        # Centred contiguous groups. For odd counts, compare the two equal offsets from centre.
        starts = sorted({(10 - count) // 2, (11 - count) // 2})
        options = [
            [wire(pad, tips[start + i], first + start + i) for i, pad in enumerate(side_pads)]
            for start in starts
        ]
        best = min(options, key=lambda group: (sum(bool(w["flags"]) for w in group),
                                               max(w["angle_deg"] for w in group),
                                               sum(w["length_mm"] for w in group)))
        assigned = {w["pin"]: w["pad_instance"] for w in best}
        terminals.extend({"pin": first + i, "side": side, "offset_mm": offset,
                          "lead_tip_mm": tips[i], "pad_instance": assigned.get(first + i)}
                         for i, offset in enumerate(slots))
        wires.extend(best)
    return sorted(terminals, key=lambda t: t["pin"]), wires


def segment_distance(a, b):
    """Minimum distance of two closed segments in the package top plane."""
    p, q = a["start_mm"], a["end_mm"]
    r, s = b["start_mm"], b["end_mm"]

    def orient(a, b, c):
        return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])

    def to_segment(p, a, b):
        d = (b[0] - a[0], b[1] - a[1])
        t = min(1.0, max(0.0, dot((p[0] - a[0], p[1] - a[1]), d) / dot(d, d)))
        return math.hypot(p[0] - a[0] - t * d[0], p[1] - a[1] - t * d[1])

    if orient(p, q, r) * orient(p, q, s) < 0 and orient(r, s, p) * orient(r, s, q) < 0:
        return 0.0
    return min(to_segment(p, r, s), to_segment(q, r, s), to_segment(r, p, q), to_segment(s, p, q))


def add_downbonds(pads, wires):
    down = [pad for pad in pads if pad.name in GROUND]
    require({pad.name for pad in down} == GROUND, "Incorrect DVSS down-bond set")
    for pad in down:
        tangent = dot(pad.centre, TANGENT[pad.side])
        candidates = []
        for step in range(-4, 5):
            end = point(pad.side, 1.0005 + EP_LANDING_FROM_DIE, tangent + step * 0.05)
            candidate = wire(pad, end, "EP")
            spacing = min(segment_distance(candidate, other) for other in wires)
            if spacing > 1e-6 and not candidate["flags"]:
                candidates.append((spacing, candidate))
        require(candidates, f"No uncrossed EP landing for {pad.name}")
        wires.append(max(candidates, key=lambda item: (round(item[0], 6), -item[1]["angle_deg"]))[1])


def measurements(wires):
    def stats(group):
        return {"max_length_mm": max(w["length_mm"] for w in group),
                "max_angle_deg": max(w["angle_deg"] for w in group),
                "flagged": [w["pad_instance"] for w in group if w["flags"]]}
    return {**stats(wires), "sides": {side: stats([w for w in wires if w["side"] == side])
                                     for side in SIDE_COUNTS}}


def display_signal(pad):
    if pad is None:
        return "NC"
    if pad.name == "u_pad_vpp":
        return "VPP (5 V prog.)"
    return pad.signal.split(" = ")[0]


def write_pinout(terminals, wires, pads, baseline, result, clearance):
    header = f"""# LTGFI-180 · QFN-40

**{STATUS}**

Top view. Pin 1 is at the top of the west edge. Numbering proceeds counter-clockwise. EP is the exposed pad,
connected to GND and the die's VSS substrate through the five DVSS down-bonds.

## Concept dimensions

| Dimension or convention | Value used | Source |
|---|---|---|
| Body and terminal layout | 6.00 × 6.00 mm, 40 leads, 10 per side, 0.50 mm pitch | Requested MO-220-style concept and TI RHA0040B outline |
| Terminal width | 0.22 mm | Midpoint of the reference drawing's 0.17–0.27 mm width |
| Terminal radial length | 0.35 mm, with outer ends at the nominal package edge | Concept choice within the reference drawing's 0.30–0.50 mm range |
| Lead bond target | Centre of the terminal's inner edge, 2.65 mm from package centre | Concept proxy derived from body size and radial length |
| Exposed pad | 4.15 × 4.15 mm, centred, shown square | Nominal EP from the reference drawing, with corner detail omitted |
| Die and location | 2.001 × 2.001 mm, centred, with GDS orientation preserved | Full16 GDS layer 81/0 and centred-die concept choice |
| Bond-pad openings | 36 at 60 × 60 µm, centres 58 µm in from the die edge | GDS layer 37/0, `Bondpad_5LM` cells. S 11, W 9, E 8, N 8. The two `brk5` cells have no opening |
| EP bond targets | 0.25 mm outside the die edge, with tangential offsets selected in 0.05 mm steps up to 0.20 mm | Concept routing coordinates in `bonding.json` |
| Screening thresholds | 2.5 mm projected length and 45° from the outward pad normal | Stage 1 brief |

The reference is a dimensional example for this QFN concept. Internal lead-frame geometry, die attach, bond footprints,
loop heights and assembly tolerances require a packaging-vendor drawing. The plotted 2D lengths are straight centre-to-tip
distances. The EP entries use the same measurement to the chosen EP landing.

[TI RHA0040B package outline, drawing 4219052/A]({TI_DRAWING})

Die inputs are the [full16 GDS](../gf180_chip/signoff/full16/final/gds/lora_pole_chip.gds.gz),
[side lists](../gf180_chip/pads.json) and [die pin table](../gf180_chip/pin_table.md).

## Package pins

| Package pin | Side | Pad instance | Signal | Dir | Notes |
|---:|---|---|---|---|---|
"""
    lines = [header.rstrip("\n")]
    for terminal in terminals:
        pin, side = terminal["pin"], terminal["side"]
        pad = pads.get(terminal["pad_instance"])
        if pad is None:
            lines.append(f"| {pin} | {side} | — | NC | — | Unbonded |")
            continue
        notes = {"PU": "Pull-up", "PD": "Pull-down"}.get(pad.pull, "—")
        if pad.name in ("u_pad_vpp", "u_pad_dvdd_vpp"):
            notes = "**5 V programming supply** in the isolated VPP section"
        lines.append(f"| {pin} | {side} | `{pad.name}` | {pad.signal} | {pad.direction} | {notes} |")
    for bond in wires:
        if bond["pin"] == "EP":
            lines.append(f"| EP | {bond['side']} | `{bond['pad_instance']}` | GND (VSS) | Ground | Down-bond to exposed pad |")
    lines.extend(["", "## Wire geometry", "",
                  f"With 0.40 mm terminals, the best of the two centred south assignments puts "
                  f"`{baseline['pad_instance']}` on pin {baseline['pin']} at {baseline['angle_deg']:.2f}°. "
                  f"Moving the inner tips 0.05 mm outward using 0.35 mm terminals gives "
                  f"{result['sides']['S']['max_angle_deg']:.2f}°. South uses pins 11–19 with pin 20 NC. "
                  f"The 36 projected wire segments do not intersect. Their minimum centreline separation is "
                  f"{clearance:.3f} mm.", "",
                  "| Pad instance | Side | Landing | Length (mm) | Off normal (°) | Flags |",
                  "|---|---|---:|---:|---:|---|"])
    for bond in wires:
        flags = ", ".join(bond["flags"]) or "—"
        lines.append(f"| `{bond['pad_instance']}` | {bond['side']} | {bond['pin']} | "
                     f"{bond['length_mm']:.3f} | {bond['angle_deg']:.2f} | {flags} |")
    return "\n".join(lines) + "\n"


PALETTES = {
    "dark": {
        "bg": "#101823", "body": "#182635", "text": "#eef4fb", "muted": "#aabed1", "line": "#64809a",
        "die": "#172839", "metal": "#476c7b", "ring": "#668a9d", "ep": "#283e48", "bond": "#ffce83",
        "ground": "#72dfc4", "nc": "#4c6274", "vpp": "#ff967f",
    },
    "light": {
        "bg": "#f6f9fc", "body": "#e4edf5", "text": "#152638", "muted": "#3d5872", "line": "#6d849a",
        "die": "#bacfdc", "metal": "#688898", "ring": "#517183", "ep": "#cbdedc", "bond": "#774109",
        "ground": "#086751", "nc": "#bdc9d5", "vpp": "#9e3222",
    },
}
SX, SY, SCALE = 788, 748, 142


def xy(p):
    return SX + p[0] * SCALE, SY - p[1] * SCALE


def rect(svg, bounds, fill, stroke, width=1):
    x, y = xy((bounds[0], bounds[3]))
    w, h = (bounds[2] - bounds[0]) * SCALE, (bounds[3] - bounds[1]) * SCALE
    svg.append(f'<rect x="{x:.2f}" y="{y:.2f}" width="{w:.2f}" height="{h:.2f}" '
               f'fill="{fill}" stroke="{stroke}" stroke-width="{width}"/>')


def segment(svg, start, end, colour, width):
    x1, y1 = xy(start)
    x2, y2 = xy(end)
    svg.append(f'<path d="M{x1:.2f},{y1:.2f} L{x2:.2f},{y2:.2f}" stroke="{colour}" '
               f'stroke-width="{width}" stroke-linecap="round" fill="none"/>')


def label(svg, x, y, text, colour, size, anchor="start", weight=400, angle=0):
    svg.append(f'<text x="{x:.2f}" y="{y:.2f}" fill="{colour}" font-size="{size}" font-weight="{weight}" '
               f'text-anchor="{anchor}" dominant-baseline="middle" transform="rotate({angle} {x:.2f} {y:.2f})">'
               f'{escape(text)}</text>')


def die_image(source_path, bounds, colours, output):
    """Save a registered top-metal image for the middle of the bonding figure."""
    view = pya.LayoutView()
    cv = view.load_layout(str(source_path), True)
    view.select_cell(view.cellview(cv).layout().cell("lora_pole_chip").cell_index(), cv)
    view.max_hier()
    view.clear_layers()
    for name, colour in (("46/0", colours["metal"]), ("81/0", colours["ring"])):
        layer = pya.LayerPropertiesNode()
        layer.source = name + "@1"
        layer.fill_color = layer.frame_color = int(colour[1:], 16)
        layer.dither_pattern = 0
        layer.width = 1
        view.insert_layer(view.end_layers(), layer)
    view.set_config("background-color", colours["die"])
    view.set_config("grid-visible", "false")
    view.set_config("text-visible", "false")
    view.save_image_with_options(str(output), 700, 700, 0, 2, 0, bounds)
    return base64.b64encode(output.read_bytes()).decode("ascii")


def draw(title, terminals, wires, pads, ring, die, dbu, colours, die_art=None):
    c = colours
    svg = ['<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
           'width="1576" height="1496" viewBox="0 0 1576 1496" font-family="DejaVu Sans, sans-serif" '
           'role="img" aria-labelledby="title desc">',
           f'<title id="title">{escape(title)}</title><desc id="desc">{FIGURE_STATUS}</desc>',
           f'<rect width="100%" height="100%" fill="{c["bg"]}"/>']
    label(svg, 48, 52, title, c["text"], 35, weight=700)
    label(svg, 48, 96, FIGURE_STATUS, c["muted"], 22)
    label(svg, 1528, 54, "TOP VIEW · 6 × 6 mm · 0.50 mm PITCH", c["muted"], 18, "end", 700)

    half = BODY / 2
    rect(svg, (-half, -half, half, half), c["body"], c["line"], 2)
    half_ep = EP / 2
    rect(svg, (-half_ep, -half_ep, half_ep, half_ep), c["ep"], c["line"], 1)
    if die_art:
        half_die = die.width() * dbu / 2000
        x, y = xy((-half_die, half_die))
        size = 2 * half_die * SCALE
        svg.append(f'<image x="{x:.3f}" y="{y:.3f}" width="{size:.3f}" height="{size:.3f}" '
                   f'xlink:href="data:image/png;base64,{die_art}"/>')
        rect(svg, (-half_die, -half_die, half_die, half_die), "none", c["line"], 1)
        for _, box in ring:
            bounds = [(v - mid) * dbu / 1000 for v, mid in zip(
                (box.left, box.bottom, box.right, box.top), (die.center().x, die.center().y) * 2)]
            rect(svg, bounds, "none", c["ring"], 0.55)
        for b in wires:
            colour = c["ground"] if b["pin"] == "EP" else c["vpp"] if b["pad_instance"] in (
                "u_pad_vpp", "u_pad_dvdd_vpp") else c["bond"]
            segment(svg, b["start_mm"], b["end_mm"], colour, 1.65)
            x, y = xy(b["end_mm"])
            svg.append(f'<circle cx="{x:.2f}" cy="{y:.2f}" r="2.5" fill="{colour}"/>')
        for pad in pads.values():
            x, y = pad.centre
            rect(svg, (x - 0.03, y - 0.03, x + 0.03, y + 0.03), c["bg"], c["bond"], 1)
        x, y = xy((1.51, 1.52))
        label(svg, x, y, "EP · GND", c["text"], 18, "middle", 700)
        for x, key, text in ((48, "bond", "Lead bonds"), (230, "ground", "DVSS down-bonds"),
                             (468, "vpp", "5 V programming section")):
            svg.append(f'<path d="M{x},1418 h26" stroke="{c[key]}" stroke-width="4"/>')
            label(svg, x + 36, 1418, text, c["text"], 19)
        label(svg, 48, 1452, "Die image from full16 GDS · Upper metal and actual pad openings · Wires are 2D projections",
              c["muted"], 18)
    else:
        label(svg, SX, SY - 48, "LTGFI-180", c["text"], 46, "middle", 700)
        label(svg, SX, SY + 12, "QFN-40", c["muted"], 28, "middle")
        label(svg, SX, SY + 96, "EXPOSED PAD · GND", c["ground"], 25, "middle", 700)
        label(svg, 48, 1452, "NC · Unbonded terminal     |     VPP and DVDD5 · Isolated 5 V programming section",
              c["muted"], 19)

    for t in terminals:
        side, offset = t["side"], t["offset_mm"]
        pad = pads.get(t["pad_instance"])
        prog = pad and pad.name in ("u_pad_vpp", "u_pad_dvdd_vpp")
        fill = c["nc"] if pad is None else c["vpp"] if prog else c["bond"]
        a = point(side, half, offset - LEAD_WIDTH / 2)
        b = point(side, half - LEAD_LENGTH, offset + LEAD_WIDTH / 2)
        rect(svg, (min(a[0], b[0]), min(a[1], b[1]), max(a[0], b[0]), max(a[1], b[1])),
             fill, c["line"])
        text_colour = c["muted"] if pad is None else c["vpp"] if prog else c["text"]
        x, y = xy(point(side, half + 0.13, offset))
        if side in ("W", "E"):
            label(svg, x, y, f"{t['pin']}  {display_signal(pad)}", text_colour, 18,
                  "end" if side == "W" else "start", 600 if prog else 400)
        else:
            label(svg, x + 3, y, f"{t['pin']}  {display_signal(pad)}", text_colour, 18,
                  weight=600 if prog else 400, angle=-60 if side == "N" else 60)

    x, y = xy((-2.65, 2.62))
    svg.append(f'<circle cx="{x:.2f}" cy="{y:.2f}" r="6" fill="{c["text"]}"/>')
    svg.append("</svg>")
    return "\n".join(svg) + "\n"


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as directory:
        extracted = Path(directory) / "die.gds"
        with gzip.open(GDS, "rb") as compressed, extracted.open("wb") as out:
            shutil.copyfileobj(compressed, out)
        layout = pya.Layout()
        layout.read(str(extracted))
        pads, ring, die, breaks = read_die(layout)
        pads_by_name = {pad.name: pad for pad in pads}
        _, baseline = perimeter(pads, BASELINE_LENGTH)
        terminals, wires = perimeter(pads, LEAD_LENGTH)
        require(Counter(t["side"] for t in terminals) == dict.fromkeys(NORMAL, 10), "Terminal count")
        require(len(wires) == 31 and sum(t["pad_instance"] is None for t in terminals) == 9,
                "Perimeter bond and NC counts")
        add_downbonds(pads, wires)
        require(len(wires) == 36 and {w["pad_instance"] for w in wires} == set(pads_by_name),
                "Each opening must be bonded exactly once")
        clearance = min(segment_distance(a, b) for i, a in enumerate(wires) for b in wires[i + 1:])
        require(clearance > 1e-6, "Wire crossings found")
        result = measurements(wires)
        baseline_flags = [w for w in baseline if w["flags"]]
        require(len(baseline_flags) == 1 and baseline_flags[0]["side"] == "S", "Baseline changed")
        require(not result["flagged"], f"Wire limits exceeded: {result['flagged']}")

        payload = {"chip": "LTGFI-180", "status": STATUS, "gds": str(GDS.relative_to(ROOT)),
                   "coordinates": "mm, centred die and package, top view, +x east, +y north",
                   "dimensions": {"reference": TI_DRAWING, "body_mm": BODY, "pitch_mm": PITCH,
                                  "lead_width_mm": LEAD_WIDTH, "lead_length_mm": LEAD_LENGTH,
                                  "ep_mm": EP, "ep_net": "GND (VSS substrate)", "die_mm": 2.001,
                                  "pad_opening_um": 60, "pad_layer": "37/0", "pad_inset_um": 58,
                                  "ep_landing_from_die_edge_mm": EP_LANDING_FROM_DIE},
                   "ring_breaks_without_openings": breaks, "bond_pads_per_side": SIDE_COUNTS,
                   "thresholds": {"length_mm": LENGTH_LIMIT, "angle_deg": ANGLE_LIMIT},
                   "terminal_centre_baseline": {"lead_length_mm": BASELINE_LENGTH, "flags": baseline_flags},
                   "terminals": terminals, "wires": wires, "summary": result,
                   "min_projected_centreline_spacing_mm": clearance}
        (OUT / "bonding.json").write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n")
        (OUT / "pinout.md").write_text(write_pinout(terminals, wires, pads_by_name, baseline_flags[0],
                                                   result, clearance))
        bounds = die.to_dtype(layout.dbu)
        for theme, colours in PALETTES.items():
            die_art = die_image(extracted, bounds, colours, Path(directory) / "die.png")
            for diagram, title, art in (("bonding", "LTGFI-180 · Bonding layout", die_art),
                                        ("pinout", "LTGFI-180 · Package pinout", None)):
                svg = OUT / f"{diagram}_{theme}.svg"
                svg.write_text(draw(title, terminals, wires, pads_by_name, ring, die, layout.dbu, colours, art))
                subprocess.run(["rsvg-convert", "--output", str(svg.with_suffix(".png")), str(svg)], check=True)
    print(f"Verified 36 openings, 31 lead bonds, 5 EP down-bonds, 9 NC. "
          f"Max {result['max_length_mm']:.3f} mm / {result['max_angle_deg']:.2f}°, "
          f"min projected spacing {clearance:.3f} mm.")


if __name__ == "__main__":
    main()
