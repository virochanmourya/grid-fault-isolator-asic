"""Check the committed GDS, netlist, pinout, bonding plan, and Draco viewer mesh.

Run at the repository root with KLayout and Blender 5.1 (bundled NumPy and Draco):
    QT_QPA_PLATFORM=offscreen klayout -b -r asic/package/check_package.py \
        -rd blender=/path/to/blender
Blender can also be found on PATH. Results are emitted as JSON to stdout.
"""
from collections import Counter
import gzip
from itertools import combinations
import json
import math
import os
from pathlib import Path
import re
import runpy
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

PACKAGE = Path(__file__).resolve().parent
ROOT = PACKAGE.parents[1]
CHIP = ROOT / "asic/gf180_chip"
NORMAL = {"W": (-1, 0), "S": (0, -1), "E": (1, 0), "N": (0, 1)}
NC = {1, 10, 20, 21, 29, 30, 31, 32, 40}
GROUNDS = {f"u_pad_dvss_{side}" for side in ("w", "s", "e", "n", "vpp")}
SUPPLY_PINS = {9: "DVDD", 12: "VPP", 13: "DVDD5", 17: "DVDD", 22: "DVDD", 39: "DVDD"}
WIRE_DIAMETER_MM = 0.025
COORDINATE_TOLERANCE_MM = 0.001
MARKER = "PACKAGE_MESH_RESULTS="


def require(condition, detail):
    if not condition:
        raise ValueError(detail)


def pad_cells(verilog):
    cells = re.findall(r"\b(gf180mcu_fd_io__\w+)\s+(u_pad_\w+)\s*\((.*?)\);", verilog, re.S)
    require(len(cells) == len({name for _, name, _ in cells}), "Duplicate pad instance")
    return {name: (master, dict(re.findall(r"\.(\w+)\(([^)]+)\)", body)))
            for master, name, body in cells}


def connectivity(data):
    import pya

    # Reuse the package generator's GDS reader. It matches the ordered GDS cells
    # to the signed-off side lists and locates each opening in layer 37/0.
    gds_reader = runpy.run_path(str(ROOT / "docs/assets/src/make_package_diagrams.py"))
    layout = pya.Layout()
    layout.read(str(gds_reader["GDS"]))
    pads, ring, _, breaks = gds_reader["read_die"](layout)
    with gzip.open(CHIP / "signoff/full16/final/nl/lora_pole_chip.nl.v.gz", "rt") as file:
        signed_cells = pad_cells(file.read())
    source = re.sub(r"//[^\n]*", "", (CHIP / "src/lora_pole_chip.sv").read_text())
    source_cells = pad_cells(source)
    for alias, net in (("VDD", "DVDD"), ("VSS", "DVSS")):
        require(re.search(rf"\bassign\s+{alias}\s*=\s*{net}\s*;", source), f"Unverified {alias} alias")
    pdn = (CHIP / "pdn_cfg_chip.tcl").read_text()
    fix = re.search(r"set ::efuse_dvdd5_pins \{([^}]+)\}", pdn)
    require(fix is not None and "findNet DVDD5" in pdn, "Missing DVDD5 PDN assignment")
    pins = iter(fix[1].split())
    require(set(zip(pins, pins)) == {("u_pad_vpp", "DVDD"), ("u_pad_vpp", "VDD"),
                                     ("u_pad_dvss_vpp", "DVDD"), ("u_pad_dvss_vpp", "VDD"),
                                     ("u_pad_dvdd_vpp", "DVDD")}, "Unexpected isolated rail connections")
    require(set(signed_cells) == set(source_cells) == {p.name for p in pads} | set(breaks),
            "Pad-cell lists disagree")
    # Top-level GDS labels are on the pad label layer, with VPP on a routed metal label.
    top = layout.cell("lora_pole_chip")
    gds_labels = {}
    for gds_layer, datatype in ((81, 10), (36, 10)):
        for shape in top.shapes(layout.find_layer(gds_layer, datatype)).each():
            if not shape.is_text() or "_PAD" not in shape.text.string:
                continue
            label = shape.text
            point = pya.Point(label.trans.disp.x, label.trans.disp.y)
            owners = [name for name, box in ring if box.contains(point)]
            require(len(owners) == 1 and owners[0] not in gds_labels, f"Ambiguous GDS label {label.string}")
            gds_labels[owners[0]] = label.string
    signed_signals = {name: ports.get("PAD", ports.get("ASIG5V")) for name, (_, ports) in signed_cells.items()
                      if "PAD" in ports or "ASIG5V" in ports}
    require(gds_labels == signed_signals, "Signal labels disagree between the GDS and the signed-off netlist")

    table = {}
    for row in (PACKAGE / "pinout.md").read_text().splitlines():
        if re.match(r"^\| (\d+|EP) \| [WSEN] \|", row):
            pin, side, instance, signal, direction, _ = (field.strip() for field in row.split("|")[1:-1])
            key = instance.strip("`") if pin == "EP" else int(pin)
            require(key not in table, f"Repeated pinout entry {key}")
            table[key] = (side, instance.strip("`"), signal, direction)
    terminals = {t["pin"]: t for t in data["terminals"]}
    wires = {w["pad_instance"]: w for w in data["wires"]}
    require(len(data["terminals"]) == 40 and set(terminals) == set(range(1, 41)), "Terminal count")
    require(len(data["wires"]) == len(wires) == len(pads) == 36, "Requires one wire per pad")
    require(set(wires) == {p.name for p in pads}, "Bond-pad identity mismatch")
    require(set(table) == set(terminals) | GROUNDS, "Pinout rows disagree with bond plan")
    require({w["pad_instance"] for w in wires.values() if w["pin"] == "EP"} == GROUNDS,
            "Incorrect EP down-bonds")
    require({t["pin"] for t in terminals.values() if t["pad_instance"] is None} == NC
            and {pin for pin in terminals if table[pin][2] == "NC"} == NC, "Incorrect NC list")
    require({w["pin"] for w in wires.values() if w["pin"] != "EP"} == set(terminals) - NC,
            "Incorrect lead assignments")
    require(data["dimensions"]["ep_net"] == "GND (VSS substrate)", "Incorrect exposed-pad net")

    die_pin_table = {row.split("|")[3].strip(): row.split("|")[4].strip()
                     for row in (CHIP / "pin_table.md").read_text().splitlines()
                     if row.startswith(("| WEST |", "| SOUTH |", "| EAST |", "| NORTH |"))}
    records = []
    for pad in pads:
        wire = wires[pad.name]
        pin = wire["pin"]
        master, signed_ports = signed_cells[pad.name]
        source_master, source_ports = source_cells[pad.name]
        require(master == source_master == die_pin_table[pad.name], f"Cell type mismatch at {pad.name}")
        raw_signal = signed_ports.get("PAD", signed_ports.get("ASIG5V"))
        expected = pad.signal.split(" = ")[0]
        if raw_signal:
            require(raw_signal in source_ports.values(), f"Net mismatch at {pad.name}")
            actual = re.sub(r"_PAD(?=\[|$)", "", raw_signal)
        else:
            supply_port = "DVDD" if master.endswith("__dvdd") else "DVSS"
            actual = source_ports.get(supply_port)
        require(actual and actual.upper() == expected.upper(), f"Wrong pad net at {pad.name}")
        require(wire["signal"] == pad.signal and wire["side"] == pad.side, f"Bond data mismatch at {pad.name}")
        if pin == "EP":
            require(table[pad.name] == (pad.side, pad.name, "GND (VSS)", "Ground"), "Incorrect EP pinout")
        else:
            terminal = terminals[pin]
            require(terminal["pad_instance"] == pad.name and terminal["side"] == pad.side
                    and terminal["lead_tip_mm"] == wire["end_mm"], f"Wrong landing at pin {pin}")
            require(table[pin] == (pad.side, pad.name, pad.signal, pad.direction), f"Wrong pinout for pin {pin}")
            if pin in SUPPLY_PINS:
                require(actual.upper() == SUPPLY_PINS[pin], f"Wrong supply on pin {pin}")
        error = math.dist(pad.centre, wire["start_mm"])
        require(error <= COORDINATE_TOLERANCE_MM, f"Pad coordinates {pad.name}: {error * 1000:.3f} µm error")
        records.append(dict(pad=pad.name, cell=master, side=pad.side, pin=pin,
                            net=raw_signal or actual, xy_mm=pad.centre, error_um=error * 1000))
    pitch = min(math.dist(a.centre, b.centre) for a, b in combinations(pads, 2))
    # read_die verifies the 60 × 60 µm openings and the two opening-free breaks.
    return dict(pads=records, nc=sorted(NC), pitch_um=1000 * pitch, opening_um=60,
                max_error_um=max(p["error_um"] for p in records), breaks=breaks, gds_signal_labels=len(gds_labels))


def minimum_distance(p, q, np):
    """Minimum finite segment distance over both polylines, in 2D or 3D."""
    d, e = np.diff(p, axis=0)[:, None, :], np.diff(q, axis=0)[None, :, :]
    w = p[:-1, None, :] - q[None, :-1, :]

    def dot(a, b):
        return np.sum(a * b, axis=-1)

    dd, de, ee = dot(d, d), dot(d, e), dot(e, e)
    dw, ew = dot(d, w), dot(e, w)
    det = dd * ee - de ** 2
    valid = det > 1e-24
    t = np.divide(de * ew - ee * dw, det, out=np.zeros_like(det), where=valid)
    u = np.divide(dd * ew - de * dw, det, out=np.zeros_like(det), where=valid)
    interior = valid & (0 <= t) & (t <= 1) & (0 <= u) & (u <= 1)
    distances = np.linalg.norm(w + t[..., None] * d - u[..., None] * e, axis=-1)
    closest = np.min(np.where(interior, distances, np.inf))
    for endpoint in (0, 1):
        # Endpoints of either segment projected onto the opposite segment.
        delta = w + endpoint * d
        u = np.clip(dot(delta, e) / ee, 0, 1)
        closest = min(closest, np.linalg.norm(delta - u[..., None] * e, axis=-1).min())
        delta = w - endpoint * e
        t = np.clip(-dot(delta, d) / dd, 0, 1)
        closest = min(closest, np.linalg.norm(delta + t[..., None] * d, axis=-1).min())
    return float(closest)


def wire_mesh(obj, wire, die, np):
    """Recover the polyline from connected 12-vertex cross sections of the Draco mesh."""
    points = [tuple(obj.matrix_world @ v.co) for v in obj.data.vertices]
    unique = sorted(set(points))
    index = {point: i for i, point in enumerate(unique)}
    remap = [index[point] for point in points]
    vertices = np.array(unique) * 1000
    edges = [(remap[a], remap[b]) for a, b in (edge.vertices for edge in obj.data.edges)]
    graph = [set() for _ in vertices]
    for a, b in edges:
        graph[a].add(b)
        graph[b].add(a)
    top = die[1][2]
    # The generator raises the first ring of an EP wire 9 µm above the die top.
    start = np.array([*wire["start_mm"], top + (0.009 if wire["pin"] == "EP" else 0)])
    ring = set(np.argsort(np.linalg.norm(vertices - start, axis=1))[:12])
    seen, centres = set(), []
    while ring:
        require(len(ring) == 12, f"Unexpected wire ring topology at {obj.name}")
        section = vertices[sorted(ring)]
        centre = section.mean(axis=0)
        diameter = 2 * np.linalg.norm(section - centre, axis=1)
        require(max(abs(diameter - WIRE_DIAMETER_MM)) < 0.0002, f"Wire diameter at {obj.name}")
        centres.append(centre)
        seen.update(ring)
        ring = set.union(*(graph[i] for i in ring)) - seen
    require(len(seen) == len(vertices) and len(centres) == 41, f"Incomplete wire mesh at {obj.name}")
    for actual, nominal in zip((centres[0], centres[-1]), (wire["start_mm"], wire["end_mm"])):
        require(math.dist(actual[:2], nominal) <= COORDINATE_TOLERANCE_MM, f"GLB landing at {obj.name}")

    nx, ny = NORMAL[wire["side"]]
    axis = 0 if nx else 1
    edge_plane = die[1 if nx + ny > 0 else 0][axis]
    tangent = 1 - axis
    heights = []
    for a, b in edges:
        start, end = vertices[a], vertices[b]
        along = end[axis] - start[axis]
        if along and min(start[axis], end[axis]) <= edge_plane <= max(start[axis], end[axis]):
            crossing = start + (end - start) * (edge_plane - start[axis]) / along
            if die[0][tangent] <= crossing[tangent] <= die[1][tangent]:
                heights.append(crossing[2])
    require(heights, f"Wire does not pass the expected die edge at {obj.name}")
    return np.array(centres), float(vertices[:, 2].max()), float(min(heights) - top)


def glb_measurements(data):
    import bpy
    import numpy as np

    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(ROOT / "docs/chip3d/package.glb"), merge_vertices=True)

    def bounds(name):
        obj = bpy.data.objects[name]
        vertices = 1000 * np.array([tuple(obj.matrix_world @ v.co) for v in obj.data.vertices])
        return vertices.min(axis=0), vertices.max(axis=0)

    die, mould, ep = (bounds(name) for name in ("GF180MCU die", "Mould body", "EP · GND (VSS)"))
    dimensions = dict(body=(mould[1] - mould[0])[:2].tolist(), ep=(ep[1] - ep[0])[:2].tolist(),
                      height=float(mould[1][2] - ep[0][2]), die_thickness=float(die[1][2] - die[0][2]),
                      lead_length=[], lead_width=[], pitch=[])
    for side, normal in NORMAL.items():
        radial = 0 if normal[0] else 1
        tangent = 1 - radial
        positions = []
        for t in data["terminals"]:
            if t["side"] != side:
                continue
            lo, hi = bounds(f"Pin {t['pin']:02d}")
            dimensions["lead_length"].append(float(hi[radial] - lo[radial]))
            dimensions["lead_width"].append(float(hi[tangent] - lo[tangent]))
            positions.append(float((lo[tangent] + hi[tangent]) / 2))
        positions.sort()
        dimensions["pitch"].extend(b - a for a, b in zip(positions, positions[1:]))
    records, lines = [], {}
    for wire in data["wires"]:
        name = wire["pad_instance"]
        pin = wire["pin"]
        centres, top, edge_clearance = wire_mesh(bpy.data.objects[f"{name} → {pin}"], wire, die, np)
        lines[name] = centres
        projected = centres[-1, :2] - centres[0, :2]
        radial = float(projected @ NORMAL[wire["side"]])
        tangent = math.sqrt(max(0, float(projected @ projected) - radial ** 2))
        row = dict(pad=name, pin=pin, side=wire["side"], projected_mm=float(np.linalg.norm(projected)),
                   angle_deg=math.degrees(math.atan2(tangent, radial)),
                   length_mm=float(np.linalg.norm(np.diff(centres, axis=0), axis=1).sum()),
                   loop_mm=top - float(die[1][2]), cover_mm=float(mould[1][2]) - top,
                   edge_clearance_mm=edge_clearance)
        if pin == "EP":
            stitch = bpy.data.objects[f"Stitch · {name}"]
            lo, hi = bounds(stitch.name)
            centre = 1000 * np.array(stitch.matrix_world.translation)
            outward = float(centre[:2] @ NORMAL[wire["side"]]) - data["dimensions"]["die_mm"] / 2
            row.update(stitch_offset_mm=outward,
                       stitch_margin_mm=float(min(*(lo[:2] - ep[0][:2]), *(ep[1][:2] - hi[:2]))),
                       stitch_z_error_mm=float(abs(lo[2] - ep[1][2])))
        records.append(row)
    pairs = list(combinations(lines, 2))
    nearest_3d = min((minimum_distance(lines[a], lines[b], np) - WIRE_DIAMETER_MM, a, b) for a, b in pairs)
    nearest_xy = min((minimum_distance(lines[a][:, :2], lines[b][:, :2], np), a, b) for a, b in pairs)
    return dict(dimensions=dimensions, wire_pairs=len(pairs), nearest_3d_mm=nearest_3d,
                nearest_xy_mm=nearest_xy, wires=records)


def read_glb():
    executable = globals().get("blender") or shutil.which("blender")
    require(executable, "Set -rd blender=/path/to/blender or add Blender to PATH")
    with TemporaryDirectory(prefix="package-check-") as scratch:
        env = {k: v for k, v in os.environ.items() if not k.startswith("BLENDER_USER_")}
        env["BLENDER_USER_RESOURCES"] = scratch
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        args = [executable, "--background", "--threads", "2", "--offline-mode", "--factory-startup",
                "--python-exit-code", "1", "--python", str(Path(__file__).resolve()), "--", "--glb"]
        result = subprocess.run(args, env=env, capture_output=True, text=True, timeout=90)
    require(result.returncode == 0, result.stderr[-4000:] or result.stdout[-4000:])
    (record,) = [line[len(MARKER):] for line in result.stdout.splitlines() if line.startswith(MARKER)]
    return json.loads(record)


def electrical(wire):
    # Bulk Au at 20 °C (assumption). Thin straight round wire approximation,
    # Rosa and Grover (1912), eq. 95. No return geometry or mutual terms.
    length = wire["length_mm"] / 1000
    radius = WIRE_DIAMETER_MM / 2000
    resistance = 2.44e-8 * length / (math.pi * radius ** 2)
    inductance = 2e-7 * length * (math.log(2 * length / radius) - 0.75)
    return dict(pin=wire["pin"], length_mm=wire["length_mm"], resistance_ohm=resistance,
                inductance_nH=inductance * 1e9, reactance_20MHz_ohm=2 * math.pi * 20e6 * inductance,
                drop_20mA_mV=1000 * 0.020 * resistance)


def south_layouts(data):
    south = [w for w in data["wires"] if w["side"] == "S" and w["pin"] != "EP"]
    tips = {t["pin"]: t["lead_tip_mm"] for t in data["terminals"]}
    outer_pins = {min(w["pin"] for w in south), max(w["pin"] for w in south)}

    def result(landings):
        offsets = [(end[0] - w["start_mm"][0], w["start_mm"][1] - end[1])
                   for w, end in zip(south, landings)]
        return dict(angle_deg=max(math.degrees(math.atan2(abs(x), y)) for x, y in offsets),
                    span_mm=max(math.hypot(x, y) for x, y in offsets))

    return dict(one_terminal_east=result([tips[w["pin"] + 1] for w in south]),
                outer_tip_radial_0p10_mm=result([(w["end_mm"][0], w["end_mm"][1] -
                                                  (0.10 if w["pin"] in outer_pins else 0)) for w in south]))


def rules(data, die, glb):
    wires = glb["wires"]
    down = [w for w in wires if w["pin"] == "EP"]
    leads = [w for w in wires if w["pin"] != "EP"]
    plane = glb["dimensions"]
    tolerance = COORDINATE_TOLERANCE_MM
    features = data["dimensions"]
    measured = {**plane, "height": [plane["height"]]}
    # TI SLUS868H, PDF p. 79, drawing 4219052/A, June 2016.
    outline = {"body": (5.9, 6.1, features["body_mm"]), "lead_width": (0.17, 0.27, features["lead_width_mm"]),
               "lead_length": (0.30, 0.50, features["lead_length_mm"]), "ep": (4.05, 4.25, features["ep_mm"]),
               "height": (0, 1, 0.90), "pitch": (0.50, 0.50, features["pitch_mm"])}
    longest = max(w["length_mm"] for w in wires)
    opening, pitch = die["opening_um"], die["pitch_um"]
    return {
        "Europractice 25 µm pad opening": opening > 55,
        "Europractice 25 µm pad pitch": pitch > 65,
        "Europractice 25 µm wire length": longest <= 6,
        "Europractice pad angle": max(w["angle_deg"] for w in wires) < 45,
        "Europractice wire count": len(wires) <= 256 and max(Counter(w["pin"] for w in leads).values()) <= 2,
        "Europractice QFN die thickness": plane["die_thickness"] < 0.30,
        "Europractice projected crossing": glb["nearest_xy_mm"][0] > 1e-6,
        "Concept projected length target": max(w["projected_mm"] for w in wires) <= 2.5,
        "Static wire clearance": glb["nearest_3d_mm"][0] > 0,
        "Static die edge clearance": min(w["edge_clearance_mm"] for w in wires) > 0,
        "Mould cover screen": min(w["cover_mm"] for w in wires) >= 0.15,
        "Low EP loop screen": min(w["loop_mm"] for w in leads) - max(w["loop_mm"] for w in down) >= 0.050,
        "EP stitch landing": all(w["stitch_margin_mm"] > 0 and w["stitch_z_error_mm"] <= 0.005
                                  and 0.25 - tolerance <= w["stitch_offset_mm"] <= 0.40 + tolerance for w in down),
        "95 µm capillary tip spacing screen": pitch > 95,
        **{f"TI outline {name}": lo <= nominal <= hi and all(abs(x - nominal) <= tolerance for x in measured[name])
           for name, (lo, hi, nominal) in outline.items()},
        "Secondary Alter 25 µm pad opening": opening >= 70,
        "Secondary Integra 1 mil pad opening": opening > 50,
        "Alternative EUROPRACTICE Table 2 20 µm screen": opening >= 46 and pitch >= 56 and longest <= 5,
    }


def main():
    data = json.loads((PACKAGE / "bonding.json").read_text())
    if "--glb" in sys.argv:
        print(MARKER + json.dumps(glb_measurements(data)))
        return
    die = connectivity(data)
    glb = read_glb()
    checks = rules(data, die, glb)
    longest = max(glb["wires"], key=lambda w: w["length_mm"])
    vpp = next(w for w in glb["wires"] if w["pad"] == "u_pad_vpp")
    passes = all(ok for name, ok in checks.items() if not name.startswith(("Secondary ", "Alternative ")))
    review = {"primary_screen_pass": passes,
              "vendor_review": "Five separate stitch sites share one exposed paddle. Confirm grouping with assembler.",
              "connectivity": die, "geometry": glb, "checks": checks,
              "electrical": [electrical(longest), electrical(vpp)], "south_alternatives": south_layouts(data)}
    print(json.dumps(review, indent=2))
    require(review["primary_screen_pass"], "A package screening check failed")


if __name__ == "__main__":
    main()
