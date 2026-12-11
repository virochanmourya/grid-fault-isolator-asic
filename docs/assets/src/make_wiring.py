"""System overview of the final two-board system (dark and light), in the style of make_diagrams.py.

    python3 docs/assets/src/make_wiring.py        (run from the repository root; needs rsvg-convert and the Inter font)

Writes hardware/wiring/system_overview_{dark,light}.png (SVG sources in docs/assets/src/svg/). Every FPGA pin drawn here is
checked against the PACKAGE_PIN lines of fpga/demo/lora_node_demo_A.xdc (board A) and fpga/demo/lora_node_demo.xdc
(board B); the script stops if one differs. PCB nets: docs/BOARD_A_PINMAP.md; Teensy pins: the Teensy firmware.
"""
import os, re, subprocess, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from make_diagrams import THEMES, svg_doc, text

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "../../.."))
OUT = os.path.join(ROOT, "hardware/wiring")
SVG = os.path.join(HERE, "svg")

# (port, Pmod pin, FPGA pin) as drawn; checked against the XDCs below
RADIO_A = [("ra_nss", "JB1", "A14"), ("ra_mosi", "JB2", "A16"), ("ra_sck", "JB4", "B16"), ("ra_miso", "JB7", "A15"),
           ("ra_nreset", "JB9", "C15"), ("ra_dio0", "JB10", "C16")]
RADIO_B = [("ra_nss", "JA1", "J1"), ("ra_mosi", "JA2", "L2"), ("ra_sck", "JA4", "G2"), ("ra_miso", "JA7", "H1"),
           ("ra_nreset", "JA9", "H2"), ("ra_dio0", "JA10", "G3")]
PCB_A = [("teensy_rx", "JA3", "J2"), ("relay_en", "JA8", "K2")]
STROBE = [("strobe_out", "JC1", "K17"), ("strobe_in", "JC2", "M18")]
RA_NAME = {"ra_nss": "NSS", "ra_mosi": "MOSI", "ra_sck": "SCK", "ra_miso": "MISO", "ra_nreset": "RESET", "ra_dio0": "DIO0"}


def xdc_pins(path):
    pins = {}
    for line in open(os.path.join(ROOT, path)):
        m = re.search(r"PACKAGE_PIN\s+(\w+).*get_ports\s+(\w+)\]", line)
        if m: pins[m.group(2)] = m.group(1)
    return pins


def check():
    a, b = xdc_pins("fpga/demo/lora_node_demo_A.xdc"), xdc_pins("fpga/demo/lora_node_demo.xdc")
    for rows, pins, name in ((RADIO_A + PCB_A + STROBE, a, "A"), (RADIO_B + PCB_A + STROBE, b, "B")):
        for port, _, fpga in rows:
            if pins.get(port) != fpga:
                sys.exit(f"board {name}: {port} drawn on {fpga}, XDC has {pins.get(port)}")


def box(x, y, w, h, c, title=None, accent=None, fill=None, dash=False):
    d = ' stroke-dasharray="6 5"' if dash else ""
    s = (f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="10" fill="{fill or c["panel"]}" '
         f'stroke="{accent or c["border"]}" stroke-width="1.6"{d}/>')
    if title: s += text(x + 12, y + 22, title, c, 15, 650)
    return s


def wire(pts, c, col=None, w=2.2, dash=False):
    d = ' stroke-dasharray="6 5"' if dash else ""
    p = " ".join(f"{x},{y}" for x, y in pts)
    return f'<polyline points="{p}" fill="none" stroke="{col or c["text"]}" stroke-width="{w}" stroke-linejoin="round"{d}/>'


def dot(x, y, c, col=None):
    return f'<circle cx="{x}" cy="{y}" r="3.6" fill="{col or c["text"]}"/>'


def lines(x, y, rows, c, size=13, color=None, gap=17, weight=400):
    return "".join(text(x, y + i * gap, r, c, size, weight, color) for i, r in enumerate(rows))


def wiring(c):
    W, H = 920, 700
    radio, ok, warm, mut = c["radio"], c["lock"], c["trip"], c["muted"]
    s = text(24, 34, "System overview: two Basys 3 pole nodes, the metering PCB on board A", c, 18, 650)
    s += text(24, 56, "Pins from the demo XDCs (fpga/demo/), docs/BOARD_A_PINMAP.md and docs/FPGA_GUIDE.md. "
              "Not to scale.", c, 13, 400, mut)

    # ---- radios (top row)
    for x, title, rows in ((340, "Ra-02, board A (docked)", RADIO_A), (650, "Ra-02 (SX1278), board B", RADIO_B)):
        s += box(x, 76, 250, 176, c, title, accent=radio)
        body = [f"{RA_NAME[p]:6s} → {pm} ({fp})" for p, pm, fp in rows]
        pm0 = rows[0][1][:2]
        if pm0 == "JB":     # as built: the leads land on the PCB's ESP32 dock, tracked to the LoRa sockets
            body += ["GND via the PCB (JA5, JA11)", "3.3 V from the PCB's HW-122"]
        else:
            body += [f"GND    → {pm0}5", f"3.3 V  → {pm0}6 (from the Basys)"]
        s += lines(x + 14, 116, body, c, 13)
    s += wire([(590, 120), (650, 120)], c, radio, 1.8, dash=True)
    s += text(620, 112, "radio", c, 12.5, 500, radio, "middle")

    # ---- PCB (left column)
    s += box(20, 76, 290, 444, c, "Smart-meter PCB (board A)", accent=warm)
    s += text(32, 120, "4 leads to board A's Pmod JA (JA3, 5, 8, 11)", c, 13, 400, mut)
    s += box(34, 134, 262, 96, c, "Teensy 4.0 (docked)", fill=c["card"])
    s += lines(46, 172, ["pin 14 (A0): V sense ← SIG_V", "pin 15 (A1): I line ← SIG_IA",
                         "pin 16 (A2): I neutral ← SIG_IB", "TX1 (pin 1) → 100 Ω → JA3"], c, 12.5, gap=15)
    s += box(34, 242, 262, 70, c, "CT screw terminals", fill=c["card"])
    s += lines(46, 284, ["SCT013_L1: line CT, SCT013_N1: neutral", "→ dividers → SIG_IA, SIG_IB"], c, 13)
    s += box(34, 324, 262, 88, c, "Relay driver", fill=c["card"])
    s += lines(46, 366, ["JA8 → 100 Ω → 100 Ω → IRLZ44N gate", "(pull-down to GND); relay coil on 5 V",
                         "contacts: L_FUSED → L_OUT (load)"], c, 13)
    s += box(34, 424, 262, 90, c, "Power and AC", fill=c["card"])
    s += lines(46, 466, ["J_EXT_DC1 5 V → Teensy VIN, relay rail,", "HW-122 3.3 V → the docked Ra-02",
                         "J_AC_IN1 12 V AC in, J_LOAD1 load out"], c, 13)

    # ---- board A (middle column)
    s += box(340, 290, 250, 230, c, "Basys 3, board A", accent=ok)
    s += lines(354, 332, ["Pmod JA ← PCB:", "JA3 → J2 (teensy_rx)", "JA8 → K2 (relay_en)", "JA5, JA11 GND",
                          "Pmod JB ↔ Ra-02 (6 leads)", "Pmod JC: JC1 → K17 (out),", "JC2 → M18 (in), JC5 GND"], c, 13)
    # ---- board B (right column)
    s += box(650, 290, 250, 230, c, "Basys 3, board B", accent=ok)
    s += lines(664, 332, ["Pmod JA ← Ra-02 (above)", "JA3, JA8 open (no PCB)", "Pmod JC: JC2 → M18 (in),",
                          "JC5 GND", "", "Same RTL as board A; only", "the radio pins differ."], c, 13)

    # radio harnesses: board A 6 leads to the PCB's ESP32 dock, board B 8 jumpers
    for x, lab in ((465, "6 leads, via the PCB's ESP32 dock"), (775, "8 jumpers")):
        s += wire([(x, 252), (x, 290)], c, radio, 3)
        s += text(x + 8, 276, lab, c, 12.5, 500, radio)
    # PCB -> board A Pmod JA
    for y, lab in ((330, "JA3 TEENSY_TX"), (352, "JA8 relay gate"), (374, "JA5 / JA11 GND")):
        s += wire([(310, y), (340, y)], c, warm, 2.4)
    s += text(325, 322, "JA", c, 12.5, 650, warm, "middle")

    # fault-copy wire and ground (bottom)
    y1, y2 = 560, 612
    s += wire([(380, 520), (380, y1), (780, y1), (780, 520)], c, warm, 2.4)
    s += wire([(420, 520), (420, y1)], c, warm, 2.4) + dot(420, y1, c, warm) + dot(380, y1, c, warm)
    s += text(370, 548, "JC1", c, 12.5, 650, warm, "end") + text(428, 548, "JC2", c, 12.5, 650, warm)
    s += text(788, 548, "JC2", c, 12.5, 650, warm)
    s += text(600, y1 + 20, "fault copy: A JC1 → A JC2 and B JC2", c, 13, 500, warm, "middle")
    s += wire([(470, 520), (470, y2), (830, y2), (830, 520)], c, c["muted"], 2.2)
    s += text(478, 548, "JC5", c, 12.5, 650, mut) + text(838, 548, "JC5", c, 12.5, 650, mut)
    s += text(650, y2 + 20, "common ground: A JC5 - B JC5", c, 13, 500, mut, "middle")

    # off-board: CTs, adapter, load board
    s += box(20, 538, 290, 140, c, None, dash=True, fill=c["card"])
    s += lines(34, 562, ["Off the board:", "• 5 V adapter → J_EXT_DC1 (only supply;", "   no laptop USB on the Teensy)",
                         "• 2 × SCT-013-030 clip-on CTs, 3 turns", "• 12 V AC isolation transformer and",
                         "   load board → J_AC_IN1 / J_LOAD1"], c, 13, gap=18)
    s += text(340, 664, "Both boards on the laptop by USB (power, JTAG, UART). Board A's radio leads are", c, 13, 400, mut)
    s += text(340, 682, "touch-sensitive: do not handle them during a run (docs/FPGA_GUIDE.md, 6.1).", c, 13, 400, mut)
    return svg_doc(W, H, c, s)



def main():
    check()
    os.makedirs(OUT, exist_ok=True); os.makedirs(SVG, exist_ok=True)
    for theme, c in THEMES.items():
        svg = os.path.join(SVG, f"system_overview_{theme}.svg")
        with open(svg, "w") as f:
            f.write(wiring(c))
        png = os.path.join(OUT, f"system_overview_{theme}.png")
        subprocess.run(["rsvg-convert", "-z", "2", "-o", png, svg], check=True)
        print("wrote", png)


if __name__ == "__main__":
    main()
