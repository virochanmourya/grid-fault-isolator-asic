"""Basys 3 -> metering PCB wiring map (board A), with board B's radio harness and the fault-detect link.

    python3 docs/assets/src/make_basys_map.py      (run from the repository root; needs rsvg-convert, Pillow and Inter)

Writes, in hardware/wiring/:
  basys_pcb_map_dark.png, basys_pcb_map_light.png    screen version (WIRING.md, HARDWARE.md), 2x
  basys_pcb_map_print.pdf                            A4 portrait, the same sheet scaled to the page
SVG sources go to docs/assets/src/svg/. Then shrink the PNGs:
    python3 docs/assets/src/optimize_png.py hardware/wiring/basys_pcb_map_*.png

Sources (read only) and checks; the script stops, drawing nothing, if any two disagree:
  fpga/demo/lora_node_demo_A.xdc   board A: every port's FPGA ball, and its comment table (Pmod JB pin -> ball -> signal)
  fpga/demo/lora_node_demo.xdc     board B: the same for its Pmod JA radio harness
  data/pcb_pins.csv                the PCB netlist: what each header pin is wired to
  pcb3d/leads.py                   board A's Dupont leads (PCB pin, Basys pin, colour), the list the 3D renders use
  BASYS3 below                     the Basys 3's Pmod pin -> FPGA ball map (Digilent Basys-3-Master.xdc, rev C)
Every lead's ball must be the XDC's for its port, the Digilent ball of its Basys pin and the ball in the XDC's own
comment table; its PCB pin must carry the net the signal needs; every XDC port on JA/JB must have a lead (board A).
"""
import os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import make_assembly as A                               # noqa: E402  (fonts, text, palette, swatch: the same style)
from make_wiring import xdc_pins                        # noqa: E402
sys.path.insert(0, os.path.join(HERE, "pcb3d"))
import leads as LD                                      # noqa: E402

ROOT, OUT, SVG = A.ROOT, A.OUT, A.SVG
XDC_A, XDC_B = "fpga/demo/lora_node_demo_A.xdc", "fpga/demo/lora_node_demo.xdc"
T, width, wrap, swatch = A.T, A.width, A.wrap, A.swatch

# Basys 3 Pmod pin -> FPGA ball (Digilent Basys-3-Master.xdc). Pins 5/11 GND, 6/12 3.3 V on every Pmod.
BASYS3 = {"JA": {1: "J1", 2: "L2", 3: "J2", 4: "G2", 7: "H1", 8: "K2", 9: "H2", 10: "G3"},
          "JB": {1: "A14", 2: "A16", 3: "B15", 4: "B16", 7: "A15", 8: "A17", 9: "C15", 10: "C16"},
          "JC": {1: "K17", 2: "M18", 3: "N17", 4: "P18", 7: "L17", 8: "M19", 9: "P17", 10: "R18"}}
POWER = {5: "GND", 11: "GND", 6: "3.3 V", 12: "3.3 V"}
SIG = {"ra_nss": "NSS", "ra_mosi": "MOSI", "ra_sck": "SCK", "ra_miso": "MISO", "ra_nreset": "RST (RESET)",
       "ra_dio0": "DIO0", "teensy_rx": "teensy_rx (Teensy TX1)", "relay_en": "relay_en", "strobe_out": "strobe_out",
       "strobe_in": "strobe_in"}
XDC_NAME = {"ra_nss": "NSS", "ra_mosi": "MOSI", "ra_sck": "SCK", "ra_miso": "MISO", "ra_nreset": "RESET",
            "ra_dio0": "DIO0"}                 # the signal names in the XDCs' comment tables
NOTE_JB_POWER = {"GND": "not wired on board A: the ground goes through JA5 / JA11",
                 "3.3 V": "not wired on board A: the radio's 3.3 V comes from the HW-122 on the PCB"}
RADIO_NOTE = ("Radio leads land on the dock because no Pmod pin on this PCB carries a radio net "
              "(JA9/JA10 carry the FPGA UART through R_JA17/R_JA18).")


def fail(msg):
    sys.exit("make_basys_map: XDC / netlist / leads disagree, nothing drawn:\n  " + msg)


def comment_table(path, port):
    """the XDC's own header table: '##   JB1  (1)     A14   NSS ...' -> {pin: (ball, text)}"""
    out = {}
    for line in open(os.path.join(ROOT, path)):
        m = re.match(rf"##\s+{port}(\d+)\s+\((\d+)\)\s+(\w+)\s+(.*)$", line)
        if m:
            if m.group(1) != m.group(2): fail(f"{path}: comment row {line.strip()!r} numbers differ")
            out[int(m.group(1))] = (m.group(3), m.group(4).strip())
    return out


def pcb_pin(port, n):
    """board A's PCB header pin that a Basys Pmod JA pin plugs onto: JA1-6 -> J_PMOD_TOP1, JA7-12 -> J_PMOD_BOT1"""
    return ("J_PMOD_TOP1", str(n)) if n <= 6 else ("J_PMOD_BOT1", str(n - 6))


def series(net, pins):
    """what a Pmod header net reaches through its series resistor: 'R_JA13 -> TEENSY_TX (J_TNSY_L2.3)'"""
    for (ref, p), (n2, *_ ) in pins.items():
        if n2 == net and ref.startswith("R_"):
            other = pins[(ref, "2" if p == "1" else "1")][0]
            ends = sorted(f"{r}.{q}" for (r, q), v in pins.items() if v[0] == other and (r, q) != (ref, "2" if p == "1" else "1")
                          and not r.startswith("R_G"))
            return ref, other, ends
    return None, None, []


def build():
    pins = LD.pins()
    xa, xb = xdc_pins(XDC_A), xdc_pins(XDC_B)
    inv_a, inv_b = {v: k for k, v in xa.items()}, {v: k for k, v in xb.items()}
    leads = {pm: (ref, pin, port, sig) for ref, pin, pm, port, sig, _ in LD.LEADS}
    jb_c = comment_table(XDC_A, "JB")
    ja_c = comment_table(XDC_B, "JA")
    # the XDC comment tables must give the Digilent balls
    for name, tab, port in (("A", jb_c, "JB"), ("B", ja_c, "JA")):
        for n, (ball, _) in tab.items():
            if BASYS3[port].get(n) != ball: fail(f"XDC {name} comment: {port}{n} = {ball}, Basys 3 map says {BASYS3[port].get(n)}")
    rows = []
    # ---- Pmod JA (board A): plugged onto the PCB's two Pmod headers by leads
    for n in range(1, 13):
        bp = f"JA{n}"
        ball = BASYS3["JA"].get(n, POWER.get(n))
        port = inv_a.get(ball)
        ref, p = pcb_pin("JA", n)
        net = pins[(ref, p)][0]
        lead = leads.get(bp)
        if lead and (lead[0], lead[1]) != (ref, p): fail(f"lead {bp} lands on {lead[0]}.{lead[1]}, the header pin is {ref}.{p}")
        if port and not lead: fail(f"XDC A drives {port} on {bp} ({ball}) but there is no lead")
        if lead and lead[2] and xa.get(lead[2]) != ball: fail(f"lead {bp}: XDC A puts {lead[2]} on {xa.get(lead[2])}, not {ball}")
        if lead and lead[2] and lead[2] != port: fail(f"lead {bp}: port {lead[2]} but the XDC's port on {ball} is {port}")
        if lead and net != LD.NET[lead[3]]: fail(f"lead {bp}: {ref}.{p} is net {net}, the signal needs {LD.NET[lead[3]]}")
        if lead:
            sig = SIG.get(lead[2], "GND")
            r, other, ends = series(net, pins) if net != "GND" else (None, None, [])
            note = (f"through {r} -> {other}" + (f" ({', '.join(ends)})" if ends else "") if r else "PCB ground")
            if lead[2] == "relay_en": note += " -> R_G1 -> Q1 gate"
            rows.append(("JA", bp, ball if n not in POWER else "-", sig, LD.colour(lead[3]), f"{ref}.{p}", net, note))
        elif net != "NC":
            r, other, ends = series(net, pins)
            rows.append(("JA", bp, ball, "-", None, "-", net,
                         f"not wired (unused): {ref}.{p} -> {r} -> {other} ({', '.join(ends)}); board A drives nothing here"))
        else:
            rows.append(("JA", bp, ball if n not in POWER else "-", POWER.get(n, "-"), None, "-", f"({ref}.{p} NC)",
                         "no PCB connection"))
    # ---- Pmod JB (board A): the radio, exception leads to the ESP32 dock's sockets
    for n in range(1, 13):
        bp = f"JB{n}"
        ball = BASYS3["JB"].get(n)
        port = inv_a.get(ball) if ball else None
        lead = leads.get(bp)
        if n in POWER:
            if lead: fail(f"lead on {bp} ({POWER[n]})")
            rows.append(("JB", bp, "-", POWER[n], None, "-", "-", NOTE_JB_POWER[POWER[n]])); continue
        if port and not lead: fail(f"XDC A drives {port} on {bp} ({ball}) but there is no lead")
        if lead and xa.get(lead[2]) != ball: fail(f"lead {bp}: XDC A puts {lead[2]} on {xa.get(lead[2])}, Basys {bp} is {ball}")
        cball, ctext = jb_c.get(n, (None, ""))
        if cball != ball: fail(f"XDC A comment table: JB{n} = {cball}, Basys 3 map {ball}")
        if not lead:
            rows.append(("JB", bp, ball, "-", None, "-", "-", "not used (no port in the XDC)")); continue
        ref, p = lead[0], lead[1]
        net = pins[(ref, p)][0]
        if net != LD.NET[lead[3]]: fail(f"lead {bp}: {ref}.{p} is net {net}, the radio needs {LD.NET[lead[3]]}")
        if not ctext.upper().startswith(XDC_NAME[lead[2]]):
            fail(f"XDC A comment: JB{n} is {ctext!r}, the lead carries {SIG[lead[2]]}")
        on_pmod = [f"{r}.{q}" for (r, q), v in pins.items() if v[0] == net and r.startswith("J_PMOD")]
        if on_pmod: fail(f"{net} reaches the Pmod header at {on_pmod}: the lead must land there, not on the dock")
        sock = [f"{r}.{q}" for (r, q), v in pins.items() if v[0] == net and r.startswith("J_LORA")]
        rows.append(("JB", bp, ball, SIG[lead[2]], LD.colour(lead[3]), f"{ref}.{p}", net,
                     f"exception: no Pmod pin on the PCB; track to {', '.join(sock)} (Ra-02 {SIG[lead[2]].split(' ')[0]})"))
    # ---- board B: the XDC's radio ports on its own Pmod JA
    b_rows = []
    for port in ("ra_nss", "ra_mosi", "ra_sck", "ra_miso", "ra_nreset", "ra_dio0"):
        ball = xb[port]
        n = next((k for k, v in BASYS3["JA"].items() if v == ball), None)
        if n is None: fail(f"XDC B: {port} on {ball}, not a Pmod JA pin")
        cball, ctext = ja_c.get(n, (None, ""))
        if cball != ball: fail(f"XDC B comment: JA{n} = {cball}, constraint {ball}")
        if not ctext.upper().startswith(XDC_NAME[port]): fail(f"XDC B comment: JA{n} is {ctext!r}, constraint {port}")
        b_rows.append((f"JA{n}", ball, SIG[port].split(" ")[0]))
    # ---- fault-detect link: the same strobe pins on both boards
    for name, x in (("A", xa), ("B", xb)):
        if x["strobe_out"] != BASYS3["JC"][1] or x["strobe_in"] != BASYS3["JC"][2]:
            fail(f"XDC {name}: strobe_out {x['strobe_out']}, strobe_in {x['strobe_in']}; JC1 {BASYS3['JC'][1]}, JC2 {BASYS3['JC'][2]}")
    for port in ("teensy_rx", "relay_en"):
        if xa[port] != xb[port]: fail(f"{port}: A {xa[port]}, B {xb[port]}")
    return rows, b_rows


def check_stale(svg, name):
    """none of the assembly sheet's stale texts (make_assembly.STALE) in the map's labels"""
    import html
    text = " ".join(html.unescape(t) for t in re.findall(r"<text(?![^>]*stroke=)[^>]*>([^<]*)</text>", svg))
    for pat in A.STALE:
        m = re.search(pat, text)
        if m: sys.exit(f"{name}: stale text {m.group(0)!r}")


# ------------------------------------------------------------------ drawing
CELL = 24.0


def pmod_svg(x, y, name, rows, c, fs):
    """a Basys 3 Pmod, front view (looking into the connector): top row 6 5 4 3 2 1, bottom row 12 11 10 9 8 7, as in
    the Basys 3 reference manual's Pmod figure; returns the svg and each pin's cell centre"""
    used = {r[1]: r for r in rows if r[0] == name}
    s, pos = [], {}
    w, h = 6 * CELL + 16, 2 * CELL + 16
    s.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="5" fill="{c["body"]}" stroke="{c["body_s"]}" stroke-width="1.2"/>')
    s.append(T(x, y - 44, f"Basys 3 board A: Pmod {name}", fs * 1.05, c["text"], 650))
    for row, base in ((0, 1), (1, 7)):
        for k in range(6):
            n = base + 5 - k
            cx, cy = x + 8 + k * CELL + CELL / 2, y + 8 + row * CELL + CELL / 2
            pos[n] = (cx, cy)
            r = used.get(f"{name}{n}")
            col = r[4][1] if r and r[4] else None
            fill = col or c["card"]
            sq = n in (1, 7)
            if sq: s.append(f'<rect x="{cx - 9}" y="{cy - 9}" width="18" height="18" fill="{fill}" stroke="{c["text"]}" stroke-width="1.1"/>')
            else: s.append(f'<circle cx="{cx}" cy="{cy}" r="9" fill="{fill}" stroke="{c["muted"] if not col else c["text"]}" stroke-width="1.1"/>')
            txt = "#ffffff" if col and col not in ("#ecebe6", "#f0c818", "#f27fb0", "#8b8f94") else c["text"] if not col else "#111111"
            s.append(T(cx, cy + fs * 0.33, str(n), fs * 0.82, txt, 650, "middle"))
    s.append(T(x, y + h + 52, "front view, pin 1 at the right", fs * 0.72, c["muted"]))
    s.append(T(x, y + h + 52 + fs * 0.95, "5, 11 = GND; 6, 12 = 3.3 V", fs * 0.72, c["muted"]))
    return "".join(s), pos, (x, y, w, h)


def header_svg(x, y, ref, n, title, rows, c, fs):
    """a PCB header (1 x n), parts side, pin 1 (square) at the left"""
    used = {r[5]: r for r in rows if r[4]}
    s, pos = [], {}
    w, h = n * 22 + 8, 30
    s.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="3" fill="{c["body"]}" stroke="{c["body_s"]}" stroke-width="1.1"/>')
    s.append(T(x, y + h + fs * 1.25, title, fs * 0.88, c["text"], 600))
    for k in range(n):
        p = k + 1
        cx, cy = x + 4 + k * 22 + 11, y + h / 2
        pos[p] = (cx, cy)
        r = used.get(f"{ref}.{p}")
        col = r[4][1] if r else None
        if p == 1: s.append(f'<rect x="{cx - 8}" y="{cy - 8}" width="16" height="16" fill="{col or c["card"]}" stroke="{c["text"] if col else c["muted"]}" stroke-width="1"/>')
        else: s.append(f'<circle cx="{cx}" cy="{cy}" r="8" fill="{col or c["card"]}" stroke="{c["text"] if col else c["muted"]}" stroke-width="1"/>')
        txt = "#111111" if col in ("#ecebe6", "#f0c818", "#f27fb0", "#8b8f94") else "#ffffff" if col else c["muted"]
        s.append(T(cx, cy + fs * 0.3, str(p), fs * 0.7, txt, 600, "middle"))
    return "".join(s), pos, (x, y, w, h)


def crossings(paths):
    """how many times the axis-aligned polylines of different leads cross"""
    segs = [(i, a, b) for i, pts in enumerate(paths) for a, b in zip(pts, pts[1:]) if a != b]
    n = 0
    for i, (a1, b1) in ((i, (a, b)) for i, a, b in segs if a[1] == b[1]):           # horizontal
        for j, (a2, b2) in ((j, (a, b)) for j, a, b in segs if a[0] == b[0]):       # vertical
            if i == j: continue
            x, y = a2[0], a1[1]
            if min(a1[0], b1[0]) < x < max(a1[0], b1[0]) and min(a2[1], b2[1]) < y < max(a2[1], b2[1]): n += 1
    return n


def route(led, pmods, hpos, c):
    """each lead: up (top row) or down (bottom row) out of the Basys Pmod, right to its own vertical channel, to its
    approach track over the PCB header, then down into the pin. Exit tracks: the pin nearest the channels closest to
    the connector; approach tracks: the pin furthest right highest; channel order: the fewest crossings."""
    import itertools
    out, x0 = [], 262
    for port in ("JA", "JB"):
        grp = [r for r in led if r[0] == port]
        pos, box = pmods[port]
        ey = {}
        for top in (True, False):
            side = sorted([r for r in grp if (int(r[1][2:]) <= 6) == top], key=lambda r: -pos[int(r[1][2:])][0])
            for k, r in enumerate(side, 1):
                ey[r[1]] = (box[1] - 4 - 7 * k) if top else (box[1] + box[3] + 4 + 7 * k)
        ay = {}
        for ref in {r[5].split(".")[0] for r in grp}:
            on = sorted([r for r in grp if r[5].startswith(ref + ".")], key=lambda r: int(r[5].split(".")[1]))
            for k, r in enumerate(on):
                ay[r[1]] = hpos[ref][1][1] - 8 - 7 * k
        def paths(order):
            out_ = []
            for k, r in enumerate(order):
                sx, sy = pos[int(r[1][2:])]
                ref, pn = r[5].split(".")
                tx, ty = hpos[ref][0][int(pn)]
                chx = x0 + 26 * k
                out_.append([(sx, sy), (sx, ey[r[1]]), (chx, ey[r[1]]), (chx, ay[r[1]]), (tx, ay[r[1]]), (tx, ty)])
            return out_
        best = min(itertools.permutations(grp), key=lambda o: crossings(paths(o)))
        for r, pts in zip(best, paths(best)):
            out.append(wire(pts, r[4][1], c))
        print(f"{port}: {crossings(paths(best))} crossings")
    return out


def wire(pts, col, c):
    d = " ".join(f"{'M' if i == 0 else 'L'}{x:.1f},{y:.1f}" for i, (x, y) in enumerate(pts))
    return (f'<path d="{d}" fill="none" stroke="{c["muted"]}" stroke-width="5.2" stroke-linejoin="round" stroke-linecap="round"/>'
            f'<path d="{d}" fill="none" stroke="{col}" stroke-width="3.4" stroke-linejoin="round" stroke-linecap="round"/>')


def table(x, y, cols, rows, c, fs, widths, shade=None):
    """rows of cells; a cell may be ('sw', hex, text). Returns svg, height."""
    s, lh = [], fs * 1.55
    yy = y + fs * 1.2
    for j, h in enumerate(cols):
        s.append(T(x + sum(widths[:j]), yy, h, fs * 0.92, c["muted"], 650))
    yy += fs * 0.5
    s.append(f'<line x1="{x}" y1="{yy:.1f}" x2="{x + sum(widths) - 6}" y2="{yy:.1f}" stroke="{c["border"]}" stroke-width="1"/>')
    for i, r in enumerate(rows):
        lines = [wrap(str(v[2] if isinstance(v, tuple) else v), fs, widths[j] - 10) for j, v in enumerate(r)]
        n = max(len(l) for l in lines)
        if shade and shade(i):
            s.append(f'<rect x="{x - 4}" y="{yy + 1:.1f}" width="{sum(widths) - 2}" height="{n * lh:.1f}" fill="{c["panel"]}"/>')
        for j, v in enumerate(r):
            xx = x + sum(widths[:j])
            if isinstance(v, tuple):
                s.append(swatch(xx, yy + lh * 0.78, v[1], c, fs)); xx += fs * 1.5
            for k, ln in enumerate(lines[j]):
                s.append(T(xx, yy + lh * 0.78 + k * lh, ln, fs, c["text"], 600 if j == 1 else 400))
        yy += n * lh
        s.append(f'<line x1="{x}" y1="{yy:.1f}" x2="{x + sum(widths) - 6}" y2="{yy:.1f}" stroke="{c["border"]}" stroke-width="0.6"/>')
    return "".join(s), yy - y


def sheet(theme, rows, b_rows):
    c = A.palette(theme)
    W, fs = 1000.0, 12.0
    body = [T(24, 36, "Basys 3 → metering PCB: wiring map (board A), every lead", 20, c["text"], 650)]
    for i, ln in enumerate(wrap(f"Pins and balls from board A's XDC ({XDC_A}), checked against the PCB netlist and the "
                                "Basys 3 pin map; lead colours as in the 3D renders (leads.py). Board B's radio and the "
                                "fault link at the bottom.", 12, 950)):
        body.append(T(24, 58 + i * 16, ln, 12, c["muted"]))
    # connectors
    ja_s, ja_p, ja_b = pmod_svg(40, 170, "JA", rows, c, fs)
    jb_s, jb_p, jb_b = pmod_svg(40, 420, "JB", rows, c, fs)
    hx = 610
    heads = {"J_PMOD_TOP1": (hx, 170, 6, "J_PMOD_TOP1: JA1-6"),
             "J_PMOD_BOT1": (hx + 190, 170, 6, "J_PMOD_BOT1: JA7-12"),
             "J_ESP_J3": (hx, 400, 15, "J_ESP_J3: ESP32 dock, row J3 (no ESP32 fitted)"),
             "J_ESP_J2": (hx, 490, 15, "J_ESP_J2: ESP32 dock, row J2")}
    body += [ja_s, jb_s]
    hpos = {}
    for ref, (x, y, n, title) in heads.items():
        s, p, b = header_svg(x, y, ref, n, title, rows, c, fs)
        body.append(s); hpos[ref] = (p, b)
    body.append(T(hx, 106, "PCB headers, parts side, pin 1 (square) at the left", fs * 0.8, c["muted"]))
    body.append(T(hx, 320, "Radio: the exception (no Pmod pin on the PCB carries a radio net)", fs * 0.8, c["muted"]))
    # leads: out of the Pmod (up from the top row, down from the bottom row), along a channel, into the header pin from above
    k = body.index(ja_s)                         # the leads under the connectors
    body[k:k] = route([r for r in rows if r[4]], {"JA": (ja_p, ja_b), "JB": (jb_p, jb_b)}, hpos, c)
    # table
    y = 590
    cols = ["Basys port", "Basys pin", "FPGA ball", "Signal", "Lead colour", "Lands on PCB", "PCB net", "Note"]
    widths = [70, 62, 66, 140, 82, 104, 112, 324]
    trows = [(r[0], r[1], r[2], r[3], ("sw", r[4][1], r[4][0]) if r[4] else "-", r[5], r[6], r[7]) for r in rows]
    tb, th = table(24, y, cols, trows, c, fs * 0.86, widths, shade=lambda i: trows[i][4] != "-")
    body.append(tb)
    y += th + 22
    for ln in wrap(RADIO_NOTE, fs, 950):
        body.append(T(24, y, ln, fs, c["text"], 600)); y += fs * 1.4
    y += 12
    # board B and the fault link
    bw = 470
    lines_b = [f"{ball} {pm}: {sig}" for pm, ball, sig in b_rows]
    bx = [("Board B (no PCB): Ra-02 wired straight to its own Pmod JA",
           [", ".join(f"{pm} ({ball}) {sig}" for pm, ball, sig in b_rows) + "; GND JA5, 3.3 V JA6 (XDC: " + XDC_B + ").",
            "JA3 and JA8 stay open on board B (its XDC keeps teensy_rx / relay_en there, unused)."]),
          ("Fault-detect link and common ground (both XDCs)",
           ["Board A JC1 (K17, strobe_out) → board A JC2 AND board B JC2 (M18, strobe_in); a breadboard row works.",
            "Common ground: board A JC5 → board B JC5.", "Both boards: same strobe pins in both XDCs."])]
    hs = []
    for i, (title, items) in enumerate(bx):
        s, h = A.text_box(24 + i * (bw + 14), y, bw, title, items, c, fs * 0.92)
        body.append(s); hs.append(h)
    H = y + max(hs) + 44
    body.append(T(24, H - 18, "Generated by docs/assets/src/make_basys_map.py (checks the XDCs, the netlist and leads.py "
                  "against each other). Assembly sheet: assembly_parts_side_*.png.", 11, c["muted"]))
    return W, H, (f'<rect x="0" y="0" width="{W}" height="{H}" rx="14" fill="{c["card"]}" stroke="{c["border"]}"/>'
                  + "".join(body))


def main():
    rows, b_rows = build()
    os.makedirs(OUT, exist_ok=True); os.makedirs(SVG, exist_ok=True)
    for theme in ("dark", "light"):
        W, H, inner = sheet(theme, rows, b_rows)
        src = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H:.0f}" viewBox="0 0 {W} {H:.1f}">{inner}</svg>'
        check_stale(src, f"map {theme}")
        p = os.path.join(SVG, f"basys_pcb_map_{theme}.svg"); open(p, "w").write(src)
        png = os.path.join(OUT, f"basys_pcb_map_{theme}.png")
        subprocess.run(["rsvg-convert", "-z", "2", "-o", png, p], check=True); print("wrote", png)
        if theme == "light":       # A4 portrait (595 x 842 pt), the sheet scaled to the page with a 10 mm margin
            pw, ph, mg = 595.0, 842.0, 28.35
            k = min((pw - 2 * mg) / W, (ph - 2 * mg) / H)
            src = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{pw:.0f}pt" height="{ph:.0f}pt" viewBox="0 0 {pw} {ph}">'
                   f'<rect width="{pw}" height="{ph}" fill="#ffffff"/>'
                   f'<g transform="translate({(pw - W * k) / 2:.2f} {mg}) scale({k:.5f})">{inner}</g></svg>')
            p = os.path.join(SVG, "basys_pcb_map_print.svg"); open(p, "w").write(src)
            pdf = os.path.join(OUT, "basys_pcb_map_print.pdf")
            subprocess.run(["rsvg-convert", "-f", "pdf", "-d", "72", "-p", "72", "-o", pdf, p], check=True); print("wrote", pdf)
    print(f"checks: {len([r for r in rows if r[4]])} leads; every ball = XDC A = Basys 3 map = XDC comment table; every "
          f"lead's PCB pin on its net; no radio net on a Pmod header pin; board B {len(b_rows)} radio pins; JC strobe pins "
          "the same in both XDCs")
    for r in rows:
        print(" | ".join(str(v[0] if isinstance(v, tuple) else v) for v in r))
    print("board B:", b_rows)


if __name__ == "__main__":
    main()
