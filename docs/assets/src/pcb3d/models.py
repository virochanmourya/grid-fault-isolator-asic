"""The 3D models this board needs that the KiCad library does not have, written as STEP by step_writer.py.

Frame: KiCad 3D model frame of the footprint that carries the model (x along the footprint's local x, y = -local y
(away from the viewer in the top view), z up; z = 0 is the board's top surface, the board is 1.6 mm thick).
Dimensions are typical datasheet values; the ones that are approximations are listed in APPROX and in the report.
"""
import math
from step_writer import Step

BOARD_T = 1.6

# IEC 60062 colour code (digit / multiplier), linear-ish sRGB for STEP
CODE = ["black", "brown", "red", "orange", "yellow", "green", "blue", "violet", "grey", "white"]
RGB = {"black": (0.06, 0.06, 0.06), "brown": (0.42, 0.21, 0.07), "red": (0.82, 0.07, 0.07), "orange": (1.0, 0.45, 0.02),
       "yellow": (0.98, 0.85, 0.05), "green": (0.05, 0.55, 0.15), "blue": (0.1, 0.3, 0.9), "violet": (0.55, 0.2, 0.75),
       "grey": (0.5, 0.5, 0.5), "white": (0.95, 0.95, 0.95), "gold": (0.83, 0.68, 0.2), "silver": (0.75, 0.75, 0.78)}
TOL_1PCT = "brown"
MF_BODY = (0.36, 0.6, 0.9)          # light-blue metal-film body
LEAD = (0.8, 0.8, 0.82)
GOLD = (0.85, 0.7, 0.3)
BLACK_PLASTIC = (0.07, 0.07, 0.08)

APPROX = {
    "Module_Teensy40_block": "PJRC publishes no 3D model: block of the 17.78 x 35.56 mm board with its main parts "
                              "(sizes approximate), the pin rows and the micro-USB connector",
    "Module_HW-122_block": "HW-122 drawn as a blue board lying across its two docking headers, with the SOT-223 "
                            "regulator, two capacitors and the LED; outline approximated from the header positions",
    "Fuseholder_BLX-A_5x20_open": "BLX-A body 25.8 x 9.3 x 10.7 mm from the Selittel drawing; lid shown open so the "
                                   "glass fuse is visible; inner shape simplified",
    "Jumper_Shunt_2.54mm": "generic closed-top 2.54 mm shunt, black",
    "Module_Ra-02_breakout": "Ra-02 breakout (blue, 27.8 x 20.4 mm, 2 x 8 pins at 2.54 mm, rows 25.4 mm apart) measured "
                             "from a photo at the pin pitch; Ra-02 can about 17.5 x 16 mm, its IPEX connector at the "
                             "pin-1 corner; the 433 MHz spring antenna on the IPEX drawn as a simple coil",
    "Wire_W1": "insulated wire on the copper side, colour assumed",
    "Wire_W2": "insulated wire on the copper side, colour assumed",
}


def ohms(v):
    """'150k' -> 150000.0, '100' -> 100.0, '1k' -> 1000.0"""
    m = {"k": 1e3, "M": 1e6}
    return float(v[:-1]) * m[v[-1]] if v[-1] in m else float(v)


def bands_5(v):
    """5-band code of a 1 % resistor: three digits, multiplier, tolerance (brown)."""
    r = ohms(v)
    e = int(math.floor(math.log10(r))) - 2
    digits = f"{round(r / 10 ** e):03d}"
    if len(digits) != 3:
        raise ValueError(v)
    if e < 0:
        raise ValueError(f"{v}: multiplier below x1 not used on this board")
    return [CODE[int(d)] for d in digits] + [CODE[e], TOL_1PCT]


def resistor(name, value, pitch, path):
    """DIN0207 metal-film resistor (6.3 x 2.5 mm), lying on the board, leads bent down at pin 1 (x = 0) and pin 2."""
    s = Step(name)
    L, D = 6.3, 2.5
    x0 = (pitch - L) / 2
    zc = D / 2 + 0.15
    cap = 0.95
    s.cylinder((x0 + cap, 0, zc), (1, 0, 0), D / 2 * 0.88, L - 2 * cap, MF_BODY)          # waist
    for xe in (x0, x0 + L - cap):
        s.cylinder((xe, 0, zc), (1, 0, 0), D / 2, cap, MF_BODY)                               # end caps
    bw = 0.42
    pos = [x0 + 0.3, x0 + 1.35, x0 + 2.25, x0 + 3.15, x0 + L - 0.3 - bw]                    # tolerance band apart
    for col, u in zip(bands_5(value), pos):
        on_cap = u < x0 + cap or u + bw > x0 + L - cap
        s.cylinder((u, 0, zc), (1, 0, 0), (D / 2 if on_cap else D / 2 * 0.88) + 0.02, bw, RGB[col])
    lr = 0.3
    for x in (0, pitch):
        s.cylinder((x, 0, -BOARD_T - 1.2), (0, 0, 1), lr, zc + BOARD_T + 1.2, LEAD)
    s.cylinder((0, 0, zc), (1, 0, 0), lr, x0 + 0.05, LEAD)
    s.cylinder((x0 + L - 0.05, 0, zc), (1, 0, 0), lr, pitch - x0 - L + 0.05, LEAD)
    s.write(path)


def fuseholder_blxa(path, pitch):
    """Selittel BLX-A 5x20 mm PCB fuse holder (body 25.8 x 9.3 x 10.7 mm), lid open, with a glass 5x20 mm fuse.
    Pin 1 at x = 0, pin 2 at x = pitch (the board's Keystone 4628 footprint, 22.5 mm; the BLX-A's own pins are 21.5 mm
    apart, so the pins are drawn slightly splayed)."""
    s = Step("Fuseholder_BLX-A_5x20_open")
    L, W, H = 25.8, 9.3, 10.7
    cx = pitch / 2
    xa, xb = cx - L / 2, cx + L / 2
    y0, y1 = -W / 2, W / 2
    floor, wall, end = 3.0, 1.2, 2.4
    s.box((xa, y0, 0), (xb, y1, floor), BLACK_PLASTIC)                                      # base
    s.box((xa, y0, floor), (xb, y0 + wall, H), BLACK_PLASTIC)                               # side walls
    s.box((xa, y1 - wall, floor), (xb, y1, H), BLACK_PLASTIC)
    s.box((xa, y0 + wall, floor), (xa + end, y1 - wall, H), BLACK_PLASTIC)                  # end blocks
    s.box((xb - end, y0 + wall, floor), (xb, y1 - wall, H), BLACK_PLASTIC)
    # nickel-plated clips and the fuse (5 mm glass tube, 20 mm, nickel end caps 5.2 x 5 mm)
    fz = floor + 3.2
    for xc in (cx - 8.6, cx + 8.6):
        s.box((xc - 0.9, -2.4, floor), (xc + 0.9, 2.4, fz + 0.4), (0.72, 0.72, 0.74))
    s.cylinder((cx - 10, 0, fz), (1, 0, 0), 2.6, 5.0, (0.78, 0.78, 0.8))
    s.cylinder((cx + 5, 0, fz), (1, 0, 0), 2.6, 5.0, (0.78, 0.78, 0.8))
    s.cylinder((cx - 5, 0, fz), (1, 0, 0), 2.45, 10.0, (0.82, 0.9, 0.92))                   # glass
    s.cylinder((cx - 5, 0, fz), (1, 0, 0), 0.12, 10.0, (0.55, 0.45, 0.3))                   # element wire
    # lid, hinged on the pin-1 end, standing open (90 degrees) so that the fuse shows from above
    a = math.radians(90)
    hx, hz = xa, H
    ax = (math.cos(a), 0, math.sin(a))                                                      # along the lid, from the hinge
    lid_len, lid_t = L, 1.6
    c = (hx + ax[0] * lid_len / 2, 0, hz + ax[2] * lid_len / 2)
    s.oriented_box(c, ax, (0, 1, 0), (lid_len, W, lid_t), (0.1, 0.1, 0.11))
    for x in (0, pitch):                                                                    # pins
        s.box((x - 0.4, -0.25, -BOARD_T - 1.5), (x + 0.4, 0.25, 0.01), (0.72, 0.72, 0.74))
    s.write(path)
    return H


def teensy40(path):
    """Teensy 4.0 on its pins in two 1x14 sockets. Origin = the module centre; x across (pin rows at x = +-7.62),
    y along (USB end at -y). Board bottom at z = 8.5 (socket) + 2.5 (pin spacer)."""
    s = Step("Module_Teensy40_block")
    zb = 8.5 + 2.5
    W, L, t = 17.78, 35.56, 1.6
    s.box((-W / 2, -L / 2, zb), (W / 2, L / 2, zb + t), (0.05, 0.35, 0.18))                  # green PCB
    z = zb + t
    for xr in (-7.62, 7.62):
        s.box((xr - 1.27, -L / 2 + 0.01, 8.5), (xr + 1.27, L / 2 - 0.01, zb), BLACK_PLASTIC)   # pin spacers
        for i in range(14):
            yp = -16.51 + i * 2.54
            s.box((xr - 0.32, yp - 0.32, z), (xr + 0.32, yp + 0.32, z + 1.6), GOLD)        # pin tips
            s.box((xr - 0.7, yp - 0.7, z), (xr + 0.7, yp + 0.7, z + 0.05), (0.8, 0.75, 0.6))   # solder fillet
    s.box((-3.75, -L / 2 - 0.6, z), (3.75, -L / 2 + 4.4, z + 2.5), (0.8, 0.8, 0.82))       # micro-USB (overhangs)
    s.box((-5.0, -6.5, z), (5.0, 3.5, z + 1.1), (0.12, 0.12, 0.13))                         # i.MX RT1062 (10x10 BGA)
    s.box((-2.0, 6.5, z), (2.0, 11.5, z + 1.4), (0.12, 0.12, 0.13))                          # 2 MB flash
    s.box((-1.5, -10.5, z), (1.5, -7.5, z + 0.8), (0.12, 0.12, 0.13))                        # bootloader chip
    s.box((-2.2, 13.2, z), (2.2, 16.6, z + 1.6), (0.92, 0.92, 0.9))                          # push button
    s.box((-0.8, 13.6, z + 1.6), (0.8, 16.2, z + 1.9), (0.85, 0.85, 0.85))
    s.box((4.0, -12.5, z), (5.0, -11.9, z + 0.5), (1.0, 0.55, 0.1))                          # LED
    s.write(path)


def hw122(path, x0, y0, x1, y1, pins):
    """HW-122 (AMS1117-3.3) module lying flat over its two docking headers. Box and pins in the module footprint's
    3D frame."""
    s = Step("Module_HW-122_block")
    header_spacers(s, pins)
    zb = 8.5 + 2.5
    t = 1.2
    s.box((x0, y0, zb), (x1, y1, zb + t), (0.1, 0.3, 0.75))                                  # blue PCB
    z = zb + t
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    s.box((cx - 1.75, cy - 3.25, z), (cx + 1.75, cy + 3.25, z + 1.6), (0.12, 0.12, 0.13))     # SOT-223 body
    s.box((cx - 1.5, cy + 3.25, z), (cx + 1.5, cy + 4.4, z + 0.2), (0.75, 0.75, 0.77))        # tab
    for dy in (-6.0, 6.0):
        s.box((cx - 1.4, cy + dy - 1.1, z), (cx + 1.4, cy + dy + 1.1, z + 1.5), (0.85, 0.6, 0.15))   # tantalum caps
    s.box((cx + 1.6, cy - 0.4, z), (cx + 2.4, cy + 0.4, z + 0.5), (0.9, 0.1, 0.1))           # power LED
    s.write(path)


def header_spacers(s, pts, z0=8.5, z1=11.0):
    """Black plastic spacers + pins of a male header plugged into a socket (pts in the model frame)."""
    for x, y in pts:
        s.box((x - 1.27, y - 1.27, z0), (x + 1.27, y + 1.27, z1), BLACK_PLASTIC)
        s.box((x - 0.32, y - 0.32, z1), (x + 0.32, y + 0.32, z1 + 1.6), GOLD)


def shunt(path):
    """Closed-top 2.54 mm jumper shunt over pins at x = 0 and x = 2.54, sitting on the header's 2.5 mm spacer."""
    s = Step("Jumper_Shunt_2.54mm")
    s.box((-1.25, -1.25, 2.5), (3.79, 1.25, 8.5), BLACK_PLASTIC)                             # standard black shunt
    s.write(path)


RA02_BOARD = (20.4, 27.8, 1.6)      # breakout: along the pin rows (x), across them (y), thickness (mm)
RA02_Z0 = 8.5 + 2.5                 # its underside: socket (8.5 mm) + the pin header's spacer (2.5 mm)
RA02_CAN = (-7.7, -7.8, 9.76, 8.07)  # the Ra-02 can, x0 y0 x1 y1 in the module frame (notched at the IPEX corner)
RA02_NOTCH = (5.5, 2.8)             # the can's notch: x > 5.5 and y > 2.8 (the IPEX sits in it)
RA02_IPEX = (7.38, 5.16)
RA02_ANT_H = 20.0                   # spring antenna length above the IPEX plug


def ra02(path, pins):
    """The Ra-02 breakout docked in the LoRa sockets. Module frame: origin = the middle of the 16 pins, x along the
    pin rows (pin 1 at +x), y across them (J_LORA_L1's row at +y), z up from the PCB's top. pins: (x, y) of the 16
    pins in that frame. Photo coordinates (the breakout upright, pin 1 at the top) map as: up -> +x, left -> +y."""
    s = Step("Module_Ra-02_breakout")
    header_spacers(s, pins)
    L, W, t = RA02_BOARD
    z = RA02_Z0
    s.box((-L / 2, -W / 2, z), (L / 2, W / 2, z + t), (0.1, 0.3, 0.75))                    # blue breakout PCB
    z += t
    x0, y0, x1, y1 = RA02_CAN
    nx, ny = RA02_NOTCH
    s.box((x0 - 0.3, y0 - 0.3, z), (x1 + 0.3, y1 + 0.3, z + 0.8), (0.06, 0.2, 0.1))        # Ra-02 module PCB
    zc = z + 0.8
    s.box((x0, y0, zc), (nx, y1, zc + 2.0), (0.16, 0.16, 0.17))                             # the can, notched
    s.box((nx, y0, zc), (x1, ny, zc + 2.0), (0.16, 0.16, 0.17))
    ix, iy = RA02_IPEX
    s.box((ix - 1.3, iy - 1.3, zc), (ix + 1.3, iy + 1.3, zc + 0.35), (0.85, 0.7, 0.3))       # IPEX base
    s.cylinder((ix, iy, zc), (0, 0, 1), 1.0, 1.25, (0.78, 0.78, 0.8))
    s.cylinder((ix, iy, zc + 1.25), (0, 0, 1), 1.1, 1.0, BLACK_PLASTIC)                     # U.FL plug
    s.cylinder((ix, iy, zc + 2.25), (0, 0, 1), 2.5, RA02_ANT_H, (0.78, 0.5, 0.25))          # spring antenna (envelope)
    for yy in (2.78, -1.35):                                                                # C2, C1
        s.box((-9.5, yy - 0.65, z), (-8.2, yy + 0.65, z + 0.6), (0.7, 0.6, 0.45))
    s.write(path)
    return zc + 2.25 + RA02_ANT_H


def wire(path, name, pts, colour=(0.85, 0.15, 0.15)):
    """Insulated wire on the copper side between holes (pts in the model frame, first point = origin)."""
    s = Step(name)
    r = 0.55
    z = -BOARD_T - r
    for x, y in pts:
        s.cylinder((x, y, z), (0, 0, 1), 0.3, r + BOARD_T + 0.6, LEAD)                        # through the hole
        s.cylinder((x, y, z - r * 0.2), (0, 0, 1), r, 0.4, colour)
    for (xa, ya), (xb, yb) in zip(pts, pts[1:]):
        d = math.hypot(xb - xa, yb - ya)
        s.cylinder((xa, ya, z), ((xb - xa) / d, (yb - ya) / d, 0), r, d, colour)
    s.write(path)
