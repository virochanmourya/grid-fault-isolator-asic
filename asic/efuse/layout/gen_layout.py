#!/usr/bin/env python3
"""Phase 2 of the efuse_bank24 layout: writes efuse_bank24.tcl (Magic) from the device geometry of phase 1.

Floorplan (um, origin = lower-left of the block):
  bit array : 24 tiles of 20 um. Per tile: program NMOS MP (nfet_06v0 20/0.7 x10 fingers) and read switch MS
              (nfet_06v0 20/0.7), gate contacts at the bottom, strapped below the ring and taken down to the pins
              PGM<i> / RD_SEL<i> on the bottom edge (metal 2). MP odd columns + MS column 0 + fuse 'out' = node A
              (metal-1 strap above the devices); MP even columns + rings -> VSS strap (metal 2, y 7-9); MS column 1
              -> SNS bus (metal 2, y 13.2-14.0); fuse 'in' -> VPP bus (metal 2, 8 um wide, y 33.6-41.6).
              Tile 24 = MRG (nfet_06v0 x5 fingers): VPP bus -> VSS while RD_EN.
  periphery : one row of devices (gate contacts at the top) right of the array. Source/drain columns and rings go
              down (metal-1 extension, via1, metal-2 drop) to metal-3 tracks of the S/D channel below the row; gate
              contacts go up to metal-3 tracks of the gate channel above. A net used in both channels, or with a pin,
              gets a metal-2 jumper column at the right end (down to the bottom edge for pins).
Usage: gen_layout.py <devgeom.json> <out.tcl>
"""
import json, sys

G = json.load(open(sys.argv[1]))
T = []                                    # Tcl lines


def r5(v):
    return round(round(v / 0.005) * 0.005, 3)


def paint(layer, x1, y1, x2, y2):
    x1, x2 = sorted((x1, x2)); y1, y2 = sorted((y1, y2))
    T.append(f"box {r5(x1)}um {r5(y1)}um {r5(x2)}um {r5(y2)}um; paint {layer}")


def via1(x, y):
    paint("metal1", x - 0.19, y - 0.19, x + 0.19, y + 0.19)
    paint("metal2", x - 0.19, y - 0.19, x + 0.19, y + 0.19)
    paint("m2c", x - 0.13, y - 0.13, x + 0.13, y + 0.13)


def via2(x, y):
    # Magic's via2 contact area includes the minimum enclosure: >= 0.26 + 2 x 0.01 = 0.28 um
    paint("metal2", x - 0.2, y - 0.2, x + 0.2, y + 0.2)
    paint("metal3", x - 0.2, y - 0.2, x + 0.2, y + 0.2)
    paint("m3c", x - 0.14, y - 0.14, x + 0.14, y + 0.14)


def via1_col(x, y1, y2):
    """Via-1 array along a 0.23 um source/drain column (metal-1 landing widened to 0.38 um) from y1 to y2."""
    paint("metal1", x - 0.19, y1 - 0.19, x + 0.19, y2 + 0.19)
    paint("metal2", x - 0.19, y1 - 0.19, x + 0.19, y2 + 0.19)
    paint("m2c", x - 0.13, y1 - 0.13, x + 0.13, y2 + 0.13)


def place(cell, inst, ox, oy):
    """Place cell with its origin at (ox, oy) ('child 0 0'; Magic's cell bbox can differ from the GDS bbox)."""
    T.append(f"box position {r5(ox)}um {r5(oy)}um; getcell {cell} child 0 0")
    T.append(f"identify {inst}")


def label(name, layer, x1, y1, x2, y2):
    x1, x2 = sorted((x1, x2)); y1, y2 = sorted((y1, y2))
    T.append(f"box {r5(x1)}um {r5(y1)}um {r5(x2)}um {r5(y2)}um; label {name} c {layer}; port make")


def classify(cell):
    """Split metal-1 shapes: ring sides (leftmost / rightmost tall shapes), gate pads (short), columns (tall)."""
    m1 = G[cell]["m1"]
    tall = [s for s in m1 if s[3] - s[1] > 0.8]
    short = [s for s in m1 if s[3] - s[1] <= 0.8]
    xs = sorted(tall, key=lambda s: s[0])
    ring = [xs[0], xs[-1]]
    cols = xs[1:-1]
    return ring, cols, sorted(short, key=lambda s: s[0])


# ------------------------------------------------------------------ bit array
TX, YB = 20.0, 4.0                       # tile pitch, device origin y
XA = 50.0                                # array start: x 0-46 is the VSS feed zone (chip integration, 4 Dec 2026)
VSS_Y = (7.0, 9.0); SNS_Y = (13.2, 14.0); VPP_Y = (33.6, 41.6); A_Y = (26.4, 27.2)
FUSE_OY = 29.0
A2_Y = (14.4, 27.6)                       # metal-2 plate on node A (above the SNS bus)
VSS2_Y = (4.6, 12.6)                      # metal-2 VSS strap (was VSS_Y only)


def b_device(cell, ox, gate_pin, gx_pin, odd_net_up=True):
    """Bit-array style device at origin (ox, YB): gates strapped below and taken to a bottom pin; returns columns."""
    ring, cols, pads = classify(cell)
    # gate pads: metal 1 down to a strap below the ring, via1, metal 2 down to the bottom edge
    sy1, sy2 = YB - 2.0, YB - 1.6
    for p in pads:
        paint("metal1", ox + p[0], sy1, ox + p[2], YB + p[1] + 0.05)
    paint("metal1", ox + pads[0][0], sy1, ox + pads[-1][2], sy2)
    gx = ox + (pads[0][0] + pads[-1][2]) / 2 if gx_pin is None else gx_pin
    via1(gx, YB - 1.8)
    paint("metal2", gx - 0.15, 0.0, gx + 0.15, YB - 1.8)
    if gate_pin:
        label(gate_pin, "metal2", gx - 0.15, 0.0, gx + 0.15, 0.3)
    # rings to VSS
    for s in ring:
        cx = ox + (s[0] + s[2]) / 2
        via1(cx, sum(VSS_Y) / 2)
    return ring, cols


for i in range(24):
    x0 = XA + i * TX
    oxp, oxs = x0 + 0.6, x0 + 16.0
    place("dv_mp", f"mp{i}", oxp, YB)
    place("dv_ms", f"ms{i}", oxs, YB)
    ring, cols = b_device("dv_mp", oxp, f"PGM{i}", None)
    for k, c in enumerate(cols):
        cx = oxp + (c[0] + c[2]) / 2
        if k % 2 == 0:                    # VSS
            via1(cx, sum(VSS_Y) / 2)
        else:                             # node A: up to the strap
            paint("metal1", oxp + c[0], YB + c[3] - 0.05, oxp + c[2], A_Y[1])
    ring_s, cols_s = b_device("dv_ms", oxs, f"RD_SEL{i}", None)
    c0, c1 = cols_s
    paint("metal1", oxs + c0[0], YB + c0[3] - 0.05, oxs + c0[2], A_Y[1])
    via1(oxs + (c1[0] + c1[2]) / 2, sum(SNS_Y) / 2)
    a_x1 = oxp + cols[1][0]
    paint("metal1", a_x1, A_Y[0], oxs + c0[2], A_Y[1])
    # fuse: 'out' (right pad) to the A strap, 'in' (left pad) up to the VPP bus
    place("dv_fuse", f"f{i}", x0 + 1.5, FUSE_OY)
    fin, fout = sorted(G["dv_fuse"]["m1"], key=lambda s: s[0])
    fx = x0 + 1.5
    paint("metal1", fx + 9.0, A_Y[0], fx + 10.0, FUSE_OY + fout[1] + 0.2)
    paint("metal1", fx + 0.5, FUSE_OY + fin[3] - 0.2, fx + 3.5, VPP_Y[0] + 1.2)
    paint("metal2", fx + 0.5, VPP_Y[0], fx + 3.5, VPP_Y[0] + 1.2)
    paint("m2c", fx + 0.7, VPP_Y[0] + 0.2, fx + 3.3, VPP_Y[0] + 1.0)
    # program path, low resistance (chip integration, 4 Dec 2026; R+C extraction showed 5.4 ohm fuse-in, 4.3 ohm
    # fuse-out -> MP drains, 1-2 ohm MP sources -> VSS in the first layout):
    #   VPP: metal 2 from the band down over the fuse 'in' pad and the metal-1 riser, via-1 arrays on both;
    #   A:   metal-2 plate y A2_Y over MP / MS, via-1 arrays along every drain column, the MS column 0 and the A strap,
    #        and a tab onto the fuse 'out' pad (metal 2 stays off the fuse link, x fx+5.3 .. fx+6.745);
    #   VSS: the metal-2 VSS strap is 8 um tall (VSS2_Y), via-1 arrays along every source column and ring side.
    paint("metal2", fx + fin[0] + 0.1, FUSE_OY + fin[1], fx + fin[2] - 0.1, VPP_Y[0] + 0.5)
    paint("m2c", fx + fin[0] + 0.3, FUSE_OY + fin[1] + 0.2, fx + fin[2] - 0.3, FUSE_OY + fin[3] - 0.2)
    paint("m2c", fx + 0.7, FUSE_OY + fin[3] + 0.2, fx + 3.3, VPP_Y[0] - 0.2)
    ax1 = oxp + cols[1][0] - 0.2
    paint("metal2", ax1, A2_Y[0], oxs + c0[2] + 0.2, A2_Y[1])
    paint("metal2", fx + fout[0] + 0.1, A2_Y[1] - 0.5, fx + fout[2] - 0.1, FUSE_OY + fout[3] - 0.05)
    paint("m2c", fx + fout[0] + 0.3, FUSE_OY + fout[1] + 0.2, fx + fout[2] - 0.3, FUSE_OY + fout[3] - 0.25)
    paint("m2c", a_x1 + 0.3, A_Y[0] + 0.15, oxs + c0[2] - 0.3, A_Y[1] - 0.15)
    for k, c in enumerate(cols):
        cx = oxp + (c[0] + c[2]) / 2
        if k % 2:
            via1_col(cx, A2_Y[0] + 0.4, YB + c[3] - 0.4)
        else:
            via1_col(cx, VSS2_Y[0] + 0.6, VSS2_Y[1] - 0.6)
    via1_col(oxs + (c0[0] + c0[2]) / 2, A2_Y[0] + 0.4, YB + c0[3] - 0.4)
    for r in ring + ring_s:
        ox_r = oxp if r in ring else oxs
        via1_col(ox_r + (r[0] + r[2]) / 2, VSS2_Y[0] + 0.6, VSS2_Y[1] - 0.6)

# tile 24: MRG (VPP bus -> VSS while RD_EN)
x0 = XA + 24 * TX
oxm = x0 + 0.6
place("dv_mrg", "mrg", oxm, YB)
ring, cols = b_device("dv_mrg", oxm, None, None)
mrg_gx = oxm + (classify("dv_mrg")[2][0][0] + classify("dv_mrg")[2][-1][2]) / 2
for k, c in enumerate(cols):
    cx = oxm + (c[0] + c[2]) / 2
    if k % 2 == 0:
        via1(cx, sum(VSS_Y) / 2)
    else:
        paint("metal1", oxm + c[0], YB + c[3] - 0.05, oxm + c[2], A_Y[1])
odd = [c for k, c in enumerate(cols) if k % 2]
paint("metal1", oxm + odd[0][0], A_Y[0], oxm + odd[-1][2], A_Y[1])
paint("metal1", oxm + odd[0][0], A_Y[0], oxm + odd[0][0] + 3.0, VPP_Y[0] + 1.2)
paint("metal2", oxm + odd[0][0], VPP_Y[0], oxm + odd[0][0] + 3.0, VPP_Y[0] + 1.2)
paint("m2c", oxm + odd[0][0] + 0.2, VPP_Y[0] + 0.2, oxm + odd[0][0] + 2.8, VPP_Y[0] + 1.0)
BANK_END = x0 + 10.0

# buses across the array
paint("metal2", 0.0, VSS_Y[0], BANK_END + 1.0, VSS_Y[1])
paint("metal2", 0.0, VSS2_Y[0], BANK_END - 1.0, VSS2_Y[1])
paint("metal2", XA, SNS_Y[0], BANK_END + 1.0, SNS_Y[1])
paint("metal2", XA, VPP_Y[0], BANK_END, VPP_Y[1])

# ------------------------------------------------------------------ periphery
# (instance, cell, gate net, column nets (left to right), ring net); resistors: pads instead of gate/columns
PER = [
    ("msr", "dv_msr", "RD_EN", ["REF", "RR"], "VSS"),
    ("mrgr", "dv_mrgr", "RD_EN", ["VSS", "RB", "VSS", "RB", "VSS", "RB"], "VSS"),
    ("rref", "dv_rref", None, None, "VSS"),
    ("rb", "dv_rb", None, None, "VSS"),
    ("mbe", "dv_n4", "RD_EN", ["NB", "VSS"], "VSS"),
    ("mcs", "dv_n2", "RD_ENN", ["SNS", "VSS"], "VSS"),
    ("mcr", "dv_n2", "RD_ENN", ["REF", "VSS"], "VSS"),
    ("ird_n", "dv_n1", "RD_EN", ["RD_ENN", "VSS"], "VSS"),
    ("istb_n", "dv_n1", "RD_LATCH", ["STBN", "VSS"], "VSS"),
    ("xl3", "dv_n1", "OUTA", ["OUTB", "VSS"], "VSS"),
    ("xl4", "dv_n1", "OUTB", ["OUTA", "VSS"], "VSS"),
    ("xr1", "dv_n1", "STBN", ["OUTA", "VSS"], "VSS"),
    ("xr2", "dv_n1", "STBN", ["OUTB", "VSS"], "VSS"),
    ("xr3", "dv_n1", "STBN", ["P", "VSS"], "VSS"),
    ("xr4", "dv_n1", "STBN", ["R", "VSS"], "VSS"),
    ("n1n1", "dv_n1", "OUTB", ["Q", "VSS"], "VSS"),
    ("n1n2", "dv_n1", "QB", ["Q", "VSS"], "VSS"),
    ("n2n1", "dv_n1", "OUTA", ["QB", "VSS"], "VSS"),
    ("n2n2", "dv_n1", "Q", ["QB", "VSS"], "VSS"),
    ("mpu", "dv_p2", "RD_EN", ["PB", "VDD"], "VDD"),
    ("ird_p", "dv_p2", "RD_EN", ["RD_ENN", "VDD"], "VDD"),
    ("istb_p", "dv_p2", "RD_LATCH", ["STBN", "VDD"], "VDD"),
    ("mpb", "dv_p10", "PB", ["PB", "VDD"], "VDD"),
    ("msrc", "dv_p10x5", "PB", ["VDD", "SNS", "VDD", "SNS", "VDD", "SNS"], "VDD"),
    ("mref", "dv_p10x5", "PB", ["VDD", "REF", "VDD", "REF", "VDD", "REF"], "VDD"),
    ("xt", "dv_p8", "STBN", ["T", "VDD"], "VDD"),
    ("xi1", "dv_p10", "SNS", ["P", "T"], "VDD"),
    ("xi2", "dv_p10", "REF", ["R", "T"], "VDD"),
    ("xl1", "dv_p2", "OUTA", ["OUTB", "P"], "VDD"),
    ("xl2", "dv_p2", "OUTB", ["OUTA", "R"], "VDD"),
    ("n1p1", "dv_p4", "OUTB", ["N1", "VDD"], "VDD"),
    ("n1p2", "dv_p4", "QB", ["Q", "N1"], "VDD"),
    ("n2p1", "dv_p4", "OUTA", ["N2", "VDD"], "VDD"),
    ("n2p2", "dv_p4", "Q", ["QB", "N2"], "VDD"),
]
RES_PADS = {"rref": ("RB", "RR"), "rb": ("PB", "NB")}     # rref: (bottom, top); rb: (left, right), both at bottom

XP0 = BANK_END + 4.0
YROWB = 22.6                              # bottom of every periphery bbox
GAP = 2.6
TRK0, PITCH, TW = 2.4, 0.8, 0.36
SD_NETS = ["VDD", "SNS", "REF", "RR", "RB", "PB", "NB", "RD_ENN", "STBN", "T", "P", "R", "OUTA", "OUTB", "Q", "QB",
           "N1", "N2"]
# S/D channel track y (centres); VSS is the 2-um band at y 7-9 (same as the array strap); SNS at 13.6 (array bus)
sd_y, k = {"SNS": sum(SNS_Y) / 2}, 0
for n in SD_NETS:
    if n in sd_y:
        continue
    while True:
        y = TRK0 + PITCH * k
        k += 1
        if not (VSS_Y[0] - 0.6 < y < VSS_Y[1] + 0.6) and abs(y - sd_y["SNS"]) > 0.7:
            break
    sd_y[n] = y
assert max(sd_y.values()) < YROWB - 1.6, sd_y

drops = []                                # (net, channel, x)
x = XP0
max_top = 0.0
for inst, cell, gnet, cnets, rnet in PER:
    bb = G[cell]["bbox"]
    ox, oy = x - bb[0], YROWB - bb[1]
    place(cell, inst, ox, oy)
    ring, cols, pads = classify(cell)
    top = oy + bb[3]
    max_top = max(max_top, top)
    vy_dn = YROWB - 0.6
    vy_up = top + 0.6

    def down(s, net):
        cx = ox + (s[0] + s[2]) / 2
        paint("metal1", ox + s[0], vy_dn - 0.2, ox + s[2], oy + s[1] + 0.05)
        via1(cx, vy_dn)
        drops.append((net, "sd", cx, vy_dn))

    def up(s, net):
        cx = ox + (s[0] + s[2]) / 2
        paint("metal1", ox + s[0], oy + s[3] - 0.05, ox + s[2], vy_up + 0.2)
        via1(cx, vy_up)
        drops.append((net, "g", cx, vy_up))

    for s in ring:
        down(s, rnet)
    if cell in ("dv_rref", "dv_rb"):
        a, b = RES_PADS[inst]
        if cell == "dv_rref":
            bot, tp = sorted(pads, key=lambda s: s[1])
            down(bot, a)
            up(tp, b)
        else:
            l_, r_ = sorted(pads, key=lambda s: s[0])
            down(l_, a)
            down(r_, b)
    elif cell.startswith("dv_p"):
        # PMOS (gate contacts at both ends): columns via1 at mid-height, metal 2 down to the S/D channel; top gate
        # pads up; bottom gate pads only get a stub (metal-1 minimum area)
        assert len(cols) == len(cnets), (inst, len(cols))
        mid = (cols[0][1] + cols[0][3]) / 2
        for s, n in zip(cols, cnets):
            cx = ox + (s[0] + s[2]) / 2
            via1(cx, oy + mid)
            drops.append((n, "sd", cx, oy + mid))
        for s in pads:
            if (s[1] + s[3]) / 2 > mid:
                up(s, gnet)
            else:
                paint("metal1", ox + s[0], oy + s[1] - 0.25, ox + s[2], oy + s[3])
    else:
        assert len(cols) == len(cnets), (inst, len(cols))
        for s, n in zip(cols, cnets):
            down(s, n)
        for s in pads:
            up(s, gnet)
    x = ox + bb[2] + GAP

G_NETS = sorted({n for n, ch, _, _ in drops if ch == "g"})
GTRK0 = max_top + 2.0
g_y = {n: GTRK0 + PITCH * j for j, n in enumerate(G_NETS)}

# drops: metal 2 from the via to the track, via2 on the track
for net, ch, cx, vy in drops:
    ty = (sum(VSS_Y) / 2 if net == "VSS" else sd_y[net]) if ch == "sd" else g_y[net]
    paint("metal2", cx - 0.15, min(vy, ty), cx + 0.15, max(vy, ty))
    via2(cx, ty)

# jumpers: nets in both channels, pin nets; pins on the bottom edge (metal 2)
PINS = ["VDD", "Q", "RD_EN", "RD_LATCH"]
jx = x + 1.0
jump = sorted((set(G_NETS) & set(sd_y)) | set(PINS) - {"VSS"})
XEND = jx + PITCH * len(jump) + 1.0
for j, n in enumerate(jump):
    cx = jx + PITCH * j
    ys = []
    if n in sd_y:
        ys.append(sd_y[n])
    if n in g_y:
        ys.append(g_y[n])
    y_lo = 0.0 if n in PINS else min(ys)
    paint("metal2", cx - 0.15, y_lo, cx + 0.15, max(ys))
    for y in ys:
        via2(cx, y)
    if n in PINS:
        label(n, "metal2", cx - 0.15, 0.0, cx + 0.15, 0.3)

# tracks (metal 3) from the first to the last use (jumpers included)
xs_by_net = {}
for net, ch, cx, vy in drops:
    xs_by_net.setdefault((net, ch), []).append(cx)
for j, n in enumerate(jump):
    for ch in ("sd", "g"):
        if (n in sd_y and ch == "sd") or (n in g_y and ch == "g"):
            xs_by_net.setdefault((n, ch), []).append(jx + PITCH * j)
for (net, ch), xs in xs_by_net.items():
    if net == "VSS":
        continue
    ty = sd_y[net] if ch == "sd" else g_y[net]
    x1, x2 = min(xs), max(xs)
    if net == "SNS" and ch == "sd":
        x1 = BANK_END + 0.5
    paint("metal3", x1 - 0.19, ty - TW / 2, x2 + 0.19, ty + TW / 2)
# net names (labels without ports) for the analog nodes, so post-layout simulation can probe them
for net in ("SNS", "REF", "PB", "NB", "RR", "RB", "OUTA", "OUTB", "QB", "T", "P", "R"):
    if (net, "sd") in xs_by_net:
        ty, x1 = sd_y[net], min(xs_by_net[(net, "sd")])
        T.append(f"box {r5(x1 - 0.15)}um {r5(ty - 0.15)}um {r5(x1 + 0.15)}um {r5(ty + 0.15)}um; label {net} c metal3")
# VSS band (metal 3) and the array straps' hand-over to metal 3
paint("metal3", BANK_END + 0.2, VSS_Y[0], XEND, VSS_Y[1])
for yy in (VSS_Y[0] + 0.5, VSS_Y[1] - 0.5):
    via2(BANK_END + 0.6, yy)
via2(BANK_END + 0.6, sum(SNS_Y) / 2)
label("VSS", "metal3", XEND - 2.0, VSS_Y[0], XEND, VSS_Y[1])

# RD_EN of MRG (bit array, bottom strap): metal 2 down to y 1.0, metal 3 east to the RD_EN jumper
rd_j = jx + PITCH * jump.index("RD_EN")
paint("metal2", mrg_gx - 0.15, 0.82, mrg_gx + 0.15, YB - 1.8)
via2(mrg_gx, 1.0)
paint("metal3", mrg_gx - 0.19, 0.82, rd_j + 0.19, 1.18)
via2(rd_j, 1.0)

# ------------------------------------------------------------------ chip-level supply feed (4 Dec 2026)
# The program current (>= 20 mA, one fuse at a time) flows VPP pad -> VPP band -> fuse -> MP -> VSS band -> VSS pad.
# Both bands reach the TOP edge of the block (the edge that faces the pad ring when the block is placed flipped, FS):
#   VPP band: metal 2 + 3 + 4, x XA..BANK_END, y VPP_Y[0]..TOP (via2 / via3 arrays); pin VPP = metal 2 along the top.
#   VSS band: metal 3 + 4 over the array (y 4.5-31, via2 array on the metal-2 VSS strap) and a feed column x 1..XA-4
#             (metal 2 + 3 + 4) up to the top edge; pin VSS = metal 2 at the top of the feed column.
# The core PDN reaches the block through full-height metal-4 strips (VDD strip on the periphery's VDD track; the
# VSS feed column), crossed by the chip's metal-5 stripes.
TOP = round(max(g_y.values()) + TW / 2 + 0.19, 2)       # top of the gate-channel tracks = block top
VSB = (4.5, 31.0)
CONTACT = {"metal2": None, "metal3": "m3c", "metal4": "via3"}


def plate(layers, x1, y1, x2, y2, inset=0.4):
    for l in layers:
        paint(l, x1, y1, x2, y2)
    for lo, hi in zip(layers, layers[1:]):
        paint(CONTACT[hi], x1 + inset, y1 + inset, x2 - inset, y2 - inset)


plate(["metal2", "metal3", "metal4"], XA, VPP_Y[0], BANK_END, TOP)
paint("metal3", 0.0, VSB[0], BANK_END, VSB[1]); paint("metal4", 0.0, VSB[0], BANK_END, VSB[1])
paint("metal3", BANK_END - 1.0, VSS_Y[0], BANK_END + 0.6, VSS_Y[1])        # join the periphery VSS band
paint("m3c", XA, VSS2_Y[0] + 0.4, BANK_END - 1.4, VSS2_Y[1] - 0.4)  # via2 array on the metal-2 VSS strap
paint("via3", 0.4, VSB[0] + 0.4, BANK_END - 0.4, VSB[1] - 0.4)
plate(["metal2", "metal3", "metal4"], 1.0, VSS_Y[0], XA - 4.0, TOP)
label("VPP", "metal2", XA, TOP - 1.0, BANK_END, TOP)
label("VSS", "metal2", 1.0, TOP - 1.0, XA - 4.0, TOP)
label("VSS", "metal4", 1.0, VSS_Y[0], XA - 4.0, TOP)
# VDD: metal-4 strip over the periphery VDD track, between two VDD drops
vdd_x = sorted(xs_by_net[("VDD", "sd")])
gaps = [(b - a, (a + b) / 2) for a, b in zip(vdd_x, vdd_x[1:])]
vx = max(gaps)[1]
paint("metal3", vx - 0.25, sd_y["VDD"] - 0.25, vx + 0.25, sd_y["VDD"] + 0.25)
paint("metal4", vx - 1.0, 0.0, vx + 1.0, TOP)
paint("via3", vx - 0.15, sd_y["VDD"] - 0.15, vx + 0.15, sd_y["VDD"] + 0.15)
label("VDD", "metal4", vx - 1.0, 0.0, vx + 1.0, TOP)

hdr = ["# efuse_bank24 layout, generated by gen_layout.py (do not edit)",
       "addpath $::env(PDKPATH)/libs.ref/gf180mcu_fd_pr/mag",
       "foreach c [glob dv_*.mag] { load [file rootname $c] }",
       "load efuse_bank24 -force", "box values 0 0 0 0", "snap internal"]
# extraction first: a 'gds write' or 'drc check' earlier in the session stops Magic from extracting the ppolyf_u
# resistors (found 4 Dec 2026: LVS then sees 0 resistors)
tail = ["select top cell", "puts \"BBOX [box values]\"", "save efuse_bank24",
        "extract all", "ext2spice lvs", "ext2spice -o efuse_bank24_ext.spice",
        "drc style drc(full)", "drc check", "drc catchup",
        "set n [drc list count total]", "puts \"DRC_TOTAL $n\"",
        "foreach {why boxes} [drc listall why] { puts \"DRCWHY [llength $boxes] $why :: [lrange $boxes 0 3]\" }",
        "gds write efuse_bank24.gds", "quit -noprompt"]
open(sys.argv[2], "w").write("\n".join(hdr + T + tail) + "\n")
print(f"TOP {TOP}; VDD metal-4 strip x {vx:.2f}; VSS band y {VSB}; VPP band y {VPP_Y[0]}-{TOP}")
print(f"tcl lines {len(T)}; periphery x {XP0:.1f}-{XEND:.1f}; S/D tracks {len(sd_y)}; gate tracks {len(g_y)} "
      f"(y {GTRK0:.1f}-{GTRK0 + PITCH * len(g_y):.1f}); jumpers {jump}")
