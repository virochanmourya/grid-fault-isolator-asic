"""README diagrams, hand-drawn as SVG in a dark and a light variant, exported to PNG at 2x with rsvg-convert.

    python3 docs/assets/src/make_diagrams.py        (run from the repository root; needs rsvg-convert and the Inter font)

concept_{dark,light}.png       street with and without selective isolation
architecture_{dark,light}.png  Sense -> Detect -> Agree -> Isolate, and the two forms of the same RTL
The SVG sources are written next to the PNGs' generator in docs/assets/src/svg/.
"""
import os, subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.abspath(os.path.join(HERE, ".."))
SVG = os.path.join(HERE, "svg")

THEMES = {
    "dark": dict(bg="#0d1117", card="#0d1117", border="#30363d", text="#e6edf3", muted="#8b949e", line_dead="#3d444d",
                 live="#e3b341", window="#f2cc60", house="#1f2630", house_dead="#21262d", house_stroke="#8b949e",
                 dead_stroke="#3d444d", trip="#f0883e", lock="#2fbfae", radio="#79a8ff", panel="#161b22", on_accent="#0d1117"),
    "light": dict(bg="#ffffff", card="#ffffff", border="#d0d7de", text="#1f2328", muted="#59636e", line_dead="#c8d1da",
                  live="#bf8700", window="#f2cc60", house="#ffffff", house_dead="#e6eaef", house_stroke="#59636e",
                  dead_stroke="#c8d1da", trip="#d1601f", lock="#1a9e8f", radio="#3b6fd8", panel="#f6f8fa", on_accent="#ffffff"),
}
FONT = "font-family=\"Inter, 'DejaVu Sans', sans-serif\""


def svg_doc(w, h, c, body):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">'
            f'<rect x="0.5" y="0.5" width="{w - 1}" height="{h - 1}" rx="14" fill="{c["card"]}" stroke="{c["border"]}"/>'
            f'{body}</svg>')


def text(x, y, s, c, size=15, weight=400, color=None, anchor="start"):
    return (f'<text x="{x}" y="{y}" {FONT} font-size="{size}" font-weight="{weight}" fill="{color or c["text"]}" '
            f'text-anchor="{anchor}">{s}</text>')


# ------------------------------------------------------------------ concept: the street
def transformer(x, y, c, on):
    col = c["live"] if on else c["dead_stroke"]
    return (f'<rect x="{x - 26}" y="{y - 22}" width="52" height="44" rx="8" fill="{c["panel"]}" stroke="{col}" stroke-width="2.2"/>'
            f'<circle cx="{x - 7}" cy="{y}" r="11" fill="none" stroke="{col}" stroke-width="2.4"/>'
            f'<circle cx="{x + 7}" cy="{y}" r="11" fill="none" stroke="{col}" stroke-width="2.4"/>')


def pole(x, L, ground, c, state=None):
    col = {"trip": c["trip"], "lock": c["lock"]}.get(state, c["muted"])
    w = 3.4 if state else 2.6
    s = (f'<line x1="{x}" y1="{L - 14}" x2="{x}" y2="{ground}" stroke="{col}" stroke-width="{w}" stroke-linecap="round"/>'
         f'<line x1="{x - 13}" y1="{L - 6}" x2="{x + 13}" y2="{L - 6}" stroke="{col}" stroke-width="{w}" stroke-linecap="round"/>')
    if state:  # the node on the pole: a filled box, open switch drawn as a gap in the line elsewhere
        s += f'<rect x="{x - 9}" y="{L + 14}" width="18" height="18" rx="4" fill="{col}"/>'
    return s


def house(x, ground, c, lit):
    w, h = 34, 24
    fill = c["house"] if lit else c["house_dead"]
    stroke = c["house_stroke"] if lit else c["dead_stroke"]
    s = (f'<path d="M{x - w / 2},{ground} v-{h} l{w / 2},-15 l{w / 2},15 v{h} z" fill="{fill}" stroke="{stroke}" '
         f'stroke-width="1.8" stroke-linejoin="round"/>')
    win = c["window"] if lit else c["house_dead"]
    wstroke = c["window"] if lit else c["dead_stroke"]
    s += f'<rect x="{x - 6}" y="{ground - 16}" width="12" height="10" rx="1.5" fill="{win}" stroke="{wstroke}" stroke-width="1.2"/>'
    if lit:
        s += f'<circle cx="{x}" cy="{ground - 11}" r="15" fill="{c["window"]}" opacity="0.16"/>'
    return s


def bolt(x, y, c):
    return (f'<path d="M{x + 4},{y - 20} L{x - 9},{y + 2} L{x},{y + 2} L{x - 5},{y + 20} L{x + 10},{y - 4} L{x + 1},{y - 4} Z" '
            f'fill="{c["trip"]}" stroke="{c["card"]}" stroke-width="1.5" stroke-linejoin="round"/>')


def waves(x, y, c, direction):
    """Radio arcs from a pole top towards its neighbour (direction +1 = right, -1 = left)."""
    s = ""
    for r in (9, 16, 23):
        x1, x2 = x + direction * r * 0.5, x + direction * r * 0.5
        s += (f'<path d="M{x1:.1f},{y - r * 0.87:.1f} A{r},{r} 0 0 {1 if direction > 0 else 0} {x2:.1f},{y + r * 0.87:.1f}" '
              f'fill="none" stroke="{c["radio"]}" stroke-width="2.4" stroke-linecap="round" opacity="{1.12 - r / 30:.2f}"/>')
    return s


def street(y0, c, smart):
    L = y0 + 74            # overhead line
    ground = L + 78
    TR1, TR2 = 64, 856
    P = [160, 280, 400, 520, 640, 760]
    FAULT = (P[2] + P[3]) / 2
    s = f'<line x1="36" y1="{ground}" x2="884" y2="{ground}" stroke="{c["border"]}" stroke-width="1.5"/>'
    # line segments: (x1, x2, energised)
    segs = [(TR1 + 26, P[0]), (P[0], P[1]), (P[1], P[2]), (P[2], P[3]), (P[3], P[4]), (P[4], P[5]), (P[5], TR2 - 26)]
    for k, (a, b) in enumerate(segs):
        if not smart:
            live = False
        else:
            live = k != 3
        col = c["live"] if live else c["line_dead"]
        dash = '' if live else ' stroke-dasharray="7 6"'
        s += f'<line x1="{a}" y1="{L - 6}" x2="{b}" y2="{L - 6}" stroke="{col}" stroke-width="3"{dash}/>'
    s += transformer(TR1, L - 6, c, smart)
    s += transformer(TR2, L - 6, c, smart)
    # houses: two per span between poles
    for k in range(5):
        mid = (P[k] + P[k + 1]) / 2
        lit = smart and k != 2
        for dx in (-24, 24):
            s += house(mid + dx, ground, c, lit)
            col = c["live"] if lit else c["line_dead"]
            s += f'<line x1="{mid + dx}" y1="{L - 6}" x2="{mid + dx}" y2="{ground - 40}" stroke="{col}" stroke-width="1.2" opacity="0.7"/>'
    for k, x in enumerate(P):
        st = ("trip" if k == 2 else "lock" if k == 3 else None) if smart else None
        s += pole(x, L, ground, c, st)
    s += bolt(FAULT, L - 6, c)
    if smart:
        s += waves(P[2] + 10, L - 24, c, +1) + waves(P[3] - 10, L - 24, c, -1)
        s += text(P[2] - 14, L - 26, "TRIPS", c, 15, 700, c["trip"], "end")
        s += text(P[3] + 14, L - 26, "LOCKED OUT", c, 15, 700, c["lock"], "start")
    s += text(TR1, L + 38, "supply", c, 14, 500, c["muted"], "middle")
    s += text(TR2, L + 38, "2nd supply", c, 14, 500, c["muted"], "middle")
    return s


def concept(c):
    W, H = 920, 490
    body = text(32, 44, "Today: one fault, whole line dark", c, 19, 650)
    body += street(48, c, smart=False)
    body += f'<line x1="32" y1="224" x2="888" y2="224" stroke="{c["border"]}" stroke-width="1"/>'
    body += text(32, 262, "With smart poles: only the two poles at the fault open", c, 19, 650)
    body += street(266, c, smart=True)
    # the hardware isolates; re-feeding the spans past the fault from a 2nd supply: closing the tie is a utility action,
    # closing the poles from the tie side needs the control-centre CLOSE command (future work); both shown in the grid demo
    body += text(32, 450, "Spans past the fault re-fed from the 2nd supply, as in the grid demo: closing the tie is a utility action,",
                 c, 13.5, 400, c["muted"])
    body += text(32, 470, "and the pole CLOSE command is future work (not in the RTL). The hardware does the isolation.",
                 c, 13.5, 400, c["muted"])
    return svg_doc(W, H, c, body)


# ------------------------------------------------------------------ architecture strip
def icon_sense(x, y, c):
    col = c["text"]
    return (f'<circle cx="{x}" cy="{y}" r="24" fill="none" stroke="{col}" stroke-width="2.4"/>'
            f'<circle cx="{x}" cy="{y}" r="15" fill="none" stroke="{c["muted"]}" stroke-width="1.6"/>'
            f'<line x1="{x - 40}" y1="{y}" x2="{x + 40}" y2="{y}" stroke="{c["live"]}" stroke-width="3" stroke-linecap="round"/>')


def icon_detect(x, y, c):
    pts = []
    for i in range(41):
        t = i / 40
        import math
        a = 9 if t < 0.55 else 22
        pts.append(f"{x - 40 + 80 * t:.1f},{y + 4 - a * math.sin(t * 6 * math.pi):.1f}")
    return (f'<line x1="{x - 42}" y1="{y - 12}" x2="{x + 42}" y2="{y - 12}" stroke="{c["trip"]}" stroke-width="1.8" stroke-dasharray="5 4"/>'
            f'<polyline points="{" ".join(pts)}" fill="none" stroke="{c["text"]}" stroke-width="2.4" stroke-linejoin="round"/>')


def icon_agree(x, y, c):
    s = ""
    for px in (x - 30, x + 30):
        s += (f'<line x1="{px}" y1="{y - 14}" x2="{px}" y2="{y + 26}" stroke="{c["text"]}" stroke-width="2.6" stroke-linecap="round"/>'
              f'<line x1="{px - 10}" y1="{y - 8}" x2="{px + 10}" y2="{y - 8}" stroke="{c["text"]}" stroke-width="2.6" stroke-linecap="round"/>')
    for r in (7, 13, 19):
        s += f'<path d="M{x - r},{y - 4} A{r},{r} 0 0 1 {x + r},{y - 4}" fill="none" stroke="{c["radio"]}" stroke-width="2.2" stroke-linecap="round"/>'
    return s


def icon_isolate(x, y, c):
    return (f'<line x1="{x - 42}" y1="{y + 8}" x2="{x - 14}" y2="{y + 8}" stroke="{c["text"]}" stroke-width="2.6" stroke-linecap="round"/>'
            f'<circle cx="{x - 12}" cy="{y + 8}" r="3.6" fill="{c["text"]}"/>'
            f'<line x1="{x - 12}" y1="{y + 8}" x2="{x + 14}" y2="{y - 14}" stroke="{c["trip"]}" stroke-width="3" stroke-linecap="round"/>'
            f'<circle cx="{x + 16}" cy="{y + 8}" r="3.6" fill="{c["text"]}"/>'
            f'<line x1="{x + 18}" y1="{y + 8}" x2="{x + 42}" y2="{y + 8}" stroke="{c["line_dead"]}" stroke-width="2.6" stroke-linecap="round" stroke-dasharray="5 4"/>')


def architecture(c):
    W, H = 920, 262
    steps = [("Sense", icon_sense, ["CTs + voltage divider", "→ 6400 samples/s"]),
             ("Detect", icon_detect, ["Metering core flags", "over-current or theft"]),
             ("Agree", icon_agree, ["BLOCK · LOCKOUT · ACK", "by radio, in 36 ms"]),
             ("Isolate", icon_isolate, ["Relay opens: the faulted", "span is cut off"])]
    bw, gap, x0, y0, bh = 196, 26, 20, 18, 172
    body = ""
    for k, (title, icon, lines) in enumerate(steps):
        x = x0 + k * (bw + gap)
        cx = x + bw / 2
        body += f'<rect x="{x}" y="{y0}" width="{bw}" height="{bh}" rx="12" fill="{c["panel"]}" stroke="{c["border"]}"/>'
        body += f'<circle cx="{x + 22}" cy="{y0 + 22}" r="13" fill="{c["lock"]}"/>'
        body += text(x + 22, y0 + 27.5, str(k + 1), c, 15, 700, c["on_accent"], "middle")
        body += icon(cx, y0 + 62, c)
        body += text(cx, y0 + 120, title, c, 19, 650, None, "middle")
        for i, ln in enumerate(lines):
            body += text(cx, y0 + 144 + 19 * i, ln, c, 14.5, 400, c["muted"], "middle")
        if k < 3:
            chx = x + bw + gap / 2
            body += (f'<path d="M{chx - 5},{y0 + bh / 2 - 10} L{chx + 5},{y0 + bh / 2} L{chx - 5},{y0 + bh / 2 + 10}" fill="none" '
                     f'stroke="{c["muted"]}" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"/>')
    by = y0 + bh + 18
    body += f'<rect x="{x0}" y="{by}" width="{W - 2 * x0}" height="40" rx="10" fill="none" stroke="{c["border"]}"/>'
    body += (f'<text x="{W / 2}" y="{by + 25.5}" {FONT} font-size="15" text-anchor="middle" fill="{c["muted"]}">'
             f'Same SystemVerilog <tspan fill="{c["text"]}" font-weight="650">→</tspan>  '
             f'<tspan fill="{c["text"]}" font-weight="650">2× Basys 3 FPGA</tspan> (tested on hardware)   '
             f'<tspan fill="{c["border"]}">|</tspan>   '
             f'<tspan fill="{c["text"]}" font-weight="650">GF180MCU chip</tspan> (signed off)</text>')
    return svg_doc(W, H, c, body)


def main():
    os.makedirs(SVG, exist_ok=True)
    for name, fn in (("concept", concept), ("architecture", architecture)):
        for theme, c in THEMES.items():
            svg = os.path.join(SVG, f"{name}_{theme}.svg")
            with open(svg, "w") as f:
                f.write(fn(c))
            png = os.path.join(OUT, f"{name}_{theme}.png")
            subprocess.run(["rsvg-convert", "-z", "2", "-o", png, svg], check=True)
            print("wrote", png)


if __name__ == "__main__":
    main()
