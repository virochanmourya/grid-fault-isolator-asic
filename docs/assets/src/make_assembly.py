"""Assembly and wiring drawing of the metering PCB, seen from the PARTS side, with the off-board connections.

    python3 docs/assets/src/make_assembly.py      (run from the repository root; needs rsvg-convert, Pillow and Inter)
    python3 docs/assets/src/make_assembly.py thumbnail-light   (crop the existing light screen PNG)

Writes, in hardware/wiring/:
  assembly_parts_side_dark.png, assembly_parts_side_light.png   screen version (README / WIRING.md), 2.5x
  assembly_parts_side_thumb.png, assembly_parts_side_thumb_light.png   framed thumbnails for the README link
  assembly_parts_side_print.pdf                                 A4 landscape, the board exactly 130 x 100 mm at 100 %
and hardware/pcb/parts_placement.png (the board alone, as built, parts side). SVG sources go to docs/assets/src/svg/. Then shrink the PNGs:
    python3 docs/assets/src/optimize_png.py hardware/wiring/assembly_parts_side_*.png

Sources and checks (the script stops if one fails):
  data/pcb_pins.csv    every drilled pad: reference, pin, net (OrCAD netlist, 4 Nov 2026) and its parts-side position.
                       Parts side = the drill/copper files mirrored about the board's vertical centre line (x -> 130 - x).
                       Each position must match a hole of hardware/pcb/gerber/*_drill.drl to 0.02 mm and a pad of
                       *_bottom_copper.gbl to 0.2 mm; every hole must be used once; the copper must join exactly the pads
                       of each net, except the three gaps that the assembly notes close with wires (EXPECTED_GAPS); and
                       solve_placement() must find the same pin-to-pad map from the geometry alone (drill holes, copper
                       islands, footprint pitch and hole size, netlist nets), so a part cannot sit on the wrong pads.
  data/pcb_parts.csv   the 61 netlist parts and where their labels go. Every part must be labelled on the board.
  fpga/demo/*.xdc      every FPGA pin written on the sheet is checked against the demo XDCs (make_wiring.check()).
Fitted values that differ from the netlist come from AS_BUILT, which overrides the netlist; no stale value may
appear in any output (STALE).
"""
import csv, html, math, os, re, subprocess, sys
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from make_diagrams import THEMES                      # noqa: E402
from make_wiring import check as check_wiring_pins, xdc_pins, RADIO_A, RADIO_B, STROBE, RA_NAME   # noqa: E402
sys.path.insert(0, os.path.join(HERE, "pcb3d"))
import leads as LD                                    # noqa: E402  (board A's jumper leads and their colours)

ROOT = os.path.abspath(os.path.join(HERE, "../../.."))
GERBER = os.path.join(ROOT, "hardware/pcb/gerber/grid_fault_isolator_pcb_")
OUT = os.path.join(ROOT, "hardware/wiring")
SVG = os.path.join(HERE, "svg")
FONT_DIR = os.path.expanduser("~/.local/share/fonts/inter")
FAMILY = "Inter, 'DejaVu Sans', sans-serif"

# ------------------------------------------------------------------ data

def read_csv(name):
    with open(os.path.join(HERE, "data", name)) as f:
        return list(csv.DictReader(line for line in f if not line.startswith("#")))


PINS = read_csv("pcb_pins.csv")
PARTS = {r["ref"]: r for r in read_csv("pcb_parts.csv")}
PADS = {}
for r in PINS:
    PADS.setdefault(r["ref"], {})[r["pin"]] = (float(r["x_mm"]), float(r["y_mm"]), float(r["hole_mm"]), r["net"])

# Gaps in the copper that the assembly notes close with insulated wires on the copper side, plus the one pad left
# without a track (PCB_FINAL_2026-11-04/4_NOTES/ASSEMBLY_NOTES.txt, 4 Nov 2026).
EXPECTED_GAPS = {
    "+3V3_TNSY": "wire W1: J_TNSY_R2 pin 3 (Teensy 3.3 V) to D_CIB1 pin 2",
    "+3V3_RF": "wire W2: HW_122_R1 pin 1 to the empty C_LORA1 pin 1 hole",
    "GND": "J_LORA_R1 pin 8 has no track (grounded through the LoRa breakout); R_LORA_RX1 pin 1 is beside it, not fitted",
}
WIRES = [("W1", ("J_TNSY_R2", "3"), ("D_CIB1", "2")), ("W2", ("HW_122_R1", "1"), ("C_LORA1", "1"))]

# As built: overrides the netlist value of every part the board was built differently from (the builder's as-built
# record, 10 Dec 2026, in hardware/README.md "As built"). value() reads this first, so a netlist value cannot come back.
RELAY_NAME = "leOne SC5-S-DC5V"
AS_BUILT = {                    # ref: (fitted, netlist)
    "R_VDIV1": ("150k", "180k"),
    "C_VFILT1": ("20 nF", "22 nF"),
    "C_BIAS4": ("470 µF", "10 µF"),
    "R_GPD1": ("1k", "10k"),
    "K1": (f"{RELAY_NAME}, 5 V DC coil", "SRD-05VDC-SL-C"),
    "C_LORA1": ("not fitted", "10 µF"),
    "R_LORA_RX1": ("not fitted", "220"),
    "F2": ("BLX-A", "Keystone 4628"),           # BLX-A holder in the 4628 footprint (size mismatch)
}
# Text that must not appear in any output: the netlist values replaced above and the relays of older files.
STALE = [r"180\s?k", r"22\s?nF", r"R_VDIV1\s+180", r"C_VFILT1\s+22", r"C_BIAS4\s+10\s?[uµ]F", r"R_GPD1\s+10\s?k",
         r"SRD-05", r"DK2", r"Songle", r"Navinex", r"C_LORA1\s+10", r"R_LORA_RX1\s+220", r"(?i)wire\s+link", r"(?i)to\s+confirm", r"fitted\?",
         # board A as built (11 Dec 2026): the Ra-02 is docked, the ESP32 dock carries the FPGA's jumper leads, and
         # the fuse is T2.5 A (6.3 A is its holder's rating)
         r"(?i)(ESP32|LoRa) (dock|sockets?)[,:]? *\(?(empty|unused|EMPTY)", r"(?i)jumper-wired to the FPGA",
         r"(?i)radio (is )?(jumper-)?wired (straight |directly )?to the (FPGA|Basys)",
         r"(?i)6\.3\s?A (time-lag |slow-blow )?fuse", r"(?i)fuse,?\s+6\.3\s?A", r"F2\s+6\.3",
         # the Teensy's analog pins by what they sense, never by a voltage-like "14 V" or VIN (its power pin)
         r"(?<![\w.])(14 V|15 IA|16 IB)\b", r"(?i)\bV_?IN\b\W{0,3}(\(?pin )?14\b", r"(?i)\bpin 14\W{0,3}\(?V_?IN\b"]
# Values checked on the real board (10 Dec 2026): each label must read exactly this.
REQUIRED = {"C1": "100 µF", "C_ESP1": "10 µF", "C6": "100 µF", "C_REL_DEC3": "100 nF", "C_BIAS3": "100 nF",
            "C_BIAS4": "470 µF", "D3": "1N5819"}
ELECTROLYTIC = {"C1", "C6", "C_BIAS4", "C_ESP1", "C_LORA1"}     # the others are ceramic / film (non-polar)
NOT_FITTED = {"C_LORA1", "R_LORA_RX1"}
UNUSED = {"C_ESP1", "R_JA17", "R_JA18", "R_JA11"}      # routed, no signal in the final build (no ESP32; JA1/9/10 open)
# docked modules besides the Teensy and the HW-122: the Ra-02 breakout in J_LORA_L1 / J_LORA_R1 (owner, 11 Dec 2026)
RA02_BOX = None                                     # set below from the socket pads

# The Teensy's three analog inputs, named by what they sense (not "14 V", which reads like a voltage; VIN is the
# Teensy's power pin). Net -> label; check_teensy_adc() traces each CT through the netlist to its pin.
TEENSY_ADC = {"SIG_V": "pin 14 (A0): V sense", "SIG_IA": "pin 15 (A1): I line", "SIG_IB": "pin 16 (A2): I neutral"}
TEENSY_ADC_PIN = {"SIG_V": ("J_TNSY_R2", "13"), "SIG_IA": ("J_TNSY_R2", "12"), "SIG_IB": ("J_TNSY_R2", "11")}

# Pmod JA pin -> FPGA pin (Basys 3). JA3/JA8 are checked against board A's demo XDC (ports teensy_rx, relay_en); the
# others against board B's, where the same Pmod JA pins carry the radio (same board type, same pins).
PMOD_JA = {"JA1": "J1", "JA2": "L2", "JA3": "J2", "JA4": "G2", "JA7": "H1", "JA8": "K2", "JA9": "H2", "JA10": "G3"}
PMOD_JA_PORT = {"JA3": ("A", "teensy_rx"), "JA8": ("A", "relay_en"), "JA1": ("B", "ra_nss"), "JA2": ("B", "ra_mosi"),
                "JA4": ("B", "ra_sck"), "JA7": ("B", "ra_miso"), "JA9": ("B", "ra_nreset"), "JA10": ("B", "ra_dio0")}


def ra02_box():
    """the Ra-02 breakout's outline (board mm): 27.8 x 20.4 mm round its 16 pins in J_LORA_L1 / J_LORA_R1"""
    pts = [p for r in ("J_LORA_L1", "J_LORA_R1") for p in PADS[r].values()]
    xs, ys = [p[0] for p in pts], [p[1] for p in pts]
    return min(xs) - 1.31, min(ys) - 1.2, max(xs) + 1.31, max(ys) + 1.2


def value(ref):
    if ref in AS_BUILT: return AS_BUILT[ref][0]      # as built overrides the netlist
    p = PARTS[ref]["netlist_part"]
    m = re.match(r"R_AXRC05_(\d+)(K?)$", p)
    if m: return m.group(1) + m.group(2).lower()
    m = re.match(r"C_CAP196_(\d+)(UF|NF)$", p)
    if m: return f"{m.group(1)} {'µF' if m.group(2) == 'UF' else 'nF'}"
    if p.startswith("D1N5819"): return "1N5819"
    return ""


# ------------------------------------------------------------------ checks

def board_size():
    txt = open(GERBER + "outline.gko").read()
    dec = int(re.search(r"%FSLAX\d(\d)Y", txt).group(1))
    pts = [(int(x) / 10 ** dec, int(y) / 10 ** dec) for x, y in re.findall(r"X(-?\d+)Y(-?\d+)D0[12]", txt)]
    return max(p[0] for p in pts) - min(p[0] for p in pts), max(p[1] for p in pts) - min(p[1] for p in pts)


BW, BH = board_size()


def drill_holes():
    tools, cur, holes = {}, None, []
    for line in open(GERBER + "drill.drl"):
        line = line.strip()
        m = re.match(r"T(\d+)C([\d.]+)", line)
        if m: tools[m.group(1)] = float(m.group(2)); continue
        m = re.fullmatch(r"T(\d+)", line)
        if m: cur = tools[m.group(1)]; continue
        m = re.match(r"X(\d+)Y(\d+)", line)
        if m: holes.append((int(m.group(1)) / 1000, int(m.group(2)) / 1000, cur))
    return holes


def check_drill():
    holes = drill_holes(); used = set()
    for r in PINS:
        x, y = BW - float(r["x_mm"]), BH - float(r["y_mm"])          # parts side -> drill-file frame
        j = min(range(len(holes)), key=lambda i: math.hypot(holes[i][0] - x, holes[i][1] - y))
        if math.hypot(holes[j][0] - x, holes[j][1] - y) > 0.02 or abs(holes[j][2] - float(r["hole_mm"])) > 1e-6 or j in used:
            sys.exit(f"pad {r['ref']}.{r['pin']} does not match a free drill hole")
        used.add(j)
    if len(used) != len(holes): sys.exit(f"{len(holes) - len(used)} drill holes not assigned to a pad")
    return len(holes)


def check_copper():
    """Rasterise the bottom copper; every net's pads must sit on one copper island and no island may hold two nets."""
    PX = 20
    im = Image.new("RGB", (int(BW * PX), int(BH * PX))); d = ImageDraw.Draw(im)
    txt = open(GERBER + "bottom_copper.gbl").read()
    dec = int(re.search(r"%FSLAX\d(\d)Y", txt).group(1))
    tp = lambda x, y: (x * PX, (BH - y) * PX)
    aps, cur, pos, W = {}, None, (0, 0), (255, 255, 255)
    for raw in txt.replace("\n", "").split("*"):
        s = raw.strip("%")
        m = re.match(r"ADD(\d+)([CRO]),([\d.]+)(?:X([\d.]+))?", s)
        if m: aps[int(m.group(1))] = (m.group(2), float(m.group(3)), float(m.group(4) or m.group(3))); continue
        m = re.fullmatch(r"(?:G54)?D(\d\d+)", s)
        if m and int(m.group(1)) >= 10: cur = aps[int(m.group(1))]; continue
        m = re.fullmatch(r"(?:G0?1)?X(-?\d+)Y(-?\d+)D0([123])", s)
        if not m: continue
        x, y, op = int(m.group(1)) / 10 ** dec, int(m.group(2)) / 10 ** dec, m.group(3)
        t, a, b = cur
        if op == "1":
            r = a / 2 * PX; p0, p1 = tp(*pos), tp(x, y)
            d.line([p0, p1], fill=W, width=max(1, round(a * PX)))
            for p in (p0, p1): d.ellipse([p[0] - r, p[1] - r, p[0] + r, p[1] + r], fill=W)
        elif op == "3":
            cx, cy = tp(x, y); hw, hh = a / 2 * PX, b / 2 * PX
            box = [cx - hw, cy - hh, cx + hw, cy + hh]
            if t == "C": d.ellipse(box, fill=W)
            elif t == "R": d.rectangle(box, fill=W)
            else: d.rounded_rectangle(box, radius=min(hw, hh), fill=W)
        pos = (x, y)
    island, n = {}, 0
    for r in PINS:
        p = (int((BW - float(r["x_mm"])) * PX), int(float(r["y_mm"]) * PX))
        c = im.getpixel(p)
        if c == (0, 0, 0): sys.exit(f"no copper under {r['ref']}.{r['pin']}")
        if c == W:
            n += 1; c = (n % 200 + 1, n // 200 + 1, 9); ImageDraw.floodfill(im, p, c)
        island[(r["ref"], r["pin"])] = c
    nets = {}
    for r in PINS:
        if r["net"] != "NC": nets.setdefault(r["net"], set()).add(island[(r["ref"], r["pin"])])
    split = {k for k, v in nets.items() if len(v) > 1}
    if split != set(EXPECTED_GAPS): sys.exit(f"copper gaps {sorted(split)} differ from the expected {sorted(EXPECTED_GAPS)}")
    owner = {}
    for k, v in nets.items():
        for c in v:
            if c in owner: sys.exit(f"copper joins nets {owner[c]} and {k}")
            owner[c] = k
    return len(nets)


# Footprint geometry as drilled (netlist footprint -> pad pitch in mm, hole in mm); multi-pin parts are straight rows at
# 2.54 mm, the relay is the 5-pin SRD-05VDC-SL-C pattern (offsets from pin A1, parts side, unrotated).
FOOTPRINT = [("R_AXRC05", "2", 7.62, 0.8), ("C_CAP196", "2", 2.54, 0.914), ("D1N5819", "2", 12.70, 1.168),
             ("CON2_TE_282837", "2", 5.08, 1.32), ("4628_FUSE", "2", 22.5, 1.32), ("CON", "row", 2.54, None),
             ("IRLZ44N", "row", 2.54, None), ("SRD-05VDC", "relay", None, None)]
RELAY = {"A1": (0.0, 0.0), "A2": (0.0, -12.0), "COM": (2.0, -6.0), "NO": (-12.2, -12.0), "NC": (-12.2, 0.0)}
SAME_NETS = [{"C1", "C_ESP1"}, {"C6", "C_REL_DEC3"}, {"C_BIAS3", "C_BIAS4"}]     # same nets and footprint: geometry cannot tell;
# their positions in pcb_pins.csv were checked on the real board (10 Dec 2026)


def copper_islands(holes):
    """Island id of the copper under each hole (bottom copper rasterised at 20 px/mm, flood-filled)."""
    PX = 20
    im = Image.new("RGB", (int(BW * PX), int(BH * PX))); d = ImageDraw.Draw(im)
    txt = open(GERBER + "bottom_copper.gbl").read(); dec = int(re.search(r"%FSLAX\d(\d)Y", txt).group(1))
    tp = lambda x, y: (x * PX, (BH - y) * PX)
    aps, cur, pos, W = {}, None, (0, 0), (255, 255, 255)
    for raw in txt.replace("\n", "").split("*"):
        s = raw.strip("%")
        m = re.match(r"ADD(\d+)([CRO]),([\d.]+)(?:X([\d.]+))?", s)
        if m: aps[int(m.group(1))] = (m.group(2), float(m.group(3)), float(m.group(4) or m.group(3))); continue
        m = re.fullmatch(r"(?:G54)?D(\d\d+)", s)
        if m and int(m.group(1)) >= 10: cur = aps[int(m.group(1))]; continue
        m = re.fullmatch(r"(?:G0?1)?X(-?\d+)Y(-?\d+)D0([123])", s)
        if not m: continue
        x, y, op = int(m.group(1)) / 10 ** dec, int(m.group(2)) / 10 ** dec, m.group(3); t, a, b = cur
        if op == "1":
            r = a / 2 * PX; p0, p1 = tp(*pos), tp(x, y); d.line([p0, p1], fill=W, width=max(1, round(a * PX)))
            for q in (p0, p1): d.ellipse([q[0] - r, q[1] - r, q[0] + r, q[1] + r], fill=W)
        elif op == "3":
            cx, cy = tp(x, y); hw, hh = a / 2 * PX, b / 2 * PX; bx = [cx - hw, cy - hh, cx + hw, cy + hh]
            if t == "C": d.ellipse(bx, fill=W)
            elif t == "R": d.rectangle(bx, fill=W)
            else: d.rounded_rectangle(bx, radius=min(hw, hh), fill=W)
        pos = (x, y)
    out, n = [], 0
    for x, y, _ in holes:                                 # holes in the parts-side frame
        q = (int((BW - x) * PX), int(y * PX)); c = im.getpixel(q)
        if c == W: n += 1; c = (n % 200 + 1, n // 200 + 1, 9); ImageDraw.floodfill(im, q, c)
        out.append(c)
    return out


def solve_placement():
    """Every pin-to-hole map consistent with the drill holes, the copper islands, each footprint's geometry and the
    netlist nets alone. Returns the list of solutions (each {ref: {pin: hole index}}) and the holes (parts side)."""
    holes = [(BW - x, BH - y, d) for x, y, d in drill_holes()]
    isl = copper_islands(holes)
    H = range(len(holes))
    near = lambda x, y: [h for h in H if math.hypot(holes[h][0] - x, holes[h][1] - y) < 0.06]
    dist = lambda i, j: math.hypot(holes[i][0] - holes[j][0], holes[i][1] - holes[j][1])
    net = {(r["ref"], r["pin"]): r["net"] for r in PINS}
    dom = {}
    for ref, pins in PADS.items():
        kind, pitch, hole = next((k, p, h) for pre, k, p, h in FOOTPRINT if PARTS[ref]["netlist_part"].startswith(pre))
        ps = sorted(pins, key=lambda p: (not p.isdigit(), int(p) if p.isdigit() else p)); out = []
        if kind == "2":
            for i in H:
                for j in H:
                    if i != j and abs(dist(i, j) - pitch) < 0.06 and abs(holes[i][2] - hole) < 1e-3 and abs(holes[j][2] - hole) < 1e-3:
                        out.append(dict(zip(ps, (i, j))))
        elif kind == "row":
            for i in H:
                for j in H:
                    if i == j or abs(dist(i, j) - pitch) > 0.06: continue
                    dx, dy, seq = holes[j][0] - holes[i][0], holes[j][1] - holes[i][1], [i, j]
                    for k in range(2, len(ps)):
                        c = near(holes[i][0] + dx * k, holes[i][1] + dy * k)
                        if not c: break
                        seq.append(c[0])
                    if len(seq) == len(ps) and len({holes[h][2] for h in seq}) == 1: out.append(dict(zip(ps, seq)))
        else:
            for i in H:
                for cs, sn in ((1, 0), (0, 1), (-1, 0), (0, -1)):
                    asg = {}
                    for p, (rx, ry) in RELAY.items():
                        c = near(holes[i][0] + cs * rx - sn * ry, holes[i][1] + sn * rx + cs * ry)
                        if not c: break
                        asg[p] = c[0]
                    else: out.append(asg)
        dom[ref] = out
    order = sorted(dom, key=lambda r: len(dom[r]))
    allowed = {n: 2 for n in EXPECTED_GAPS}
    sols, cur, isl_net, net_isl = [], {}, {}, {}

    def bt(k, used):
        if len(sols) > 64: return
        if k == len(order): sols.append(dict(cur)); return
        ref = order[k]
        for asg in dom[ref]:
            if any(h in used for h in asg.values()): continue
            ok, added = True, []
            for p, h in asg.items():
                n, i = net[(ref, p)], isl[h]
                if n == "NC":
                    if i in isl_net: ok = False; break
                    isl_net[i] = "NC"; added.append((i, None)); continue
                if i in isl_net:
                    if isl_net[i] != n: ok = False; break
                    continue
                if len(net_isl.setdefault(n, set())) >= allowed.get(n, 1): ok = False; break
                isl_net[i] = n; net_isl[n].add(i); added.append((i, n))
            if ok:
                cur[ref] = asg; bt(k + 1, used | set(asg.values())); del cur[ref]
            for i, n in added:
                del isl_net[i]
                if n: net_isl[n].discard(i)
    bt(0, frozenset())
    return sols, holes


def check_placement():
    """The pad table must be one of the geometry-only solutions, and the solutions may differ only by swapping the
    parts in SAME_NETS. Returns (number of solutions, parts placed by the geometry alone)."""
    sols, holes = solve_placement()
    if not sols: sys.exit("no pin-to-pad map fits the geometry")
    hid = lambda x, y: min(range(len(holes)), key=lambda i: math.hypot(holes[i][0] - x, holes[i][1] - y))
    table = {ref: {p: hid(x, y) for p, (x, y, _, _) in pins.items()} for ref, pins in PADS.items()}
    if table not in sols:
        wrong = sorted({r for r in table if all(s[r] != table[r] for s in sols)})
        sys.exit(f"pads of {wrong} do not fit the board's geometry")
    varies = {r for r in table if len({tuple(sorted(s[r].items())) for s in sols}) > 1}
    if not varies <= set().union(*SAME_NETS): sys.exit(f"geometry leaves {sorted(varies)} ambiguous")
    return len(sols), len(table) - len(varies)


def check_pads_vs_copper():
    """Drawn pad centres against the board files, same (parts) side: the distance to the drill hole (must be < 0.2 mm)
    and whether each centre lies inside its copper pad. Some enlarged oblong pads are flashed off-centre from their hole
    on purpose (pads were enlarged in the Gerber only, ASM); their offsets are returned separately."""
    holes = [(BW - x, BH - y) for x, y, _ in drill_holes()]
    txt = open(GERBER + "bottom_copper.gbl").read(); dec = int(re.search(r"%FSLAX\d(\d)Y", txt).group(1))
    aps, cur, flashes = {}, None, []
    for raw in txt.replace("\n", "").split("*"):
        t = raw.strip("%")
        m = re.match(r"ADD(\d+)([CRO]),([\d.]+)(?:X([\d.]+))?", t)
        if m: aps[m.group(1)] = (m.group(2), float(m.group(3)), float(m.group(4) or m.group(3))); continue
        m = re.fullmatch(r"(?:G54)?D(\d\d+)", t)
        if m and int(m.group(1)) >= 10: cur = aps[m.group(1)]; continue
        m = re.fullmatch(r"(?:G0?1)?X(-?\d+)Y(-?\d+)D03", t)
        if m: flashes.append((BW - int(m.group(1)) / 10 ** dec, BH - int(m.group(2)) / 10 ** dec, cur))
    drill_err, offsets = 0.0, {}
    for ref, pins in PADS.items():
        for pin, (x, y, d, _) in pins.items():
            drill_err = max(drill_err, min(math.hypot(hx - x, hy - y) for hx, hy in holes))
            fx, fy, (kind, a, b) = min(flashes, key=lambda f: math.hypot(f[0] - x, f[1] - y))
            dx, dy = abs(fx - x), abs(fy - y)        # parts side mirrors x only: the aperture's x/y extents still apply
            inside = math.hypot(dx, dy) <= a / 2 if kind == "C" else (dx <= a / 2 and dy <= b / 2)
            if not inside: sys.exit(f"{ref}.{pin}: drawn centre lies outside its copper pad")
            off = math.hypot(dx, dy)
            if off > 0.005: offsets[f"{ref}.{pin}"] = round(off, 3)
    if drill_err >= 0.2: sys.exit(f"a drawn pad is {drill_err:.3f} mm from its drill hole")
    return drill_err, offsets


def check_stale(svg, name):
    # the label texts themselves (not their outline copies), in drawing order
    text = " ".join(html.unescape(t) for t in re.findall(r"<text(?![^>]*stroke=)[^>]*>([^<]*)</text>", svg))
    for pat in STALE:
        m = re.search(pat, text)
        if m: sys.exit(f"{name}: stale value {m.group(0)!r}")
    for ref, (fitted, _) in AS_BUILT.items():
        if fitted not in text and ref != "K1": sys.exit(f"{name}: {ref} {fitted} not shown")
    for ref, v in REQUIRED.items():
        if not re.search(rf"(?<![\w]){ref}\s+{re.escape(v)}", text): sys.exit(f"{name}: {ref} is not labelled {v}")
        if value(ref) != v: sys.exit(f"{ref}: value {value(ref)!r}, board has {v}")


def check_teensy_adc():
    """each analog label sits on its net's Teensy pin, and 'I line' / 'I neutral' are fed by the line / neutral CT:
    SCT013_x pin 1 -> divider -> filter resistor -> SIG_Ix (walked through two-pin resistors in the netlist)"""
    for net, (ref, pin) in TEENSY_ADC_PIN.items():
        if PADS[ref][pin][3] != net: sys.exit(f"Teensy label {TEENSY_ADC[net]!r}: {ref}.{pin} is {PADS[ref][pin][3]}")
    two = {ref: p for ref, p in PADS.items() if ref.startswith("R_") and len(p) == 2}
    for ct, want in (("SCT013_L1", "SIG_IA"), ("SCT013_N1", "SIG_IB")):
        seen, front = {PADS[ct]["1"][3]}, [PADS[ct]["1"][3]]
        while front:
            n = front.pop()
            for ref, p in two.items():
                nets = [v[3] for v in p.values()]
                if n in nets:
                    o = nets[1 - nets.index(n)]
                    if o not in seen and o not in ("GND", "VBIAS"): seen.add(o); front.append(o)
        sig = sorted(x for x in seen if x.startswith("SIG_"))
        if sig != [want]: sys.exit(f"{ct} reaches {sig}, label says {TEENSY_ADC[want]!r}")


def check_pmod():
    a, b = xdc_pins("fpga/demo/lora_node_demo_A.xdc"), xdc_pins("fpga/demo/lora_node_demo.xdc")
    for pm, (board, port) in PMOD_JA_PORT.items():
        if (a if board == "A" else b).get(port) != PMOD_JA[pm]:
            sys.exit(f"{pm}: drawn on {PMOD_JA[pm]}, board {board} XDC has {port} on {(a if board == 'A' else b).get(port)}")


# ------------------------------------------------------------------ text helpers

_fonts = {}


def font(weight, size):
    key = (weight, size)
    if key not in _fonts:
        name = {400: "Regular", 500: "Medium", 700: "Bold"}.get(weight, "SemiBold")
        path = os.path.join(FONT_DIR, f"Inter-{name}.ttf")
        _fonts[key] = ImageFont.truetype(path if os.path.exists(path) else "DejaVuSans.ttf", 100)
    return _fonts[key]


def width(s, size, weight=400):
    return font(weight, size).getlength(s) * size / 100


def wrap(s, size, w, weight=400):
    out, line = [], ""
    for word in s.split(" "):
        t = (line + " " + word).strip()
        if line and width(t, size, weight) > w: out.append(line); line = word
        else: line = t
    return out + [line]


def T(x, y, s, size, fill, weight=400, anchor="start", rot=0, halo=None, italic=False):
    tr = f' transform="rotate({rot} {x:.2f} {y:.2f})"' if rot else ""
    it = ' font-style="italic"' if italic else ""
    base = (f'<text x="{x:.2f}" y="{y:.2f}" font-family="{FAMILY}" font-size="{size:.3f}" font-weight="{weight}" '
            f'text-anchor="{anchor}"{tr}{it}')
    out = ""
    if halo:   # a separate outline copy underneath (rsvg ignores paint-order on text)
        out = f'{base} fill="{halo}" stroke="{halo}" stroke-width="{size * 0.3:.3f}" stroke-linejoin="round">{html.escape(s)}</text>'
    return out + f'{base} fill="{fill}">{html.escape(s)}</text>'


# ------------------------------------------------------------------ colours

def palette(theme):
    c = dict(THEMES[theme])
    if theme == "dark":
        c.update(board="#11161d", board_edge="#8b949e", pad="#c98b52", res="#4a3b22", res_s="#c9a56a", diode="#30363d",
                 diode_s="#8b949e", band="#e6edf3", elec="#16304d", elec_s="#79a8ff", cap="#4d3d12", cap_s="#e3b341",
                 mod="#2fbfae", ghost="#6e7681", ghost_fill="#161b22", changed="#f0883e", wire="#db61a2", conf="#e3b341", red_wire="#ff7b72",
                 badge="#2fbfae", badge_t="#0d1117", body="#1c2128", body_s="#8b949e")
    else:
        c.update(board="#fbfaf6", board_edge="#59636e", pad="#b9773a", res="#f3e2c0", res_s="#9a6b1f", diode="#3d444d",
                 diode_s="#1f2328", band="#ffffff", elec="#dbe8ff", elec_s="#3b6fd8", cap="#f8e7b0", cap_s="#bf8700",
                 mod="#1a9e8f", ghost="#8c959f", ghost_fill="#f3f4f6", changed="#d1601f", wire="#bf3989", conf="#9a6700", red_wire="#cf222e",
                 badge="#1a9e8f", badge_t="#ffffff", body="#eaeef2", body_s="#59636e")
    return c


# ------------------------------------------------------------------ the board (drawn in mm)

ELEC_D = {"C1": 6.0, "C6": 6.0, "C_BIAS4": 8.0, "C_ESP1": 5.0, "C_LORA1": 5.0}
LAB = 1.6            # board label size, mm (scaled per output)
DASH = ' stroke-dasharray="0.6 0.4"'
MM_PER_PT = 25.4 / 72


def pad(ref, pin):
    x, y, d, _ = PADS[ref][pin]
    return x, y


def board_svg(c, lab=LAB):
    """The board, in mm, origin at its top-left corner seen from the parts side. Returns (svg, anchors)."""
    s = [f'<rect x="0" y="0" width="{BW}" height="{BH}" rx="0.6" fill="{c["board"]}" stroke="{c["board_edge"]}" stroke-width="0.35"/>']
    labels = []
    sw = 0.22

    def lbl(ref, txt, col):
        p = PARTS[ref]
        x, y, r, an = float(p["label_x"]), float(p["label_y"]), int(p["label_rot"] or 0), p["label_anchor"] or "middle"
        parts = txt.split(" ", 1) if p["label_lines"] == "2" and " " in txt else [txt]
        for i, t in enumerate(parts):
            labels.append(T(x, y + i * lab * 1.2, t, lab, col, 600, an, r, halo=c["board"]))

    def two_pin(ref, kind):
        (x1, y1), (x2, y2) = pad(ref, "1"), pad(ref, "2")
        L = math.hypot(x2 - x1, y2 - y1); ang = math.degrees(math.atan2(y2 - y1, x2 - x1))
        mx, my = (x1 + x2) / 2, (y1 + y2) / 2
        g = f'<g transform="translate({mx:.3f} {my:.3f}) rotate({ang:.2f})">'
        nf = ref in NOT_FITTED
        if kind == "R":
            bl = min(6.0, L - 2.4); fill, st = (c["ghost_fill"], c["ghost"]) if nf else (c["res"], c["res_s"])
            if ref in UNUSED and not nf: st = c["res_s"]
            g += (f'<line x1="{-L / 2}" y1="0" x2="{L / 2}" y2="0" stroke="{st}" stroke-width="0.35"/>'
                  f'<rect x="{-bl / 2}" y="-1.1" width="{bl}" height="2.2" rx="0.9" fill="{fill}" stroke="{st}" stroke-width="{sw}"'
                  f'{DASH if nf else ""}/>')
        elif kind == "D":
            bl = min(5.0, L - 2.6)
            g += (f'<line x1="{-L / 2}" y1="0" x2="{L / 2}" y2="0" stroke="{c["diode_s"]}" stroke-width="0.35"/>'
                  f'<rect x="{-bl / 2}" y="-1.3" width="{bl}" height="2.6" rx="0.4" fill="{c["diode"]}" stroke="{c["diode_s"]}" stroke-width="{sw}"/>'
                  f'<rect x="{bl / 2 - 1.1}" y="-1.3" width="0.7" height="2.6" fill="{c["band"]}"/>')        # band at pin 2 = cathode
        elif kind == "C":
            fill, st = (c["ghost_fill"], c["ghost"]) if nf else (c["cap"], c["cap_s"])
            g += (f'<rect x="{-L / 2 - 1.5}" y="-1.4" width="{L + 3}" height="2.8" rx="1.4" fill="{fill}" stroke="{st}" stroke-width="{sw}"/>')
        elif kind == "E":
            dia = ELEC_D[ref]; fill, st = (c["ghost_fill"], c["ghost"]) if nf else (c["elec"], c["elec_s"])
            dash = ' stroke-dasharray="0.6 0.4"' if nf else ""
            g += (f'<circle cx="0" cy="0" r="{dia / 2}" fill="{fill}" stroke="{st}" stroke-width="{sw}"{dash}/>'
                  f'<path d="M{dia / 2 * 0.55:.3f},{-dia / 2 * 0.835:.3f} A{dia / 2},{dia / 2} 0 0 1 {dia / 2 * 0.55:.3f},{dia / 2 * 0.835:.3f} Z" '
                  f'fill="{st}" opacity="0.45"/>')                                                            # minus stripe at pin 2
        g += "</g>"
        s.append(g)
        if kind == "E" and ref not in NOT_FITTED:                                                         # + beside pin 1
            ux, uy = (x1 - x2) / L, (y1 - y2) / L; dia = ELEC_D[ref]
            s.append(T(mx + ux * (dia / 2 + 1.0), my + uy * (dia / 2 + 1.0) + 0.75, "+", 2.4, c["changed"] if ref in AS_BUILT else c["elec_s"], 700, "middle"))

    def header(ref, label=None, ghost=False, side=None):
        pts = list(PADS[ref].values()); xs = [p[0] for p in pts]; ys = [p[1] for p in pts]
        st = c["ghost"] if ghost else c["body_s"]
        s.append(f'<rect x="{min(xs) - 1.35}" y="{min(ys) - 1.35}" width="{max(xs) - min(xs) + 2.7}" height="{max(ys) - min(ys) + 2.7}" '
                 f'rx="0.4" fill="{c["ghost_fill"] if ghost else c["body"]}" stroke="{st}" stroke-width="{sw}"/>')

    def terminal(ref):
        (x1, y1), (x2, y2) = pad(ref, "1"), pad(ref, "2")
        L = math.hypot(x2 - x1, y2 - y1); ang = math.degrees(math.atan2(y2 - y1, x2 - x1))
        mx, my = (x1 + x2) / 2, (y1 + y2) / 2
        s.append(f'<g transform="translate({mx:.3f} {my:.3f}) rotate({ang:.2f})"><rect x="{-L / 2 - 2.5}" y="-3.6" width="{L + 5}" height="7.2" '
                 f'rx="0.5" fill="{c["body"]}" stroke="{c["body_s"]}" stroke-width="{sw}"/>'
                 + "".join(f'<circle cx="{u:.2f}" cy="0" r="1.75" fill="none" stroke="{c["body_s"]}" stroke-width="0.18"/>' for u in (-L / 2, L / 2))
                 + "</g>")

    def around(refs, mx, my, my2=None):
        """Box around the pads of refs, mx / my mm beyond the outermost pad centres (my2: bottom, if different)."""
        pts = [p for r in refs for p in PADS[r].values()]
        xs, ys = [p[0] for p in pts], [p[1] for p in pts]
        return min(xs) - mx, min(ys) - my, max(xs) + mx, max(ys) + (my if my2 is None else my2)

    def outline(x0, y0, x1, y1, col, dash=True, fill="none", w=0.3):
        d = ' stroke-dasharray="1.2 0.8"' if dash else ""
        s.append(f'<rect x="{x0}" y="{y0}" width="{x1 - x0}" height="{y1 - y0}" rx="0.8" fill="{fill}" stroke="{col}" stroke-width="{w}"{d}/>')

    # --- docked / unused modules (drawn first, underneath)
    outline(*around(["J_ESP_J2", "J_ESP_J3"], 2.0, 2.0), c["mod"], w=0.4)                            # ESP32 dock
    s.append(T(99.75, 17.6, "FPGA link: jumper wires from Basys 3 board A", lab * 1.0, c["mod"], 700, "middle"))
    s.append(T(99.75, 19.7, "(no ESP32 fitted; the dock's tracks run to the Ra-02)", lab * 0.82, c["mod"], 600, "middle"))
    rx0, ry0, rx1, ry1 = ra02_box()                                                                  # Ra-02, docked
    outline(rx0, ry0, rx1, ry1, c["mod"], w=0.4)
    for i, t in enumerate(["Ra-02 breakout (docked)", "SX1278, 433 MHz; 3.3 V", "from the HW-122", "pin 1 end →"]):
        s.append(T(109.8, 55.4 + i * 1.85, t, lab * (1.05 if i == 0 else 0.9), c["mod"], 700 if i == 0 else 600, "middle"))
    tx0, ty0, tx1, ty1 = around(["J_TNSY_L2", "J_TNSY_R2"], 0, 0)                                    # Teensy 4.0,
    tcx, tcy = (tx0 + tx1) / 2, (ty0 + ty1) / 2                                     # 17.78 x 35.56 mm on its pins
    outline(tcx - 8.89, tcy - 17.78, tcx + 8.89, tcy + 17.78, c["mod"], w=0.4)
    s.append(T(88.4, 78.3, "Teensy 4.0 (docked)", lab * 1.25, c["mod"], 700, "middle", -90))   # below the pin 14-16 names
    s.append(T(tcx, tcy + 17.78 + 2.0, "USB end", lab, c["mod"], 600, "middle"))
    outline(*around(["HW_122_L1", "HW_122_R1"], 2.0, 2.0), c["mod"], w=0.4)                          # HW-122, docked
    s.append(T(128.7, 42.6, "HW-122 3.3 V", lab * 0.9, c["mod"], 700, "middle", -90))

    # --- bodies
    for ref in PARTS:
        k = PARTS[ref]["netlist_part"]
        if k.startswith("R_"): two_pin(ref, "R")
        elif k.startswith("D1N5819"): two_pin(ref, "D")
        elif k.startswith("C_") and ref in ELEC_D: two_pin(ref, "E")
        elif k.startswith("C_"): two_pin(ref, "C")
        elif "282837" in k: terminal(ref)
        elif ref.startswith(("J_", "JP_", "HW_")): header(ref, ghost=ref in UNUSED)
    # Relay K1 uses the SRD-05VDC-SL-C footprint. The copper routes coil pin A2 to the Q1 drain.
    outline(*around(["K1"], 2.7, 1.75), c["body_s"], dash=False, fill=c["body"], w=sw)
    for pin, (dx, dy, a) in {"NO": (0, -1.9, "middle"), "NC": (0, 3.0, "middle"), "A2": (0, -1.9, "middle"),
                             "A1": (0, 3.0, "middle"), "COM": (0, -1.9, "middle")}.items():
        x, y = pad("K1", pin)
        s.append(T(x + dx, y + dy, pin, lab, c["text"], 700, a))
    s.append(T(17.0, 46.6, "K1 relay", lab * 1.25, c["text"], 700, "middle"))
    s.append(T(17.0, 48.7, RELAY_NAME, lab * 0.88, c["text"], 500, "middle"))
    s.append(T(17.0, 50.5, "5 V DC coil", lab, c["text"], 500, "middle"))
    s.append(T(17.0, 52.4, "fits one way only", lab * 0.9, c["muted"], 500, "middle"))
    # fuse F2
    fx0, fy0, fx1, fy1 = around(["F2"], 2.8, 2.5)
    outline(fx0, fy0, fx1, fy1, c["body_s"], dash=False, fill=c["body"], w=sw)
    s.append(f'<rect x="{fx0 + 1.6}" y="{fy0 + 4.5}" width="{fx1 - fx0 - 3.2}" height="{fy1 - fy0 - 9.0}" rx="1" fill="none" stroke="{c["body_s"]}" stroke-width="0.2"/>')
    s.append(T(22.2, 24.8, "F2 fuse T2.5 A", lab, c["text"], 600, "middle", -90, halo=c["board"]))
    s.append(T(24.2, 24.8, "BLX-A 5×20 mm holder", lab * 0.9, c["changed"], 600, "middle", -90, halo=c["board"]))
    # MOSFET Q1, TO-220: printed face towards the relay, metal tab on the right
    qx0, qy0, qx1, qy1 = around(["Q1"], 0, 0)                     # TO-220: 10 mm wide along the pins, tab on the right
    qcy = (qy0 + qy1) / 2
    outline(qx0 - 1.8, qcy - 5.0, qx0 + 2.6, qcy + 5.0, c["body_s"], dash=False, fill=c["body"], w=sw)
    s.append(f'<rect x="{qx0 + 2.1}" y="{qcy - 5.0}" width="0.9" height="10.0" fill="{c["body_s"]}"/>')
    for pin, t in (("1", "G"), ("2", "D"), ("3", "S")):
        x, y = pad("Q1", pin); s.append(T(x - 2.3, y + 0.5, t, lab, c["text"], 700, "end", halo=c["board"]))
    s.append(T(38.4, 28.3, "tab right, print faces K1", lab * 0.9, c["muted"], 500, "middle", halo=c["board"]))
    # jumper on JP_NGND1
    (jx1, jy1), (jx2, jy2) = pad("JP_NGND1", "1"), pad("JP_NGND1", "2")
    s.append(f'<rect x="{jx1 - 1.1}" y="{jy1 - 0.9}" width="2.2" height="{jy2 - jy1 + 1.8}" rx="0.4" fill="{c["changed"]}" opacity="0.85"/>')

    # --- pads
    for ref, pins in PADS.items():
        ghost = ref in NOT_FITTED
        for pin, (x, y, d, net) in pins.items():
            col = c["ghost"] if ghost else c["pad"]
            r = max(0.85, d / 2 + 0.45)
            if pin == "1":
                s.append(f'<rect x="{x - r}" y="{y - r}" width="{2 * r}" height="{2 * r}" fill="{col}"/>')
            else:
                s.append(f'<circle cx="{x}" cy="{y}" r="{r}" fill="{col}"/>')
            s.append(f'<circle cx="{x}" cy="{y}" r="{d / 2:.3f}" fill="{c["bg"]}"/>')

    # --- the jumper leads to Basys 3 board A: a ring in the lead's colour round each pin that has one
    for ref, pin, pm, port, sig, what in LD.LEADS:
        x, y = pad(ref, pin)
        s.append(f'<circle cx="{x}" cy="{y}" r="1.25" fill="none" stroke="{c["text"]}" stroke-width="0.75"/>'
                 f'<circle cx="{x}" cy="{y}" r="1.25" fill="none" stroke="{LD.colour(sig)[1]}" stroke-width="0.5"/>')

    # --- wires on the copper side
    for name, a, b in WIRES:
        (x1, y1), (x2, y2) = pad(*a), pad(*b)
        s.append(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{c["wire"]}" stroke-width="0.45" stroke-dasharray="1.2 0.7"/>')
    labels.append(T(78.4, 89.8, "wire W1", lab, c["wire"], 700, "end", halo=c["board"]))
    labels.append(T(78.4, 91.5, "(copper side)", lab, c["wire"], 600, "end", halo=c["board"]))
    labels.append(T(123.3, 43.6, "W2", lab, c["wire"], 700, "middle", halo=c["board"]))

    # --- labels
    for ref in PARTS:
        if ref in ("K1", "F2") or not PARTS[ref]["label_x"]: continue
        col = c["changed"] if ref in AS_BUILT else c["text"]
        if ref in NOT_FITTED or ref in UNUSED: col = c["ghost"]
        txt = f"{ref} {value(ref)}".strip()
        if ref in NOT_FITTED: txt = f"{ref} not fitted"
        if ref == "JP_NGND1": txt = "JP_NGND1 jumper ON"
        if ref == "J_PMOD_BOT1": txt = "J_PMOD_BOT1 → JA7-12"
        if ref == "J_PMOD_TOP1": txt = "J_PMOD_TOP1 → JA1-6"
        if ref == "Q1": txt = "Q1 IRLZ44N"
        lbl(ref, txt, col)
    # connector pin names
    pin_names = {("J_AC_IN1", "1"): "L", ("J_AC_IN1", "2"): "N", ("J_LOAD1", "1"): "L out", ("J_LOAD1", "2"): "N",
                 ("J_EXT_DC1", "1"): "+5 V", ("J_EXT_DC1", "2"): "GND", ("SCT013_L1", "1"): "white", ("SCT013_L1", "2"): "red",
                 ("SCT013_N1", "1"): "red", ("SCT013_N1", "2"): "white"}          # CT lead colours, as wired
    for (ref, pin), t in pin_names.items():
        x, y = pad(ref, pin)
        dx, dy, a = {"J_AC_IN1": (0, 4.6, "middle"), "J_LOAD1": (4.1, -1.4 if pin == "1" else 0.5, "start"),
                     "J_EXT_DC1": (4.1, 0.5, "start"), "SCT013_L1": (0, -4.3, "middle"), "SCT013_N1": (0, -4.3, "middle")}[ref]
        labels.append(T(x + dx, y + dy, t, lab * 0.95, c["red_wire"] if t == "red" else c["muted"], 700 if t in ("red", "white") else 600, a, halo=c["board"]))
    teensy = {("J_TNSY_R2", "1"): "VIN", ("J_TNSY_R2", "2"): "GND", ("J_TNSY_R2", "3"): "3.3V",
              ("J_TNSY_R2", "11"): TEENSY_ADC["SIG_IB"], ("J_TNSY_R2", "12"): TEENSY_ADC["SIG_IA"],
              ("J_TNSY_R2", "13"): TEENSY_ADC["SIG_V"], ("J_TNSY_L2", "1"): "GND", ("J_TNSY_L2", "2"): "0 RX1",
              ("J_TNSY_L2", "3"): "1 TX1"}
    for (ref, pin), t in teensy.items():                  # pin names inside the module outline
        x, y = pad(ref, pin)
        right = ref == "J_TNSY_R2"
        size = lab * (0.75 if t in TEENSY_ADC.values() else 0.95)    # the analog-pin names span the module's width
        labels.append(T(x + (1.9 if right else -1.9), y + 0.5, t, size, c["mod"], 600, "start" if right else "end"))
    for i in range(1, 7):
        x, y = pad("J_PMOD_TOP1", str(i)); labels.append(T(x + 2.0, y + 0.5, f"JA{i}", lab * 0.95, c["mod"], 600, "start", halo=c["board"]))
        x, y = pad("J_PMOD_BOT1", str(i)); labels.append(T(x, y - 2.0, str(i + 6), lab * 0.85, c["mod"], 600, "middle", halo=c["board"]))
    for ref, (x, y, rot, a) in {"J_TNSY_R2": (80.0, 56.2, 0, "middle"), "J_TNSY_L2": (95.25, 56.2, 0, "middle"),
                                "HW_122_R1": (126.6, 39.5, -90, "middle"), "HW_122_L1": (125.85, 49.9, 0, "middle"),
                                "J_ESP_J3": (99.75, 3.9, 0, "middle"), "J_ESP_J2": (99.75, 29.8, 0, "middle"),
                                "J_LORA_L1": (100.0, 40.6, 0, "start"), "J_LORA_R1": (110.4, 66.9, 0, "middle")}.items():
        col = c["mod"]
        labels.append(T(x, y, ref, lab * ({"HW_122_R1": 0.9, "HW_122_L1": 0.8}.get(ref, 1)), col, 600, a, rot, halo=c["board"]))

    s += labels
    return "".join(s)


# Numbered badges just outside the board edge, next to each off-board connector (board mm), and how the leader runs to
# its box: "v" leaves vertically (through a gutter below the board if the box is not straight below), "h" horizontally.
BADGES = {
    "screen": {"6": (12.0, -3.0, "v"), "3b": (44.6, -3.0, "v"), "5": (-2.6, 63.5, "v"), "7": (5.7, 102.9, "v"),
               "4": (37.1, 102.9, "v"), "3a": (112.0, 102.9, "v"), "1": (99.75, -3.0, "v")},
    "print": {"6": (-2.4, 6.6, "h"), "5": (-2.4, 63.5, "h"), "7": (-2.4, 86.0, "h"), "3b": (44.6, -2.6, "h"),
              "3a": (132.0, 83.2, "h"), "4": (37.1, 102.6, "v"), "1": (132.0, 19.0, "h")},
}


# ------------------------------------------------------------------ callouts

SW = {r[0]: LD.colour(r[6])[1] for r in LD.trace()}      # PCB pin -> its lead's colour


def callouts():
    # radio and strobe pins come from make_wiring's lists, which check() tests against the two demo XDCs
    b_by_port = {port: (pm, fp) for port, pm, fp in RADIO_B}
    so, si = STROBE
    return {
        "1": ("Radio link (the exception): Basys 3 board A Pmod JB → the ESP32 dock → the docked Ra-02", [
            ("table", [("", "Basys pin (ball)", "Lands on", "Ra-02")]
             + [(LD.colour(r[6])[1], f"{r[1]} ({r[2]})", r[0], r[5]) for r in LD.trace() if r[4]]),
            "Every other lead lands on the Pmod headers (3a, 3b). The radio leads land on the dock because no Pmod "
            "pin on this PCB carries a radio net (JA9/JA10 carry the FPGA UART through R_JA17/R_JA18). JB5/JB11 GND "
            "and JB6/JB12 3.3 V: not wired.",
            "The Ra-02 sits in J_LORA_L1 / J_LORA_R1 and runs from the HW-122's 3.3 V (5 V adapter on); its ground is "
            "the PCB's. Full map: basys_pcb_map_*.png.",
            "Board B (no PCB): its Ra-02 wired to its own Pmod JA: "
            + ", ".join(f"{RA_NAME[p]} {pm}" for p, pm, fp in RADIO_B) + ", GND JA5, 3.3 V JA6."]),
        "2": ("Fault-detect wire between the boards (off the PCB)", [
            f"Board A {so[1]} ({so[2]}, {so[0]}) → board A {si[1]} AND board B {si[1]} ({si[2]}, {si[0]}); a breadboard row works.",
            "Common ground: board A JC5 → board B JC5.",
            "Both Basys 3 boards on the laptop USB (power, JTAG, UART)."]),
        "3a": ("PCB → board A Pmod JA, pins 1-6 (J_PMOD_TOP1)", [
            ("sw", SW["J_PMOD_TOP1.3"], "pin 3 → JA3 (J2): Teensy TX1 via R_JA13 → teensy_rx"),
            ("sw", SW["J_PMOD_TOP1.5"], "pin 5 → JA5: GND"),
            "pin 1 (square), JA1 (J1): Teensy RX1 via R_JA11, unused: no lead",
            "pins 2, 4, 6 (JA2, JA4, JA6 3.3 V): not connected: no lead"]),
        "3b": ("PCB → board A Pmod JA, pins 7-12 (J_PMOD_BOT1)", [
            ("sw", SW["J_PMOD_BOT1.2"], "pin 2 → JA8 (K2): relay_en → R_JA16 → R_G1 → Q1 gate"),
            ("sw", SW["J_PMOD_BOT1.5"], "pin 5 → JA11: GND"),
            "pins 3, 4 (JA9, JA10): to the ESP32 dock's UART via R_JA17 / R_JA18, unused: no lead",
            "pins 1, 6 (JA7, JA12 3.3 V): not connected: no lead"]),
        "4": ("Current transformers → SCT013_L1 / SCT013_N1", [
            "Line CT (on the load board's line wire) → SCT013_L1; neutral CT → SCT013_N1.",
            "SCT013_L1: white lead → pin 1 (square, CT_L_RAW), red lead → pin 2 (VBIAS).",
            "SCT013_N1: red lead → pin 1 (square, CT_N_RAW), white lead → pin 2 (VBIAS). The two red leads sit side by side.",
            "Leads straight into the screw terminals: no 3.5 mm jack.",
            "Load wire 3 turns through each CT, same direction."]),
        "5": ("Relay contacts → load board (J_LOAD1)", [
            "pin 1 (square) L out = K1 NO → strip way 1 (L_IN), red wire",
            "pin 2 N → strip way 2 (N_IN), black wire",
            "K1 COM = line after fuse F2; K1 NC is not routed."]),
        "6": ("12 V AC from the transformer → J_AC_IN1", [
            "pin 1 (square) L → fuse F2 (T2.5 A) → K1 COM",
            "pin 2 N → N_IN, J_LOAD1 pin 2; JP_NGND1 ties N to GND",
            "Isolated 230 V → 12 V AC transformer only, never mains. Socket OFF while wiring."]),
        "7": ("5 V DC adapter → J_EXT_DC1", [
            "pin 1 (square) +5 V → D2 → D3 → +5V_IN; pin 2 GND",
            "The PCB's only supply: Teensy VIN (via D_TNSY2), relay coil (via D4), HW-122.",
            "No laptop USB on the Teensy: its VUSB pad is not cut."]),
    }


LEGEND = [
    "View from the PARTS side: the mirror of the copper render in hardware/pcb/. J_AC_IN1 is at the top left; the Teensy's USB end faces the bottom edge.",
    "Square pad = pin 1. Diode band = cathode (pin 2). Round blue = electrolytic, + = its positive (pin 1); yellow = ceramic / film capacitor (non-polar).",
    "Orange = built differently from the netlist (list: hardware/README.md, As built): R_VDIV1 150k, C_VFILT1 20 nF, C_BIAS4 470 µF (+ to VBIAS), R_GPD1 1k.",
    "Grey = not fitted or unused. Pink dashed = insulated wire on the copper side.",
    "Coloured ring = a Dupont lead to Basys 3 board A, in its signal colour (the same colours as the 3D renders and WIRING.md).",
    "No ZMPT101B: the netlist has no footprint for it; the voltage is sensed by R_VDIV1 / R_VDIV2.",
]


def badge(x, y, n, c, r):
    t = n[0]
    s = f'<circle cx="{x:.2f}" cy="{y:.2f}" r="{r:.2f}" fill="{c["badge"]}" stroke="{c["card"]}" stroke-width="{r * 0.18:.2f}"/>'
    return s + T(x, y + r * 0.38, t, r * 1.15, c["badge_t"], 700, "middle")


def swatch(x, y, col, c, fs):
    """a lead-colour swatch on a text line (baseline y)"""
    return (f'<rect x="{x:.2f}" y="{y - fs * 0.78:.2f}" width="{fs * 1.15:.2f}" height="{fs * 0.82:.2f}" rx="{fs * 0.18:.2f}" '
            f'fill="{col}" stroke="{c["muted"]}" stroke-width="{fs * 0.07:.2f}"/>')


def callout_box(x, y, w, key, c, fs, title=None):
    """A numbered connection box. Returns (svg, height)."""
    head, body = callouts()[key] if title is None else (title, [])
    pad_ = fs * 0.7; lh = fs * 1.36; inner = w - 2 * pad_ - fs * 1.9
    s, yy = [], y + pad_ + fs
    s.append(badge(x + pad_ + fs * 0.75, yy - fs * 0.36, key, c, fs * 0.78))
    for ln in wrap(head, fs * 1.05, inner, 650):
        s.append(T(x + pad_ + fs * 1.9, yy, ln, fs * 1.05, c["text"], 650)); yy += lh * 1.05
    yy += fs * 0.15
    for item in body:
        if isinstance(item, tuple) and item[0] == "table":
            rows = item[1]
            swc = rows[0][0] == ""                                   # a leading swatch column (lead colours)
            cells = [r[1:] if swc else r for r in rows]
            n = len(cells[0])
            cols = [max(width(r[i], fs, 600 if j == 0 else 400) for j, r in enumerate(cells)) + fs * 1.2 for i in range(n)]
            for j, (r, cr) in enumerate(zip(rows, cells)):
                cx = x + pad_ + fs * 1.9
                if swc:
                    if j: s.append(swatch(cx, yy, r[0], c, fs))
                    cx += fs * 1.6
                for i, cell in enumerate(cr):
                    s.append(T(cx, yy, cell, fs, c["muted"] if j == 0 else c["text"], 600 if (j == 0 or i == 0) else 400)); cx += cols[i]
                yy += lh
            continue
        if isinstance(item, tuple) and item[0] == "sw":
            for i, ln in enumerate(wrap(item[2], fs, inner - fs * 1.6)):
                if i == 0: s.append(swatch(x + pad_ + fs * 1.9, yy, item[1], c, fs))
                s.append(T(x + pad_ + fs * 3.5, yy, ln, fs, c["text"])); yy += lh
            continue
        for ln in wrap(item, fs, inner):
            s.append(T(x + pad_ + fs * 1.9, yy, ln, fs, c["text"])); yy += lh
    h = yy - y - lh + pad_ * 1.6
    rect = f'<rect x="{x:.2f}" y="{y:.2f}" width="{w:.2f}" height="{h:.2f}" rx="{fs * 0.6:.2f}" fill="{c["panel"]}" stroke="{c["border"]}" stroke-width="{fs * 0.08:.2f}"/>'
    return rect + "".join(s), h


def text_box(x, y, w, title, lines, c, fs):
    pad_ = fs * 0.7; lh = fs * 1.36; s = []; yy = y + pad_ + fs
    s.append(T(x + pad_, yy, title, fs * 1.05, c["text"], 650)); yy += lh * 1.1
    for item in lines:
        for i, ln in enumerate(wrap(item, fs, w - 2 * pad_ - fs * 0.9)):
            if i == 0: s.append(T(x + pad_, yy, "•", fs, c["muted"]))
            s.append(T(x + pad_ + fs * 0.9, yy, ln, fs, c["text"])); yy += lh
        yy += fs * 0.2
    h = yy - y - lh + pad_ * 1.4
    return (f'<rect x="{x:.2f}" y="{y:.2f}" width="{w:.2f}" height="{h:.2f}" rx="{fs * 0.6:.2f}" fill="{c["panel"]}" '
            f'stroke="{c["border"]}" stroke-width="{fs * 0.08:.2f}"/>' + "".join(s)), h


def leader(p, box, route, gutter, step, c, w):
    """Leader line from badge point p to box (x, y, w, h): straight if possible, else one dog-leg through a gutter."""
    x, y, bw, bh = box
    if route == "v":
        ty = y if p[1] < y else y + bh
        if x + step <= p[0] <= x + bw - step: pts = [p, (p[0], ty)]
        else:
            tx = x + 2.5 * step if p[0] < x else x + bw - 2.5 * step
            pts = [p, (p[0], gutter), (tx, gutter), (tx, ty)]
    else:
        tx = x if p[0] < x else x + bw
        ty = min(max(p[1], y + 1.5 * step), y + bh - 1.5 * step)
        gx = tx - step if p[0] < x else tx + step
        pts = [p, (tx, ty)] if abs(ty - p[1]) < 1e-6 else [p, (gx, p[1]), (gx, ty), (tx, ty)]
    pl = " ".join(f"{a:.2f},{b:.2f}" for a, b in pts)
    return (f'<polyline points="{pl}" fill="none" stroke="{c["badge"]}" stroke-width="{w:.2f}" stroke-linejoin="round"/>'
            f'<circle cx="{pts[-1][0]:.2f}" cy="{pts[-1][1]:.2f}" r="{w * 1.8:.2f}" fill="{c["badge"]}"/>')


# ------------------------------------------------------------------ layouts

LAST = {}


def thumbnail(png, out, zoom=2.5, width=720, *, theme="dark"):
    """Crop the assembly sheet to the board and add a rounded frame."""
    o, m = LAST, 36
    box = [round(v * zoom) for v in (o["OX"] - m, o["OY"] - m, o["OX"] + BW * o["S"] + m, o["OY"] + BH * o["S"] + m)]
    im = Image.open(png).convert("RGBA").convert("RGB").crop(box)
    im = im.resize((width, round(im.height * width / im.width)), Image.LANCZOS)
    frame = Image.new("RGBA", im.size, (0, 0, 0, 0)); d = ImageDraw.Draw(frame)
    mask = Image.new("L", im.size, 0); ImageDraw.Draw(mask).rounded_rectangle([0, 0, im.width - 1, im.height - 1], 14, fill=255)
    frame.paste(im, (0, 0), mask)
    border = "#6e7681" if theme == "dark" else THEMES[theme]["border"]
    d.rounded_rectangle([0, 0, im.width - 1, im.height - 1], 14, outline=border, width=2)
    frame.save(out, optimize=True)


def screen_thumbnail(theme):
    png = os.path.join(OUT, f"assembly_parts_side_{theme}.png")
    suffix = "_light" if theme == "light" else ""
    out = os.path.join(OUT, f"assembly_parts_side_thumb{suffix}.png")
    thumbnail(png, out, theme=theme)
    print("wrote", out)


def sheet(theme, layout):
    c = palette(theme)
    if layout == "screen":
        W, S, OX, OY, fs = 1000.0, 7.0, 45.0, 0.0, 12.6     # canvas width, px per mm, board origin, callout font
        unit = ""
    else:
        # A4 landscape as PDF tools write it, 842 x 595 pt; the viewBox is the same page in mm, so 1 unit = 1 mm exactly
        W, S, OX, OY, fs = 842 * MM_PER_PT, 1.0, 83.5, 0.0, 2.4
        unit = "pt"
    body = []; boxes = {}
    if layout == "screen":
        y = 20.0
        body.append(T(24, y + 16, "Metering PCB: assembly and wiring, parts side", c, 20, 650) if False else
                    T(24, y + 16, "Metering PCB (board A): assembly and wiring, seen from the parts side", 20, c["text"], 650))
        body.append(T(24, y + 38, "Every pad from the drill file; parts and nets from the netlist; as-built values in orange. "
                      "Off-board connections numbered in the order to make them.", 12.6, c["muted"]))
        top = y + 58
        b6, h6 = callout_box(20, top, 300, "6", c, fs); b3b, h3b = callout_box(330, top, 330, "3b", c, fs)
        b1, h1 = callout_box(670, top, 310, "1", c, fs * 0.95)
        body += [b6, b3b, b1]
        boxes["6"] = (20, top, 300, h6); boxes["3b"] = (330, top, 330, h3b); boxes["1"] = (670, top, 310, h1)
        OY = top + max(h6, h3b, h1) + 34
        by = OY + BH * S + 54
        xs = [(12, 223, "5"), (245, 235, "7"), (490, 250, "4"), (750, 230, "3a")]
        hs = []
        for x, w, k in xs:
            b, h = callout_box(x, by, w, k, c, fs); body.append(b); boxes[k] = (x, by, w, h); hs.append(h)
        y2 = by + max(hs) + 16
        lg, hl = text_box(12, y2, 568, "How to read this sheet", LEGEND, c, fs * 0.95)
        b2, h2 = callout_box(590, y2, 390, "2", c, fs)
        body += [lg, b2]
        H = y2 + max(hl, h2) + 46
        body.append(T(24, H - 20, "Generated by docs/assets/src/make_assembly.py. Printable 1:1 version: "
                      "assembly_parts_side_print.pdf (A4).", 11.5, c["muted"]))
    else:
        H = 595 * MM_PER_PT
        body.append(T(10, 12, "Metering PCB (board A): assembly and wiring, seen from the parts side", 4.6, c["text"], 650))
        body.append(T(10, 17.2, "Board drawn 1:1 (130 × 100 mm). Every pad from the drill file; parts and nets from the "
                      "netlist; as-built values in orange. Off-board connections numbered in the order to make them.", 2.3, c["muted"]))
        OY = 26.0
        lx, lw, rx, rw = 8.0, 71.0, 218.0, 71.0
        b6, h6 = callout_box(lx, OY, lw, "6", c, fs); boxes["6"] = (lx, OY, lw, h6)
        b5, h5 = callout_box(lx, OY + h6 + 4, lw, "5", c, fs); boxes["5"] = (lx, OY + h6 + 4, lw, h5)
        b7, h7 = callout_box(lx, OY + h6 + h5 + 8, lw, "7", c, fs); boxes["7"] = (lx, OY + h6 + h5 + 8, lw, h7)
        b3b, h3b = callout_box(rx, OY, rw, "3b", c, fs); boxes["3b"] = (rx, OY, rw, h3b)
        b3a, h3a = callout_box(rx, OY + h3b + 4, rw, "3a", c, fs); boxes["3a"] = (rx, OY + h3b + 4, rw, h3a)
        body += [b6, b5, b7, b3b, b3a]
        by = OY + BH + 5
        b4, h4 = callout_box(OX - 2, by, 70, "4", c, fs); boxes["4"] = (OX - 2, by, 70, h4)
        b1, h1 = callout_box(rx, OY + h3b + h3a + 8, rw, "1", c, fs * 0.92); boxes["1"] = (rx, OY + h3b + h3a + 8, rw, h1)
        b2, h2 = callout_box(OX + 72, by, 62, "2", c, fs)
        lg, hl = text_box(lx, max(OY + h6 + h5 + h7 + 12, by), lw, "How to read this sheet", LEGEND, c, fs * 0.92)
        body += [b4, b1, b2, lg]
        LAST["print_bottoms"] = (OY + h3b + h3a + 8 + h1, max(OY + h6 + h5 + h7 + 12, by) + hl)
        # scale bar: exactly 100 mm
        sy = 203.0; sx = 98.0
        body.append(f'<line x1="{sx}" y1="{sy}" x2="{sx + 100}" y2="{sy}" stroke="{c["text"]}" stroke-width="0.35"/>'
                    f'<line x1="{sx}" y1="{sy - 1.6}" x2="{sx}" y2="{sy + 1.6}" stroke="{c["text"]}" stroke-width="0.35"/>'
                    f'<line x1="{sx + 100}" y1="{sy - 1.6}" x2="{sx + 100}" y2="{sy + 1.6}" stroke="{c["text"]}" stroke-width="0.35"/>')
        body.append(T(sx + 50, sy - 1.4, "Print at 100 % (actual size). Check: this line = 100 mm; the board outline = 130 × 100 mm.", 2.3, c["text"], 600, "middle"))
        body.append(T(289, 206.5, "Generated by docs/assets/src/make_assembly.py", 1.9, c["muted"], 400, "end"))
    # board group
    body.append(f'<g transform="translate({OX} {OY}) scale({S})">{board_svg(c, LAB)}</g>')
    # board size note (screen)
    if layout == "screen":
        body.append(T(OX + BW * S, OY - 8, f"{BW:.0f} × {BH:.0f} mm (outline Gerber)", 11.5, c["muted"], 500, "end"))
    # badges + leaders
    r = fs * 0.78
    gutter = OY + BH * S + (40 if layout == "screen" else 3.6)
    step = 8 if layout == "screen" else 2.0
    for k, (bxm, bym, route) in BADGES[layout].items():
        bx, byy = OX + bxm * S, OY + bym * S
        body.append(leader((bx, byy), boxes[k], route, gutter, step, c, fs * 0.11))
        body.append(badge(bx, byy, k, c, r))
    size = (f'width="{W}" height="{H}"' if not unit else f'width="{W / MM_PER_PT:.0f}pt" height="{H / MM_PER_PT:.0f}pt"')
    LAST.update(OX=OX, OY=OY, S=S)
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" {size} viewBox="0 0 {W:.4f} {H:.4f}">'
           f'<rect x="0" y="0" width="{W}" height="{H}" rx="{0 if unit else 14}" fill="{c["card"]}" '
           f'stroke="{c["border"] if not unit else "none"}"/>{"".join(body)}</svg>')
    return svg


REF_TOKEN = re.compile(r"^(?:[RCDJ]_\w+|JP_\w+|HW_\w+|SCT013_\w+|[CDQKFW]\d+)$")


def check_board_refs():
    """Every netlist reference must be written on the board itself as a whole word, and every reference-shaped word on
    the board must be a netlist part (the copper-side wires W1, W2 are the only extras)."""
    texts = re.findall(r"<text[^>]*>([^<]*)</text>", board_svg(palette("light")))
    words = {w for t in texts for w in re.split(r"[\s:,()/→]+", html.unescape(t)) if w}
    missing = sorted(set(PARTS) - words)
    extra = sorted(w for w in words if REF_TOKEN.match(w) and w not in PARTS)
    if missing: sys.exit(f"netlist parts not labelled on the board: {missing}")
    if extra != [w for w, _, _ in WIRES]: sys.exit(f"references on the board that are not netlist parts: {extra}")
    return len(PARTS), extra


def placement(theme="light", S=8.0, m=10.0):
    """The board alone (as built, parts side) with a title: hardware/pcb/parts_placement.png."""
    c = palette(theme); W, H = BW * S + 2 * m, BH * S + 2 * m + 46
    body = (T(m, 22, "Metering PCB: parts placement as built, seen from the parts side (130 × 100 mm)", 16, c["text"], 650)
            + T(m, 40, "Square pad = pin 1; diode band = cathode; + = electrolytic positive; orange = built differently from the "
                "netlist; grey = not fitted or unused. Full sheet with the wiring: hardware/wiring/WIRING.md", 11, c["muted"])
            + f'<g transform="translate({m} {m + 46}) scale({S})">{board_svg(c, LAB)}</g>')
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">'
            f'<rect x="0" y="0" width="{W}" height="{H}" fill="{c["card"]}"/>{body}</svg>')


def main():
    if set(ELEC_D) != ELECTROLYTIC: sys.exit("electrolytic set differs")
    n_holes = check_drill(); n_nets = check_copper(); check_wiring_pins(); check_pmod(); check_teensy_adc(); n_refs, extra = check_board_refs()
    n_sols, n_geo = check_placement(); pad_err, offsets = check_pads_vs_copper()
    os.makedirs(OUT, exist_ok=True); os.makedirs(SVG, exist_ok=True)
    for theme in ("dark", "light"):
        src = sheet(theme, "screen"); check_stale(src, f"screen {theme}")
        p = os.path.join(SVG, f"assembly_parts_side_{theme}.svg"); open(p, "w").write(src)
        png = os.path.join(OUT, f"assembly_parts_side_{theme}.png")
        subprocess.run(["rsvg-convert", "-z", "2.5", "-o", png, p], check=True); print("wrote", png)
        screen_thumbnail(theme)
    src = sheet("light", "print"); check_stale(src, "print")
    p = os.path.join(SVG, "assembly_parts_side_print.svg"); open(p, "w").write(src)
    pdf = os.path.join(OUT, "assembly_parts_side_print.pdf")
    subprocess.run(["rsvg-convert", "-f", "pdf", "-d", "72", "-p", "72", "-o", pdf, p], check=True); print("wrote", pdf)   # 72 dpi: 1 mm = 72/25.4 pt
    src = placement(); check_stale(src, "placement")
    p = os.path.join(SVG, "parts_placement.svg"); open(p, "w").write(src)
    png = os.path.join(ROOT, "hardware/pcb/parts_placement.png")
    subprocess.run(["rsvg-convert", "-z", "2", "-o", png, p], check=True); print("wrote", png)
    print(f"checks: {len(PINS)} pads = {n_holes} drill holes; largest drawn-pad error to its drill hole {pad_err:.4f} mm; "
          f"every drawn pad centre inside its copper pad; copper pads flashed off their hole on purpose: {offsets}; "
          f"{n_nets} nets match the copper except {sorted(EXPECTED_GAPS)}; geometry alone places {n_geo} of {len(PADS)} parts "
          f"({n_sols} solutions, differing only in {[sorted(g) for g in SAME_NETS]}) and the table is one of them; "
          f"{n_refs} of {len(PARTS)} netlist parts labelled on the board, extra references {extra}; no stale value; "
          "FPGA pins match the XDCs")


if __name__ == "__main__":
    if sys.argv[1:] == ["thumbnail-light"]:
        sheet("light", "screen")
        screen_thumbnail("light")
    else:
        main()
