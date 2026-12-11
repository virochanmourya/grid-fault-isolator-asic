"""Board A's links between the metering PCB and Basys 3 board A, as built: Dupont jumper leads, one per signal, each
coloured by its signal type. The one list used by the renders (blender_parts.leads), the viewer hotspots
(make_pcb3d.py), the wiring drawing (make_assembly.py) and the colour legend in hardware/wiring/WIRING.md.

As built (owner, 11 Dec 2026): the Ra-02 breakout is docked in the PCB's LoRa sockets (J_LORA_L1 / J_LORA_R1) and
runs from the HW-122 3.3 V module (+3V3_RF); no ESP32 is fitted. The FPGA reaches the radio through the ESP32 dock's
sockets, whose tracks go to the LoRa sockets, and reaches the Teensy and the relay through the Pmod headers. Leads
only where the FPGA needs a signal, plus the two grounds; the radio's ground is the PCB's own (through its socket).

check() tests every row against the netlist (data/pcb_pins.csv) and the board-A demo XDC.
"""
import csv
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "../../../.."))

# signal type -> (colour name, hex for the renders and the drawings)
COLOURS = {
    "GND": ("black", "#1b1b1d"),
    "3.3 V": ("red", "#d22b25"),
    "5 V": ("orange", "#ee7a1a"),
    "SCK": ("white", "#ecebe6"),
    "MOSI": ("blue", "#2160d0"),
    "MISO": ("green", "#1f9a45"),
    "NSS": ("yellow", "#f0c818"),
    "RST": ("purple", "#7a3fb8"),
    "DIO0": ("brown", "#7b4a24"),
    "TEENSY_TX": ("grey", "#8b8f94"),
    "RELAY": ("pink", "#f27fb0"),
}

# (PCB connector, pin, Basys 3 board A Pmod pin, XDC port or None, signal type, what it is)
LEADS = [
    ("J_ESP_J3", "8", "JB1", "ra_nss", "NSS", "Ra-02 NSS (chip select)"),
    ("J_ESP_J3", "1", "JB2", "ra_mosi", "MOSI", "Ra-02 MOSI"),
    ("J_ESP_J3", "7", "JB4", "ra_sck", "SCK", "Ra-02 SCK (SPI clock)"),
    ("J_ESP_J3", "6", "JB7", "ra_miso", "MISO", "Ra-02 MISO"),
    ("J_ESP_J2", "11", "JB9", "ra_nreset", "RST", "Ra-02 reset"),
    ("J_ESP_J2", "9", "JB10", "ra_dio0", "DIO0", "Ra-02 DIO0 (interrupt)"),
    ("J_PMOD_TOP1", "3", "JA3", "teensy_rx", "TEENSY_TX", "Teensy TX1 frames to the FPGA"),
    ("J_PMOD_TOP1", "5", "JA5", None, "GND", "ground"),
    ("J_PMOD_BOT1", "2", "JA8", "relay_en", "RELAY", "relay gate drive (Q1)"),
    ("J_PMOD_BOT1", "5", "JA11", None, "GND", "ground"),
]

# the net each lead must land on, and for the radio the LoRa-socket pin and Ra-02 signal the track reaches
NET = {"NSS": "LORA_CS_N", "MOSI": "LORA_MOSI", "SCK": "LORA_SCLK", "MISO": "LORA_MISO", "RST": "LORA_RST_N",
       "DIO0": "LORA_DIO0", "TEENSY_TX": "N_JA3", "RELAY": "N_JA8", "GND": "GND"}
RA02 = {"J_LORA_L1": ["GND", "GND", "3.3V", "RST", "DIO0", "DIO1", "DIO2", "DIO3"],      # the breakout's silkscreen,
        "J_LORA_R1": ["GND", "NSS", "MOSI", "MISO", "SCK", "DIO5", "DIO4", "GND"]}      # pin 1 first (square pads)

# the lead groups (viewer hotspots, drawing): connector -> (title, Basys header)
GROUPS = {"J_ESP_J3": "Pmod JB", "J_ESP_J2": "Pmod JB", "J_PMOD_TOP1": "Pmod JA", "J_PMOD_BOT1": "Pmod JA"}


def colour(sig):
    return COLOURS[sig]


def pins():
    out = {}
    for r in csv.reader(l for l in open(os.path.join(ROOT, "docs/assets/src/data/pcb_pins.csv")) if not l.startswith("#")):
        if r and r[0] != "ref":
            out[(r[0], r[1])] = (r[2], float(r[3]), float(r[4]))
    return out


def fpga_pins():
    p = {}
    for line in open(os.path.join(ROOT, "fpga/demo/lora_node_demo_A.xdc")):
        m = re.search(r"PACKAGE_PIN\s+(\w+).*get_ports\s+(\w+)\]", line)
        if m: p[m.group(2)] = m.group(1)
    return p


PMOD_FPGA = {"JB1": "A14", "JB2": "A16", "JB4": "B16", "JB7": "A15", "JB9": "C15", "JB10": "C16", "JA3": "J2", "JA8": "K2"}


def trace(pp=None):
    """every lead: (PCB pin, Basys pin, FPGA pin, net, radio socket pin or '', Ra-02 signal or '', signal, colour)"""
    pp = pp or pins()
    rows = []
    for ref, pin, pm, port, sig, what in LEADS:
        net = pp[(ref, pin)][0]
        sock, ra = "", ""
        if ref.startswith("J_ESP"):
            hits = [(r, p) for (r, p), v in pp.items() if r.startswith("J_LORA") and v[0] == net]
            assert len(hits) == 1, (ref, pin, net, hits)
            sock = f"{hits[0][0]}.{hits[0][1]}"
            ra = RA02[hits[0][0]][int(hits[0][1]) - 1]
        rows.append((f"{ref}.{pin}", pm, PMOD_FPGA.get(pm, "–"), net, sock, ra, sig, colour(sig)[0]))
    return rows


def check():
    pp, fx = pins(), fpga_pins()
    probs = []
    for ref, pin, pm, port, sig, what in LEADS:
        net = pp[(ref, pin)][0]
        if net != NET[sig]: probs.append(f"{ref}.{pin}: net {net}, want {NET[sig]}")
        if port and fx.get(port) != PMOD_FPGA[pm]: probs.append(f"{pm}: XDC has {port} on {fx.get(port)}")
    for row in trace(pp):
        if row[5] and row[5] != {"NSS": "NSS", "MOSI": "MOSI", "SCK": "SCK", "MISO": "MISO", "RST": "RST",
                                 "DIO0": "DIO0"}.get([l for l in LEADS if f"{l[0]}.{l[1]}" == row[0]][0][4]):
            probs.append(f"{row[0]} reaches Ra-02 {row[5]}")
    for sock, names in RA02.items():                      # the breakout's power pins on the right nets
        for i, n in enumerate(names):
            net = pp[(sock, str(i + 1))][0]
            if n == "GND" and net not in ("GND",): probs.append(f"{sock}.{i + 1} {n} on {net}")
            if n == "3.3V" and net != "+3V3_RF": probs.append(f"{sock}.{i + 1} {n} on {net}")
    if len({colour(l[4])[0] for l in LEADS if l[4] != "GND"}) != len([l for l in LEADS if l[4] != "GND"]):
        probs.append("two signals share a colour")
    if probs:
        raise SystemExit("leads: " + "; ".join(probs))
    return len(LEADS)


if __name__ == "__main__":
    check()
    for r in trace():
        print(" | ".join(r))
