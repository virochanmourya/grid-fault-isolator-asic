"""3D model of the metering PCB (board A): KiCad board, STEP / GLB / STL, renders, annotated image, turntable and the
interactive viewer. Everything is generated from the same verified data as the assembly drawing (make_assembly.py):
pad positions from the drill and copper files, part-to-pad map (data/pcb_pins.csv), the as-built values (AS_BUILT).

    python3 docs/assets/src/make_pcb3d.py build       board + STEP / GLB / STL        (needs the KiCad 10 Flatpak)
    python3 docs/assets/src/make_pcb3d.py render      stills (hero, top, close-up, annotated)
    python3 docs/assets/src/make_pcb3d.py turntable   GIF (docs/assets) + MP4 (.notes/, not committed)
    python3 docs/assets/src/make_pcb3d.py viewer      docs/pcb3d/index.html (the GLB is made by make_pcb3d_blender.py)
    python3 docs/assets/src/make_pcb3d.py check       overlay on the parts-side drawing, bands, labels, collisions
    python3 docs/assets/src/make_pcb3d.py all

KiCad runs in its Flatpak (org.kicad.KiCad, 10.x): pcbnew Python for the board (pcb3d/build_board.py), kicad-cli for
the exports and the ray-traced renders. Library 3D models are referenced, not copied (${KICAD10_3DMODEL_DIR}); the
models the library has no match for are written by pcb3d/models.py into hardware/3d/models/.
"""
import json, math, os, re, shutil, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "pcb3d"))
import make_assembly as A                     # noqa: E402  (the verified board data; its checks run on import)
import models as M                            # noqa: E402
import leads as LD                            # noqa: E402  (board A's jumper leads to the Basys, their colours)

ROOT = A.ROOT
OUT3D = os.path.join(ROOT, "hardware/3d")
MODELS = os.path.join(OUT3D, "models")
BUILD = os.path.join(ROOT, ".notes/pcb3d/build")
ASSETS = os.path.join(ROOT, "docs/assets")
VIEWER = os.path.join(ROOT, "docs/pcb3d")
PCB = os.path.join(OUT3D, "pcb.kicad_pcb")
LIB = "${KICAD10_3DMODEL_DIR}"
PRJ = "${KIPRJMOD}/models"
BW, BH = A.BW, A.BH
PADS, PARTS = A.PADS, A.PARTS

# ------------------------------------------------------------------ what each part is (parts table: .notes/pcb3d_parts.md)
# 'assumed' = not confirmed by the brief, the repository or the datasheets: drawn as the most typical part.
ELEC = {   # ref: (rating, can diameter x height, library model)
    "C1": ("16 V (assumed)", "6.3 × 11 mm", "CP_Radial_D6.3mm_P2.50mm"),
    "C6": ("16 V (assumed)", "6.3 × 11 mm", "CP_Radial_D6.3mm_P2.50mm"),
    "C_ESP1": ("16 V (assumed)", "5 × 11 mm", "CP_Radial_D5.0mm_P2.50mm"),
    "C_BIAS4": ("6.3 V (assumed)", "6.3 × 11 mm", "CP_Radial_D6.3mm_P2.50mm"),
}
CERAMIC = {  # ref: (type text, library model)
    "C_BIAS3": ("ceramic capacitor, 50 V (rating assumed)", "C_Disc_D5.0mm_W2.5mm_P2.50mm"),
    "C_REL_DEC3": ("ceramic capacitor, 50 V (rating assumed)", "C_Disc_D5.0mm_W2.5mm_P2.50mm"),
    "C_VFILT1": ("ceramic disc capacitor (type assumed), 50 V (assumed)", "C_Disc_D3.8mm_W2.6mm_P2.50mm"),
    "C_LFILT1": ("ceramic disc capacitor (type assumed), 50 V (assumed)", "C_Disc_D3.8mm_W2.6mm_P2.50mm"),
    "C_NFILT1": ("ceramic disc capacitor (type assumed), 50 V (assumed)", "C_Disc_D3.8mm_W2.6mm_P2.50mm"),
}
TERMINAL_ROLE = {"J_AC_IN1": "12 V AC in: pin 1 L, pin 2 N", "J_LOAD1": "to the load board: pin 1 L out (K1 NO), pin 2 N",
                 "J_EXT_DC1": "5 V adapter: pin 1 +5 V, pin 2 GND", "SCT013_L1": "line CT: white on pin 1, red on pin 2",
                 "SCT013_N1": "neutral CT: red on pin 1, white on pin 2"}
HEADER = {   # ref: (male?, description)
    "J_TNSY_L2": (False, "1×14 female header: Teensy 4.0 dock (left row)"),
    "J_TNSY_R2": (False, "1×14 female header: Teensy 4.0 dock (right row): VIN (power), GND, 3.3 V; pin 14 (A0): V "
                         "sense, pin 15 (A1): I line, pin 16 (A2): I neutral"),
    "HW_122_L1": (False, "1×2 female header (female assumed): HW-122 dock, input"),
    "HW_122_R1": (False, "1×2 female header (female assumed): HW-122 dock, output"),
    "J_LORA_L1": (False, "1×8 female header: LoRa dock, the Ra-02 breakout docked in it (its left pin row)"),
    "J_LORA_R1": (False, "1×8 female header: LoRa dock, the Ra-02 breakout docked in it (its right pin row)"),
    "J_ESP_J2": (False, "1×15 female header: ESP32 dock (no ESP32 fitted); exception leads from Basys 3 board A's Pmod "
                        "JB (RST, DIO0): no Pmod header pin on the PCB carries a radio net; its tracks run to the Ra-02"),
    "J_ESP_J3": (False, "1×15 female header: ESP32 dock (no ESP32 fitted); exception leads from Basys 3 board A's Pmod "
                        "JB (NSS, MOSI, SCK, MISO): no Pmod header pin on the PCB carries a radio net; its tracks run to "
                        "the Ra-02"),
    "J_PMOD_TOP1": (False, "1×6 female header: Pmod JA1-6 of Basys 3 board A (male jumper leads: JA3, JA5)"),
    "J_PMOD_BOT1": (False, "1×6 female header: Pmod JA7-12 of Basys 3 board A (male jumper leads: JA8, JA11)"),
    "J_ADC_IN1": (True, "1×6 male header (male assumed): probe header SIG_V (V sense), SIG_IA (I line), SIG_IB "
                        "(I neutral), GND"),
    "JP_NGND1": (True, "1×2 male header + jumper (ON): ties N to GND, 12 V tests only"),
}
LEGEND = [  # type key, legend text, colour (dark theme)
    ("electrolytic", "Electrolytic capacitor", "#79a8ff"),
    ("ceramic", "Ceramic capacitor", "#e3b341"),
    ("resistor", "Resistor", "#d2a8ff"),
    ("diode", "Diode", "#ff9bce"),
    ("fuse", "Fuse", "#ff7b72"),
    ("relay", "Relay", "#f0883e"),
    ("mosfet", "MOSFET", "#7ee787"),
    ("module", "Module", "#2fbfae"),
    ("connector", "Connector", "#c9d1d9"),
]
TYPE_COL = {k: c for k, _, c in LEGEND}
TYPE_NAME = {k: t for k, t, _ in LEGEND}


F2_TEXT = "T2.5 A time-lag fuse (5x20 mm) in a 6.3 A / 250 V-rated BLX-A holder"     # the owner's wording


def kind(ref):
    if ref.startswith("MOD_"): return "module"
    k = PARTS[ref]["netlist_part"]
    if k.startswith("R_"): return "resistor"
    if k.startswith("D1N5819"): return "diode"
    if k.startswith("C_"): return "electrolytic" if ref in A.ELECTROLYTIC else "ceramic"
    if k.startswith("4628"): return "fuse"
    if k.startswith("SRD"): return "relay"
    if k.startswith("IRLZ44N"): return "mosfet"
    return "connector"


def value(ref):
    return "" if ref.startswith("MOD_") else A.value(ref)


def info(ref):
    """What the viewer hotspot and the annotated image say about a part: value, type, rating."""
    k = kind(ref)
    v = value(ref)
    st = "not fitted" if ref in A.NOT_FITTED else ("fitted, unused in the final build" if ref in A.UNUSED else "fitted")
    asb = " (as built)" if ref in A.AS_BUILT and ref not in A.NOT_FITTED else ""
    if ref in A.NOT_FITTED:
        t = "resistor" if k == "resistor" else "electrolytic capacitor"
        return dict(value="not fitted", type=t, rating="empty pads", status=st)
    if k == "resistor":
        bands = " ".join(M.bands_5(v))
        return dict(value=v.replace("k", " kΩ") if v.endswith("k") else v + " Ω", type="metal-film resistor (assumed), 1 %",
                    rating=f"0.25 W (assumed); bands {bands}", status=st, asb=asb)
    if k == "electrolytic":
        r, size, _ = ELEC[ref]
        pol = "+ to VBIAS (pin 1, square pad)" if ref == "C_BIAS4" else "+ = pin 1 (square pad)"
        return dict(value=v, type="aluminium electrolytic capacitor", rating=f"{r}; can {size}; {pol}", status=st, asb=asb)
    if k == "ceramic":
        t, _ = CERAMIC[ref]
        return dict(value=v, type=t.split(",")[0], rating=t.split(", ", 1)[1] + "; non-polar", status=st, asb=asb)
    if k == "diode":
        return dict(value="1N5819", type="Schottky diode", rating="40 V, 1 A, DO-41; band = cathode = pin 2", status=st)
    if k == "fuse":
        return dict(value="T2.5 A", type=F2_TEXT, rating="fuse 250 V, glass (glass assumed); holder Selittel BLX-A",
                    status=st)
    if k == "relay":
        return dict(value="LeOne SC5SDC", type="relay, SPDT sugar-cube",
                    rating="5 V DC coil; contacts 7 A 240 V AC, 10 A 125 V AC", status=st, asb=" (as built)")
    if k == "mosfet":
        return dict(value="IRLZ44N", type="N-channel MOSFET, TO-220", rating="55 V, 47 A; relay coil driver", status=st)
    if ref == "MOD_TEENSY":
        return dict(value="Teensy 4.0", type="module: sampling front end", rating="600 MHz Cortex-M7, 3.3 V I/O; docked", status="docked")
    if ref == "MOD_HW122":
        return dict(value="HW-122", type="module: 3.3 V regulator (AMS1117-3.3)",
                    rating="3.3 V out (+3V3_RF, through wire W2): feeds the docked Ra-02; docked", status="docked")
    if ref == "MOD_RA02":
        return dict(value="Ra-02 (SX1278)", type="module: LoRa / FSK radio, Ai-Thinker Ra-02 on a breakout",
                    rating="SX1278, 410-525 MHz (433 MHz used), SPI; 3.3 V from the HW-122; docked in J_LORA_L1 / "
                           "J_LORA_R1; spring antenna on its IPEX", status="docked")
    if ref in TERMINAL_ROLE:
        return dict(value="TE 282837-2", type="screw terminal, 2-pin, 5.08 mm", rating=f"13.5 A, 300 V AC; {TERMINAL_ROLE[ref]}", status=st)
    male, d = HEADER[ref]
    part, role = d.split(": ", 1)
    v = "jumper ON" if ref == "JP_NGND1" else part + (" (empty)" if ref in A.UNUSED else "")
    return dict(value=v, type="connector, " + part, rating=role, status=st)


def label_text(ref):
    """Reference + fitted value, as on the drawing (silkscreen, annotated image)."""
    if ref in A.NOT_FITTED: return f"{ref} not fitted"
    if ref == "JP_NGND1": return "JP_NGND1 jumper ON"
    if ref == "J_PMOD_BOT1": return "J_PMOD_BOT1 → JA7-12"
    if ref == "J_PMOD_TOP1": return "J_PMOD_TOP1 → JA1-6"
    if ref == "Q1": return "Q1 IRLZ44N"
    if ref == "K1": return "K1 LeOne SC5SDC"
    if ref == "F2": return "F2 T2.5 A"
    if ref == "MOD_TEENSY": return "Teensy 4.0"
    if ref == "MOD_HW122": return "HW-122 3.3 V"
    if ref == "MOD_RA02": return "Ra-02 (docked)"
    return f"{ref} {value(ref)}".strip()


# ------------------------------------------------------------------ Gerber: tracks and pad shapes (parts-side frame)

def gerber_copper():
    txt = open(A.GERBER + "bottom_copper.gbl").read()
    dec = int(re.search(r"%FSLAX\d(\d)Y", txt).group(1))
    aps, cur, pos, tracks, flashes = {}, None, (0, 0), [], []
    for raw in txt.replace("\n", "").split("*"):
        s = raw.strip("%")
        m = re.match(r"ADD(\d+)([CRO]),([\d.]+)(?:X([\d.]+))?", s)
        if m: aps[int(m.group(1))] = (m.group(2), float(m.group(3)), float(m.group(4) or m.group(3))); continue
        m = re.fullmatch(r"(?:G54)?D(\d\d+)", s)
        if m and int(m.group(1)) >= 10: cur = aps[int(m.group(1))]; continue
        m = re.fullmatch(r"(?:G0?1)?X(-?\d+)Y(-?\d+)D0([123])", s)
        if not m: continue
        x, y = int(m.group(1)) / 10 ** dec, int(m.group(2)) / 10 ** dec
        p = (round(BW - x, 4), round(BH - y, 4))                       # copper-side-up -> parts side (KiCad frame)
        if m.group(3) == "1":
            if cur[0] != "C": sys.exit("track drawn with a non-circular aperture")
            tracks.append((pos[0], pos[1], p[0], p[1], cur[1]))
        elif m.group(3) == "3":
            flashes.append((p[0], p[1]) + cur)
        pos = p
    return tracks, flashes


# ------------------------------------------------------------------ footprints

def rot_frame(o, d):
    """Footprint frame: origin o, local +x along d (parts-side, y down). Returns KiCad orientation (deg, CCW)."""
    a = math.degrees(math.atan2(d[1], d[0]))
    return round(-a, 6) % 360


def model(file, offset=(0, 0, 0), rot=(0, 0, 0)):
    return {"file": file, "offset": list(offset), "rot": list(rot)}


TEENSY_C = None
FLASH_OFF = []
MODULES = ["MOD_TEENSY", "MOD_HW122", "MOD_RA02"]


def footprint_specs(flashes):
    global TEENSY_C
    fl = {}
    for x, y, t, w, h in flashes:
        fl[(round(x, 2), round(y, 2))] = (t, w, h)

    def pad_shape(x, y):
        best = min(fl, key=lambda k: math.hypot(k[0] - x, k[1] - y))
        dist = math.hypot(best[0] - x, best[1] - y)
        if dist > 0.5: sys.exit(f"no copper flash at pad {x}, {y}")
        FLASH_OFF.append(dist)
        return fl[best] + ((round(best[0] - x, 4), round(best[1] - y, 4)),)     # some pads sit off-centre on their hole

    fps = []
    for ref in sorted(PARTS):
        pins = PADS[ref]
        k = kind(ref)
        if k == "relay":
            o = pins["COM"][:2]
            mid = ((pins["A1"][0] + pins["A2"][0]) / 2, (pins["A1"][1] + pins["A2"][1]) / 2)
            d = (mid[0] - o[0], mid[1] - o[1])
        else:
            o = pins["1"][:2]
            d = (pins["2"][0] - o[0], pins["2"][1] - o[1])
        orient = rot_frame(o, d)
        pitch = math.hypot(*d)
        pads = []
        for num, (x, y, hole, net) in pins.items():
            t, w, h, off = pad_shape(x, y)
            pads.append(dict(num=num, x=x, y=y, drill=hole, shape=t, w=w, h=h, net=net, off=off))
        mods = []
        nf = ref in A.NOT_FITTED
        if nf: pass
        elif k == "resistor":
            mods.append(model(f"{PRJ}/R_MF_DIN0207_{value(ref)}.step"))
        elif k == "diode":                                  # library model: band at its pin 1; here the cathode is pin 2
            mods.append(model(f"{LIB}/Diode_THT.3dshapes/D_DO-41_SOD81_P12.70mm_Horizontal.step", (round(pitch, 4), 0, 0), (0, 0, 180)))
        elif k == "electrolytic":
            mods.append(model(f"{LIB}/Capacitor_THT.3dshapes/{ELEC[ref][2]}.step", ((pitch - 2.5) / 2, 0, 0)))
        elif k == "ceramic":
            mods.append(model(f"{LIB}/Capacitor_THT.3dshapes/{CERAMIC[ref][1]}.step", ((pitch - 2.5) / 2, 0, 0)))
        elif k == "fuse":
            mods.append(model(f"{PRJ}/Fuseholder_BLX-A_5x20_open.step"))
        elif k == "relay":
            mods.append(model(f"{LIB}/Relay_THT.3dshapes/Relay_SPDT_SANYOU_SRD_Series_Form_C.step"))
        elif k == "mosfet":
            mods.append(model(f"{LIB}/Package_TO_SOT_THT.3dshapes/TO-220-3_Vertical.step"))
        elif ref in TERMINAL_ROLE:
            mods.append(model(f"{LIB}/TerminalBlock_Phoenix.3dshapes/TerminalBlock_Phoenix_MKDS-1,5-2-5.08_1x02_P5.08mm_Horizontal.step"))
        else:
            male, _ = HEADER[ref]
            n = len(pins)
            lib = (f"{LIB}/Connector_PinHeader_2.54mm.3dshapes/PinHeader_1x{n:02d}_P2.54mm_Vertical.step" if male else
                   f"{LIB}/Connector_PinSocket_2.54mm.3dshapes/PinSocket_1x{n:02d}_P2.54mm_Vertical.step")
            mods.append(model(lib, rot=(0, 0, HEADER_ROT)))
            if ref == "JP_NGND1":
                mods.append(model(f"{PRJ}/Jumper_Shunt_2.54mm.step"))
        i = info(ref)
        fps.append(dict(ref=ref, value=label_text(ref).split(" ", 1)[1] if " " in label_text(ref) else "", pos=list(o),
                        orient=orient, pads=pads, models=mods, dnp=nf,
                        description=f"{i['type']}; {i['rating']}"))

    # docked modules and the copper-side wires: board-only footprints without pads
    xs = [p[0] for r in ("J_TNSY_L2", "J_TNSY_R2") for p in PADS[r].values()]
    ys = [p[1] for r in ("J_TNSY_L2", "J_TNSY_R2") for p in PADS[r].values()]
    TEENSY_C = ((min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2)
    fps.append(dict(ref="MOD_TEENSY", value="Teensy 4.0", pos=list(TEENSY_C), orient=0, pads=[], board_only=True,
                    models=[model(f"{PRJ}/Module_Teensy40_block.step")], description="Teensy 4.0, docked (block model)"))
    fps.append(dict(ref="MOD_HW122", value="HW-122", pos=list(HW122_C), orient=0, pads=[], board_only=True,
                    models=[model(f"{PRJ}/Module_HW-122_block.step")], description="HW-122 AMS1117-3.3 module, docked (block model)"))
    fps.append(dict(ref="MOD_RA02", value="Ra-02", pos=list(RA02_C), orient=0, pads=[], board_only=True,
                    models=[model(f"{PRJ}/Module_Ra-02_breakout.step")],
                    description="Ra-02 (SX1278) breakout, docked in J_LORA_L1 / J_LORA_R1, spring antenna on its IPEX"))
    for name, a, b in A.WIRES:
        p0 = PADS[a[0]][a[1]][:2]
        fps.append(dict(ref=name, value="wire", pos=list(p0), orient=0, pads=[], board_only=True,
                        models=[model(f"{PRJ}/Wire_{name}.step")], description="insulated wire on the copper side"))
    return fps


HEADER_ROT = -90         # library pin rows run along the footprint's +y (down); ours along local +x
HW122_PINS = [p[:2] for r in ("HW_122_L1", "HW_122_R1") for p in PADS[r].values()]
HW122_BOX = (min(p[0] for p in HW122_PINS) - 2.0, min(p[1] for p in HW122_PINS) - 2.0,
             min(max(p[0] for p in HW122_PINS) + 2.0, BW - 0.5), max(p[1] for p in HW122_PINS) + 2.0)
HW122_C = ((HW122_BOX[0] + HW122_BOX[2]) / 2, (HW122_BOX[1] + HW122_BOX[3]) / 2)
RA02_PINS = [p[:2] for r in ("J_LORA_L1", "J_LORA_R1") for p in PADS[r].values()]
RA02_C = ((min(p[0] for p in RA02_PINS) + max(p[0] for p in RA02_PINS)) / 2,
          (min(p[1] for p in RA02_PINS) + max(p[1] for p in RA02_PINS)) / 2)
RA02_BOX = (RA02_C[0] - M.RA02_BOARD[0] / 2, RA02_C[1] - M.RA02_BOARD[1] / 2,
            RA02_C[0] + M.RA02_BOARD[0] / 2, RA02_C[1] + M.RA02_BOARD[1] / 2)
UNDER_RA02 = ("R_LCS1", "C_LORA1", "R_LORA_RX1")            # parts under the docked breakout: labelled beside it


def write_models():
    os.makedirs(MODELS, exist_ok=True)
    for v in sorted({value(r) for r in PARTS if kind(r) == "resistor" and r not in A.NOT_FITTED}):
        M.resistor(f"R_MF_DIN0207_{v}", v, 7.62, os.path.join(MODELS, f"R_MF_DIN0207_{v}.step"))
    f1, f2 = PADS["F2"]["1"], PADS["F2"]["2"]
    M.fuseholder_blxa(os.path.join(MODELS, "Fuseholder_BLX-A_5x20_open.step"), math.hypot(f2[0] - f1[0], f2[1] - f1[1]))
    M.teensy40(os.path.join(MODELS, "Module_Teensy40_block.step"))
    cx, cy = HW122_C
    rel = lambda x, y: (x - cx, -(y - cy))
    x0, y0 = rel(HW122_BOX[0], HW122_BOX[3]); x1, y1 = rel(HW122_BOX[2], HW122_BOX[1])
    M.hw122(os.path.join(MODELS, "Module_HW-122_block.step"), x0, y0, x1, y1, [rel(*p) for p in HW122_PINS])
    M.shunt(os.path.join(MODELS, "Jumper_Shunt_2.54mm.step"))
    # pin 1 of both rows at +x, J_LORA_L1 (the breakout's left row) at +y: checked against the netlist by leads.check()
    assert PADS["J_LORA_L1"]["1"][0] > PADS["J_LORA_L1"]["8"][0] and PADS["J_LORA_R1"]["1"][0] > PADS["J_LORA_R1"]["8"][0]
    assert PADS["J_LORA_L1"]["1"][1] < PADS["J_LORA_R1"]["1"][1]
    rc = lambda x, y: (x - RA02_C[0], -(y - RA02_C[1]))
    M.ra02(os.path.join(MODELS, "Module_Ra-02_breakout.step"), [rc(*p) for p in RA02_PINS])
    for name, a, b in A.WIRES:
        p0, p1 = PADS[a[0]][a[1]][:2], PADS[b[0]][b[1]][:2]
        M.wire(os.path.join(MODELS, f"Wire_{name}.step"), f"Wire_{name}", [(0, 0), (p1[0] - p0[0], -(p1[1] - p0[1]))])


# ------------------------------------------------------------------ silkscreen

SILK_K = 0.72            # KiCad text size per drawing font size (calibrated in 'check': same width as the drawing)


def silk_specs():
    texts, lines, circles, polys = [], [], [], []
    lab = A.LAB

    def T(x, y, s, size=lab, anchor="middle", rot=0):
        texts.append(dict(text=s, x=round(x, 3), y=round(y, 3), size=round(size * SILK_K, 3), anchor=anchor, angle=-rot))

    for ref in PARTS:
        p = PARTS[ref]
        if ref in ("K1", "F2") or ref in UNDER_RA02: continue           # labelled beside their bodies below
        k = 1.0
        if ref in LABEL_MOVE: x, y, r, an, nl, *k = LABEL_MOVE[ref]; k = k[0] if k else 1.0
        elif p["label_x"]: x, y, r, an, nl = float(p["label_x"]), float(p["label_y"]), int(p["label_rot"] or 0), p["label_anchor"] or "middle", p["label_lines"]
        else: continue
        txt = label_text(ref)
        parts = txt.split(" ", 1) if str(nl) == "2" and " " in txt else [txt]
        for i, t in enumerate(parts):
            if r == 0: T(x, y + i * lab * k * 1.2, t, lab * k, an)
            else: T(x + i * lab * k * 1.2, y, t, lab * k, an, r)          # -90: next line to the right
    # module / dock labels (positions from the drawing), plus the dock notes
    for ref, (x, y, rot, a) in {"J_TNSY_R2": (80.0, 56.2, 0, "middle"), "J_TNSY_L2": (95.25, 56.2, 0, "middle"),
                                "J_ESP_J3": (99.75, 3.9, 0, "middle"), "J_ESP_J2": (99.75, 29.8, 0, "middle"),
                                "J_LORA_L1": (100.0, 35.9, 0, "start"),
                                "J_LORA_R1 · Ra-02 (docked)": (110.4, 66.9, 0, "middle")}.items():
        T(x, y, ref, lab * (0.8 if ref.startswith("HW") else 1.0), a, rot)
    T(99.75, 16.6, "FPGA link: jumper wires", lab * 1.1)
    T(99.75, 18.95, "from Basys 3 board A", lab * 1.1)
    T(129.5, 35.5, "HW_122_L1 · HW_122_R1", lab * 0.8, "end")
    for i, t in enumerate(f"{label_text(r)} (under it)" for r in UNDER_RA02):
        T(110.4, 68.6 + i * 1.7, t, lab * 0.8)
    T(TEENSY_C[0], TEENSY_C[1] + 17.78 + 2.4, "Teensy 4.0 (docked) · USB end", lab)
    # K1 (body covers the drawing's label): pin names stay outside the body, the label goes below it
    for pin, (dx, dy) in {"NO": (0, -2.4), "NC": (0, 3.4), "A2": (0, -2.4), "A1": (0, 3.4)}.items():
        x, y = PADS["K1"][pin][:2]
        T(x + dx, y + dy, pin, lab * 0.9, "middle")
    T(5.6, 47.9, "K1 LeOne SC5SDC", lab, "middle", -90)
    T(27.1, 24.7, "F2 T2.5 A (BLX-A)", lab, "middle", -90)
    for pin, t in (("1", "G"), ("2", "D"), ("3", "S")):
        x, y = PADS["Q1"][pin][:2]
        T(x - 3.2, y + 0.55, t, lab * 0.9, "end")
    # connector pin names (from the drawing)
    pin_names = {("J_AC_IN1", "1"): "L", ("J_AC_IN1", "2"): "N", ("J_LOAD1", "1"): "L out", ("J_LOAD1", "2"): "N",
                 ("J_EXT_DC1", "1"): "+5 V", ("J_EXT_DC1", "2"): "GND", ("SCT013_L1", "1"): "white", ("SCT013_L1", "2"): "red",
                 ("SCT013_N1", "1"): "red", ("SCT013_N1", "2"): "white"}
    for (ref, pin), t in pin_names.items():
        x, y = PADS[ref][pin][:2]
        dx, dy, a = PIN_NAME_OFF[ref](pin)
        if (ref, pin) == ("SCT013_N1", "2"):                    # D_CIB1's pad and body sit just above it: beside the body
            T(49.65, 89.6, t, lab * 0.8, "middle", -90); continue
        T(x + dx, y + dy, t, lab * (0.8 if ref.startswith("SCT") else 0.9), a)
    for i in range(1, 7):
        x, y = PADS["J_PMOD_TOP1"][str(i)][:2]; T(x + 2.0, y + 0.5, f"JA{i}", lab * 0.9, "start")
        x, y = PADS["J_PMOD_BOT1"][str(i)][:2]; T(x, y - 2.0, str(i + 6), lab * 0.85, "middle")

    # polarity marks: + beside each electrolytic's pin 1, cathode bar beside each diode's band, pin-1 dots
    for ref in ELEC:
        (x1, y1), (x2, y2) = PADS[ref]["1"][:2], PADS[ref]["2"][:2]
        L = math.hypot(x2 - x1, y2 - y1); ux, uy = (x1 - x2) / L, (y1 - y2) / L
        dia = float(ELEC[ref][1].split(" ")[0])
        mx, my = (x1 + x2) / 2, (y1 + y2) / 2
        cx, cy = mx + ux * (dia / 2 + 1.0), my + uy * (dia / 2 + 1.0)
        s = 0.8
        lines += [(cx - s, cy, cx + s, cy, 0.3), (cx, cy - s, cx, cy + s, 0.3)]
        circles.append((mx, my, dia / 2 + 0.25, 0.15, 0))
    for ref in PARTS:
        if kind(ref) != "diode": continue
        (x1, y1), (x2, y2) = PADS[ref]["1"][:2], PADS[ref]["2"][:2]
        L = math.hypot(x2 - x1, y2 - y1); ux, uy = (x2 - x1) / L, (y2 - y1) / L
        mx, my = (x1 + x2) / 2, (y1 + y2) / 2
        bx, by = mx + ux * 3.3, my + uy * 3.3                          # just past the body's cathode end
        nx, ny = -uy, ux
        lines.append((bx - nx * 1.1, by - ny * 1.1, bx + nx * 1.1, by + ny * 1.1, 0.4))
    for ref in PARTS:
        k = kind(ref)
        if k in ("connector", "mosfet") and ref not in TERMINAL_ROLE and ref[:6] not in ("J_TNSY", "HW_122"):
            x1, y1 = PADS[ref]["1"][:2]
            x2, y2 = PADS[ref]["2"][:2]
            L = math.hypot(x2 - x1, y2 - y1); ux, uy = (x1 - x2) / L, (y1 - y2) / L
            off = 4.3 if ref in TERMINAL_ROLE else 2.15
            circles.append((x1 + ux * off, y1 + uy * off, 0.4, 0.1, 1))
    return texts, lines, circles, polys


# Labels moved from the drawing's positions (data/pcb_parts.csv) where a 3D body would hide them: the drawing's flat
# outlines are smaller than the real parts. ref: (x, y, rotation, anchor, lines); checked by check_geometry().
LABEL_MOVE = {
    "C6": (30.4, 65.9, 0, "middle", 1),
    "R_LCS1": (110.6, 53.6, 0, "start", 1),
    "R_NDIV2": (49.0, 78.75, 0, "middle", 1),
    "R_JA11": (103.2, 92.75, 0, "middle", 1),
    "D2": (19.8, 90.6, -90, "middle", 1),
    "J_EXT_DC1": (5.7, 94.6, 0, "middle", 1),
    "J_AC_IN1": (12.0, 14.4, 0, "end", 1),
    "SCT013_L1": (31.25, 98.9, 0, "middle", 1),
    "SCT013_N1": (42.85, 98.9, 0, "middle", 1),
    "C_LORA1": (119.0, 48.3, -90, "middle", 2, 0.8),
    "R_LORA_RX1": (106.0, 50.2, 0, "middle", 2),
    "R_NDIV1": (39.6, 79.0, 0, "end", 1),
    "D_CIB1": (43.3, 83.4, 0, "end", 1),
    "D_CIB2": (66.25, 82.6, 0, "middle", 1),
    "D_FLY1": (34.45, 43.5, -90, "middle", 1),
    "C_REL_DEC3": (36.5, 50.3, -90, "middle", 1),
    "C_ESP1": (124.9, 63.0, 0, "middle", 2),
    "R_BIAS3": (48.25, 70.35, 0, "middle", 1),
    "J_ADC_IN1": (72.0, 65.3, -90, "middle", 1),
}
PIN_NAME_OFF = {
    "J_AC_IN1": lambda pin: (3.6, 0.55, "start") if pin == "1" else (-3.6, 0.55, "end"),
    "J_LOAD1": lambda pin: (5.8, -1.0 if pin == "1" else 1.4, "start"),
    "J_EXT_DC1": lambda pin: (5.8, 0.5, "start"),
    "SCT013_L1": lambda pin: (0, -5.8, "middle"),
    "SCT013_N1": lambda pin: (0, -5.8, "middle"),
}


def stack_patch(path):
    """pcbnew's Python API has no stackup colours or font faces: add them to the saved file. Milled board: natural
    FR4, no solder mask, bare copper; dark silkscreen (the labels of this 3D board, not on the real one) in Inter."""
    s = open(path).read()
    stack = """(stackup
			(layer "F.SilkS" (type "Top Silk Screen") (color "#1B1F24FF"))
			(layer "F.Paste" (type "Top Solder Paste"))
			(layer "F.Mask" (type "Top Solder Mask") (color "#00000000") (thickness 0.01))
			(layer "F.Cu" (type "copper") (thickness 0.035))
			(layer "dielectric 1" (type "core") (color "#C9B98AFF") (thickness 1.53) (material "FR4") (epsilon_r 4.5) (loss_tangent 0.02))
			(layer "B.Cu" (type "copper") (thickness 0.035))
			(layer "B.Mask" (type "Bottom Solder Mask") (color "#00000000") (thickness 0.01))
			(layer "B.Paste" (type "Bottom Solder Paste"))
			(layer "B.SilkS" (type "Bottom Silk Screen") (color "#F2F2F2FF"))
			(copper_finish "None")
			(dielectric_constraints no)
		)"""
    if "(stackup" not in s:
        s = re.sub(r"\(setup\b", "(setup\n\t\t" + stack, s, count=1)
    s = re.sub(r'(\(gr_text "[^"]*"(?:(?!\(gr_text).)*?\(font\n)(\t+)', lambda m: m.group(1) + m.group(2) + '(face "Inter")\n' + m.group(2),
               s, flags=re.S)
    open(path, "w").write(s)


def kicad(cmd, timeout=3600):
    """Run a shell command inside the KiCad Flatpak sandbox."""
    r = subprocess.run(["flatpak", "run", "--command=sh", "org.kicad.KiCad", "-c", cmd], capture_output=True, text=True, timeout=timeout)
    if r.returncode != 0:
        sys.exit(f"KiCad command failed ({r.returncode}): {cmd}\n{r.stdout[-2000:]}\n{r.stderr[-2000:]}")
    return r.stdout


def project_file():
    pro = {"board": {"3dviewports": [], "design_settings": {"defaults": {}}, "layer_presets": [], "viewports": []},
           "boards": [], "libraries": {"pinned_footprint_libs": [], "pinned_symbol_libs": []},
           "meta": {"filename": "pcb.kicad_pro", "version": 3},
           "pcbnew": {"page_layout_descr_file": ""}, "sheets": [], "text_variables": {}}
    json.dump(pro, open(os.path.join(OUT3D, "pcb.kicad_pro"), "w"), indent=2)


def build():
    os.makedirs(BUILD, exist_ok=True)
    tracks, flashes = gerber_copper()
    write_models()
    fps = footprint_specs(flashes)
    print(f"pads: {len(FLASH_OFF)} matched to copper flashes, largest hole-to-flash offset {max(FLASH_OFF):.3f} mm")
    texts, lines, circles, polys = silk_specs()
    spec = dict(board=dict(thickness=1.6),
                outline=[(0, 0, BW, 0), (BW, 0, BW, BH), (BW, BH, 0, BH), (0, BH, 0, 0)],
                nets=sorted({p[3] for r in PADS.values() for p in r.values() if p[3] != "NC"}),
                footprints=fps, tracks=tracks, texts=texts, silk_lines=lines, silk_circles=circles, silk_polys=polys)
    sp = os.path.join(BUILD, "spec.json")
    json.dump(spec, open(sp, "w"), indent=1)
    project_file()
    print(kicad(f"python3 '{HERE}/pcb3d/build_board.py' '{sp}' '{PCB}'").strip())
    stack_patch(PCB)
    for f in ("pcb.kicad_prl",):
        p = os.path.join(OUT3D, f)
        if os.path.exists(p): os.remove(p)
    common = "--subst-models --include-tracks --include-pads"
    kicad(f"cd '{OUT3D}' && kicad-cli pcb export step -f {common} -o pcb.step pcb.kicad_pcb && "
          f"kicad-cli pcb export glb -f {common} --include-silkscreen -o '{BUILD}/pcb_raw.glb' pcb.kicad_pcb && "
          f"kicad-cli pcb export glb -f --subst-models -o '{BUILD}/pcb_nosilk.glb' pcb.kicad_pcb")
    import glb_pack
    glb_pack.pack(os.path.join(BUILD, "pcb_raw.glb"), os.path.join(OUT3D, "pcb.glb"))
    glb_pack.pack(os.path.join(BUILD, "pcb_nosilk.glb"), None, stl=os.path.join(OUT3D, "pcb.stl"))   # board + parts
    for f in ("pcb.kicad_pcb", "pcb.kicad_pro", "pcb.step", "pcb.glb", "pcb.stl"):
        print(f"{f:16s} {os.path.getsize(os.path.join(OUT3D, f)) / 1e6:7.2f} MB")
    readme_sizes()


def readme_sizes():
    """The size column of hardware/3d/README.md's file table."""
    p = os.path.join(OUT3D, "README.md")
    s = open(p).read()
    mb = lambda *f: f"{sum(os.path.getsize(os.path.join(OUT3D, x)) for x in f) / 1e6:.1f} MB"
    for first, size in (("[pcb.kicad_pcb]", mb("pcb.kicad_pcb", "pcb.kicad_pro")), ("[pcb.step]", mb("pcb.step")),
                        ("[pcb.glb]", mb("pcb.glb")), ("[pcb.stl]", mb("pcb.stl"))):
        s = re.sub(r"(\| " + re.escape(first) + r"[^\n]*\| )[^|\n]*( \|)\n", lambda m: m.group(1) + size + m.group(2) + "\n", s)
    open(p, "w").write(s)


# ------------------------------------------------------------------ renders (kicad-cli ray tracer)

RENDER = "--use-board-stackup-colors --quality high"
TT_FRAMES, TT_TILT, TT_ZOOM = 168, -60, 0.9          # 7 s at 24 fps (MP4); every 2nd frame for the 12 fps GIF


def turntable_frames():
    d = os.path.join(BUILD, "turntable")
    os.makedirs(d, exist_ok=True)
    step = 360 / TT_FRAMES
    loop = (f"for i in $(seq 0 {TT_FRAMES - 1}); do z=$(awk -v i=$i 'BEGIN{{printf \"%.3f\", -i*{step}}}'); "
            f"f=$(printf '{d}/f%03d.png' $i); [ -s $f ] || kicad-cli pcb render {RENDER} --perspective --floor -w 1440 -h 960 "
            f"--rotate \"{TT_TILT},0,$z\" --zoom {TT_ZOOM} -o $f pcb.kicad_pcb > /dev/null; done")
    kicad(f"cd '{OUT3D}' && {loop}", timeout=7200)
    print("turntable frames:", len([f for f in os.listdir(d) if f.endswith(".png")]))


def turntable():
    """docs/assets/pcb_3d_turntable_kicad.gif (12 fps, 7 s, 720 px) and .notes/pcb3d/pcb_3d_turntable_kicad.mp4 (24 fps;
    not committed) from the frames of turntable_frames(), each labelled as a render."""
    src = os.path.join(BUILD, "turntable")
    comp = os.path.join(BUILD, "turntable_comp")
    os.makedirs(comp, exist_ok=True)
    frames = sorted(f for f in os.listdir(src) if f.endswith(".png"))
    if len(frames) != TT_FRAMES: sys.exit(f"{len(frames)} turntable frames, want {TT_FRAMES}: run 'frames' first")
    W, H = 1440, 960
    ft, fl = font(600, 34), font(500, 26)
    for f in frames:
        im = Image.open(os.path.join(src, f)).convert("RGBA")
        c = Image.new("RGBA", (W, H), hexrgb(style.BG) + (255,))
        c.alpha_composite(im, ((W - im.width) // 2, (H - im.height) // 2 + 20))
        d = ImageDraw.Draw(c)
        d.text((36, 26), "Metering PCB (board A), as built", font=ft, fill=hexrgb(style.TEXT))
        d.text((W - 36 - d.textlength(LABEL, font=fl), H - 52), LABEL, font=fl, fill=hexrgb(style.MUTED))
        c.convert("RGB").save(os.path.join(comp, f))
    gif = os.path.join(ASSETS, "pcb_3d_turntable_kicad.gif")
    mp4 = os.path.join(ROOT, ".notes/pcb3d/pcb_3d_turntable_kicad.mp4")
    pat = os.path.join(comp, "f%03d.png")
    kicad(f"ffmpeg -y -loglevel error -framerate 24 -i '{pat}' -c:v libx264 -preset slow -crf 20 -pix_fmt yuv420p "
          f"-movflags +faststart '{mp4}'")
    for width, colours in ((720, 256), (640, 192), (600, 128)):
        kicad(f"ffmpeg -y -loglevel error -framerate 24 -i '{pat}' -vf \"select='not(mod(n\\,2))',setpts=N/12/TB,"
              f"scale={width}:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors={colours}:stats_mode=diff[p];"
              f"[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle\" -r 12 -loop 0 '{gif}'")
        if os.path.getsize(gif) < 8e6: break
    for f in (gif, mp4): print(f"{os.path.relpath(f, ROOT):36s} {os.path.getsize(f) / 1e6:.2f} MB")


# ------------------------------------------------------------------ figures (the README's dark card style)

from PIL import Image, ImageDraw, ImageFont            # noqa: E402
import style                                           # noqa: E402

FONT_DIR = os.path.expanduser("~/.local/share/fonts/inter")
CARD_W, MARGIN = 2048, 62
LABEL = "3D render from the design files"


def font(weight, size):
    f = {400: "Inter-Regular.ttf", 500: "Inter-Medium.ttf", 600: "Inter-SemiBold.ttf", 700: "Inter-Bold.ttf"}[weight]
    return ImageFont.truetype(os.path.join(FONT_DIR, f), size)


def hexrgb(h):
    h = h.lstrip("#"); return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def card(img, title, subtitle, out, body_h=None):
    """Dark card: title, subtitle, the image, and the render label at the bottom right."""
    bg = hexrgb(style.BG)
    w = CARD_W - 2 * MARGIN
    if img.width != w:
        img = img.resize((w, round(img.height * w / img.width)), Image.LANCZOS)
    top = 150
    H = top + img.height + 70
    c = Image.new("RGBA", (CARD_W, H), bg + (255,))
    d = ImageDraw.Draw(c)
    d.text((MARGIN, 30), title, font=font(600, 40), fill=hexrgb(style.TEXT))
    d.text((MARGIN, 92), subtitle, font=font(400, 24), fill=hexrgb(style.MUTED))
    c.alpha_composite(img, (MARGIN, top))
    f = font(500, 24)
    tw = d.textlength(LABEL, font=f)
    d.text((CARD_W - MARGIN - tw, H - 50), LABEL, font=f, fill=hexrgb(style.MUTED))
    c.save(out)
    style.round_corners(out)
    shrink(out)
    return c


def shrink(path, limit=2.0e6):
    if os.path.getsize(path) > limit:
        subprocess.run([sys.executable, os.path.join(HERE, "optimize_png.py"), path], check=True)


def render(name, args, w, h):
    out = os.path.join(BUILD, name)
    kicad(f"cd '{OUT3D}' && kicad-cli pcb render {RENDER} {args} -w {w} -h {h} -o '{out}' pcb.kicad_pcb > /dev/null")
    return Image.open(out).convert("RGBA")


def crop_alpha(im, pad=0):
    x0, y0, x1, y1 = im.getchannel("A").point(lambda a: 255 if a > 8 else 0).getbbox()
    return im.crop((max(0, x0 - pad), max(0, y0 - pad), min(im.width, x1 + pad), min(im.height, y1 + pad)))


TOP_W, TOP_H = 2600, 2000            # orthographic top view; the board is 130 x 100 mm


def top_render():
    """Orthographic top view and its mm -> px map (from the board's own outline: a render without the parts)."""
    im = render("top_raw.png", "--side top", TOP_W, TOP_H)
    bare = os.path.join(BUILD, "bare.kicad_pcb")
    if not os.path.exists(bare) or os.path.getmtime(bare) < os.path.getmtime(PCB):
        s = open(PCB).read()
        s = re.sub(r"\n\t\t\(model \"[^\"]*\"(?:\n\t\t\t.*)*?\n\t\t\)", "", s)        # no 3D models
        s = re.sub(r"\(layer \"F\.SilkS\"\)", '(layer "F.Fab")', s)
        open(bare, "w").write(s)
    kicad(f"cd '{BUILD}' && kicad-cli pcb render {RENDER} --side top -w {TOP_W} -h {TOP_H} -o bare.png bare.kicad_pcb > /dev/null")
    b = Image.open(os.path.join(BUILD, "bare.png")).getchannel("A").point(lambda a: 255 if a > 128 else 0).getbbox()
    sx, sy = (b[2] - b[0]) / BW, (b[3] - b[1]) / BH
    if abs(sx / sy - 1) > 0.01: sys.exit(f"top view is not square in px/mm: {sx:.3f} / {sy:.3f}")
    json.dump([b[0], b[1], (sx + sy) / 2], open(os.path.join(BUILD, "top_map.json"), "w"))
    return im, (b[0], b[1], (sx + sy) / 2)


def stills():
    hero = render("hero_raw.png", "--perspective --floor --rotate '-52,0,-28' --zoom 1.06", 2600, 1640)
    hero = crop_alpha(hero, 40)
    card(hero, "Metering PCB (board A): the board as built, in 3D",
         "130 × 100 mm, 1.6 mm FR4, copper on the bottom; every part on its own pads, with the values as fitted",
         os.path.join(ASSETS, "pcb_3d_hero_kicad.png"))
    im, (ox, oy, s) = top_render()
    pad = 30
    top = im.crop((int(ox - pad), int(oy - pad), int(ox + BW * s + pad), int(oy + BH * s + pad)))
    card(top, "Metering PCB (board A): parts side, top view",
         "Reference and fitted value next to every part (labels added for the render: the milled board has none)",
         os.path.join(ASSETS, "pcb_3d_top_kicad.png"))
    cu = render("closeup_raw.png", "--perspective --floor --rotate '-35,0,-10' --zoom 1.85 --pivot '-3.2,2.6,0'", 2600, 1640)
    card(cu, "Relay driver close-up: Q1 IRLZ44N, K1 relay, D_FLY1 flyback diode",
         "JA8 → R_JA16 → R_G1 100 Ω → Q1 gate (R_GPD1 1 kΩ pull-down); Q1 switches K1's coil; F2 T2.5 A on the line side",
         os.path.join(ASSETS, "pcb_3d_relay_driver_kicad.png"))
    annotate((im, (ox, oy, s)))           # pcb_3d_annotated_kicad.png
    for f in ("pcb_3d_hero_kicad.png", "pcb_3d_top_kicad.png", "pcb_3d_relay_driver_kicad.png"):
        q = os.path.join(ASSETS, f); print(f"{f:26s} {Image.open(q).size} {os.path.getsize(q) / 1e6:.2f} MB")


def anchor_mm(ref):
    """Where a callout points: the body centre (top view)."""
    if ref == "MOD_TEENSY": return TEENSY_C
    if ref == "MOD_HW122": return HW122_C
    if ref == "MOD_RA02": return RA02_C
    pts = [p[:2] for p in PADS[ref].values()]
    if kind(ref) == "relay":
        o, u, L = _frame(ref)
        return _poly(o, u, [(8.5, 0)])[0]
    if kind(ref) == "fuse" or len(pts) == 2 or kind(ref) == "mosfet":
        return (sum(p[0] for p in pts) / len(pts), sum(p[1] for p in pts) / len(pts))
    return (sum(p[0] for p in pts) / len(pts), sum(p[1] for p in pts) / len(pts))


def callout_text(ref):
    k = kind(ref)
    if ref in A.NOT_FITTED: return f"{ref}  not fitted"
    if k == "fuse": return "F2  T2.5 A fuse, BLX-A holder"
    if k == "relay": return "K1  LeOne SC5SDC relay"
    if k == "mosfet": return "Q1  IRLZ44N MOSFET"
    if ref == "MOD_TEENSY": return "Teensy 4.0 (docked)"
    if ref == "MOD_HW122": return "HW-122 3.3 V module (docked)"
    if ref == "MOD_RA02": return "Ra-02 radio (docked)"
    if ref in TERMINAL_ROLE: return f"{ref}  screw terminal"
    if k == "connector":
        d = {"J_TNSY_L2": "Teensy dock", "J_TNSY_R2": "Teensy dock", "HW_122_L1": "HW-122 dock", "HW_122_R1": "HW-122 dock",
             "J_LORA_L1": "LoRa dock (Ra-02)", "J_LORA_R1": "LoRa dock (Ra-02)", "J_ESP_J2": "FPGA link (ESP32 dock)",
             "J_ESP_J3": "FPGA link (ESP32 dock)", "J_PMOD_TOP1": "Pmod JA1-6", "J_PMOD_BOT1": "Pmod JA7-12",
             "J_ADC_IN1": "probe header", "JP_NGND1": "jumper ON"}[ref]
        return f"{ref}  {d}"
    return f"{ref}  {value(ref)}"


def annotate(top=None, name="pcb_3d_annotated_kicad.png"):
    """Annotated hero: the top view with a callout for every part, colour-coded by type, and a legend. Each part's
    callout goes to the nearest side of the board that still has room (columns left / right, rows above / below)."""
    if TEENSY_C is None: footprint_specs(gerber_copper()[1])
    im, (ox, oy, s) = top if top else top_render()
    pad = 24
    board = im.crop((int(ox - pad), int(oy - pad), int(ox + BW * s + pad), int(oy + BH * s + pad)))
    colw, gut = 400, 50
    bw = CARD_W - 2 * MARGIN - 2 * colw - 2 * gut
    k = bw / board.width
    board = board.resize((bw, round(board.height * k)), Image.LANCZOS)
    lh, f = 32, font(500, 21)
    row_top = 170
    by = row_top + lh + 70
    bx = MARGIN + colw + gut
    row_bot = by + board.height + 70
    col_lo, col_hi = row_top + lh + 6, row_bot - 6          # columns between the rows: no leader crosses a row
    H = row_bot + lh + 200
    c = Image.new("RGBA", (CARD_W, H), hexrgb(style.BG) + (255,))
    c.alpha_composite(board, (bx, by))
    d = ImageDraw.Draw(c)
    mm2px = lambda x, y: (bx + (pad + x * s) * k, by + (pad + y * s) * k)
    refs = sorted(PARTS) + MODULES
    mm = {r: anchor_mm(r) for r in refs}
    pts = {r: mm2px(*mm[r]) for r in refs}
    width = {r: d.textlength(callout_text(r), font=f) + 22 for r in refs}
    cap = {"L": int((col_hi - col_lo) // lh), "R": int((col_hi - col_lo) // lh)}
    row_room = {"T": bw - 20, "B": bw - 20}
    side = {}
    used = {"L": 0, "R": 0, "T": 0.0, "B": 0.0}
    cand = sorted((dist, r, sd) for r in refs for sd, dist in
                  (("L", mm[r][0]), ("R", BW - mm[r][0]), ("T", mm[r][1] * 1.3), ("B", (BH - mm[r][1]) * 1.3)))
    for dist, r, sd in cand:
        if r in side: continue
        if sd in cap and used[sd] < cap[sd]: side[r] = sd; used[sd] += 1
        elif sd in row_room and used[sd] + width[r] + 14 <= row_room[sd]: side[r] = sd; used[sd] += width[r] + 14
    for dist, r, sd in cand:                    # fallback: any side with room left, nearest first
        if r in side: continue
        if sd in cap and used[sd] < cap[sd]: side[r] = sd; used[sd] += 1
        elif sd in row_room and used[sd] + width[r] + 14 <= row_room[sd]: side[r] = sd; used[sd] += width[r] + 14
    if len(side) != len(refs): sys.exit(f"callouts do not fit: {sorted(set(refs) - set(side))}")
    boxes, leaders = [], []

    def spread(vals, sizes, lo, hi, gap):
        """1-D: keep each item near its wish, no overlaps, inside [lo, hi]"""
        pos = []
        for v, sz in zip(vals, sizes):
            pos.append(max(v - sz / 2, lo if not pos else pos[-1] + sizes[len(pos) - 1] + gap))
        for i in range(len(pos) - 1, -1, -1):
            lim = hi - sizes[i] if i == len(pos) - 1 else pos[i + 1] - sizes[i] - gap
            pos[i] = min(pos[i], lim)
        if pos and pos[0] < lo - 0.5: sys.exit("callouts do not fit in a side")
        return pos

    def put(r, x0, y0):
        col = hexrgb(TYPE_COL[kind(r)])
        d.ellipse([x0 + 2, y0 + lh / 2 - 6, x0 + 14, y0 + lh / 2 + 6], fill=col)
        d.text((x0 + 22, y0 + 5), callout_text(r), font=f, fill=col)
        boxes.append((r, (x0, y0 + 3, x0 + width[r], y0 + lh - 3)))
        return col

    def lead(r, seg, col):
        leaders.append((r, seg))
        d.line(seg, fill=col + (235,), width=2, joint="curve")
        px, py = seg[-1]
        d.ellipse([px - 5, py - 5, px + 5, py + 5], fill=col, outline=hexrgb(style.BG), width=2)

    for sd in ("L", "R"):
        rs = sorted([r for r in refs if side[r] == sd], key=lambda r: pts[r][1])
        ys = spread([pts[r][1] for r in rs], [lh] * len(rs), col_lo, col_hi, 0)
        for r, y in zip(rs, ys):
            x0 = MARGIN + colw - width[r] if sd == "L" else CARD_W - MARGIN - colw
            col = put(r, x0, y)
            ex = MARGIN + colw + 6 if sd == "L" else x0 - 6
            gx = bx - 14 if sd == "L" else bx + bw + 14
            lead(r, [(ex, y + lh / 2), (gx, y + lh / 2), pts[r]], col)
    for sd in ("T", "B"):
        rs = sorted([r for r in refs if side[r] == sd], key=lambda r: pts[r][0])
        xs = spread([pts[r][0] for r in rs], [width[r] for r in rs], bx + 10, bx + bw - 10, 14)
        y = row_top if sd == "T" else row_bot
        for r, x in zip(rs, xs):
            col = put(r, x, y)
            cx = x + 8
            ey, gy = (y + lh - 2, by - 14) if sd == "T" else (y + 2, by + board.height + 14)
            lead(r, [(cx, ey), (cx, gy), pts[r]], col)

    d.text((MARGIN, 30), "Metering PCB (board A): every part, colour-coded by type", font=font(600, 40), fill=hexrgb(style.TEXT))
    d.text((MARGIN, 92), "Reference and fitted value of every part (61 from the netlist, 3 docked modules); "
           "not-fitted positions are empty pads", font=font(400, 24), fill=hexrgb(style.MUTED))
    lx, ly = MARGIN, row_bot + lh + 40
    for key, text, colr in LEGEND:
        w = d.textlength(text, font=f) + 44
        if lx + w > CARD_W - MARGIN: lx, ly = MARGIN, ly + 38
        d.rounded_rectangle([lx, ly + 4, lx + 22, ly + 26], 5, fill=hexrgb(colr))
        d.text((lx + 30, ly + 3), text, font=f, fill=hexrgb(style.TEXT)); lx += w + 24
    d.text((MARGIN, ly + 50), "Not visible from the top: wires W1 (J_TNSY_R2 pin 3 to D_CIB1 pin 2) and W2 (HW_122_R1 pin 1 "
           "to the empty C_LORA1 pin 1 hole), on the copper side.", font=font(400, 21), fill=hexrgb(style.MUTED))
    fl = font(500, 24)
    d.text((CARD_W - MARGIN - d.textlength(LABEL, font=fl), H - 50), LABEL, font=fl, fill=hexrgb(style.MUTED))
    # checks: no two callouts overlap, no leader runs through another callout, every part labelled once, no stale text
    probs = []
    for i, (ra, a_) in enumerate(boxes):
        for rb, b_ in boxes[i + 1:]:
            if a_[0] < b_[2] and b_[0] < a_[2] and a_[1] < b_[3] and b_[1] < a_[3]: probs.append(f"callouts overlap: {ra} / {rb}")
    for r, seg in leaders:
        for rb, b_ in boxes:
            if rb == r: continue
            hit = False
            for (x0, y0), (x1, y1) in zip(seg, seg[1:]):
                for t in [i / 60 for i in range(61)]:
                    x, y = x0 + (x1 - x0) * t, y0 + (y1 - y0) * t
                    if b_[0] <= x <= b_[2] and b_[1] <= y <= b_[3]: hit = True
            if hit: probs.append(f"leader of {r} crosses callout {rb}")
    if len({r for r, _ in boxes}) != len(refs): probs.append("not every part has a callout")
    for t in [callout_text(r) for r in refs]:
        for pat in A.STALE:
            if re.search(pat, t): probs.append(f"stale text in a callout: {t!r}")
    out = os.path.join(ASSETS, name)
    c.save(out); style.round_corners(out); shrink(out)
    n = {sd: sum(1 for r in refs if side[r] == sd) for sd in "LRTB"}
    print(f"{name} {c.size} {os.path.getsize(out) / 1e6:.2f} MB, {len(boxes)} callouts {n}, {len(probs)} problems")
    for p_ in probs: print("  ", p_)
    return probs


# ------------------------------------------------------------------ interactive viewer (docs/pcb3d/)

MV = "https://cdn.jsdelivr.net/npm/@google/model-viewer@4.4.0/dist/model-viewer.min.js"
CAPTION = "3D model from the design files, as built (bare FR4, no soldermask or silkscreen); values as fitted"
PAGE_URL = "https://virochanmourya.github.io/grid-fault-isolator-asic/pcb3d/"


# the Blender scene (make_pcb3d_blender.py, blender_scene.py) redraws the ceramic capacitors as dip-coated blobs standing
# higher on their legs (their tops about 3.2 mm above the KiCad discs'); the fuse holder's lid stays open, as in the
# KiCad model, so the fuse's hotspot stays at the holder's rim, over the fuse
BLENDER_LIFT = {"fuse": 0.0, "ceramic": 0.0032}


def hotspot_data(lift=None):
    lift = lift or {}
    import glb_pack
    if TEENSY_C is None: footprint_specs(gerber_copper()[1])
    bb = glb_pack.bboxes(os.path.join(BUILD, "pcb_raw.glb"))
    out = []
    for ref in sorted(PARTS) + MODULES:
        i = info(ref)
        if ref in bb:
            lo, hi = bb[ref]
            x, z = (lo[0] + hi[0]) / 2, (lo[2] + hi[2]) / 2
            if kind(ref) in ("fuse",): y = 0.0016 + 0.0107             # the holder's top, not the open lid
            else: y = hi[1]
            if ref in ("J_TNSY_L2", "J_TNSY_R2"):                     # under the Teensy: point at the socket's end
                x = anchor_mm(ref)[0] / 1000; z = (max(p[1] for p in PADS[ref].values()) + 1.3) / 1000; y = 0.0016 + 0.0085
            if ref in ("J_ESP_J2", "J_ESP_J3"):                       # beside the leads, on a socket with no lead
                x = PADS[ref]["13"][0] / 1000
            if ref == "MOD_RA02":                                       # on the can, not the antenna's tip
                x, z = (RA02_C[0] + RA02_CAN_C[0]) / 1000, (RA02_C[1] - RA02_CAN_C[1]) / 1000
                y = 0.0016 + RA02_CAN_TOP / 1000
            pos, nrm = (x, y + 0.0004 + lift.get(kind(ref), 0.0), z), (0, 1, 0)
        else:                                                          # not fitted: the empty pads
            ax, ay = anchor_mm(ref)
            pos, nrm = (ax / 1000, 0.0016 + 0.0002, ay / 1000), (0, 1, 0)
        out.append(dict(ref=ref, label=label_text(ref), value=i["value"] + i.get("asb", ""), type=TYPE_NAME[kind(ref)],
                        key=kind(ref), detail=i["type"], rating=i["rating"], status=i["status"],
                        pos=[round(v, 5) for v in pos], n=list(nrm)))
    out += extra_hotspots()
    for name, a, b_ in A.WIRES:
        lo, hi = bb[name]
        out.append(dict(ref=name, label=f"{name} wire", value="insulated wire", type="Connector", key="connector",
                        detail="wire on the copper side (not in the netlist)",
                        rating=f"{a[0]} pin {a[1]} to {b_[0]} pin {b_[1]}; insulation colour assumed",
                        status="fitted", pos=[round((lo[0] + hi[0]) / 2, 5), round(lo[1] - 0.0003, 5), round((lo[2] + hi[2]) / 2, 5)],
                        n=[0, -1, 0]))
    return out


RA02_CAN_C = ((M.RA02_CAN[0] + M.RA02_CAN[2]) / 2, (M.RA02_CAN[1] + M.RA02_CAN[3]) / 2)     # module frame, mm
RA02_CAN_TOP = M.RA02_Z0 + M.RA02_BOARD[2] + 0.8 + 2.0                                       # above the board's top
DUPONT_TOP = 9.5 + 14.0    # a male lead's housing top above the board: 1 mm of pin, then the housing (blender_parts.leads)


def extra_hotspots():
    """The antenna and the jumper-lead groups: not KiCad parts (drawn in the Blender scene only), placed from the same
    dimensions as there; glTF frame (x = board X, y up, z = board Y; metres, the board's top at y = 1.6 mm)."""
    out = []
    ax, ay = RA02_C[0] + M.RA02_IPEX[0], RA02_C[1] - M.RA02_IPEX[1]
    top = M.RA02_Z0 + M.RA02_BOARD[2] + 0.8 + 2.25 + M.RA02_ANT_H
    out.append(dict(ref="Antenna", label="Antenna, 433 MHz", value="433 MHz spring antenna", type=TYPE_NAME["module"],
                    key="module", detail="helical spring antenna on the Ra-02's IPEX antenna connector (simple model)",
                    rating="433 MHz; the Ra-02 covers 410-525 MHz", status="fitted",
                    pos=[round(ax / 1000, 5), round(0.0016 + (top + 0.6) / 1000, 5), round(ay / 1000, 5)], n=[0, 1, 0]))
    names = {"NSS": "NSS", "MOSI": "MOSI", "SCK": "SCK", "MISO": "MISO", "RST": "Ra-02 RST", "DIO0": "DIO0",
             "TEENSY_TX": "Teensy TX1", "RELAY": "relay gate", "GND": "GND"}
    for ref in ("J_ESP_J3", "J_ESP_J2", "J_PMOD_TOP1", "J_PMOD_BOT1"):
        rows = [l for l in LD.LEADS if l[0] == ref]
        pts = [PADS[ref][l[1]][:2] for l in rows]
        x, y = sum(p[0] for p in pts) / len(pts), sum(p[1] for p in pts) / len(pts)
        h = DUPONT_TOP + 3.0
        hdr = LD.GROUPS[ref]
        pins = ", ".join(l[2] for l in rows)
        tag = "Leads " + "/".join(sorted({l[2] for l in rows}, key=lambda q: int(q[2:])))
        where = ("the ESP32 dock's sockets (no ESP32 fitted; exception: these radio nets have no Pmod header pin on "
                 "the PCB); the dock's tracks run to the docked Ra-02" if ref.startswith("J_ESP")
                 else f"the female Pmod header {ref}")
        out.append(dict(ref=tag, label=f"Jumper leads to {hdr}", value=f"to Basys 3 board A, {hdr} ({pins})",
                        type=TYPE_NAME["connector"], key="connector",
                        detail="; ".join(f"{l[2]} - {names[l[4]]} - {LD.colour(l[4])[0]} lead" for l in rows),
                        rating=f"male Dupont jumper leads (black housings) in {where}; {ref} pins "
                               + ", ".join(l[1] for l in rows),
                        status="as built (the leads are drawn in the Blender renders and this viewer only)",
                        pos=[round(x / 1000, 5), round(0.0016 + h / 1000, 5), round(y / 1000, 5)], n=[0, 1, 0]))
    return out


def viewer(glb_src=os.path.join(OUT3D, "pcb.glb")):
    """docs/pcb3d/index.html (and the GLB, unless glb_src is None: make_pcb3d_blender.py writes the Blender one, with
    the ceramic capacitors raised, so the hotspots follow them)."""
    os.makedirs(VIEWER, exist_ok=True)
    if glb_src:
        shutil.copyfile(glb_src, os.path.join(VIEWER, "pcb.glb"))
    data = hotspot_data(None if glb_src else BLENDER_LIFT)
    legend = "".join(f'<button class="chip on" type="button" data-k="{k}" aria-pressed="true"><i style="background:{c}"></i>{t}</button>'
                     for k, t, c in LEGEND)
    hs = "".join(f'<button class="hs" type="button" slot="hotspot-{re.sub(r"[^A-Za-z0-9_-]", "_", d["ref"])}" data-position="{d["pos"][0]}m {d["pos"][1]}m {d["pos"][2]}m" '
                 f'data-normal="{d["n"][0]} {d["n"][1]} {d["n"][2]}" data-k="{d["key"]}" data-i="{i}" '
                 f'style="--c:{TYPE_COL[d["key"]]}" aria-label="{d["ref"]}"><span>{d["ref"]}</span></button>'
                 for i, d in enumerate(data))
    page = VIEWER_HTML.replace("@@MV@@", MV).replace("@@CAPTION@@", CAPTION).replace("@@LEGEND@@", legend) \
                      .replace("@@HOTSPOTS@@", hs).replace("@@DATA@@", json.dumps(data, ensure_ascii=False)) \
                      .replace("@@N@@", str(len(data))).replace("@@URL@@", PAGE_URL)
    open(os.path.join(VIEWER, "index.html"), "w").write(page)
    bad = [pat for pat in A.STALE if re.search(pat, page)]
    print(f"viewer: {len(data)} hotspots, index.html {len(page) / 1e3:.0f} kB, pcb.glb {os.path.getsize(os.path.join(VIEWER, 'pcb.glb')) / 1e6:.2f} MB"
          + (f"; STALE text: {bad}" if bad else ""))
    if bad: sys.exit(1)


VIEWER_HTML = """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>Metering PCB (board A) in 3D · Grid Fault Isolator</title>
<meta name="description" content="Rotate the metering PCB of the grid fault isolator in 3D; tap a part for its reference, value, type and rating.">
<meta name="theme-color" content="#0f1520">
<link rel="canonical" href="@@URL@@">
<meta property="og:type" content="website">
<meta property="og:site_name" content="Low-Tension Grid Fault Isolator ASIC">
<meta property="og:title" content="Low-Tension Grid Fault Isolator ASIC: 3D PCB">
<meta property="og:description" content="The fault isolator's metering PCB as built, in 3D: rotate it and tap any part for its reference, value and rating.">
<meta property="og:image" content="@@URL@@og.jpg">
<meta property="og:image:secure_url" content="@@URL@@og.jpg">
<meta property="og:image:type" content="image/jpeg">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="627">
<meta property="og:image:alt" content="3D render of the metering PCB as built: bare FR4 board with its relay, fuse, MOSFET, terminals, resistors and the docked Teensy 4.0">
<meta property="og:url" content="@@URL@@">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="Low-Tension Grid Fault Isolator ASIC: 3D PCB">
<meta name="twitter:description" content="The fault isolator's metering PCB as built, in 3D: rotate it and tap any part for its reference, value and rating.">
<meta name="twitter:image" content="@@URL@@og.jpg">
<meta name="twitter:image:alt" content="3D render of the metering PCB as built">
<link rel="preload" href="poster.jpg" as="image">
<link rel="icon" href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 16 16'%3E%3Crect x='1' y='3' width='14' height='10' rx='1.5' fill='%232fbfae'/%3E%3Crect x='4' y='6' width='4' height='4' fill='%230d1117'/%3E%3C/svg%3E">
<script>
/* console-error counter for the self test, and the theme before the first paint (as in the grid demo) */
(function () {
  var n = { errors: 0, list: [] };
  window.__errs = n;
  window.addEventListener('error', function (e) { n.errors++; n.list.push(String(e.message)); });
  window.addEventListener('unhandledrejection', function (e) { n.errors++; n.list.push('rejection: ' + String(e.reason)); });
  var ce = console.error;
  console.error = function () { n.errors++; n.list.push(Array.prototype.join.call(arguments, ' ')); return ce.apply(console, arguments); };
  var t = null;
  try { t = window.localStorage.getItem('pcb3d.theme'); } catch (err) { t = null; }
  if (t !== 'light' && t !== 'dark') {
    t = null;
    try { t = window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light'; } catch (err) { t = 'light'; }
  }
  document.documentElement.setAttribute('data-theme', t || 'light');
})();
</script>
<script type="module" src="@@MV@@"></script>
<style>
:root {
  --bg: #eef2f6; --panel: #ffffff; --panel2: #f6f8fb; --line: #d7dee7; --text: #172131; --muted: #586377; --faint: #8a94a6;
  --accent: #2563eb; --accent-soft: #e3ecfd; --on-strong: #ffffff;
  --shadow: 0 1px 2px rgba(20, 30, 50, .06), 0 4px 16px rgba(20, 30, 50, .08);
  --stage: radial-gradient(ellipse at 50% 40%, #ffffff 0%, #e4e9f0 70%);
  color-scheme: light;
}
:root[data-theme="dark"] {
  --bg: #0f1520; --panel: #161e2b; --panel2: #1b2534; --line: #2b384b; --text: #e7edf6; --muted: #a3afc2; --faint: #74819a;
  --accent: #6aa0ff; --accent-soft: #1d2c47; --on-strong: #0d1117;
  --shadow: 0 1px 2px rgba(0, 0, 0, .3), 0 4px 16px rgba(0, 0, 0, .25);
  --stage: radial-gradient(ellipse at 50% 40%, #1f2a3a 0%, #0d1117 75%);
  color-scheme: dark;
}
* { box-sizing: border-box; }
html, body { margin: 0; height: 100%; max-width: 100%; overflow-x: hidden; }
body { background: var(--bg); color: var(--text); display: grid; grid-template-rows: auto 1fr auto; grid-template-columns: minmax(0, 1fr); min-height: 100vh;
  font-family: system-ui, -apple-system, "Segoe UI", Roboto, Ubuntu, Cantarell, "Noto Sans", "Helvetica Neue", Arial, sans-serif; }
header { display: flex; align-items: center; gap: .8rem; padding: .6rem 1rem; background: var(--panel); border-bottom: 1px solid var(--line); flex-wrap: wrap; }
header h1 { font-size: 1.05rem; margin: 0; font-weight: 700; white-space: nowrap; }
header .sub { color: var(--muted); font-size: .85rem; }
header .sp { flex: 1; }
a { color: var(--accent); }
.btn { border: 1px solid var(--line); background: var(--panel2); color: var(--text); padding: .38rem .66rem; border-radius: 10px; cursor: pointer;
  font-weight: 650; font-size: .85rem; white-space: nowrap; display: inline-flex; align-items: center; gap: .3rem; text-decoration: none; }
.btn:hover { border-color: var(--accent); }
.btn.on { background: var(--accent-soft); border-color: var(--accent); color: var(--accent); }
.btn.icon { padding: .38rem .5rem; } .btn.icon svg { width: 1.1rem; height: 1.1rem; display: block; }
:root[data-theme="dark"] .btn.icon .i-moon, :root:not([data-theme="dark"]) .btn.icon .i-sun { display: none; }
.btn:focus-visible, .chip:focus-visible, .hs:focus-visible { outline: 3px solid var(--accent); outline-offset: 2px; }
main { position: relative; min-height: 0; min-width: 0; overflow: hidden; }
header, footer { min-width: 0; }
model-viewer { width: 100%; height: 100%; min-height: 60vh; background: var(--stage); --poster-color: #0d1117; }
model-viewer::part(default-progress-bar) { height: 3px; background: var(--accent); }
#loading { position: absolute; left: 50%; bottom: 1.2rem; transform: translateX(-50%); background: var(--panel); color: var(--muted); border: 1px solid var(--line);
  border-radius: 999px; padding: .3rem .8rem; font-size: .8rem; box-shadow: var(--shadow); pointer-events: none; }
body.loaded #loading { display: none; }
.hs { --c: #888; width: 14px; height: 14px; border-radius: 50%; border: 2px solid var(--panel); background: var(--c); padding: 0; cursor: pointer;
  box-shadow: 0 1px 4px rgba(0, 0, 0, .45); position: relative; }
.hs span { position: absolute; left: 50%; bottom: 140%; transform: translateX(-50%); background: var(--panel); color: var(--text); border: 1px solid var(--line);
  font-size: .72rem; font-weight: 650; padding: .1rem .35rem; border-radius: 6px; white-space: nowrap; pointer-events: none; opacity: 0; transition: opacity .12s; }
.hs:hover span, .hs:focus span, .hs.sel span { opacity: 1; }
.hs.sel { width: 18px; height: 18px; border-color: var(--text); }
.hs[data-visible="false"] { opacity: .25; }
.hs.off { display: none; }
body.nohs .hs { display: none; }
#card { position: absolute; top: .8rem; right: .8rem; width: min(22rem, calc(100% - 1.6rem)); background: var(--panel); border: 1px solid var(--line);
  border-radius: 12px; box-shadow: var(--shadow); padding: .8rem .9rem; font-size: .88rem; }
#card[hidden] { display: none; }
#card h2 { margin: 0 0 .1rem; font-size: 1.1rem; display: flex; align-items: center; gap: .45rem; }
#card h2 i { width: .8rem; height: .8rem; border-radius: 50%; display: inline-block; }
#card .val { font-size: 1rem; font-weight: 650; margin-bottom: .45rem; }
#card dl { display: grid; grid-template-columns: auto 1fr; gap: .2rem .7rem; margin: 0; }
#card dt { color: var(--muted); }
#card dd { margin: 0; }
#card .x { position: absolute; top: .45rem; right: .5rem; border: 0; background: transparent; color: var(--muted); font-size: 1.2rem; cursor: pointer; }
#hint { position: absolute; left: .8rem; top: .8rem; background: var(--panel); border: 1px solid var(--line); border-radius: 10px; padding: .4rem .6rem;
  font-size: .8rem; color: var(--muted); box-shadow: var(--shadow); max-width: 20rem; }
footer { background: var(--panel); border-top: 1px solid var(--line); padding: .55rem 1rem; display: flex; gap: .5rem 1rem; flex-wrap: wrap; align-items: center; font-size: .82rem; }
.chip { border: 1px solid var(--line); background: var(--panel2); color: var(--text); border-radius: 999px; padding: .2rem .55rem; font-size: .78rem; font-weight: 600;
  cursor: pointer; display: inline-flex; align-items: center; gap: .35rem; }
.chip i { width: .7rem; height: .7rem; border-radius: 50%; display: inline-block; }
.chip:not(.on) { opacity: .45; }
.cap { color: var(--muted); }
.legend { display: flex; gap: .35rem; flex-wrap: wrap; min-width: 0; max-width: 100%; }
@media (max-width: 640px) {
  header { padding: .45rem .6rem; gap: .4rem; }
  header h1 { font-size: .95rem; }
  header .sub { display: none; }
  .btn { padding: .42rem .55rem; font-size: .8rem; }
  #b-files { display: none; }
  model-viewer { min-height: 0; }
  #hint { left: .5rem; right: .5rem; top: .5rem; max-width: none; font-size: .75rem; padding: .35rem .5rem; }
  body.picked #hint { display: none; }
  #card { top: auto; bottom: .5rem; left: .5rem; right: .5rem; width: auto; max-height: 46%; overflow: auto; font-size: .92rem;
    padding: .75rem .85rem .8rem; border-radius: 14px; }
  #card h2 { font-size: 1.15rem; padding-right: 2rem; }
  #card .x { font-size: 1.6rem; top: .25rem; right: .35rem; width: 2.4rem; height: 2.4rem; }
  footer { padding: .4rem .6rem calc(.4rem + env(safe-area-inset-bottom)); }
  .legend { flex: 1 1 100%; flex-wrap: nowrap; overflow-x: auto; width: 100%; padding-bottom: .15rem; -webkit-overflow-scrolling: touch; }
  .chip { flex: none; padding: .3rem .6rem; }
  .cap { font-size: .72rem; }
  .hs { width: 18px; height: 18px; }
  .hs::after { content: ""; position: absolute; inset: -10px; }
}
</style>
</head>
<body>
<header>
  <h1>Metering PCB (board A) in 3D</h1>
  <span class="sub">130 × 100 mm · drag to rotate · pinch or scroll to zoom · tap a dot for the part</span>
  <span class="sp"></span>
  <button class="btn on" id="b-hs" type="button" aria-pressed="true">Hotspots</button>
  <button class="btn" id="b-reset" type="button">Reset view</button>
  <a class="btn" id="b-files" href="https://github.com/virochanmourya/grid-fault-isolator-asic/tree/main/hardware/3d">Files</a>
  <button class="btn icon" id="b-theme" type="button" aria-label="Switch theme" title="Switch theme"><svg class="i-moon" viewBox="0 0 24 24" aria-hidden="true"><path d="M20 14.5A8 8 0 0 1 9.5 4a8 8 0 1 0 10.5 10.5z" fill="currentColor"/></svg><svg class="i-sun" viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="4.2" fill="currentColor"/><path d="M12 2.5v2.6M12 18.9v2.6M2.5 12h2.6M18.9 12h2.6M5.3 5.3l1.8 1.8M16.9 16.9l1.8 1.8M5.3 18.7l1.8-1.8M16.9 7.1l1.8-1.8" stroke="currentColor" stroke-width="2" stroke-linecap="round"/></svg></button>
</header>
<main>
  <model-viewer id="mv" src="pcb.glb" alt="3D model of the metering PCB with every part on its pads; @@N@@ clickable hotspots give each part's reference, value, type and rating"
    poster="poster.jpg" loading="eager" reveal="auto"
    camera-controls touch-action="none" interaction-prompt="none" shadow-intensity="0.8" shadow-softness="0.9" exposure="1.0" environment-image="neutral" tone-mapping="aces"
    camera-orbit="-25deg 55deg auto" field-of-view="30deg" min-camera-orbit="auto auto 0.05m" max-camera-orbit="auto auto 0.6m">
@@HOTSPOTS@@
  </model-viewer>
  <div id="loading">Loading the 3D model…</div>
  <div id="hint">Tap or click a coloured dot to see the part. Not fitted: C_LORA1 and R_LORA_RX1 (empty pads, under the Ra-02). The two wires W1 and W2 are under the board.</div>
  <aside id="card" hidden aria-live="polite">
    <button class="x" id="c-x" type="button" aria-label="Close">×</button>
    <h2><i id="c-dot"></i><span id="c-ref"></span></h2>
    <div class="val" id="c-val"></div>
    <dl>
      <dt>Type</dt><dd id="c-type"></dd>
      <dt>Part</dt><dd id="c-det"></dd>
      <dt>Rating</dt><dd id="c-rate"></dd>
      <dt>Status</dt><dd id="c-st"></dd>
    </dl>
  </aside>
</main>
<footer>
  <div class="legend" id="legend">@@LEGEND@@</div>
  <span class="cap">@@CAPTION@@. "(assumed)" marks a type or rating not confirmed by the parts list. The references are in the dots: the milled board has no silkscreen.</span>
</footer>
<script>
(function () {
  var DATA = @@DATA@@;
  var mv = document.getElementById('mv');
  var card = document.getElementById('card');
  var $ = function (id) { return document.getElementById(id); };
  var sel = null;
  function show(i) {
    var d = DATA[i];
    if (sel) sel.classList.remove('sel');
    sel = mv.querySelector('.hs[data-i="' + i + '"]'); sel.classList.add('sel');
    $('c-ref').textContent = d.ref; $('c-val').textContent = d.value;
    $('c-type').textContent = d.type; $('c-det').textContent = d.detail; $('c-rate').textContent = d.rating; $('c-st').textContent = d.status;
    $('c-dot').style.background = getComputedStyle(sel).getPropertyValue('--c');
    card.hidden = false;
    document.body.classList.add('picked');
    window.__lastHotspot = d.ref;
  }
  Array.prototype.forEach.call(mv.querySelectorAll('.hs'), function (b) {
    b.addEventListener('click', function (e) { e.stopPropagation(); show(+b.getAttribute('data-i')); });
  });
  $('c-x').addEventListener('click', function () { card.hidden = true; if (sel) sel.classList.remove('sel'); sel = null; });
  Array.prototype.forEach.call(document.querySelectorAll('.chip'), function (c) {
    c.addEventListener('click', function () {
      var on = !c.classList.contains('on'); c.classList.toggle('on', on); c.setAttribute('aria-pressed', on);
      Array.prototype.forEach.call(mv.querySelectorAll('.hs[data-k="' + c.getAttribute('data-k') + '"]'), function (h) { h.classList.toggle('off', !on); });
    });
  });
  $('b-hs').addEventListener('click', function () {
    var on = !document.body.classList.contains('nohs'); document.body.classList.toggle('nohs', on);
    this.classList.toggle('on', !on); this.setAttribute('aria-pressed', !on);
  });
  $('b-reset').addEventListener('click', function () { mv.cameraOrbit = '-25deg 55deg auto'; mv.cameraTarget = 'auto auto auto'; mv.fieldOfView = '30deg'; });
  function setTheme(t) {
    document.documentElement.setAttribute('data-theme', t);
    try { window.localStorage.setItem('pcb3d.theme', t); } catch (e) { /* private window */ }
    $('b-theme').setAttribute('title', t === 'dark' ? 'Switch to light theme' : 'Switch to dark theme');
  }
  $('b-theme').addEventListener('click', function () { setTheme(document.documentElement.getAttribute('data-theme') === 'dark' ? 'light' : 'dark'); });
  mv.addEventListener('load', function () { window.__loaded = true; document.body.classList.add('loaded'); });
  mv.addEventListener('error', function (e) {      // a lost WebGL context is recoverable (model-viewer restores it): a warning
    var t = e.detail && e.detail.type;
    (t === 'webglcontextlost' ? console.warn : console.error)('model-viewer: ' + t);
  });
  window.__hotspots = DATA.length;
})();
</script>
</body>
</html>
"""


# ------------------------------------------------------------------ checks of the outputs

def cached_top():
    m = os.path.join(BUILD, "top_map.json")
    if not os.path.exists(m) or os.path.getmtime(m) < os.path.getmtime(PCB): return top_render()
    return Image.open(os.path.join(BUILD, "top_raw.png")).convert("RGBA"), tuple(json.load(open(m)))


def check_overlay():
    """The 3D top view over the parts-side drawing (hardware/pcb/parts_placement, same data, drawn 2D): every part on
    its pads. Writes .notes/pcb3d/build/overlay.png (50 % blend, pad centres from data/pcb_pins.csv in red)."""
    k = 16                                                   # px per mm
    svg = os.path.join(HERE, "svg", "parts_placement.svg")
    png = os.path.join(BUILD, "placement_2x.png")
    subprocess.run(["rsvg-convert", "-z", "2", "-o", png, svg], check=True)
    dr = Image.open(png).convert("RGBA").crop((20, 112, 20 + int(BW * k), 112 + int(BH * k)))   # translate(10 56) scale 8, x2
    im, (ox, oy, s) = cached_top()
    top = im.crop((round(ox), round(oy), round(ox + BW * s), round(oy + BH * s))).resize(dr.size, Image.LANCZOS)
    bg = Image.new("RGBA", dr.size, (255, 255, 255, 255)); bg.alpha_composite(top)
    out = Image.blend(dr, bg, 0.5)
    d = ImageDraw.Draw(out)
    for ref, pins in PADS.items():
        for pin, (x, y, h, net) in pins.items():
            d.ellipse([x * k - 3, y * k - 3, x * k + 3, y * k + 3], outline=(220, 0, 0, 255), width=2)
    out.save(os.path.join(BUILD, "overlay.png"))
    print("overlay: .notes/pcb3d/build/overlay.png (drawing x 3D top view, pad centres in red)")


HUES = {"black": None, "brown": 22, "red": 0, "orange": 28, "yellow": 52, "green": 130, "blue": 220, "violet": 280}


def classify(rgb):
    import colorsys
    r, g, b = (c / 255 for c in rgb[:3])
    h, sat, v = colorsys.rgb_to_hsv(r, g, b)
    h *= 360
    if v < 0.22: return "black"
    if 185 <= h <= 235 and sat > 0.25: return "body"
    if sat < 0.25: return "grey"
    if h >= 345 or h < 9: return "red"
    if 9 <= h < 40: return "brown" if v < 0.62 else "orange"
    if 90 <= h < 170: return "green"
    return f"?{h:.0f}"


def check_bands():
    """Read the colour bands off the rendered top view (pixels sampled along each resistor's axis, pin 1 -> pin 2) and
    compare them with the IEC 60062 5-band code of the fitted value."""
    im, (ox, oy, s) = cached_top()
    px = im.load()
    probs, rows = [], []
    for ref in sorted(PARTS):
        if kind(ref) != "resistor" or ref in A.NOT_FITTED: continue
        if ref in UNDER_RA02:                                # hidden under the docked Ra-02 in the top view
            print(f"{ref:11s} {value(ref):5s} under the docked Ra-02, not visible from the top: skipped")
            continue
        (x1, y1), (x2, y2) = PADS[ref]["1"][:2], PADS[ref]["2"][:2]
        L = math.hypot(x2 - x1, y2 - y1); ux, uy = (x2 - x1) / L, (y2 - y1) / L
        seq = []
        t = (L - 6.3) / 2 + 0.05
        while t < (L + 6.3) / 2 - 0.05:
            c = classify(px[ox + (x1 + ux * t) * s, oy + (y1 + uy * t) * s])
            seq.append(c); t += 0.04
        runs = []
        for c in seq:
            if runs and runs[-1][0] == c: runs[-1][1] += 1
            else: runs.append([c, 1])
        bands = [c for c, n in runs if c not in ("body", "grey") and n >= 4]
        want = M.bands_5(value(ref))
        ok = bands == want
        rows.append(f"{ref:11s} {value(ref):5s} read {' '.join(bands):40s} {'ok' if ok else 'MISMATCH, want ' + ' '.join(want)}")
        if not ok: probs.append(ref)
    print("\n".join(rows))
    print(f"bands: {len(rows) - len(probs)} / {len(rows)} resistors read back as their fitted value")
    return probs


def check_silk():
    """The silkscreen texts in the saved board: every fitted part's 'reference value' as in value(), nothing stale."""
    txt = re.findall(r'\(gr_text "([^"]*)"', open(PCB).read())
    joined = " | ".join(txt)
    probs = [f"stale text on the silkscreen: {pat}" for pat in A.STALE if re.search(pat, joined)]
    for ref in PARTS:
        if ref in ("K1", "F2"): want = label_text(ref)
        else: want = label_text(ref)
        parts = want.split(" ", 1)
        one = want in txt or any(t.startswith(want + " ") for t in txt)
        two = len(parts) == 2 and parts[0] in txt and parts[1] in txt
        if not (one or two or ref in ("J_TNSY_L2", "J_TNSY_R2", "HW_122_L1", "HW_122_R1", "J_ESP_J2", "J_ESP_J3",
                                      "J_LORA_L1", "J_LORA_R1") and ref in joined):
            probs.append(f"{ref}: {want!r} not on the silkscreen")
    for ref, v in A.REQUIRED.items():
        if not any(t in (f"{ref} {v}", v) for t in txt) and f"{ref} {v}" not in joined: probs.append(f"{ref}: required value {v} missing")
    print(f"silkscreen: {len(txt)} texts, {len(probs)} problems")
    for p_ in probs: print("  ", p_)
    return probs


# ------------------------------------------------------------------ geometry checks (top view)

def _frame(ref):
    pins = PADS[ref]
    if kind(ref) == "relay":
        o = pins["COM"][:2]
        mid = ((pins["A1"][0] + pins["A2"][0]) / 2, (pins["A1"][1] + pins["A2"][1]) / 2)
        d = (mid[0] - o[0], mid[1] - o[1])
    else:
        o = pins["1"][:2]
        d = (pins["2"][0] - o[0], pins["2"][1] - o[1])
    L = math.hypot(*d)
    return o, (d[0] / L, d[1] / L), L


def _poly(o, u, pts):
    """local (x along u, y to its right in the y-down frame) -> board"""
    return [(o[0] + u[0] * x - u[1] * y, o[1] + u[1] * x + u[0] * y) for x, y in pts]


def _rect(x0, y0, x1, y1):
    return [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]


def bodies():
    """Top-view outline of every 3D body (library courtyards / datasheet sizes), board frame, mm."""
    out = []
    for ref in PARTS:
        if ref in A.NOT_FITTED: continue
        o, u, L = _frame(ref)
        k = kind(ref)
        if k == "resistor": loc = _rect(L / 2 - 3.15, -1.25, L / 2 + 3.15, 1.25)
        elif k == "diode": loc = _rect(L / 2 - 2.6, -1.35, L / 2 + 2.6, 1.35)
        elif k == "ceramic":
            a, b = (2.5, 1.25) if "D5.0" in CERAMIC[ref][1] else (1.9, 1.3)
            loc = _rect(L / 2 - a, -b, L / 2 + a, b)
        elif k == "electrolytic":
            r = float(ELEC[ref][1].split(" ")[0]) / 2
            loc = [(L / 2 + r * math.cos(i * math.pi / 8), r * math.sin(i * math.pi / 8)) for i in range(16)]
        elif k == "fuse": loc = _rect(L / 2 - 12.9, -4.65, L / 2 + 12.9, 4.65)
        elif k == "relay": loc = _rect(-1.4, -7.8, 18.4, 7.8)                     # library fab outlines
        elif k == "mosfet": loc = _rect(-2.46, -3.15, 7.54, 1.25)
        elif ref in TERMINAL_ROLE: loc = _rect(-2.54, -5.2, 7.62, 4.6)
        else:
            n = len(PADS[ref]); loc = _rect(-1.27, -1.27, (n - 1) * 2.54 + 1.27, 1.27)
        out.append((ref, _poly(o, u, loc)))
    cx, cy = TEENSY_C
    out.append(("MOD_TEENSY", _rect(cx - 8.89, cy - 17.78, cx + 8.89, cy + 17.78 + 0.6)))
    out.append(("MOD_HW122", _rect(*HW122_BOX)))
    out.append(("MOD_RA02", _rect(*RA02_BOX)))
    return out


def _sat(a, b):
    """True if convex polygons a and b overlap (separating axis test, 0.05 mm tolerance)."""
    for poly in (a, b):
        for i in range(len(poly)):
            (x0, y0), (x1, y1) = poly[i], poly[(i + 1) % len(poly)]
            nx, ny = y0 - y1, x1 - x0
            l = math.hypot(nx, ny) or 1
            pa = [(x * nx + y * ny) / l for x, y in a]; pb = [(x * nx + y * ny) / l for x, y in b]
            if max(pa) < min(pb) + 0.05 or max(pb) < min(pa) + 0.05: return False
    return True


STACKED = {("MOD_TEENSY", "J_TNSY_L2"), ("MOD_TEENSY", "J_TNSY_R2"), ("MOD_HW122", "HW_122_L1"), ("MOD_HW122", "HW_122_R1"),
           ("MOD_RA02", "J_LORA_L1"), ("MOD_RA02", "J_LORA_R1"), ("MOD_RA02", "R_LCS1")}     # R_LCS1 lies under it


def check_geometry(silk_json, spec):
    """Labels: none on another label or mark, on a pad, under a 3D body or off the board. Bodies: none inside another."""
    texts = json.load(open(silk_json))
    bs = bodies()
    probs = []
    tb = [(t["text"], _rect(t["x0"], t["y0"], t["x1"], t["y1"])) for t in texts]
    marks = [("mark", _rect(min(x0, x1) - w / 2, min(y0, y1) - w / 2, max(x0, x1) + w / 2, max(y0, y1) + w / 2))
             for x0, y0, x1, y1, w in spec["silk_lines"]]
    marks += [("dot", _rect(x - r, y - r, x + r, y + r)) for x, y, r, w, f in spec["silk_circles"] if f]
    pads = [(f"pad {f['ref']}.{p['num']}", _rect(p["x"] + p["off"][0] - p["w"] / 2, p["y"] + p["off"][1] - p["h"] / 2,
                                                 p["x"] + p["off"][0] + p["w"] / 2, p["y"] + p["off"][1] + p["h"] / 2))
            for f in spec["footprints"] for p in f["pads"]]
    for t, r in tb:
        for n, r2 in marks + pads:
            if _sat(r, r2): probs.append(f"label on a {n.split(' ')[0]}: {t!r} / {n}")
    for i, (t, r) in enumerate(tb):
        xs = [p[0] for p in r]; ys = [p[1] for p in r]
        if min(xs) < 0.3 or min(ys) < 0.3 or max(xs) > BW - 0.3 or max(ys) > BH - 0.3: probs.append(f"label off the board: {t!r}")
        for t2, r2 in tb[i + 1:]:
            if _sat(r, r2): probs.append(f"labels overlap: {t!r} / {t2!r}")
        for ref, poly in bs:
            if _sat(r, poly): probs.append(f"label under a body: {t!r} under {ref}")
    for i, (ra, pa) in enumerate(bs):
        for rb, pb in bs[i + 1:]:
            if (ra, rb) in STACKED or (rb, ra) in STACKED: continue
            if _sat(pa, pb): probs.append(f"bodies overlap: {ra} / {rb}")
    return probs


def silk_check():
    out = os.path.join(BUILD, "silk_bboxes.json")
    kicad(f"python3 '{HERE}/pcb3d/silk_bboxes.py' '{PCB}' '{out}'")
    if TEENSY_C is None: footprint_specs(gerber_copper()[1])
    fonts = {t["font"] for t in json.load(open(out))}
    probs = check_geometry(out, json.load(open(os.path.join(BUILD, "spec.json"))))
    print(f"silkscreen fonts: {sorted(fonts)}")
    for p in probs: print("  ", p)
    print(f"{len(probs)} geometry problems")
    return probs


if __name__ == "__main__":
    steps = sys.argv[1:] or ["all"]
    for s in steps:
        if s in ("build", "all"): build()
        if s in ("frames", "all"): turntable_frames()
        if s in ("turntable", "all"): turntable()
        if s in ("render", "all"): stills()
        if s in ("annotate",): annotate()
        if s in ("viewer", "all"): viewer(glb_src=None)    # the page only: the GLB is the Blender one (make_pcb3d_blender.py)
        if s in ("silk", "check", "all"): silk_check()
        if s in ("check", "all"): check_silk(); check_bands(); check_overlay()
