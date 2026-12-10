"""Build the Blender studio scene of the metering PCB, as built, from its .pcb3d file (pcb2blender importer).

    blender -b -P blender_scene.py -- <pcb.pcb3d> <out.blend>

Needs Blender 5.1 with the pcb2blender importer extension (pcb3d_importer 2.17.5) enabled.

The board as built: bare FR4 (no soldermask, no silkscreen), single-sided, the copper on the bottom only (isolation
milled; the holes are not plated), hand-soldered joints on the copper side. Placement is the .pcb3d's (centred).

Changed from the design files, for the renders only (the KiCad models, STEP and annotated figure keep them as they are):
- the fuse holder's lid (F2, BLX-A) is closed (the KiCad model shows it open, standing 26 mm tall);
- the ceramic disc capacitors are drawn as round-edged discs raised on their legs (the KiCad library model is a thin
  lens sitting on the board);
- the lead ends on the copper side are cut to 1.8 mm below the board (Q1's TO-220 legs are 8 mm long in its model).

Stage: a dark studio sweep (dark, slightly rough floor; a grey gradient on the wall), a large soft key light at 45
degrees, a weak fill, two strong rim lights from behind (they light the board and the parts only), a dim reflection
card that only the metals see, AgX with a high-contrast look and the exposure lowered. Cameras CAM_*: hero,
turntable, relay, teensy, copper_close (the board turned over, see blender_render.py) and copper (plan).
"""
import math
import re
import sys

import bmesh
import bpy
from mathutils import Matrix, Quaternion, Vector

PCB3D, OUT = sys.argv[sys.argv.index("--") + 1:][:2]
BW, BH = 130.0, 100.0                      # board size, mm (hardware/3d/pcb.kicad_pcb)
OUT_W = 1600                               # width of the published stills: depth of field is sized for it
MM = 0.001


def srgb(h, a=1.0):
    """'#rrggbb' -> linear RGBA"""
    c = [int(h.lstrip("#")[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return tuple(x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c) + (a,)


def board_xy(x_mm, y_mm, z_mm=0.0):
    """KiCad board mm (origin top-left, y down) -> Blender metres (board centred, y up)."""
    return Vector(((x_mm - BW / 2) * MM, (BH / 2 - y_mm) * MM, z_mm * MM))


# ------------------------------------------------------------------ import
for o in list(bpy.data.objects):
    bpy.data.objects.remove(o)
for block in (bpy.data.meshes, bpy.data.materials, bpy.data.cameras, bpy.data.lights, bpy.data.images):
    for d in list(block):
        if d.users == 0:
            block.remove(d)
bpy.ops.pcb2blender.import_pcb3d(filepath=PCB3D, import_components=True, add_solder_joints="SMART",
                                 center_boards=True, cut_boards=True, merge_materials=True, enhance_materials=True,
                                 pcb_material="RASTERIZED", texture_dpi=1016.0)
pcb = bpy.data.objects["PCB_pcb"]
parts = [o for o in bpy.data.objects if o.parent == pcb]
pivot = bpy.data.objects.new("Turntable", None)          # the board turns about its centre, not its corner (origin)
bpy.context.scene.collection.objects.link(pivot)
mw = pcb.matrix_world.copy()
pcb.parent = pivot
pcb.matrix_world = mw
bpy.context.view_layer.update()


def part(prefix):
    return [o for o in parts if o.type == "MESH" and re.sub(r"\.\d{3}$", "", o.name) == prefix]


def raw_hex(m):
    """a part material's colour as the model gives it (the importer's material names are not stable between imports;
    the colours are): '#rrggbb', or None"""
    if m is None or not m.node_tree:
        return None
    mc = next((n for n in m.node_tree.nodes if n.bl_idname == "ShaderNodeBsdfMat4cad"), None)
    if mc is None:
        return None
    return "#%02x%02x%02x" % tuple(round(min(1, max(0, v)) * 255) for v in mc.inputs["Color"].default_value[:3])


def near(h, ref, tol=3):
    return h is not None and all(abs(int(h[i:i + 2], 16) - int(ref[i:i + 2], 16)) <= tol for i in (1, 3, 5))


def mat_index(me, colour):
    return next(i for i, m in enumerate(me.materials) if near(raw_hex(m), colour))


# ------------------------------------------------------------------ geometry fixes (renders only)
# 1. F2's lid: turn it down about its hinge (the lid's lower edge, at the body's pin-1 end) onto the body
fuse = part("Fuseholder_BLX-A_5x20_open")[0]
me = fuse.data
lid = mat_index(me, "#1a1a1c")                                          # the lid (0.1, 0.1, 0.11)
lid_v = {v for p in me.polygons if p.material_index == lid for v in p.vertices}
body = mat_index(me, "#121214")                                         # the body (0.07, 0.07, 0.08)
body_v = {v for p in me.polygons if p.material_index == body for v in p.vertices}
W = fuse.matrix_world
lw = {i: W @ me.vertices[i].co for i in lid_v}
bc = sum((W @ me.vertices[i].co for i in body_v), Vector()) / len(body_v)
lc = sum(lw.values(), Vector()) / len(lw)
d = Vector((bc.x - lc.x, bc.y - lc.y, 0)).normalized()                  # from the hinge towards the body
hinge = Vector((lc.x, lc.y, min(p.z for p in lw.values())))
rot = Quaternion(Vector((0, 0, 1)).cross(d), math.radians(90))
half_t = 0.8 * MM
for i, p in lw.items():
    q = rot @ (p - hinge) + hinge + Vector((0, 0, half_t))
    me.vertices[i].co = W.inverted() @ q
fuse["lid"] = "closed (renders only)"

# 2. ceramic discs: a round-edged disc (thickness 0.9 W, edges rounded), raised 1.6 mm on longer legs
LIFT = 1.6 * MM
for prefix in ("C_Disc_D3.8mm_W2.6mm_P2.50mm", "C_Disc_D5.0mm_W2.5mm_P2.50mm"):
    obs = part(prefix)
    me = obs[0].data                                                     # one mesh, shared by every instance
    bm = bmesh.new()
    bm.from_mesh(me)
    bi = mat_index(me, "#ce6c25")                                       # the KiCad model's orange body
    body_faces = [f for f in bm.faces if f.material_index == bi]
    bverts = {v for f in body_faces for v in f.verts}
    lo = Vector([min(v.co[k] for v in bverts) for k in range(3)])
    hi = Vector([max(v.co[k] for v in bverts) for k in range(3)])
    centre, size = (lo + hi) / 2, hi - lo
    thin = 0 if size.x < size.y else 1
    dia, wid = size.z, size[thin]
    lead_tops = [v for v in bm.verts if v not in bverts and v.co.z > 0.2 * MM]
    bmesh.ops.delete(bm, geom=body_faces, context="FACES")
    for v in [v for v in bm.verts if not v.link_faces]:
        bm.verts.remove(v)
    for v in lead_tops:
        if v.is_valid:
            v.co.z += LIFT
    axis = Matrix.Rotation(math.radians(90), 4, "Y" if thin == 0 else "X")
    m = Matrix.Translation(centre + Vector((0, 0, LIFT))) @ axis
    res = bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=48, radius1=dia / 2, radius2=dia / 2,
                                depth=0.9 * wid, matrix=m)
    new_v = set(res["verts"])
    for f in bm.faces:
        if set(f.verts) <= new_v:
            f.material_index = bi
    rims = [e for e in bm.edges if set(e.verts) <= new_v and len(e.link_faces) == 2
            and abs(e.link_faces[0].normal.dot(e.link_faces[1].normal)) < 0.5]
    bmesh.ops.bevel(bm, geom=rims, offset=0.32 * wid, segments=5, profile=0.5, affect="EDGES")
    for f in bm.faces:
        if f.material_index == bi:
            f.smooth = True
    bm.to_mesh(me)
    bm.free()

# 3. lead ends on the copper side: every through-hole lead ends 1.8 mm below the board (board bottom at -0.8 mm)
LEAD_END = -2.6 * MM
done = set()
for o in parts:
    if o.type != "MESH" or o.data in done or o.name.startswith(("SOLDER", "Wire_")):
        continue
    done.add(o.data)
    zoff = o.matrix_world.translation.z
    zs = [v.co.z + zoff for v in o.data.vertices]
    zmin = min(zs)
    if zmin > -0.85 * MM:                       # nothing through the board (modules sit on their headers)
        continue
    for v, z in zip(o.data.vertices, zs):
        if z < LEAD_END or (zmin > LEAD_END and z < zmin + 0.05 * MM):
            v.co.z = LEAD_END - zoff
bpy.context.view_layer.update()
z_low = min((o.matrix_world @ Vector(c)).z for o in [pcb] + parts if o.type == "MESH" for c in o.bound_box)

# ------------------------------------------------------------------ board: bare FR4, copper on the bottom
FR4 = "#c2c584"            # bare FR4: pale yellow-green laminate
FR4_THROUGH = "#a3a66a"    # where the bottom copper shows through the laminate (seen from the top)
FR4_EDGE = "#b3b57c"
COPPER, COPPER_DULL = "#d68a5c", "#bb7550"
mat = pcb.data.materials[0]
nt = mat.node_tree
N, L = nt.nodes, nt.links
out = N["output"]
for s in out.inputs:
    for link in list(s.links):
        L.remove(link)
for n in list(N):
    if n.name not in ("cu", "seperate_cu", "output"):
        N.remove(n)


def node(kind, **inputs):
    n = N.new(kind)
    for k, v in inputs.items():
        n.inputs[k].default_value = v
    return n


def math_(op, a, b=None, clamp=False):
    n = N.new("ShaderNodeMath")
    n.operation, n.use_clamp = op, clamp
    for i, x in enumerate((a, b)):
        if x is None:
            continue
        if isinstance(x, (int, float)):
            n.inputs[i].default_value = x
        else:
            L.new(x, n.inputs[i])
    return n.outputs[0]


def mix_rgb(fac, a, b):
    n = N.new("ShaderNodeMix")
    n.data_type = "RGBA"
    L.new(fac, n.inputs["Factor"])
    for sock, v in ((n.inputs["A"], a), (n.inputs["B"], b)):
        if isinstance(v, tuple):
            sock.default_value = v
        else:
            L.new(v, sock)
    return n.outputs["Result"]


tc = N.new("ShaderNodeTexCoord")
nz = N.new("ShaderNodeSeparateXYZ")
L.new(tc.outputs["Normal"], nz.inputs["Vector"])                     # object space: the faces' own up / down
top = math_("GREATER_THAN", nz.outputs["Z"], 0.5)
bot = math_("LESS_THAN", nz.outputs["Z"], -0.5)
bcu = N["seperate_cu"].outputs["Green"]                              # bottom copper, 0..1 (antialiased)
through = math_("MULTIPLY", math_("MULTIPLY", bcu, top), 0.5)
edge = math_("SUBTRACT", 1.0, math_("ADD", top, bot), clamp=True)
fr4_col = mix_rgb(edge, mix_rgb(through, srgb(FR4), srgb(FR4_THROUGH)), srgb(FR4_EDGE))
bump = node("ShaderNodeBump", Strength=0.6, Distance=0.035 * MM)     # 35 um copper: the trace edges catch the light
L.new(bcu, bump.inputs["Height"])
fr4 = node("ShaderNodeBsdfPrincipled", **{"Roughness": 0.6, "Specular IOR Level": 0.28, "Coat Weight": 0.0,
                                          "Subsurface Weight": 0.12, "Subsurface Scale": 0.6 * MM})
fr4.inputs["Subsurface Radius"].default_value = (1.0, 0.85, 0.45)
L.new(fr4_col, fr4.inputs["Base Color"])
L.new(bump.outputs["Normal"], fr4.inputs["Normal"])
# copper: warm, lightly oxidised but clean: a broad, faint variation in tone and gloss
noise = node("ShaderNodeTexNoise", Scale=45.0, Detail=2.0, Roughness=0.5)
L.new(tc.outputs["Object"], noise.inputs["Vector"])
cu_col = mix_rgb(noise.outputs["Fac"], srgb(COPPER), srgb(COPPER_DULL))
cu_rough = N.new("ShaderNodeMapRange")
cu_rough.inputs["To Min"].default_value, cu_rough.inputs["To Max"].default_value = 0.28, 0.40
L.new(noise.outputs["Fac"], cu_rough.inputs["Value"])
cu = node("ShaderNodeBsdfPrincipled", Metallic=1.0)
L.new(cu_col, cu.inputs["Base Color"])
L.new(cu_rough.outputs["Result"], cu.inputs["Roughness"])
L.new(bump.outputs["Normal"], cu.inputs["Normal"])
mixs = N.new("ShaderNodeMixShader")
L.new(math_("MULTIPLY", bcu, bot), mixs.inputs["Fac"])
L.new(fr4.outputs["BSDF"], mixs.inputs[1])
L.new(cu.outputs["BSDF"], mixs.inputs[2])
L.new(mixs.outputs["Shader"], out.inputs["Surface"])
mat["look"] = "bare FR4 %s, copper %s" % (FR4, COPPER)

# ------------------------------------------------------------------ parts: plain Principled materials
# colour by the model's colour (the VRML colours are sRGB; the importer took them as linear), some by the part too
METAL_GOLD = ("#e2bd6a", 1.0, 0.26)
BLACK = ("#0e0e10", 0.0, 0.48)
RECOLOUR = [   # (model colour, part name prefix or ""): (sRGB, metallic, roughness)
    (("#56ad70", ""), ("#14843a", 0.0, 0.42)),            # terminal blocks: Phoenix green
    (("#2367b8", "Relay"), ("#163f9e", 0.0, 0.38)),       # relay K1: deep blue
    (("#2367b8", "CP_Radial"), ("#1c4fb0", 0.0, 0.30)),   # electrolytic sleeves: blue
    (("#afa898", "CP_Radial"), ("#c9d2de", 0.0, 0.32)),   # their polarity stripe
    (("#ce6c25", ""), ("#a5461a", 0.0, 0.45)),            # ceramic discs: orange-brown
    (("#5b98e5", ""), ("#2c64c8", 0.0, 0.40)),            # metal-film resistor bodies: blue
    (("#6b3511", ""), ("#6a3412", 0.0, 0.40)),            # bands: brown, red, orange, green, black
    (("#d01111", ""), ("#c8141a", 0.0, 0.40)),
    (("#fd7205", ""), ("#f06a0a", 0.0, 0.40)),
    (("#0d8b26", ""), ("#138a32", 0.0, 0.40)),
    (("#0f0f0f", ""), ("#0b0b0b", 0.0, 0.40)),
    (("#252525", "D_DO-41"), ("#141416", 0.0, 0.36)),     # diode bodies
    (("#e2e2ce", "D_DO-41"), ("#b9bcc0", 0.0, 0.40)),     # diode cathode band (paint)
    (("#252525", ""), BLACK),                             # headers, sockets, TO-220 body, cap marks: black plastic
    (("#121214", ""), BLACK),                             # fuse holder, module spacers
    (("#1a1a1c", ""), ("#121214", 0.0, 0.42)),            # fuse holder lid
    (("#0d582d", ""), ("#0f6a35", 0.0, 0.34)),            # Teensy PCB: green soldermask
    (("#194cbe", ""), ("#1747b4", 0.0, 0.34)),            # HW-122 PCB: blue
    (("#dabc7d", ""), METAL_GOLD),                        # header and socket pins: gold
    (("#d8b14c", ""), METAL_GOLD),                        # module pin tips
]
ROUGH = {"GLOSSY": 0.18, "SEMI_GLOSSY": 0.3, "SEMI_MATTE": 0.42, "MATTE": 0.65}


def principled(name, col, metal, rough):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = col
    b.inputs["Metallic"].default_value = metal
    b.inputs["Roughness"].default_value = rough
    b.inputs["Coat Weight"].default_value = 0.0
    if metal == 0.0:
        b.inputs["Specular IOR Level"].default_value = 0.4       # moulded plastics: less sheen than the default
    return m


cache = {}
for o in parts:
    if o.type != "MESH":
        continue
    for slot in o.material_slots:
        m = slot.material
        if m is None:
            continue
        raw = raw_hex(m)
        rule = next((v for (c, pre), v in RECOLOUR if near(raw, c, 2) and o.name.startswith(pre)), None)
        key = (m, rule)
        if key not in cache:
            mc = next((n for n in m.node_tree.nodes if n.bl_idname == "ShaderNodeBsdfMat4cad"), None) if m.node_tree else None
            if m.name.startswith("Solder Joint"):
                cache[key] = principled("Solder (tin-lead, satin)", srgb("#dde0e3"), 1.0, 0.34)
            elif rule is not None:
                h, metal, r = rule
                cache[key] = principled(f"{raw} -> {h}", srgb(h), metal, r)
            elif mc is not None:
                c = mc.inputs["Color"].default_value
                lin = srgb("#%02x%02x%02x" % tuple(round(min(1, max(0, v)) * 255) for v in c[:3]))
                metal = mc.mat_base == "METAL"
                cache[key] = principled(m.name + " part", lin, 1.0 if metal else 0.0,
                                      0.28 if metal else ROUGH.get(mc.mat_variant, 0.42))
            else:
                cache[key] = m
        slot.material = cache[key]


# ------------------------------------------------------------------ stage
def sweep():
    """A cyclorama: floor in front, a quarter-circle cove, a wall behind (+y)."""
    bm = bmesh.new()
    prof = [(-3.0, 0.0)] + [(0.20 + 0.30 * math.sin(a), 0.30 - 0.30 * math.cos(a))     # close behind the board, so
                            for a in [i * math.pi / 2 / 16 for i in range(17)]] + [(0.5, 1.4)]  # low cameras see it
    rows = [[bm.verts.new((x, y, z)) for y, z in prof] for x in (-3.0, 3.0)]
    for i in range(len(prof) - 1):
        bm.faces.new((rows[0][i], rows[1][i], rows[1][i + 1], rows[0][i + 1]))
    me = bpy.data.meshes.new("Sweep")
    bm.to_mesh(me)
    for p in me.polygons:
        p.use_smooth = True
        p.material_index = 0 if p.center.z < 0.03 else 1
    ob = bpy.data.objects.new("Sweep", me)
    bpy.context.scene.collection.objects.link(ob)
    ob.location.z = z_low - 0.0002
    for name, col, rough, spec in (("Floor", "#1d1f23", 0.42, 0.5), ("Backdrop", "#44474d", 0.9, 0.05)):
        m = principled(name, srgb(col), 0.0, rough)
        m.node_tree.nodes["Principled BSDF"].inputs["Specular IOR Level"].default_value = spec
        me.materials.append(m)
    return ob


sweep()


def area(name, azim, elev, dist, size, power, color=(1, 1, 1), shape="RECTANGLE", size_y=None, spread=180,
         target=(0, 0, 0.004)):
    """an area light aimed at target from (azim: degrees from the front (-y) towards +x, elev above the board)"""
    dl = bpy.data.lights.new(name, "AREA")
    dl.shape, dl.size, dl.energy, dl.color = shape, size, power, color
    dl.spread = math.radians(spread)
    if shape in ("RECTANGLE", "ELLIPSE"):
        dl.size_y = size_y if size_y else size * 0.6
    o = bpy.data.objects.new(name, dl)
    bpy.context.scene.collection.objects.link(o)
    a, e = math.radians(azim), math.radians(elev)
    t = Vector(target)
    o.location = t + dist * Vector((math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e)))
    o.rotation_euler = (t - o.location).to_track_quat("-Z", "Y").to_euler()
    o.visible_camera = False                     # lit and reflected, never seen as a glowing panel
    return o


board_set = bpy.data.collections.new("Board (rim light receivers)")
for o in [pcb] + parts:
    board_set.objects.link(o)
area("Key", -48, 42, 0.60, 0.50, 1.6, (1.0, 0.97, 0.93), size_y=0.34, spread=70)        # large softbox, 45 deg
area("Fill", 62, 16, 0.65, 0.55, 0.2, (0.92, 0.95, 1.0), shape="DISK")                 # weak, opposite side
for name, az, el in (("Rim L", 145, 10), ("Rim R", -150, 12)):                         # strips behind: the edges
    rl = area(name, az, el, 0.42, 0.34, 0.45, (0.9, 0.94, 1.0), size_y=0.05, spread=40)
    rl.light_linking.receiver_collection = board_set        # board and parts only (in the cove: a blown-out streak)
card = area("Card", 0, 80, 0.75, 1.3, 0.3, (1.0, 1.0, 1.0), size_y=0.9)   # a soft reflection for the metals only:
card.visible_diffuse = False                                                # it lights nothing
card.visible_shadow = False
glow = area("Glow", 0, 30, 0.42, 0.5, 16.0, (0.92, 0.94, 1.0), shape="DISK", spread=55)   # a pool, not a wash
glow.location = (0.0, 0.06, 0.30)
glow.rotation_euler = (Vector((0.0, 0.45, 0.10)) - glow.location).to_track_quat("-Z", "Y").to_euler()
glow.visible_glossy = False
stage_set = bpy.data.collections.new("Stage (backdrop light receivers)")
stage_set.objects.link(bpy.data.objects["Sweep"])
glow.light_linking.receiver_collection = stage_set                                      # the wall's soft gradient
plan = area("Top", 0, 88, 0.55, 0.9, 6.0, (1.0, 0.98, 0.95), shape="DISK")              # plan view only
plan.hide_render = True

world = bpy.data.worlds.get("World") or bpy.data.worlds.new("World")
bpy.context.scene.world = world
world.use_nodes = True
bg = world.node_tree.nodes["Background"]
bg.inputs["Color"].default_value = srgb("#14161a")
bg.inputs["Strength"].default_value = 0.05

# ------------------------------------------------------------------ cameras
COC_PX = 2.5                    # depth of field: the subject group's far edges blur by at most this, at OUT_W


def camera(name, target, azim, elev, dist, lens, focus=None, depth_mm=None, ortho=None):
    """azim: degrees from the front (-y), positive towards +x; elev: degrees above the board.
    focus: the object the camera focuses on; depth_mm: how far (along the view) the subject group reaches in front
    of and behind it: the aperture is chosen so that this depth stays sharp at the published size."""
    c = bpy.data.cameras.new(name)
    c.lens, c.sensor_width, c.sensor_fit, c.clip_start, c.clip_end = lens, 36.0, "HORIZONTAL", 0.005, 20.0
    o = bpy.data.objects.new(name, c)
    bpy.context.scene.collection.objects.link(o)
    t = Vector(target)
    a, e = math.radians(azim), math.radians(elev)
    o.location = t + dist * Vector((math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e)))
    o.rotation_euler = (t - o.location).to_track_quat("-Z", "Y").to_euler()
    if ortho:
        c.type, c.ortho_scale = "ORTHO", ortho
    if focus is not None:
        bpy.context.view_layer.update()
        u = -(o.matrix_world.inverted() @ focus.matrix_world.translation).z / MM       # mm, along the view
        coc = COC_PX * 36.0 / OUT_W                                                     # mm on the sensor
        fstop = lens ** 2 * depth_mm / (coc * u * u)
        c.dof.use_dof, c.dof.focus_object, c.dof.aperture_fstop = True, focus, round(fstop, 1)

        def blur(dz):
            return lens * (lens / fstop) * dz / (u * (u + dz)) / 36.0 * OUT_W
        o["dof"] = (f"focus {focus.name} at {u:.0f} mm, f/{fstop:.1f}: +-{depth_mm} mm stays within {COC_PX} px; "
                    f"40 mm behind: {blur(40):.1f} px, 100 mm behind: {blur(100):.1f} px")
        print("DOF", name, o["dof"])
    return o


def focus_empty(name, ob, at):
    """an empty that the camera focuses on, at a point of a part, parented to it (the part's own origin is at its
    pin 1 on the board, not where the eye looks)"""
    e = bpy.data.objects.new(name, None)
    bpy.context.scene.collection.objects.link(e)
    e.empty_display_size = 0.003
    e.location = at
    e.parent = ob
    e.matrix_parent_inverse = ob.matrix_world.inverted()
    return e


def bbox_centre(o):
    v = [o.matrix_world @ Vector(c) for c in o.bound_box]
    return sum(v, Vector()) / 8


def fit(target, azim, elev, lens, pts, aspect=16 / 9, margin=0.90):
    """the camera distance at which every point in pts fits the frame (with margin)"""
    a, e = math.radians(azim), math.radians(elev)
    dv = Vector((math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e)))
    q = (-dv).to_track_quat("-Z", "Y")
    rx, ry = q @ Vector((1, 0, 0)), q @ Vector((0, 1, 0))
    half_w = 18.0 / lens * margin
    half_h = half_w / aspect
    best = 0.0
    for p in pts:
        v = p - Vector(target)
        x, y, z = v.dot(rx), v.dot(ry), v.dot(dv)               # z: towards the camera
        best = max(best, z + abs(x) / half_w, z + abs(y) / half_h)
    return best


bpy.context.view_layer.update()
corners = [o.matrix_world @ Vector(c) for o in [pcb] + parts if o.type == "MESH" for c in o.bound_box]
spin = [Matrix.Rotation(math.radians(k * 15), 3, "Z") @ p for k in range(24) for p in corners]
HERO = dict(target=(0.0, 0.0, 0.004), azim=-34, elev=20, lens=90)
camera("CAM_hero", dist=fit(pts=corners, margin=0.92, **HERO), **HERO)
TT = dict(target=(0.0, 0.0, 0.004), azim=0, elev=22, lens=85)
camera("CAM_turntable", dist=fit(pts=spin, margin=0.94, **TT), **TT)

q1 = part("TO-220-3_Vertical")[0]
f_q1 = focus_empty("FOCUS_Q1", q1, bbox_centre(q1))
camera("CAM_relay", board_xy(31, 35, 6), 38, 19, 0.185, 85, focus=f_q1, depth_mm=18)
teensy = part("Module_Teensy40_block")[0]
tcen = bbox_centre(teensy)
f_t = focus_empty("FOCUS_Teensy", teensy, Vector((tcen.x, tcen.y, (11.0 + 1.6 + 0.8) * MM)))   # its board's top
camera("CAM_teensy", board_xy(79, 70, 6), -38, 22, 0.25, 85, focus=f_t, depth_mm=18)
# copper side: the board is turned over about its long (x) axis for these (blender_render.py): (x, y, z) -> (x, -y, -z)
row = bpy.data.objects["SOLDER__J_ESP_J2_32_7"]                       # the middle joint of the ESP32 header's row J2
rp = row.matrix_world.translation                                    # (15 joints along x; the camera looks across)
camera("CAM_copper_close", (rp.x - 3 * MM, -rp.y, 1.4 * MM), 8, 14, 0.12, 85, focus=row, depth_mm=4)
camera("CAM_copper", (0.0, 0.0, 0.0), 0, 90, 1.0, 50, ortho=0.136)
# copper close-up: a glossy-only card where the low camera's view reflects off the copper (else the copper mirrors the
# dark stage and goes brown-black); switched on for that view only (blender_render.py)
ct = Vector((rp.x, -rp.y, 1.6 * MM))
cv = (bpy.data.objects["CAM_copper_close"].location - ct).normalized()
cc = area("Card copper", 0, 0, 0.1, 0.55, 0.7, (1.0, 0.96, 0.9), size_y=0.22)
cc.location = ct + 0.35 * Vector((-cv.x, -cv.y, cv.z))
cc.rotation_euler = (ct - cc.location).to_track_quat("-Z", "Y").to_euler()
cc.visible_diffuse, cc.visible_shadow = False, False
cc.hide_render = True
cc.light_linking.receiver_collection = board_set
bpy.context.scene.camera = bpy.data.objects["CAM_hero"]

# ------------------------------------------------------------------ render settings
sc = bpy.context.scene
sc.render.engine = "CYCLES"
sc.cycles.device = "GPU"
sc.cycles.samples, sc.cycles.adaptive_threshold = 256, 0.01
sc.cycles.use_denoising, sc.cycles.denoiser = True, "OPENIMAGEDENOISE"
sc.cycles.denoising_use_gpu = True
sc.render.film_transparent = False
sc.render.use_persistent_data = True          # turntable: the scene is synced once, not per frame
vs = sc.view_settings
vs.view_transform = "AgX"
for look in ("AgX - High Contrast", "AgX - Medium High Contrast"):
    try:
        vs.look = look
        break
    except TypeError:
        continue
vs.exposure = -0.75
vs.gamma = 1.0
sc.render.resolution_percentage = 100
sc.render.use_stamp = False
sc.render.metadata_input = "SCENE"
for f in ("use_stamp_date", "use_stamp_time", "use_stamp_render_time", "use_stamp_frame", "use_stamp_camera",
          "use_stamp_lens", "use_stamp_scene", "use_stamp_filename", "use_stamp_memory", "use_stamp_hostname",
          "use_stamp_frame_range", "use_stamp_marker", "use_stamp_sequencer_strip"):
    if hasattr(sc.render, f):
        setattr(sc.render, f, False)
sc.frame_start, sc.frame_end = 1, 240
sc.render.fps = 30
sc["z_low"] = z_low

for o in bpy.data.objects:
    o.select_set(False)
for block in (bpy.data.meshes, bpy.data.materials, bpy.data.images, bpy.data.node_groups):
    for dblock in list(block):
        if dblock.users == 0:
            block.remove(dblock)
bpy.context.preferences.filepaths.save_version = 0
for scr in bpy.data.screens:                        # no local paths in the file: the UI's file-browser state
    for area_ in scr.areas:
        for sp in area_.spaces:
            if sp.type == "FILE_BROWSER" and sp.params is not None:
                sp.params.directory = b""
                sp.params.filename = ""
bpy.ops.file.make_paths_relative()
bpy.ops.wm.save_as_mainfile(filepath=OUT, compress=True, relative_remap=True)
print(f"saved {OUT}: {len(parts)} parts, floor at {z_low * 1000:.2f} mm, look {vs.look}, exposure {vs.exposure}")
