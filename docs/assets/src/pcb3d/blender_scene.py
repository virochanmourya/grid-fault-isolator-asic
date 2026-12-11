"""Build the Blender studio scene of the metering PCB, as built, from its .pcb3d file (pcb2blender importer).

    blender -b -P blender_scene.py -- <pcb.pcb3d> <out.blend>

Needs Blender 5.1 with the pcb2blender importer extension (pcb3d_importer 2.17.5) enabled.

The board as built: bare FR4 (no soldermask, no silkscreen), single-sided, the copper on the bottom only, isolation
milled (a 0.2 mm groove round each net, the rest of the copper left in place; the holes are not plated), hand-soldered
joints on the copper side. Placement is the .pcb3d's (centred).

Changed from the design files, for the renders only (the KiCad models, STEP and annotated figure keep them as they are):
- the board, the parts and the modules get real materials, markings and drawn details (blender_look.py,
  blender_parts.py): the ceramic capacitors as dip-coated blobs on their legs, the Teensy 4.0's and the HW-122's parts,
  the fuse holder's hinge, ridges and latch, the fuse's glass tube and wound element, printed and laser-etched markings;
- the lead ends on the copper side are cut to 1.8 mm below the board (Q1's TO-220 legs are 8 mm long in its model).

Stage: a dark studio sweep (dark, slightly rough floor; a grey gradient on the wall), a large soft key light at 45
degrees, a weak fill, two strong rim lights from behind (they light the board and the parts only), a small soft light
over the open fuse holder (it lights the fuse and the holder's inside only, which the holder's walls shade), a neutral studio
HDRI at low strength (Poly Haven "Studio Small 09", CC0; diffuse and glossy only, the camera sees the dark backdrop),
AgX with a high-contrast look and the exposure lowered. Cameras CAM_*: hero, turntable, relay, teensy, copper_close
(the board turned over, see blender_render.py) and copper (plan).
"""
import math
import re
import sys

import os

import bmesh
import bpy
from mathutils import Matrix, Vector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import blender_look as L                    # noqa: E402
import blender_parts as P                   # noqa: E402
import leads as LD                          # noqa: E402  (board A's jumper leads to the Basys and their colours)

PCB3D, OUT = sys.argv[sys.argv.index("--") + 1:][:2]
ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../.."))
KICAD_PCB = os.path.join(os.path.dirname(os.path.abspath(PCB3D)), "..", "pcb.kicad_pcb")
HDRI = os.environ.get("PCB_HDRI", os.path.join(ROOT, ".notes/pcb3d/cache/studio_small_09_1k.hdr"))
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

# ------------------------------------------------------------------ board: bare FR4, isolation-milled copper
FR4 = os.environ.get("PCB_FR4", L.FR4_DEFAULT)
joints = [(pcb.matrix_world.inverted() @ o.matrix_world.translation).xy for o in parts if o.name.startswith("SOLDER")]
masks, ppm, _ = L.board_masks(pcb, bpy.data.images["pcb_Cu.png"], joints)
L.board_material(pcb, masks, FR4)
print(f"board masks: {masks.size[0]} x {masks.size[1]} px, {ppm:.1f} px/mm, FR4 {FR4}")

# ------------------------------------------------------------------ parts: materials, markings, drawn details
refs = P.ref_map(KICAD_PCB, parts, board_xy)
P.materials(parts, pcb, raw_hex, near)
solder = P.solder_material(pcb)
print("solder joints varied:", P.vary_joints(parts, solder))
P.ceramics(refs, pcb)
P.electrolytics(refs)
P.diodes(refs)
P.relay(refs)
P.mosfet(refs)
P.fuse(refs, pcb)
P.teensy(refs, pcb)
P.hw122(refs, pcb)
ra = P.ra02(refs, pcb)
for o in bpy.data.objects:                           # the antenna: render-only, outside the framing and the floor
    if o.name.startswith("Antenna"):
        o["render_extra"] = 1
for r in P.MARKS:
    print("MARK | " + " | ".join(r))
for o in list(bpy.data.objects):                     # decals and drawn parts belong to the board's light set
    if o.parent is not None and o.parent in parts and o not in parts:
        parts.append(o)
# the Dupont leads to Basys 3 board A (render-only: drawn here, not in the KiCad model); they lie on the floor
lead_pads = {k: (v[1], v[2]) for k, v in LD.pins().items()}
extras = P.leads(pcb, board_xy, z_low - 0.0002, LD.LEADS, LD.colour, lead_pads)
for r in P.MARKS[-1:]:
    print("MARK | " + " | ".join(r))


# ------------------------------------------------------------------ stage
def principled(name, col, metal, rough):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = col
    b.inputs["Metallic"].default_value = metal
    b.inputs["Roughness"].default_value = rough
    return m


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
for o in [pcb] + parts + extras:
    board_set.objects.link(o)
area("Key", -48, 42, 0.60, 0.50, 1.6, (1.0, 0.97, 0.93), size_y=0.34, spread=70)        # large softbox, 45 deg
area("Fill", 62, 16, 0.65, 0.55, 0.2, (0.92, 0.95, 1.0), shape="DISK")                 # weak, opposite side
for name, az, el in (("Rim L", 145, 10), ("Rim R", -150, 12)):                         # strips behind: the edges
    rl = area(name, az, el, 0.42, 0.34, 0.45, (0.9, 0.94, 1.0), size_y=0.05, spread=40)
    rl.light_linking.receiver_collection = board_set        # board and parts only (in the cove: a blown-out streak)
glow = area("Glow", 0, 30, 0.42, 0.5, 16.0, (0.92, 0.94, 1.0), shape="DISK", spread=55)   # a pool, not a wash
glow.location = (0.0, 0.06, 0.30)
glow.rotation_euler = (Vector((0.0, 0.45, 0.10)) - glow.location).to_track_quat("-Z", "Y").to_euler()
glow.visible_glossy = False
stage_set = bpy.data.collections.new("Stage (backdrop light receivers)")
stage_set.objects.link(bpy.data.objects["Sweep"])
glow.light_linking.receiver_collection = stage_set                                      # the wall's soft gradient
# the fuse in its open holder: the holder's black walls shade it from the key light, so a small soft light above it
# lights the fuse (glass, element, end caps) and the inside of the holder (seen through the glass) and gives the glass
# its highlight; it turns with the board
holder = part("Fuseholder_BLX-A_5x20_open")[0]
fuse_set = bpy.data.collections.new("Fuse (fuse light receivers)")
for o in [holder] + [o for o in bpy.data.objects if o.name.startswith(("F2 fuse", "Mark F2 cap"))]:
    fuse_set.objects.link(o)
fc = holder.matrix_world @ Vector((11.25 * MM, 0.0, 6.2 * MM))
fl = area("Fuse light", -25, 62, 0.07, 0.05, float(os.environ.get("PCB_FUSE_LIGHT", "0.25")), (1.0, 0.98, 0.95),
          size_y=0.02, target=tuple(fc))
fl.light_linking.receiver_collection = fuse_set
fl.parent, fl.matrix_parent_inverse = holder, holder.matrix_world.inverted()
plan = area("Top", 0, 88, 0.55, 0.9, 6.0, (1.0, 0.98, 0.95), shape="DISK")              # plan view only
plan.hide_render = True
# the plan view's soft box: a 100 x 70 mm panel 0.3 m straight over the board, seen only in reflections (glossy rays):
# the glossy copper, seen straight on, mirrors it as a soft pinkish highlight that falls off towards the board's
# corners, as the close-up's copper mirrors its card (the FR4 is lit by 'Top' as before)
box = area("Softbox", 0, 89.9, 0.30, 0.10, 0.3, (1.0, 0.97, 0.94), size_y=0.07)
box.visible_diffuse = box.visible_transmission = box.visible_volume_scatter = False
box.hide_render = True

# world: a neutral studio HDRI (Poly Haven "Studio Small 09", CC0, 1k), low: soft fill and real reflections in the
# metals and glossy parts; the camera sees the dark stage colour. 'Uniform' (1 in the plan view, blender_render.py)
# swaps it for an even grey surround.
world = bpy.data.worlds.get("World") or bpy.data.worlds.new("World")
bpy.context.scene.world = world
world.use_nodes = True
wn = L.Nodes(world.node_tree)
for nd in list(wn.N):
    wn.N.remove(nd)
wout = wn.new("ShaderNodeOutputWorld")
env = wn.new("ShaderNodeTexEnvironment")
env.image = bpy.data.images.load(HDRI)
env.image.pack()
env.image.filepath_raw = "//textures/" + os.path.basename(HDRI)
mp = wn.new("ShaderNodeMapping")
mp.inputs["Rotation"].default_value = (0.0, 0.0, math.radians(float(os.environ.get("PCB_HDRI_ROT", "200"))))
wn.link(wn.new("ShaderNodeTexCoord").outputs["Generated"], mp.inputs["Vector"])
wn.link(mp.outputs["Vector"], env.inputs["Vector"])
lp = wn.new("ShaderNodeLightPath")
bg_d = wn.new("ShaderNodeBackground", Strength=float(os.environ.get("PCB_HDRI_DIFF", "0.08")))
bg_d.name = bg_d.label = "HDRI diffuse"
bg_g = wn.new("ShaderNodeBackground", Strength=float(os.environ.get("PCB_HDRI_GLOSS", "0.16")))
bg_g.name = bg_g.label = "HDRI glossy"
for b_ in (bg_d, bg_g):
    wn.link(env.outputs["Color"], b_.inputs["Color"])
hd = wn.new("ShaderNodeMixShader")
wn.link(lp.outputs["Is Glossy Ray"], hd.inputs["Fac"])
wn.link(bg_d.outputs[0], hd.inputs[1])
wn.link(bg_g.outputs[0], hd.inputs[2])
bg = wn.new("ShaderNodeBackground", Strength=0.05)
bg.name = "Background"
bg.inputs["Color"].default_value = srgb("#14161a")
uni = wn.new("ShaderNodeValue")
uni.name = uni.label = "Uniform"
uni.outputs[0].default_value = 0.0
fin = wn.new("ShaderNodeMixShader")
wn.link(wn.math("MAXIMUM", lp.outputs["Is Camera Ray"], uni.outputs[0]), fin.inputs["Fac"])
wn.link(hd.outputs[0], fin.inputs[1])
wn.link(bg.outputs[0], fin.inputs[2])
wn.link(fin.outputs[0], wout.inputs["Surface"])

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
corners = [o.matrix_world @ Vector(c) for o in [pcb] + parts if o.type == "MESH" and not o.get("render_extra")
           for c in o.bound_box]                    # the framing as before the antenna and the leads
spin = [Matrix.Rotation(math.radians(k * 15), 3, "Z") @ p for k in range(24) for p in corners]
HERO = dict(target=(0.0, 0.0, 0.004), azim=-34, elev=27, lens=90)
camera("CAM_hero", dist=fit(pts=corners, margin=0.92, **HERO), **HERO)
TT = dict(target=(0.0, 0.0, 0.004), azim=0, elev=22, lens=85)
camera("CAM_turntable", dist=fit(pts=spin, margin=0.94, **TT), **TT)

q1 = part("TO-220-3_Vertical")[0]
f_q1 = focus_empty("FOCUS_Q1", q1, bbox_centre(q1))
camera("CAM_relay", board_xy(31, 35, 6), 38, 31, 0.185, 85, focus=f_q1, depth_mm=18)
teensy = part("Module_Teensy40_block")[0]
tcen = bbox_centre(teensy)
f_t = focus_empty("FOCUS_Teensy", teensy, Vector((tcen.x, tcen.y, (11.0 + 1.6 + 0.8) * MM)))   # its board's top
camera("CAM_teensy", board_xy(79, 70, 6), -38, 22, 0.25, 85, focus=f_t, depth_mm=18)
# the radio: the docked Ra-02 in focus, the jumper leads in the ESP32 dock behind it
can = next(o for o in bpy.data.objects if o.name == "Ra-02 can A")
cc_ = bbox_centre(can)
f_r = focus_empty("FOCUS_Ra02", ra, Vector((cc_.x, cc_.y, (12.6 + 0.8 + 2.0 + 0.8) * MM)))
camera("CAM_radio", board_xy(104, 36, 9), 24, 30, 0.215, 85, focus=f_r, depth_mm=24)
# copper side: the board is turned over about its long (x) axis for these (blender_render.py): (x, y, z) -> (x, -y, -z)
row = next(o for o in bpy.data.objects if re.fullmatch(r"SOLDER__J_ESP_J2_\d+_7", o.name))   # the middle joint of
#                                                                   the ESP32 header's row J2 (the number between is the
#                                                                   importer's footprint index, not stable)
rp = row.matrix_world.translation                                    # (15 joints along x; the camera looks across)
camera("CAM_copper_close", (rp.x - 3 * MM, -rp.y, 1.4 * MM), 8, 14, 0.12, 85, focus=row, depth_mm=4)
camera("CAM_copper", (0.0, 0.0, 0.0), 0, 90, 1.0, 50, ortho=0.136)
# copper close-up: a glossy-only card where the low camera's view reflects off the copper (else the copper mirrors the
# dark stage and goes brown-black); switched on for that view only (blender_render.py)
ct = Vector((rp.x, -rp.y, 1.6 * MM))
cv = (bpy.data.objects["CAM_copper_close"].location - ct).normalized()
cc = area("Card copper", 0, 0, 0.1, 0.55, 0.35, (1.0, 0.96, 0.9), size_y=0.22)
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
