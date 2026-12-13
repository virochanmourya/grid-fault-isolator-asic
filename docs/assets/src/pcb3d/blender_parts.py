"""The parts as built, for blender_scene.py: their surface materials, the markings on their bodies, and the parts
redrawn for the renders (the ceramic capacitors as dip-coated epoxy blobs, the Teensy 4.0 and HW-122 modules with
real-looking parts, the exposed cartridge and its end-cap markings, varied solder joints).

Every marking is checked against the part's fitted value (from the KiCad board, hardware/3d/pcb.kicad_pcb) and printed
as a table (MARK lines) by blender_scene.py. Dimensions in mm in each part's own frame (z = 0 is the board's top
surface, the board is 1.6 mm thick, the lead ends are at z = -3.4).
"""
import math
import os
import re

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector, noise
from mathutils.bvhtree import BVHTree

import blender_look as L
from blender_look import MM, lin, lin4

MARKS = []          # (ref, part, marking, why it is right)


def mark(ref, part, text, why):
    MARKS.append((ref, part, text, why))


# ------------------------------------------------------------------ which object is which part
def footprints(kicad_pcb):
    """ref -> (x, y, rot, value) from the KiCad board"""
    txt = open(kicad_pcb, encoding="utf-8").read()
    out = {}
    for blk in re.split(r"\n\t\(footprint ", txt)[1:]:
        at = re.search(r"\(at ([-\d.]+) ([-\d.]+)(?: ([-\d.]+))?\)", blk)
        ref = re.search(r'\(property "Reference" "([^"]*)"', blk)
        val = re.search(r'\(property "Value" "([^"]*)"', blk)
        if at and ref:
            out[ref.group(1)] = (float(at.group(1)), float(at.group(2)), float(at.group(3) or 0),
                                 val.group(1) if val else "")
    return out


def anchors(o):
    """where a part's footprint origin can be: its own origin; for the diodes (turned so that the band is on pin 2)
    also the far end of their 12.7 mm pitch"""
    pts = [o.matrix_world.translation]
    if o.name.startswith("D_DO-41"):
        pts.append(o.matrix_world @ Vector((12.7 * MM, 0, 0)))
    return pts


def ref_map(kicad_pcb, parts, board_xy):
    """ref -> [objects] at that footprint's position (within 0.3 mm); every fitted part found exactly once"""
    fps = footprints(kicad_pcb)
    cands = [o for o in parts if o.type == "MESH" and not o.name.startswith(("SOLDER", "Wire_"))]
    out, used = {}, {}
    for ref, (x, y, rot, val) in fps.items():
        if val == "wire":                            # W1, W2: footprints at a hole of another part's pad
            continue
        p = board_xy(x, y)
        hit = [o for o in cands if min((q.xy - p.xy).length for q in anchors(o)) < 0.3 * MM]
        if hit:
            out[ref] = (hit, val)
            for o in hit:
                assert o.name not in used, f"{o.name} matches {used[o.name]} and {ref}"
                used[o.name] = ref
    return out


# ------------------------------------------------------------------ materials of the imported parts
def materials(parts, pcb, raw_hex, near):
    """Replace the importer's materials: real colours, finish, bevels, wear (see blender_look.surface)."""
    S = L.surface
    gold = dict(col="#e1b965", metal=1.0, rough=0.2, var=0.05, scratches=0.12, tin_below=pcb, cvar=0.03)
    tinned = dict(col="#c4c6c8", metal=1.0, rough=0.3, var=0.07, scratches=0.15, tin_below=pcb, cvar=0.03)
    black = dict(col="#101012", rough=0.52, bevel=0.07, var=0.08, dust=0.55)
    rules = [  # (model colour, part name prefix): surface kwargs
        (("#56ad70", ""), dict(col="#16803a", rough=0.42, bevel=0.12, dust=0.5)),           # terminal blocks
        (("#2367b8", "Relay"), dict(col="#eeeae4", rough=0.48, bevel=0.15, dust=0.6, spec=0.32)),
        (("#2367b8", "CP_Radial"), dict(col="#1d4fae", rough=0.3, bevel=0.2, coat=0.25, dust=0.4)),   # sleeves
        (("#afa898", "CP_Radial"), dict(col="#b9c2cd", rough=0.34, bevel=0.2, coat=0.25)),             # stripe
        (("#5b98e5", ""), dict(col="#4c7cbb", rough=0.5, coat=0.15, coat_rough=0.35, var=0.05, sss=0.03)),
        (("#6b3511", ""), dict(col="#6a3613", rough=0.45)),                                     # resistor bands
        (("#d01111", ""), dict(col="#c41c1c", rough=0.45)),
        (("#fd7205", ""), dict(col="#ec6a12", rough=0.45)),
        (("#0d8b26", ""), dict(col="#178a36", rough=0.45)),
        (("#0f0f0f", ""), dict(col="#0e0e0e", rough=0.45)),
        (("#252525", "D_DO-41"), dict(col="#121214", rough=0.3, bevel=0.03, coat=0.2)),        # diode body
        (("#e2e2ce", "D_DO-41"), dict(col="#a2a6aa", rough=0.55)),                              # cathode band
        (("#252525", "TO-220"), dict(col="#141416", rough=0.55, bevel=0.1, var=0.1, dust=0.5)),
        (("#252525", ""), black),                                       # headers, sockets
        (("#121214", ""), dict(black, bevel=0.12)),                     # fuse holder body, module spacers
        (("#111114", ""), dict(black, bevel=0.12)),
        (("#1a1a1c", ""), dict(col="#131315", rough=0.46, bevel=0.14, dust=0.6)),               # fuse holder lid
        (("#19191c", ""), dict(col="#131315", rough=0.46, bevel=0.14, dust=0.6)),
        (("#0d582d", ""), dict(col="#0c6534", rough=0.33, bevel=0.05, coat=0.25)),             # Teensy PCB
        (("#194cbe", ""), dict(col="#1546ad", rough=0.33, bevel=0.05, coat=0.25)),             # HW-122 PCB
        (("#dabc7d", ""), gold), (("#d8b14c", ""), gold),                                       # pins: gold
        (("#a1d6e9", ""), dict(col="#cfe3e6", rough=0.05)),                                     # fuse glass
        (("#a1c8d0", ""), dict(col="#cfe3e6", rough=0.05)),
    ]
    cache, n_rule = {}, {}
    for o in parts:
        if o.type != "MESH" or o.name.startswith("SOLDER"):
            continue
        for slot in o.material_slots:
            m = slot.material
            if m is None or m.get("look_done"):
                continue
            raw = raw_hex(m)
            rule = next((i for i, ((c, pre), _) in enumerate(rules) if near(raw, c, 2) and o.name.startswith(pre)), None)
            mc = next((nd for nd in m.node_tree.nodes if nd.bl_idname == "ShaderNodeBsdfMat4cad"), None) if m.node_tree else None
            if rule is not None:
                key = ("rule", rule)
                kw = rules[rule][1]
            elif mc is not None and mc.mat_base == "METAL":
                key, kw = ("metal",), tinned
            elif mc is not None:
                key = ("raw", raw)
                kw = dict(col=raw, rough={"GLOSSY": 0.2, "SEMI_GLOSSY": 0.32, "SEMI_MATTE": 0.45, "MATTE": 0.65}.get(
                    mc.mat_variant, 0.45), bevel=0.05)
            else:
                continue
            if key not in cache:
                cache[key] = S(f"{kw.get('col')} {o.name.split('.')[0][:24]}", **kw)
                cache[key]["look_done"] = 1
            slot.material = cache[key]
            n_rule[key] = n_rule.get(key, 0) + 1
    return cache


def solder_material(pcb):
    """tin-lead, satin, each joint a little different (gloss, lumps)"""
    m, n, b = L.new_material("Solder (tin-lead, hand-soldered)")
    tc = n.new("ShaderNodeTexCoord")
    oi = n.new("ShaderNodeObjectInfo")
    p = n.vadd(tc.outputs["Object"], n.math("MULTIPLY", oi.outputs["Random"], 5.3))
    lump = n.noise(p, 1400.0, 3.0, 0.55)
    fine = n.noise(p, 9000.0, 2.0, 0.5)
    b.inputs["Metallic"].default_value = 1.0
    col = n.mix(n.math("MULTIPLY", oi.outputs["Random"], 0.6), lin4("#c9ccce"), lin4("#aeb1b3"))
    n.link(col, b.inputs["Base Color"])
    r = n.math("ADD", n.math("ADD", 0.16, n.math("MULTIPLY", oi.outputs["Random"], 0.2)),
               n.math("MULTIPLY", fine, 0.08))
    n.link(r, b.inputs["Roughness"])
    bmp = n.new("ShaderNodeBump")
    bmp.inputs["Strength"].default_value, bmp.inputs["Distance"].default_value = 0.6, 0.03 * MM
    n.link(n.math("ADD", lump, n.math("MULTIPLY", fine, 0.15)), bmp.inputs["Height"])
    n.link(bmp.outputs["Normal"], b.inputs["Normal"])
    m["gltf_col"], m["gltf_metal"], m["gltf_rough"] = list(lin("#c4c6c8")), 1.0, 0.26
    return m


def vary_joints(parts, mat, seed=5):
    """natural fillets: each joint a little wider or narrower, taller or flatter, turned"""
    rng = np.random.default_rng(seed)
    n = 0
    for o in parts:
        if not o.name.startswith("SOLDER"):
            continue
        sz = o.scale.z
        s = rng.uniform(0.86, 1.14)
        o.scale = (s, s, sz * rng.uniform(0.8, 1.25))
        o.rotation_euler.z += math.pi / 2 * int(rng.integers(0, 4))     # square pads' joints stay square to the pad
        o.data.materials.clear()
        o.data.materials.append(mat)
        for p in o.data.polygons:
            p.use_smooth = True
        n += 1
    return n


# ------------------------------------------------------------------ helpers for drawn parts
def blank_mesh(ob, name):
    """give ob a fresh mesh of its own (the old one stays with its other users)"""
    me = bpy.data.meshes.new(name)
    ob.data = me
    return me


def add_geometry(ob, verts, faces, mat, smooth=False):
    """append verts/faces (ob's local frame, metres) to ob's mesh with material mat"""
    me = ob.data
    if mat.name not in [m.name for m in me.materials if m]:
        me.materials.append(mat)
    mi = [m.name for m in me.materials].index(mat.name)
    bm = bmesh.new()
    bm.from_mesh(me)
    vv = [bm.verts.new(v) for v in verts]
    for f in faces:
        try:
            face = bm.faces.new([vv[i] for i in f])
        except ValueError:
            continue
        face.material_index = mi
        face.smooth = smooth
    bm.to_mesh(me)
    bm.free()


def cyl(nseg, centre, r, z0, z1, axis="z"):
    """a closed cylinder (metres)"""
    v, f = [], []
    for i in range(nseg):
        a = 2 * math.pi * i / nseg
        for z in (z0, z1):
            if axis == "z":
                v.append((centre[0] + r * math.cos(a), centre[1] + r * math.sin(a), z))
            elif axis == "y":
                v.append((centre[0] + r * math.cos(a), z, centre[2] + r * math.sin(a)))
    for i in range(nseg):
        j = (i + 1) % nseg
        f.append((2 * i, 2 * j, 2 * j + 1, 2 * i + 1))
    f.append(tuple(2 * i for i in reversed(range(nseg))))
    f.append(tuple(2 * i + 1 for i in range(nseg)))
    return v, f


def conform_decal(name, parent, target, centre, xdir, ydir, w, h, mat, n=14, lift=0.008 * MM):
    """a decal that follows a curved surface: a grid projected onto target (an object in the same frame) along the
    decal's normal"""
    bm = bmesh.new()
    bm.from_mesh(target.data)
    tree = BVHTree.FromBMesh(bm)
    bm.free()
    c, x, y = Vector(centre), Vector(xdir).normalized(), Vector(ydir).normalized()
    nrm = x.cross(y).normalized()
    verts, uvs, faces = [], [], []
    for j in range(n + 1):
        for i in range(n + 1):
            u, v = i / n, j / n
            p = c + x * (u - 0.5) * w + y * (v - 0.5) * h
            hit = tree.ray_cast(p + nrm * 5 * MM, -nrm, 20 * MM)
            q = hit[0] + nrm * lift if hit[0] is not None else p
            verts.append(q)
            uvs.append((u, v))
    for j in range(n):
        for i in range(n):
            a = j * (n + 1) + i
            faces.append((a, a + 1, a + n + 2, a + n + 1))
    return L.mesh_object(name, verts, faces, uvs, parent, mat, smooth=True)


def slot_z(ob):
    """material slot -> (lowest z, highest z in mm, number of faces) of its faces, in the object's frame"""
    out = {}
    me = ob.data
    for p in me.polygons:
        zs = [me.vertices[v].co.z / MM for v in p.vertices]
        lo, hi, n = out.get(p.material_index, (1e9, -1e9, 0))
        out[p.material_index] = (min(lo, min(zs)), max(hi, max(zs)), n + 1)
    return out


def world_dir_to_local(ob, d):
    return (ob.matrix_world.to_3x3().inverted() @ Vector(d)).normalized()


# ------------------------------------------------------------------ ceramic capacitors
def ceramic_code(value):
    """'100 nF' -> '104' (EIA 3-digit code, pF)"""
    v, unit = value.split()
    pf = float(v) * {"pF": 1, "nF": 1e3, "µF": 1e6, "uF": 1e6}[unit]
    e = int(math.floor(math.log10(pf))) - 1
    code = f"{round(pf / 10 ** e):02d}{e}"
    assert abs(int(code[:2]) * 10 ** int(code[2]) - pf) < 1e-6, value
    return code


def ceramics(refs, pcb):
    """dip-coated ceramic capacitors: an orange-brown glossy epoxy blob, slightly irregular, run down onto its two
    tinned legs, raised on them; the value code printed on both faces. No metal rim."""
    epoxy = L.surface("Ceramic capacitor epoxy (dip-coated)", "#b25a24", rough=0.24, coat=0.45, coat_rough=0.12,
                      var=0.06, sss=0.06, sss_radius=(1.0, 0.45, 0.2), dust=0.3)
    leg = L.surface("Tinned leg", "#c4c6c8", metal=1.0, rough=0.28, scratches=0.1, tin_below=pcb)
    made = []
    for ref, (obs, val) in sorted(refs.items()):
        ob = obs[0]
        if not ob.name.startswith("C_Disc"):
            continue
        big = "D5.0" in ob.name
        D = 5.0 if big else 3.8                    # disc diameter (the footprint's model), mm
        T = 2.3 if big else 2.2                    # blob thickness
        pitch = 2.5
        zc = 1.7 + 1.6 + D / 2                     # the disc's centre: the model's, raised 1.6 mm
        code = ceramic_code(val)
        me = blank_mesh(ob, f"Ceramic {ref}")
        # blob: an ellipsoid, flattened and run down at the bottom, with a slight lumpy irregularity
        bm = bmesh.new()
        bmesh.ops.create_uvsphere(bm, u_segments=40, v_segments=24, radius=1.0)
        seed = sum(map(ord, ref))
        for v in bm.verts:
            x, y, z = v.co
            rx, ry, rz = D / 2 * 1.02, T / 2, D / 2 * 0.98
            px, py, pz = x * rx, y * ry * (1 - 0.18 * z * z), z * rz      # thinner at top and bottom
            if z < 0:                                                      # the epoxy runs down a little
                pz -= 0.55 * (-z) ** 3
                px *= 1 - 0.18 * (-z) ** 2
            q = Vector((px, py, pz))
            dn = noise.noise(Vector((px * 0.9 + seed, py * 0.9, pz * 0.9))) * 0.07
            q += Vector((x, y, z)).normalized() * dn
            v.co = Vector((q.x + pitch / 2, q.y, q.z + zc)) * MM
        bm.to_mesh(me)
        bm.free()
        me.materials.append(epoxy)
        for p in me.polygons:
            p.use_smooth = True
        blob_v = len(me.vertices)
        # legs, with the epoxy's meniscus where they leave the blob
        bottom = zc - D / 2 * 0.98 - 0.55
        for x in (0.0, pitch):
            v, f = cyl(12, (x * MM, 0, 0), 0.25 * MM, -3.4 * MM, (zc - 0.5) * MM)
            add_geometry(ob, v, f, leg, smooth=True)
            men = L.frustum("tmp", None, (x, 0, bottom + 0.35), 0.55, 0.27, -0.9, epoxy, seg=16)
            add_geometry(ob, [tuple(c) for c in (vv.co for vv in men.data.vertices)],
                         [tuple(pp.vertices) for pp in men.data.polygons], epoxy, smooth=True)
            bpy.data.objects.remove(men)
        # the code, printed on both faces
        img = L.text_image(f"ceramic_{code}_{'5' if big else '38'}", D * 0.8, D * 0.6, [(code, 0.95 if big else 0.8, True)],
                           fg=(28, 20, 14), blur=0.7)
        dm = L.decal_material(f"Print {code}", img, rough=0.35)
        for side, sgn in (("front", -1), ("back", 1)):
            conform_decal(f"Mark {ref} {side}", ob, ob, (pitch / 2 * MM, 0, zc * MM),
                          (-sgn, 0, 0), (0, 0, 1), D * 0.8 * MM, D * 0.6 * MM, dm, n=12)
        mark(ref, "ceramic capacitor", code, f"{val} = {code} (EIA: {code[:2]} x 10^{code[2]} pF)")
        made.append(ref)
    return made


# ------------------------------------------------------------------ printed / etched markings on library parts
VOLTS = {"C1": "16V", "C6": "16V", "C_ESP1": "16V", "C_BIAS4": "6.3V"}     # .notes/pcb3d_parts.md (assumed ratings)


def photo_colours(refs):
    """Change only the body material on confidently identified parts. Band meshes keep their value codes."""
    groups = [
        ("Beige resistor", "#d6b585", "#4c7cbb",
         ("R_BIAS3", "R_BIAS4", "R_LFILT1", "R_NFILT1", "R_VFILT1", "R_VDIV1")),
        ("Blue resistor", "#65b9ce", "#4c7cbb",
         ("R_LDIV1", "R_LDIV2", "R_NDIV1", "R_NDIV2", "R_VDIV2", "R_GPD1", "R_LCS1")),
        ("Pale blue resistor", "#8fa8bb", "#4c7cbb",
         ("R_G1", "R_JA13", "R_JA16", "R_JA17", "R_JA18")),
        ("Red-orange sleeve", "#c45136", "#1d4fae", ("C_BIAS4",)),
        ("Black sleeve", "#262629", "#1d4fae", ("C_ESP1",)),
    ]
    for name, colour, original, designators in groups:
        material = L.surface(name, colour, rough=0.4, coat=0.18)
        for ref in designators:
            ob = refs[ref][0][0]
            if ob.data.users > 1:
                ob.data = ob.data.copy()
            index, = [i for i, m in enumerate(ob.data.materials) if m.name.startswith(original)]
            ob.data.materials[index] = material


def electrolytics(refs):
    """value and voltage printed on the sleeve (twice round it), the minus stripe printed with minus signs"""
    done = set()
    for ref, (obs, val) in sorted(refs.items()):
        ob = obs[0]
        if not ob.name.startswith("CP_Radial"):
            continue
        me = ob.data
        if me.name not in done:          # the model's own black minus mark (an inset in the stripe) -> stripe colour
            blk = {i for i, m in enumerate(me.materials) if m and "gltf_col" in m and max(m["gltf_col"]) < 0.01
                   and m["gltf_metal"] == 0.0}
            stripe = next(i for i, m in enumerate(me.materials) if m and "b9c2cd" in m.name)
            for poly in me.polygons:
                if poly.material_index in blk:
                    poly.material_index = stripe
            done.add(me.name)
        big = "D6.3" in ob.name
        r, h = (3.15, 6.3) if big else (2.5, 5.0)
        cx = 1.25
        uf = val.replace(" ", "").replace("uF", "µF")
        volts = VOLTS[ref]
        cap = 0.68 if big else 0.58
        txt = L.text_image(f"cap_{ref}", 2 * r * 0.95, h * 0.62, [(uf, cap, False), (volts, cap, False)],
                           fg=(214, 220, 230), blur=0.6)
        dm = L.decal_material(f"Sleeve print {ref}", txt, rough=0.35)
        span = 0.95 * 2 * r / r / 2                       # half the angle the text needs (arc = 0.95 * 2r)
        for k, a in enumerate((math.radians(120), math.radians(240))):
            L.cyl_decal(f"Mark {ref} {k}", ob, (cx * MM, 0, h * 0.5 * MM), (0, 0, 1), (1, 0, 0), r * MM,
                        a - span, a + span, h * 0.62 * MM, dm, text_along="angle")
        # minus stripe: minus signs in the sleeve's colour
        sw, sh = 2 * r * math.radians(36) / 2, h * 0.9

        def minus(img, ppm, sw=sw, sh=sh):
            from PIL import ImageDraw
            d = ImageDraw.Draw(img)
            for i in range(3):
                yc = (0.2 + 0.3 * i) * sh * ppm
                d.rectangle([0.2 * sw * ppm, yc - 0.17 * ppm, 0.8 * sw * ppm, yc + 0.17 * ppm], fill=255)
        ink = {"C_BIAS4": (157, 57, 35), "C_ESP1": (35, 35, 37)}.get(ref, (30, 70, 165))
        st = L.text_image(f"stripe_{ref}", sw, sh, [], fg=ink, blur=0.5, draw=minus)
        sm = L.decal_material(f"Stripe print {ref}", st, rough=0.34)
        L.cyl_decal(f"Mark {ref} stripe", ob, (cx * MM, 0, h * 0.5 * MM), (0, 0, 1), (1, 0, 0), r * MM,
                    -math.radians(18), math.radians(18), sh * MM, sm, text_along="angle")
        mark(ref, "aluminium electrolytic", f"{uf} / {volts} / minus stripe",
             f"fitted {val}; {volts} as in .notes/pcb3d_parts.md (assumed)")


def diodes(refs):
    img = L.text_image("diode_1N5819", 2.8, 2.2, [("1N5819", 0.62, True)], fg=(176, 180, 184), blur=0.5,
                       mono=True, side_margin=0.07)
    dm = L.decal_material("Print 1N5819", img, rough=0.5)
    for ref, (obs, val) in sorted(refs.items()):
        ob = obs[0]
        if not ob.name.startswith("D_DO-41"):
            continue
        assert val == "1N5819", (ref, val)
        L.cyl_decal(f"Mark {ref}", ob, (7.4 * MM, 0, 1.85 * MM), (1, 0, 0), (0, 0, 1), 1.35 * MM,
                    math.radians(48), -math.radians(48), 2.8 * MM, dm, text_along="axis", seg=16)
        mark(ref, "Schottky diode DO-41", "1N5819 (body), grey cathode band", "fitted 1N5819")


def relay_marking(w, h):
    """Draw the two-column K1 print in millimetres from the face's top left."""
    from PIL import Image, ImageDraw, ImageFont

    def draw(ink, ppm):
        # x, y, text, glyph height, reference line width, bold
        lines = (
            (3.1, 1.3, "leOne", 2.35, 9.05, False),
            (12.45, 1.35, "®", 1.13, 1.13, False),
            (14.2, 1.45, "E10", 1.03, 2.15, True),
            (2.1, 4.9, "SC5-S-DC5V", 1.68, 10.3, True),
            (0.88, 8.25, "7A/240VAC", 1.26, 7.4, True),
            (0.88, 10.28, "50Hz COS(φ)1", 1.23, 7.4, False),
            (0.88, 12.35, "COIL:5VDC", 1.25, 6.6, False),
            (9.25, 11.28, "10A/125VAC", 1.24, 8.4, True),
        )
        for x, y, text, height, width, bold in lines:
            font = ImageFont.truetype(L.font_path(bold), round(height * ppm / 0.73))
            left, top, right, bottom = font.getbbox(text)
            glyphs = Image.new("L", (right - left, bottom - top))
            ImageDraw.Draw(glyphs).text((-left, -top), text, font=font, fill=255)
            glyphs = glyphs.resize((round(width * ppm), round(height * ppm)), Image.Resampling.LANCZOS)
            ink.paste(glyphs, (round(x * ppm), round(y * ppm)))
        d = ImageDraw.Draw(ink)
        d.line([(8.92 * ppm, 8.05 * ppm), (8.92 * ppm, 14.05 * ppm)], fill=150, width=round(0.12 * ppm))
        d.ellipse([17.37 * ppm, 0.58 * ppm, 18.39 * ppm, 1.60 * ppm], outline=112, width=round(0.10 * ppm))

    return L.text_image("relay_top", w, h, [], fg=(51, 49, 46), draw=draw)


def relay(refs):
    (ob,), _ = refs["K1"]
    assert ob.name.startswith("Relay"), ob.name
    w, h = 19.0, 15.0
    img = relay_marking(w, h)
    dm = L.decal_material("Relay print", img, rough=0.58, spec=0.12)
    L.plane_decal("Mark K1", ob, (8.5 * MM, 0, 15.6 * MM), world_dir_to_local(ob, (1, 0, 0)),
                  world_dir_to_local(ob, (0, 1, 0)), w * MM, h * MM, dm)
    mark("K1", "relay, 5 V coil", "leOne® E10 / SC5-S-DC5V / 7A/240VAC / 50Hz COS(φ)1 / COIL:5VDC / 10A/125VAC",
         "fitted leOne relay top marking")


def mosfet(refs):
    (obs, val), = [v for v in refs.values() if v[0][0].name.startswith("TO-220")]
    assert val == "IRLZ44N"
    ob = obs[0]
    img = L.text_image("to220_IRLZ44N", 9.0, 3.4, [("IRLZ44N", 1.05, True)], fg=(196, 198, 200), blur=0.55,
                       mono=True)
    dm = L.decal_material("Q1 print", img, rough=0.55)
    L.plane_decal("Mark Q1", ob, (2.54 * MM, -1.29 * MM, 8.6 * MM), (1, 0, 0), (0, 0, 1), 9.0 * MM, 3.4 * MM, dm)
    mark("Q1", "N-MOSFET TO-220", "IRLZ44N (face towards K1)", "fitted IRLZ44N")


def tube(nseg, x0, x1, r_out, r_in, yc, zc):
    """an open glass tube along x (mm in, metres out): outer and inner walls and the two end rings"""
    v, f = [], []
    for i in range(nseg):
        a = 2 * math.pi * i / nseg
        c, s_ = math.cos(a), math.sin(a)
        for r in (r_out, r_in):
            for x in (x0, x1):
                v.append((x * MM, (yc + r * c) * MM, (zc + r * s_) * MM))
    for i in range(nseg):
        j = (i + 1) % nseg
        o0, o1, i0, i1 = 4 * i, 4 * i + 1, 4 * i + 2, 4 * i + 3
        p0, p1, q0, q1 = 4 * j, 4 * j + 1, 4 * j + 2, 4 * j + 3
        f += [(o0, p0, p1, o1), (i0, i1, q1, q0), (o0, i0, q0, p0), (o1, p1, q1, i1)]
    return v, f


def wire_path(points, r, nring=6):
    """a round wire (radius r, mm) along a polyline of (x, y, z) mm points; the ends closed"""
    v, f = [], []
    pts = [Vector(p) for p in points]
    for k, p in enumerate(pts):
        t = (pts[min(k + 1, len(pts) - 1)] - pts[max(k - 1, 0)]).normalized()
        n = t.cross(Vector((0, 0, 1)) if abs(t.z) < 0.9 else Vector((1, 0, 0))).normalized()
        b = t.cross(n)
        for i in range(nring):
            a = 2 * math.pi * i / nring
            q = p + (n * math.cos(a) + b * math.sin(a)) * r
            v.append(tuple(c * MM for c in q))
    for k in range(len(pts) - 1):
        for i in range(nring):
            j = (i + 1) % nring
            f.append((k * nring + i, k * nring + j, (k + 1) * nring + j, (k + 1) * nring + i))
    f.append(tuple(reversed(range(nring))))
    f.append(tuple((len(pts) - 1) * nring + i for i in range(nring)))
    return v, f


def fix_normals(ob):
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(ob.data)
    bm.free()


def fuse(refs, pcb):
    """Open black holder with exposed glass cartridge on the original F2 footprint."""
    (obs, val), = [v for v in refs.values() if v[0][0].name.startswith("Fuseholder")]
    ob = obs[0]
    assert val.replace(" ", "") == "T2.5A"
    me = ob.data
    z = slot_z(ob)
    body = next(i for i, (lo, hi, _) in z.items() if abs(hi - 10.7) < 0.05 and lo < 0.05)
    lid = next(i for i, (_, hi, _) in z.items() if hi > 30)
    glass_slot = next(i for i, (lo, hi, _) in z.items() if abs(lo - 3.75) < 0.05 and abs(hi - 8.65) < 0.05)
    wire_slot = next(i for i, (lo, hi, _) in z.items() if hi - lo < 0.3)
    body_mat = me.materials[body]
    L.delete_faces(ob, {body, lid, glass_slot, wire_slot})
    # Retain the imported base footprint and end supports. Low side rails expose the cartridge.
    for lo, hi in [((-1.65, -4.65, 0), (24.15, 4.65, 3)),
                   ((-1.65, -4.65, 3), (0.75, 4.65, 10.7)),
                   ((21.75, -4.65, 3), (24.15, 4.65, 10.7)),
                   ((0.75, -4.65, 3), (21.75, -3.45, 4.2)),
                   ((0.75, 3.45, 3), (21.75, 4.65, 4.2))]:
        verts, faces = L.box_mesh(Vector(lo) * MM, Vector(hi) * MM)
        add_geometry(ob, verts, faces, body_mat)

    # the fuse: caps x 1.25..6.25 and 16.25..21.25 (radius 2.6), axis at z 6.2
    glass = L.new_material("Fuse glass (clear)")[0]
    b = glass.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (0.95, 0.97, 0.96, 1)
    b.inputs["Transmission Weight"].default_value = 1.0
    b.inputs["Roughness"].default_value = 0.03
    b.inputs["IOR"].default_value = 1.5
    # a thin-walled tube: shadow rays pass (else nothing inside it is lit: Cycles does no caustics here)
    nt = glass.node_tree
    out = nt.nodes["Material Output"]
    lp, tr, mx = nt.nodes.new("ShaderNodeLightPath"), nt.nodes.new("ShaderNodeBsdfTransparent"), \
        nt.nodes.new("ShaderNodeMixShader")
    tr.inputs["Color"].default_value = (0.9, 0.93, 0.92, 1)
    # a faint haze on the tube (handled glass is never perfectly clear): it reads as glass in the dark holder
    hz, hm = nt.nodes.new("ShaderNodeBsdfDiffuse"), nt.nodes.new("ShaderNodeMixShader")
    hz.inputs["Color"].default_value = (0.8, 0.82, 0.82, 1)
    hm.inputs[0].default_value = float(os.environ.get("PCB_FUSE_HAZE", "0.04"))
    nt.links.new(b.outputs[0], hm.inputs[1])
    nt.links.new(hz.outputs[0], hm.inputs[2])
    nt.links.new(lp.outputs["Is Shadow Ray"], mx.inputs[0])
    nt.links.new(hm.outputs[0], mx.inputs[1])
    nt.links.new(tr.outputs[0], mx.inputs[2])
    nt.links.new(mx.outputs[0], out.inputs["Surface"])
    glass["gltf_col"], glass["gltf_metal"], glass["gltf_rough"] = [0.9, 0.93, 0.93], 0.0, 0.05
    glass["gltf_alpha"] = 0.28
    v, f = tube(48, 5.7, 16.8, 2.45, 2.05, 0.0, 6.2)
    g = L.mesh_object("F2 fuse glass", v, f, None, ob, glass, smooth=True)
    fix_normals(g)
    for p in g.data.polygons:                                                # the end rings stay flat
        p.use_smooth = abs(p.normal.x) < 0.5
    # the element: a fine wire wound on a fibre core, running slightly diagonally from cap to cap
    p0, p1 = Vector((6.0, -0.45, 5.75)), Vector((16.5, 0.5, 6.55))
    ax = (p1 - p0).normalized()
    n1 = ax.cross(Vector((0, 0, 1))).normalized()
    n2 = ax.cross(n1)
    core = L.surface("Fuse element core (glass fibre)", "#ece6d6", rough=0.75, var=0.08, sss=0.15)
    v, f = wire_path([p0, p1], 0.2, nring=10)
    L.mesh_object("F2 fuse core", v, f, None, ob, core, smooth=True)
    pitch, rc, seg = 0.24, 0.27, 10
    ln = (p1 - p0).length
    pts = [p0 + ax * (ln * k / (seg * ln / pitch)) +
           (n1 * math.cos(2 * math.pi * k / seg) + n2 * math.sin(2 * math.pi * k / seg)) * rc
           for k in range(int(seg * ln / pitch) + 1)]
    wire = L.surface("Fuse element wire (tinned)", "#cbbfa6", metal=1.0, rough=0.28, var=0.05)
    v, f = wire_path(pts, 0.045, nring=6)
    L.mesh_object("F2 fuse element", v, f, None, ob, wire, smooth=True)
    capm = L.surface("Fuse end caps (nickel-plated brass)", "#d2d4d6", metal=1.0, rough=0.48, var=0.06,
                     scratches=0.12, bevel=0.08)
    caps = next(i for i, (lo, hi, nf) in slot_z(ob).items() if abs(lo - 3.6) < 0.05 and abs(hi - 8.8) < 0.05)
    me.materials[caps] = capm
    # the caps as their own object (the scene's fuse light lights the fuse only, not the holder round it)
    cob = bpy.data.objects.new("F2 fuse caps", me.copy())
    bpy.context.scene.collection.objects.link(cob)
    cob.parent, cob.matrix_parent_inverse = ob, Matrix.Identity(4)
    for c in ob.users_collection:
        if c != bpy.context.scene.collection and cob.name not in c.objects:
            c.objects.link(cob)
    L.delete_faces(cob, {i for i in range(len(me.materials)) if i != caps})
    L.delete_faces(ob, {caps})
    # the stamp round the cap (as fuses are marked), big enough to read in the close-ups: T2.5A over 250V
    cap = L.text_image("fuse_cap", 5.4, 3.0, [("T2.5A", 0.95, True), ("250V", 0.62, True)], fg=(28, 29, 32), blur=0.35)
    cm = L.decal_material("Fuse cap stamp", cap, rough=0.4, metal=0.0)
    for k, xc in enumerate((3.75, 18.75)):
        L.cyl_decal(f"Mark F2 cap {k}", ob, (xc * MM, 0, 6.2 * MM), (1, 0, 0), (0, 0, 1), 2.6 * MM,
                    -math.radians(62), math.radians(62), 3.0 * MM, cm, text_along="angle", seg=24)
    mark("F2", "fuse 5x20 mm, clear glass (glass assumed), time-lag element", "T2.5A / 250V on the end caps",
         "fitted T2.5 A time-lag 250 V (bom.md)")


# ------------------------------------------------------------------ Teensy 4.0
def _board_texture(name, w_mm, h_mm, mask, pads, silk, ppm=60, pad_col=(222, 186, 98), trace_seed=3,
                   extra=None, silk_bold=True):
    """a module's top: soldermask colour, slightly raised traces, ENIG/HASL pads, white silkscreen"""
    from PIL import Image, ImageDraw, ImageFilter, ImageFont
    W, H = round(w_mm * ppm), round(h_mm * ppm)
    base = np.array(mask, np.float32)
    im = Image.new("RGB", (W, H), tuple(int(c) for c in base))
    d = ImageDraw.Draw(im)
    rng = np.random.default_rng(trace_seed)
    tr = tuple(int(min(255, c * 1.18 + 6)) for c in base)                  # traces under the mask: a shade lighter
    for _ in range(26):
        x, y = rng.uniform(0.1, 0.9) * W, rng.uniform(0.1, 0.9) * H
        for _ in range(3):
            if rng.random() < 0.5:
                nx, ny = x + rng.uniform(-0.3, 0.3) * W, y
            else:
                nx, ny = x, y + rng.uniform(-0.25, 0.25) * H
            d.line([(x, y), (nx, ny)], fill=tr, width=max(1, round(0.16 * ppm)))
            x, y = nx, ny
    for (x, y, r) in pads:                                                  # mm, origin = top-left of the texture
        d.ellipse([(x - r) * ppm, (y - r) * ppm, (x + r) * ppm, (y + r) * ppm], fill=pad_col)
    font_path = L.font_path(silk_bold)
    for item in silk:
        kind = item[0]
        if kind == "text":
            _, x, y, text, cap = item
            f = ImageFont.truetype(font_path, round(cap * ppm / 0.73))
            bb = d.textbbox((0, 0), text, font=f)
            d.text((x * ppm - (bb[2] - bb[0]) / 2 - bb[0], y * ppm - (bb[3] + bb[1]) / 2), text, font=f,
                   fill=(236, 238, 236))
        elif kind == "vtext":                                               # reading up along the board
            _, x, y, text, cap = item
            f = ImageFont.truetype(font_path, round(cap * ppm / 0.73))
            bb = d.textbbox((0, 0), text, font=f)
            t = Image.new("RGBA", (bb[2] - bb[0] + 8, bb[3] - bb[1] + 8), (0, 0, 0, 0))
            ImageDraw.Draw(t).text((4 - bb[0], 4 - bb[1]), text, font=f, fill=(236, 238, 236, 255))
            t = t.rotate(90, expand=True)
            im.paste(t, (round(x * ppm - t.width / 2), round(y * ppm - t.height / 2)), t)
        elif kind == "rect":
            _, x0, y0, x1, y1 = item
            d.rectangle([x0 * ppm, y0 * ppm, x1 * ppm, y1 * ppm], outline=(236, 238, 236),
                        width=max(1, round(0.13 * ppm)))
    if extra:
        extra(d, ppm)
    im = im.filter(ImageFilter.GaussianBlur(0.5))
    a = np.asarray(im, np.float32) / 255
    rgba = np.concatenate([a, np.ones(a.shape[:2] + (1,), np.float32)], -1)
    return L.image_from_array(name, rgba)


def teensy(refs, pcb):
    """black epoxy ICs with grey laser markings (i.MX RT1062 with its part number), ENIG pads, green soldermask,
    silver micro-USB, white push button, the pin silkscreen, small 0402 capacitors, solder fillets"""
    ob = next(o for o in bpy.data.objects if o.name.startswith("Module_Teensy40_block"))
    me = ob.data
    # keep the board, the spacers and the pins; the rest (square fillets, ICs, USB, button, LED) is redrawn
    # (slots are found by their geometry: the importer's slot order is not stable)
    z = slot_z(ob)
    L.delete_faces(ob, {i for i, (zlo, zhi, nf) in z.items()
                        if not (zlo < 12.59 or (nf == 168 and abs(zhi - 14.2) < 0.05))})
    z0 = 12.6
    Wt, Lt = 17.78, 35.56
    pins = [(xr, -16.51 + i * 2.54) for xr in (-7.62, 7.62) for i in range(14)]
    tex = teensy_silkscreen(Wt, Lt, pins)
    top = L.decal_material("Teensy 4.0 top (soldermask, ENIG pads, silkscreen)", tex, rough=0.33, opaque=True,
                           spec=0.5)
    top.node_tree.nodes["Principled BSDF"].inputs["Coat Weight"].default_value = 0.2
    top["decal"] = 0
    L.plane_decal("Teensy top", ob, (0, 0, z0 * MM), (1, 0, 0), (0, 1, 0), Wt * MM, Lt * MM, top, lift=0.004 * MM)
    solder = bpy.data.materials["Solder (tin-lead, hand-soldered)"]
    for i, (x, y) in enumerate(pins):
        L.frustum(f"Teensy fillet {i}", ob, (x, y, z0), 0.72, 0.36, 0.42, solder, seg=16)
    epoxy = L.surface("IC epoxy (black)", "#0b0b0c", rough=0.66, bevel=0.06, var=0.05, dust=0.3, spec=0.28)
    chips = [  # name, lo, hi (mm, module frame), marking lines
        ("RT1062", (-5.0, -6.5, z0), (5.0, 3.5, z0 + 1.2), [("MIMXRT1062", 0.78, True), ("DVL6A", 0.78, True)]),
        ("flash", (-2.0, 6.5, z0), (2.0, 11.5, z0 + 0.85), [("25Q16", 0.55, True)]),
        ("boot", (-1.5, -10.5, z0), (1.5, -7.5, z0 + 0.85), [("KL02", 0.5, True)]),
    ]
    for name, lo, hi, lines in chips:
        b = L.box(f"Teensy {name}", ob, lo, hi, epoxy)
        w, h = hi[0] - lo[0], hi[1] - lo[1]

        def dot(img, ppm, w=w, h=h):
            from PIL import ImageDraw
            d = ImageDraw.Draw(img)
            r = 0.28 * ppm
            d.ellipse([0.12 * w * ppm - r, 0.14 * h * ppm - r, 0.12 * w * ppm + r, 0.14 * h * ppm + r], fill=150)
        img = L.text_image(f"teensy_{name}", w, h, lines, fg=(168, 170, 173), blur=0.45, etched=True, draw=dot)
        dm = L.decal_material(f"Laser mark {name}", img, rough=0.72)
        # text reads across the module (from its pin-row side), as on the board
        L.plane_decal(f"Mark Teensy {name}", ob, ((lo[0] + hi[0]) / 2 * MM, (lo[1] + hi[1]) / 2 * MM, hi[2] * MM),
                      (1, 0, 0), (0, 1, 0), w * MM, h * MM, dm)
    mark("Teensy 4.0", "i.MX RT1062 (MCU)", "MIMXRT1062 / DVL6A", "Teensy 4.0's MCU, MIMXRT1062DVL6A (10 x 10 mm BGA); "
         "later boards carry DVL6B")
    mark("Teensy 4.0", "flash, bootloader chip", "25Q16 / KL02 (short generic markings)", "2 MB QSPI flash; MKL02 bootloader")
    usb_micro_b(ob, z0)
    white = L.surface("Push button (white plastic)", "#e9e7e0", rough=0.5, bevel=0.1, sss=0.08)
    L.box("Teensy button", ob, (-2.2, 13.2, z0), (2.2, 16.6, z0 + 1.6), white)
    L.box("Teensy button top", ob, (-0.8, 13.6, z0 + 1.6), (0.8, 16.2, z0 + 1.9), white)
    led = L.surface("LED (orange)", "#ff8a1c", rough=0.15, sss=0.3, sss_radius=(1, 0.5, 0.2))
    L.box("Teensy LED", ob, (4.0, -12.5, z0), (5.0, -11.9, z0 + 0.45), led)
    # 0402 capacitors round the MCU (tan ceramic body, tinned ends)
    tan = L.surface("0402 ceramic", "#b59a78", rough=0.5)
    tinm = L.surface("Tinned end", "#c4c6c8", metal=1.0, rough=0.3)
    for i, (x, y, rot) in enumerate([(6.0, -5.0, 0), (6.0, -2.5, 0), (6.0, 0.0, 0), (6.0, 2.5, 0), (-5.9, 4.6, 0),
                                     (-3.0, 5.0, 1), (0.0, 5.0, 1), (3.0, 5.0, 1), (-3.5, -8.0, 1),
                                     (3.5, -8.0, 1), (3.2, 9.0, 0), (-3.2, 9.0, 0)]):
        hx, hy = (0.5, 0.25) if rot == 0 else (0.25, 0.5)                    # half sizes, mm
        L.box(f"Teensy C{i}", ob, (x - 0.6 * hx, y - 0.6 * hy, z0), (x + 0.6 * hx, y + 0.6 * hy, z0 + 0.5), tan)
        for s_ in (-1, 1):
            ex, ey = (x + s_ * 0.8 * hx, y) if rot == 0 else (x, y + s_ * 0.8 * hy)
            dx, dy = (0.1, hy) if rot == 0 else (hx, 0.1)
            L.box(f"Teensy C{i} end", ob, (ex - dx, ey - dy, z0), (ex + dx, ey + dy, z0 + 0.5), tinm)
    mark("Teensy 4.0", "module PCB", "5V, 3V, 22–14 / G, 0–11", "pin silkscreen with USB on the left")


def teensy_silkscreen(w, length, pins):
    """Label the two long rows in the top-view pinout, read from the USB end."""
    pads = [(x + w / 2, length / 2 - y, 0.85) for x, y in pins]
    # The unlabelled positions are still populated pads. Upper row: VIN, GND, 3V3, 23…13.
    upper = ("5V", None, "3V", None, *(str(pin) for pin in range(22, 13, -1)), None)
    lower = ("G", *(str(pin) for pin in range(12)), None)
    silk = []
    for (x, y), label in zip(pins, upper + lower, strict=True):
        if label is None:
            continue
        inset = 1.74 if x < 0 else 1.67
        if label == "5V":
            inset = 1.95
            y -= 0.18
        elif label == "18":
            y -= 0.28  # clear the neighbouring capacitor
        silk.append(("text" if label == "5V" else "vtext", x - math.copysign(inset, x) + w / 2,
                     length / 2 - y, label, 1.16))
    return _board_texture("teensy_top", w, length, (12, 98, 52), pads, silk, ppm=60, silk_bold=False)


def usb_micro_b(ob, z0, yf=-18.38, depth=5.0, H=2.5):
    """the Teensy's micro-USB B receptacle (mm, module frame; the opening faces -y, 0.6 mm past the board's end):
    a drawn nickel shell (0.2 mm sheet, the micro-B outline: flat top, chamfered lower corners), its roof's front lip
    flared up, the black tongue hanging from the roof with five gold contacts underneath, the black insulator at the back,
    two latch tabs cut in the roof, four side ears soldered to the board"""
    nickel = L.surface("Nickel (USB shell)", "#b9bcbf", metal=1.0, rough=0.16, scratches=0.1, bevel=0.04, var=0.025,
                       cvar=0.02)
    blackp = L.surface("USB insulator (black LCP)", "#242427", rough=0.32, bevel=0.03, spec=0.5)
    gold = bpy.data.materials.get("Gold contact") or L.surface("Gold contact", "#e1b965", metal=1.0, rough=0.22)
    outer = [(-3.0, 0.0), (3.0, 0.0), (3.75, 0.72), (3.75, H), (-3.75, H), (-3.75, 0.72)]
    inner = [(-2.92, 0.2), (2.92, 0.2), (3.55, 0.8), (3.55, H - 0.2), (-3.55, H - 0.2), (-3.55, 0.8)]
    yb, yi = yf + depth, yf + 4.0
    v = []
    for prof, ys in ((outer, (yf, yb)), (inner, (yf, yi))):
        for y in ys:
            v += [(x * MM, y * MM, (z0 + z) * MM) for x, z in prof]
    n = len(outer)
    of, ob_, if_, ii = 0, n, 2 * n, 3 * n
    f = []
    for i in range(n):
        j = (i + 1) % n
        f.append((of + i, of + j, ob_ + j, ob_ + i))        # outer walls
        f.append((if_ + i, ii + i, ii + j, if_ + j))        # inner walls
        f.append((of + i, if_ + i, if_ + j, of + j))        # the front edge of the sheet
    f.append(tuple(ob_ + i for i in range(n)))              # back
    f.append(tuple(ii + i for i in reversed(range(n))))     # the cavity's floor at the back
    shell = L.mesh_object("Teensy USB shell", v, f, None, ob, nickel)
    fix_normals(shell)

    def skew_box(name, quad, t, mat):
        """a sheet: quad (4 mm points, the lower face) raised by t along z"""
        vv = [(x * MM, y * MM, z * MM) for x, y, z in quad] + [(x * MM, y * MM, (z + t) * MM) for x, y, z in quad]
        o = L.mesh_object(name, vv, [(0, 1, 2, 3), (4, 7, 6, 5), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3),
                                     (3, 7, 4, 0)], None, ob, mat)
        fix_normals(o)
        return o
    zt = z0 + H - 0.2                                                       # the roof's lower face
    skew_box("Teensy USB lip", [(-3.3, yf, zt), (3.3, yf, zt), (3.3, yf - 0.32, zt + 0.2), (-3.3, yf - 0.32, zt + 0.2)],
             0.2, nickel)                                                   # the flared front lip
    # the tongue, from the back, hanging below the roof, contacts underneath
    L.box("Teensy USB tongue", ob, (-2.35, yf + 0.3, z0 + 1.42), (2.35, yi, z0 + 1.82), blackp)
    for k in range(5):
        x = -1.3 + 0.65 * k
        L.box(f"Teensy USB contact {k}", ob, (x - 0.13, yf + 0.5, z0 + 1.37), (x + 0.13, yi - 0.2, z0 + 1.42), gold)
    L.box("Teensy USB insulator", ob, (-3.5, yi - 0.35, z0 + 0.22), (3.5, yi, z0 + H - 0.22), blackp)
    # two latch tabs cut in the roof, and the seam where the sheet is folded closed underneath
    def tabs(img, ppm):
        from PIL import ImageDraw
        d = ImageDraw.Draw(img)
        for cx in (1.75, 5.75):                                             # texture mm (x + 3.75, y - yf)
            d.rectangle([(cx - 0.34) * ppm, 1.9 * ppm, (cx + 0.34) * ppm, 3.1 * ppm], fill=255)   # the slit
            d.rectangle([(cx - 0.22) * ppm, 2.02 * ppm, (cx + 0.22) * ppm, 3.1 * ppm], fill=70)   # the bent tab
        d.line([(0.25 * ppm, 4.55 * ppm), (7.25 * ppm, 4.55 * ppm)], fill=120, width=max(1, round(0.06 * ppm)))
    timg = L.text_image("usb_roof", 7.5, 5.0, [], fg=(30, 31, 33), blur=0.35, draw=tabs)
    tm = L.decal_material("USB latch tabs", timg, rough=0.5)
    L.plane_decal("Teensy USB roof", ob, (0, (yf + 2.5) * MM, (z0 + H) * MM), (1, 0, 0), (0, 1, 0), 7.5 * MM,
                  5.0 * MM, tm)
    # the ears: bent down at the sides, through the board, soldered
    solder = bpy.data.materials["Solder (tin-lead, hand-soldered)"]
    for sx in (-1, 1):
        for y0, y1 in ((yf + 0.9, yf + 1.7), (yb - 1.3, yb - 0.5)):
            x0, x1 = sorted((sx * 3.75, sx * 3.97))
            L.box(f"Teensy USB ear {sx} {y0:.1f}", ob, (x0, y0, z0 - 0.4), (x1, y1, z0 + 1.3), nickel)
            L.frustum(f"Teensy USB ear fillet {sx} {y0:.1f}", ob, (sx * 4.0, (y0 + y1) / 2, z0), 0.55, 0.18, 0.55,
                      solder, seg=14)
    mark("Teensy 4.0", "micro-USB B receptacle", "(no marking)", "drawn: nickel shell, tongue with 5 contacts, ears")


# ------------------------------------------------------------------ HW-122 (AMS1117-3.3 module)
def hw122(refs, pcb):
    ob = next(o for o in bpy.data.objects if o.name.startswith("Module_HW-122_block"))
    # keep the board, the spacers and the pins; the parts on the board are redrawn
    L.delete_faces(ob, {i for i, (zlo, zhi, nf) in slot_z(ob).items() if zlo > 12.19})
    z0 = 12.2
    Wb, Hb = 7.7, 18.0
    pins = [(-1.85, 4.46), (-1.85, 7.0), (-0.69, -7.0), (1.85, -7.0)]
    pads = [(x + Wb / 2, Hb / 2 - y, 0.78) for x, y in pins]
    for k in range(3):                                                     # the SOT-223's lead pads and tab pad
        pads.append((-2.75 + Wb / 2, Hb / 2 - (-1.05 - 2.3 + 2.3 * k), 0.45))
    silk = [("rect", 1.85, 6.6, 5.85, 13.5),               # texture mm (x + Wb/2, Hb/2 - y): the regulator,
            ("rect", 4.15, 1.5, 6.15, 5.1),                # the input and output capacitors
            ("rect", 2.35, 13.35, 5.95, 15.35)]
    tex = _board_texture("hw122_top", Wb, Hb, (22, 74, 178), pads, silk, ppm=60, pad_col=(205, 208, 212))
    top = L.decal_material("HW-122 top (soldermask, tinned pads)", tex, rough=0.33, opaque=True, spec=0.5)
    top["decal"] = 0
    L.plane_decal("HW-122 top", ob, (0, 0, z0 * MM), (1, 0, 0), (0, 1, 0), Wb * MM, Hb * MM, top, lift=0.004 * MM)
    epoxy = bpy.data.materials["IC epoxy (black)"]
    tinm = bpy.data.materials["Tinned end"]
    yc = -1.05
    L.box("AMS1117 body", ob, (-1.75, yc - 3.25, z0 + 0.1), (1.75, yc + 3.25, z0 + 1.7), epoxy)
    for k in range(3):                                                     # gull-wing leads (simplified)
        y = yc - 2.3 + 2.3 * k
        L.box(f"AMS1117 lead {k}", ob, (-3.35, y - 0.35, z0), (-1.75, y + 0.35, z0 + 0.12), tinm)
        L.box(f"AMS1117 lead {k} rise", ob, (-1.95, y - 0.35, z0), (-1.75, y + 0.35, z0 + 0.9), tinm)
    L.box("AMS1117 tab", ob, (1.75, yc - 1.5, z0), (3.45, yc + 1.5, z0 + 0.12), tinm)
    L.box("AMS1117 tab rise", ob, (1.75, yc - 1.5, z0), (1.95, yc + 1.5, z0 + 0.9), tinm)
    img = L.text_image("ams1117", 6.2, 3.2, [("AMS1117-3.3", 0.6, True)], fg=(205, 207, 210), blur=0.5)
    dm = L.decal_material("AMS1117 print", img, rough=0.5)
    L.plane_decal("Mark AMS1117", ob, (0, yc * MM, (z0 + 1.7) * MM), (0, 1, 0), (-1, 0, 0), 6.2 * MM, 3.2 * MM, dm)
    mark("HW-122", "LDO regulator SOT-223", "AMS1117-3.3", "HW-122 = AMS1117-3.3 module (bom.md)")
    tant = L.surface("Tantalum capacitor (yellow)", "#d9a62a", rough=0.4, bevel=0.06)
    band = L.surface("Tantalum polarity band", "#6b4a1a", rough=0.45)
    for name, (x0, y0, x1, y1), (bx0, bx1, by0, by1) in (
            ("C_in", (0.5, 4.1, 2.1, 7.3), (0.5, 2.1, 6.6, 7.0)),
            ("C_out", (-1.3, -6.15, 1.9, -4.55), (1.3, 1.7, -6.15, -4.55))):
        L.box(f"HW-122 {name}", ob, (x0, y0, z0), (x1, y1, z0 + 1.6), tant)
        L.box(f"HW-122 {name} band", ob, (bx0, by0, z0 + 1.6), (bx1, by1, z0 + 1.62), band)
    ledm = L.surface("LED (red)", "#e8221a", rough=0.15, sss=0.3, sss_radius=(1, 0.3, 0.2))
    L.box("HW-122 LED", ob, (-3.3, -5.6, z0), (-2.5, -4.2, z0 + 0.55), ledm)
    res = L.surface("0805 resistor", "#141415", rough=0.5)
    L.box("HW-122 R", ob, (2.4, 2.4, z0), (3.4, 3.8, z0 + 0.45), res)


# ------------------------------------------------------------------ Ra-02 breakout (docked in J_LORA_L1 / J_LORA_R1)
# module frame (models.ra02): x along the pin rows, pin 1 at +x; y across, J_LORA_L1's row at +y; z up from the PCB.
# Photo frame (the breakout upright, pin 1 at the top; the reference photo is not used as a texture): up = +x, left = +y.
RA02_W, RA02_H = 27.8, 20.4             # the breakout as in the photo: width (across the rows), height (along them)
RA02_LEFT = ["GND", "GND", "3.3V", "RST", "DIO0", "DIO1", "DIO2", "DIO3"]       # J_LORA_L1, pin 1 first
RA02_RIGHT = ["GND", "NSS", "MOSI", "MISO", "SCK", "DIO5", "DIO4", "GND"]       # J_LORA_R1


def ra02(refs, pcb, ant_h=20.0, ipex=(7.38, 5.16), can=(-7.7, -7.8, 9.76, 8.07), notch=(5.5, 2.8)):
    """the breakout's blue soldermask with its white pin names, tinned pads and solder on the 16 pins, the Ra-02 module
    (its PCB with castellated pads, the can etched Ra-02 / Ai-Thinker / ISM:410-525MHz / PA:+18dBm / LoRa/FSK/OOK, no
    logo), the IPEX connector, C1 and C2, and a 433 MHz spring antenna on the IPEX (a simple model)"""
    from PIL import ImageFont
    ob = next(o for o in bpy.data.objects if o.name.startswith("Module_Ra-02_breakout"))
    L.delete_faces(ob, {i for i, (zlo, zhi, nf) in slot_z(ob).items() if zlo > 12.59})
    z0 = 12.6                                                              # the breakout's top
    pins = [(8.89 - 2.54 * i, 12.7) for i in range(8)] + [(8.89 - 2.54 * i, -12.7) for i in range(8)]
    tm = lambda x, y: (RA02_W / 2 - y, RA02_H / 2 - x)                     # module -> texture mm (top-left origin)

    def extra(d, ppm):
        f = ImageFont.truetype(L.font_path(True), round(0.78 * ppm / 0.73))
        for i in range(8):
            for col, names, x_t, anchor in ((0, RA02_LEFT, 2.55, "l"), (1, RA02_RIGHT, RA02_W - 2.55, "r")):
                px, py = tm(*pins[col * 8 + i])
                r = 0.82
                if i == 0:
                    d.rectangle([(px - r) * ppm, (py - r) * ppm, (px + r) * ppm, (py + r) * ppm], fill=(205, 208, 212))
                else:
                    d.ellipse([(px - r) * ppm, (py - r) * ppm, (px + r) * ppm, (py + r) * ppm], fill=(205, 208, 212))
                bb = d.textbbox((0, 0), names[i], font=f)
                tw, th = bb[2] - bb[0], bb[3] - bb[1]
                tx = x_t * ppm - bb[0] if anchor == "l" else x_t * ppm - tw - bb[0]
                d.text((tx, py * ppm - th / 2 - bb[1]), names[i], font=f, fill=(238, 240, 238))
        for name, (cx, cy) in (("C2", tm(-8.86, 2.78)), ("C1", tm(-8.86, -1.35))):
            bb = d.textbbox((0, 0), name, font=f)
            dx = -1.45 if name == "C2" else 1.45
            d.text(((cx + dx) * ppm - (bb[2] - bb[0]) / 2 - bb[0], cy * ppm - (bb[3] - bb[1]) / 2 - bb[1]), name,
                   font=f, fill=(238, 240, 238))
            d.rectangle([(cx - 0.85) * ppm, (cy - 0.5) * ppm, (cx + 0.85) * ppm, (cy + 0.5) * ppm],
                        outline=(238, 240, 238), width=max(1, round(0.1 * ppm)))
    tex = _board_texture("ra02_top", RA02_W, RA02_H, (24, 84, 186), [], [], ppm=60, pad_col=(205, 208, 212),
                         trace_seed=8, extra=extra)
    top = L.decal_material("Ra-02 breakout top (soldermask, tinned pads, silkscreen)", tex, rough=0.33, opaque=True,
                           spec=0.5)
    top.node_tree.nodes["Principled BSDF"].inputs["Coat Weight"].default_value = 0.2
    top["decal"] = 0
    L.plane_decal("Ra-02 breakout top", ob, (0, 0, z0 * MM), (0, -1, 0), (1, 0, 0), RA02_W * MM, RA02_H * MM, top,
                  lift=0.004 * MM)
    solder = bpy.data.materials["Solder (tin-lead, hand-soldered)"]
    gold = bpy.data.materials.get("Gold contact") or L.surface("Gold contact", "#e1b965", metal=1.0, rough=0.22)
    for i, (x, y) in enumerate(pins):
        L.frustum(f"Ra-02 fillet {i}", ob, (x, y, z0), 0.78, 0.36, 0.45, solder, seg=16)
        L.box(f"Ra-02 pin {i}", ob, (x - 0.32, y - 0.32, z0), (x + 0.32, y + 0.32, z0 + 1.1), solder)
    # the module: its PCB (dark green, gold castellations), the can (notched round the IPEX)
    x0, y0, x1, y1 = can
    nx, ny = notch
    mpcb = L.surface("Ra-02 module PCB", "#123a24", rough=0.35, bevel=0.04, coat=0.2)
    L.box("Ra-02 module PCB", ob, (x0 - 0.3, y0 - 0.3, z0), (x1 + 0.3, y1 + 0.3, z0 + 0.8), mpcb)
    for k in range(8):                                                     # castellated pads, both long sides
        xx = x0 + 0.9 + k * (x1 - x0 - 1.8) / 7
        for yy in (y0 - 0.32, y1 + 0.32):
            L.box(f"Ra-02 castellation {k} {yy:.0f}", ob, (xx - 0.45, yy - 0.12, z0), (xx + 0.45, yy + 0.12, z0 + 0.8), gold)
            L.frustum(f"Ra-02 castellation fillet {k} {yy:.0f}", ob, (xx, yy + (-0.25 if yy < 0 else 0.25), z0), 0.5,
                      0.15, 0.5, solder, seg=12)
    canm = L.surface("Ra-02 can (dark plated steel)", "#2b2c2f", metal=0.85, rough=0.36, bevel=0.06, var=0.04,
                     scratches=0.08, cvar=0.03)
    zc = z0 + 0.8
    L.box("Ra-02 can A", ob, (x0, y0, zc), (nx, y1, zc + 2.0), canm)
    L.box("Ra-02 can B", ob, (nx, y0, zc), (x1, ny, zc + 2.0), canm)
    img = L.text_image("ra02_can", 11.0, 9.6, [("Ra-02", 1.7, True), ("Ai-Thinker", 1.05, True),
                                               ("ISM:410-525MHz", 0.82, True), ("PA:+18dBm", 0.82, True),
                                               ("LoRa/FSK/OOK", 0.82, True)], fg=(208, 206, 196), blur=0.45, etched=True)
    dm = L.decal_material("Ra-02 can etching", img, rough=0.6)
    # the text reads down the breakout (photo: turned 90 degrees clockwise): its right = -x, its up = -y
    L.plane_decal("Mark Ra-02 can", ob, (-1.3 * MM, -0.2 * MM, (zc + 2.0) * MM), (-1, 0, 0), (0, -1, 0), 11.0 * MM,
                  9.6 * MM, dm)
    mark("Ra-02", "LoRa module on its breakout (docked)", "Ra-02 / Ai-Thinker / ISM:410-525MHz / PA:+18dBm / LoRa/FSK/OOK",
         "Ai-Thinker Ra-02 (SX1278); as on the module, no logo")
    mark("Ra-02", "breakout silkscreen", "GND GND 3.3V RST DIO0 DIO1 DIO2 DIO3 | GND NSS MOSI MISO SCK DIO5 DIO4 GND, C1, C2",
         "the breakout's pin names; pin 1 (square pads) in J_LORA_L1.1 / J_LORA_R1.1, as the netlist")
    # IPEX (U.FL) connector and C1 / C2
    ix, iy = ipex
    L.box("Ra-02 IPEX base", ob, (ix - 1.3, iy - 1.3, zc), (ix + 1.3, iy + 1.3, zc + 0.3), gold)
    nickel = bpy.data.materials.get("Nickel (USB shell)") or L.surface("Nickel (IPEX)", "#b9bcbf", metal=1.0, rough=0.18)
    v, f = cyl(32, (ix * MM, iy * MM, 0), 1.0 * MM, (zc + 0.3) * MM, (zc + 1.25) * MM)
    L.mesh_object("Ra-02 IPEX socket", v, f, None, ob, nickel, smooth=True)
    tan = bpy.data.materials.get("0402 ceramic") or L.surface("0402 ceramic", "#b59a78", rough=0.5)
    tinm = bpy.data.materials.get("Tinned end") or L.surface("Tinned end", "#c4c6c8", metal=1.0, rough=0.3)
    for name, yy in (("C2", 2.78), ("C1", -1.35)):
        L.box(f"Ra-02 {name}", ob, (-9.25, yy - 0.42, z0), (-8.47, yy + 0.42, z0 + 0.55), tan)
        for ey in (yy - 0.62, yy + 0.42):
            L.box(f"Ra-02 {name} end {ey:.1f}", ob, (-9.25, ey, z0), (-8.47, ey + 0.2, z0 + 0.55), tinm)
    # the antenna: a U.FL plug on the IPEX and a 433 MHz helical spring (tinned copper wire), standing up
    plug = L.surface("U.FL plug (black)", "#161618", rough=0.4, bevel=0.05)
    v, f = cyl(32, (ix * MM, iy * MM, 0), 1.15 * MM, (zc + 1.25) * MM, (zc + 2.25) * MM)
    L.mesh_object("Antenna plug", v, f, None, ob, plug, smooth=True)
    spring = L.surface("Antenna spring (tinned copper)", "#c98c58", metal=1.0, rough=0.26, var=0.04, scratches=0.05)
    zb, r_c, pitch, wire_r = zc + 2.25, 2.25, 1.15, 0.33
    turns = (ant_h - 1.0) / pitch
    pts = [(ix, iy, zb)] + [(ix + r_c * math.cos(2 * math.pi * t / 24), iy + r_c * math.sin(2 * math.pi * t / 24),
                             zb + 0.6 + pitch * t / 24) for t in range(int(turns * 24) + 1)]
    v, f = wire_path(pts, wire_r, nring=8)
    L.mesh_object("Antenna spring", v, f, None, ob, spring, smooth=True)
    mark("Antenna", "433 MHz spring antenna on the IPEX (simple model)", "(none)", f"{ant_h:.0f} mm coil, 4.5 mm across")
    return ob


# ------------------------------------------------------------------ Dupont leads to Basys 3 board A
def leads(pcb, board_xy, z_floor, rows, colours, pads):
    """Dupont jumper leads (black housings), one per signal, coloured by signal (leads.py), plugged into the PCB's pins:
    a male lead (its pin in the socket, its housing standing on the socket) into a female header: the Pmod headers, and
    for the radio nets (no Pmod header pin on the PCB) the ESP32 dock. Each wire rises, arcs over the nearest board edge and lies on the floor in a neat flat
    bundle running away from the board (towards where the FPGA would be), out of the frame. rows: leads.LEADS;
    pads: (ref, pin) -> (x, y) board mm; z_floor: the floor (metres). Returns the new objects (render-only)."""
    housing = L.surface("Dupont housing (black)", "#121214", rough=0.48, bevel=0.12, var=0.08, dust=0.3)
    made = []
    BZ = 0.8                                                              # board top above the board's centre, mm
    zf = z_floor / MM + 0.66                                              # a wire's centre on the floor, mm
    groups = {}
    for row in rows:
        groups.setdefault(row[0], []).append(row)
    # where each group leaves the board and how its bundle runs on the floor (board mm; KiCad frame, y down)
    SEAT = 8.6 + 1.0                       # the housing's bottom: 1 mm of its metal pin shows above the socket
    plan = {"J_ESP_J3": dict(edge="back", top=SEAT + 14.0, rise=5.5, bundle=(92.0, -1.0, 1.0, -1.7)),
            "J_ESP_J2": dict(edge="back", top=SEAT + 14.0, rise=10.5, bundle=(92.0, -1.0, 1.0, -1.7)),
            "J_PMOD_BOT1": dict(edge="back", top=SEAT + 14.0, rise=5.0, bundle=(35.0, -1.0, -0.45, -1.0)),
            "J_PMOD_TOP1": dict(edge="right", top=SEAT + 14.0, rise=5.0, bundle=(1.0, 82.0, 1.0, -0.55))}
    pin_m = bpy.data.materials.get("Dupont pin (tinned)") or L.surface("Dupont pin (tinned)", "#c9cbcd", metal=1.0,
                                                                        rough=0.24, bevel=0.03)
    # one flat bundle per run: its leads side by side (1.35 mm apart) in the order they reach the edge
    order = {}
    for r in rows:
        order.setdefault(plan[r[0]]["bundle"], []).append(r)
    for key, rs in order.items():
        rs.sort(key=lambda r: pads[(r[0], r[1])][0 if plan[r[0]]["edge"] == "back" else 1])
    for ref, grp in groups.items():
        p = plan[ref]
        for row in grp:
            x, y = pads[(ref, row[1])]
            sig = row[4]
            col = colours(sig)
            mat = bpy.data.materials.get(f"Lead {col[0]}") or L.surface(f"Lead {col[0]}", col[1], rough=0.36,
                                                                        var=0.03, coat=0.15, coat_rough=0.2, cvar=0.02)
            z_lo = SEAT
            v, f = L.box_mesh(((x - 65 - 0.32) * MM, (50 - y - 0.32) * MM, (6.0 + BZ) * MM),
                              ((x - 65 + 0.32) * MM, (50 - y + 0.32) * MM, (SEAT + 0.2 + BZ) * MM))
            made.append(L.mesh_object(f"Dupont pin {ref}.{row[1]}", v, f, None, None, pin_m))
            v, f = L.box_mesh(((x - 65 - 1.24) * MM, (50 - y - 1.24) * MM, (z_lo + BZ) * MM),
                              ((x - 65 + 1.24) * MM, (50 - y + 1.24) * MM, (p["top"] + BZ) * MM))
            made.append(L.mesh_object(f"Dupont housing {ref}.{row[1]}", v, f, None, None, housing))
            v, f = cyl(16, ((x - 65) * MM, (50 - y) * MM, 0), 0.78 * MM, (p["top"] + BZ) * MM, (p["top"] + BZ + 1.6) * MM)
            made.append(L.mesh_object(f"Dupont boot {ref}.{row[1]}", v, f, None, None, housing, smooth=True))
            # the wire's path (board mm, y down; z above the board's top)
            k = order[p["bundle"]].index(row)
            n = len(order[p["bundle"]])
            off = (k - (n - 1) / 2) * 1.35
            zt = p["top"] + 1.6
            zr = zt + p["rise"]
            if p["edge"] == "back":
                bx, by, dx, dy = p["bundle"]
                pts = [(x, y, zt), (x, y, zr - 2.0), (x, y - 3.0, zr + 0.6), (x, -1.5, zr - 1.0),
                       (x + (bx + off - x) * 0.25, -9.0, zr * 0.45), (bx + off, -16.0, 2.5), (bx + off, -22.0, -999)]
            else:
                bx, by, dx, dy = p["bundle"]
                pts = [(x, y, zt), (x, y, zr - 2.0), (x + 3.0, y, zr + 0.6), (131.5, y, zr - 1.0),
                       (139.0, y + (by + off - y) * 0.25, zr * 0.45), (146.0, by + off, 2.5), (152.0, by + off, -999)]
            # on the floor: straight on along the bundle's heading, 420 mm (under the backdrop's sweep, out of frame)
            hx, hy = dx, dy
            hl = math.hypot(hx, hy)
            hx, hy = hx / hl, hy / hl
            last = pts[-1]
            pts += [(last[0] + hx * 18, last[1] + hy * 18, -999)]             # turning towards the heading
            l2 = pts[-1]
            pts += [(l2[0] + hx * 420, l2[1] + hy * 420, -999)]
            world = [((px - 65) * MM, (50 - py) * MM, ((zf if pz == -999 else pz + BZ)) * MM) for px, py, pz in pts]
            cu = bpy.data.curves.new(f"Lead {ref}.{row[1]}", "CURVE")
            cu.dimensions = "3D"
            cu.bevel_depth, cu.bevel_resolution, cu.resolution_u, cu.use_fill_caps = 0.65 * MM, 3, 14, True
            sp = cu.splines.new("BEZIER")
            sp.bezier_points.add(len(world) - 1)
            for bp, w in zip(sp.bezier_points, world):
                bp.co = w
                bp.handle_left_type = bp.handle_right_type = "AUTO"
            tmp = bpy.data.objects.new("tmp lead", cu)
            bpy.context.scene.collection.objects.link(tmp)
            bpy.context.view_layer.update()
            me = bpy.data.meshes.new_from_object(tmp.evaluated_get(bpy.context.evaluated_depsgraph_get()))
            bpy.data.objects.remove(tmp)
            bpy.data.curves.remove(cu)
            for vv in me.vertices:                                        # resting on the floor, never through it
                vv.co.z = max(vv.co.z, z_floor + 0.02 * MM)
            me.materials.clear()
            me.materials.append(mat)
            for poly in me.polygons:
                poly.use_smooth = True
            ob = bpy.data.objects.new(f"Lead wire {ref}.{row[1]} {col[0]}", me)
            bpy.context.scene.collection.objects.link(ob)
            made.append(ob)
    for o in made:                                                        # they turn with the board
        o.parent = pcb
        o.matrix_parent_inverse = pcb.matrix_world.inverted()
        o["render_extra"] = 1
    mark("leads", "Dupont jumper leads to Basys 3 board A", ", ".join(f"{r[2]} {colours(r[4])[0]}" for r in rows),
         "one colour per signal type (leads.py)")
    return made
