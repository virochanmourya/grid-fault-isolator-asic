"""Export the Blender scene (the board as built) as a GLB for the web viewer (docs/pcb3d/), Draco-compressed.

    blender -b pcb.blend -P blender_glb.py -- <out.glb> [board_texture_px]

glTF carries only metallic-roughness materials, so the scene's procedural shaders are baked down first:
- the board (blender_look.board_material) is split into its top, bottom and edge faces, with textures made from the
  scene's board masks (packed in the .blend) in the scene's colours: the top is the bare FR4 with the milled grooves
  showing faintly through (or, with the scene's see-through option 'net', the traces); the bottom is the
  isolation-milled copper (clean, metallic) with the grooves down to the laminate; the edges FR4;
- every part material made by blender_look.surface becomes a flat Principled one from the values it stores
  (gltf_col, gltf_metal, gltf_rough; the fuse's glass is see-through, gltf_alpha); a lead end below the board
  (the cut leads on the copper side) is tin, as in the renders;
- the markings (printed, laser-etched, the modules' tops) are image textures on their own thin meshes, so they go
  into the GLB as they are; for WebGL's depth buffer they are lifted 0.04 mm off their surfaces here.
The scene's render-only changes come along (the ceramic capacitors, the modules' drawn parts, the leads cut). The board is placed as in the KiCad GLB (x = board X, glTF z = board Y,
both in metres from the board's top-left corner, the board's bottom face at y = 0), so the viewer's hotspot
positions stay valid (the antenna's and the jumper leads' hotspots are placed from the same dimensions).
"""
import math
import os
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Vector

args = sys.argv[sys.argv.index("--") + 1:]
OUT = os.path.abspath(args[0])
TEX = int(args[1]) if len(args) > 1 else 4096
TMP = os.path.join(os.path.dirname(OUT), "_glb_tex")
os.makedirs(TMP, exist_ok=True)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import blender_look as L                    # noqa: E402  (the scene's colours)
from PIL import Image, ImageFilter          # noqa: E402  (Pillow comes with the pcb2blender importer extension)

MM = 0.001
DECAL_LIFT = 0.04 * MM


def lin(h):
    return np.array(L.lin(h)[:3], np.float32)


# ------------------------------------------------------------------ stage off, board into the KiCad GLB frame
for o in list(bpy.data.objects):
    if o.type in ("LIGHT", "CAMERA") or o.name == "Sweep" or o.name.startswith("FOCUS_"):
        bpy.data.objects.remove(o)
pivot = bpy.data.objects["Turntable"]
pivot.rotation_euler = (0, 0, 0)
pivot.location = (0.065, -0.05, 0.0008)
bpy.context.view_layer.update()
pcb = bpy.data.objects["PCB_pcb"]

# the jumper leads to the Basys: in the renders they run on along the floor out of the frame; the viewer has no floor,
# so each lead is cut 18 mm past the board's edge (its plug, the arc over the edge and the start of the drop stay)

inv = pcb.matrix_world.inverted()
bx = [c[0] for c in pcb.bound_box]; by = [c[1] for c in pcb.bound_box]   # the board in its own frame (from a corner)
x0, x1, y0, y1 = min(bx) - 0.018, max(bx) + 0.018, min(by) - 0.018, max(by) + 0.018
n_cut = 0
for o in bpy.data.objects:
    if o.type == "MESH" and o.name.startswith("Lead wire"):
        bm = bmesh.new()
        bm.from_mesh(o.data)
        far = [v for v in bm.verts if (lambda q: not (x0 <= q.x <= x1 and y0 <= q.y <= y1))(
            inv @ (o.matrix_world @ v.co))]
        bmesh.ops.delete(bm, geom=far, context="VERTS")
        left = len(bm.verts)
        bm.to_mesh(o.data); bm.free()
        if left < 50:
            sys.exit(f"{o.name}: only {left} vertices left after the cut at the board edge + 18 mm")
        n_cut += 1
print(f"GLB leads cut at the board edge + 18 mm ({(x1 - x0) * 1000:.0f} x {(y1 - y0) * 1000:.0f} mm box):", n_cut)

# ------------------------------------------------------------------ board textures from the scene's masks
mimg = bpy.data.images["board_masks"]
w, h = mimg.size
px = np.empty(w * h * 4, np.float32)
mimg.pixels.foreach_get(px)
mk = px.reshape(h, w, 4)                                                 # bottom row first (Blender order)
cu, shown, netb = mk[..., 0], mk[..., 1], mk[..., 2]
del px
fr4_node = pcb.data.materials[0].node_tree.nodes["FR4"]
fr4 = np.array(fr4_node.outputs[0].default_value[:3], np.float32)
rng = np.random.default_rng(7)


def smooth_noise(cell_px, seed):
    """value noise, smooth over about cell_px pixels, 0..1"""
    r = np.random.default_rng(seed).random((h // cell_px + 2, w // cell_px + 2)).astype(np.float32)
    im = Image.fromarray((r * 255).astype(np.uint8)).resize((w, h), Image.BICUBIC)
    return np.asarray(im, np.float32) / 255


ppm = w / 132.1                                                          # px per mm (board 130 mm + the margin)
v1 = smooth_noise(int(9 * ppm), 1)                                       # broad colour variation of the laminate
base = fr4[None, None, :] * (1 + (v1[..., None] - 0.5) * 0.12)
lum = (base * np.array([0.2126, 0.7152, 0.0722], np.float32)).sum(-1, keepdims=True)
light = (lum + (base - lum) * 0.85) * 1.13                               # over a groove (no copper behind): lighter
g = ((1 - shown) * 0.55)[..., None]
top_rgb = base * (1 - g) + light * g
bn = pcb.data.materials[0].node_tree.nodes
if bn["See-through net"].outputs[0].default_value > 0.5:                  # the traces a little darker, more saturated
    k = netb[..., None] * bn["See-through strength"].outputs[0].default_value / 0.12
    blum = (top_rgb * np.array([0.2126, 0.7152, 0.0722], np.float32)).sum(-1, keepdims=True)
    dark = (blum + (top_rgb - blum) * 1.15) * 0.88
    top_rgb = top_rgb * (1 - k) + dark * k                                # on top of the groove look

cu_col = np.broadcast_to(lin(L.COPPER), base.shape)                      # clean copper, the close-up's material
milled = base * 0.6 + lin(L.FR4_MILLED) * 0.4
c = cu[..., None]
bot_rgb = milled * (1 - c) + cu_col * c
bot_mr = np.stack([np.zeros_like(cu), 0.8 * (1 - cu) + 0.36 * cu, cu], -1)
edge_rgb = tuple(float(x) for x in fr4 * 0.88 + np.array([0.25, 0.24, 0.16]) * 0.12)
del mk, shown, c, v1, base, light, g


def to_file(arr, name, srgb=True, size=TEX, quality=90):
    """arr: 0..1 (linear colour if srgb), bottom row first -> file, top row first; returns a Blender image"""
    if srgb:
        arr = np.where(arr <= 0.0031308, arr * 12.92, 1.055 * np.power(np.clip(arr, 0, 1), 1 / 2.4) - 0.055)
    im = Image.fromarray((np.clip(arr, 0, 1) * 255 + 0.5).astype(np.uint8)[::-1])
    im = im.resize((size, round(size * h / w)), Image.LANCZOS)
    p = os.path.join(TMP, name)
    im.save(p, quality=quality, optimize=True) if p.endswith(".jpg") else im.save(p, optimize=True)
    img = bpy.data.images.load(p)
    if not srgb:
        img.colorspace_settings.name = "Non-Color"
    return img


# Calibrate the laminate to the studio views under the viewer's neutral lighting.
# Work in linear RGB and keep the baked grooves, copper and component materials.
laminate_tint = np.array([0.68, 0.60, 0.16], np.float32)
img_top = to_file(top_rgb * laminate_tint, "board_top.jpg", size=TEX // 2)
img_bot = to_file(bot_rgb, "board_bottom.jpg")                           # 0.2 mm grooves: ~6 px at 4096
img_bmr = to_file(bot_mr, "board_bottom_mr.png", srgb=False, size=TEX // 2)
del top_rgb, bot_rgb, bot_mr, cu, netb


def principled(name, color=None, metal=0.0, rough=0.5, tex=None, mr=None, alpha=None, tex_alpha=False,
               specular=None):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    b = nt.nodes["Principled BSDF"]
    b.inputs["Metallic"].default_value, b.inputs["Roughness"].default_value = metal, rough
    if specular is not None:
        b.inputs["Specular IOR Level"].default_value = specular
    if color is not None:
        b.inputs["Base Color"].default_value = tuple(color)[:3] + (1.0,)
    if tex is not None:
        n = nt.nodes.new("ShaderNodeTexImage")
        n.image = tex
        nt.links.new(n.outputs["Color"], b.inputs["Base Color"])
        if tex_alpha:
            nt.links.new(n.outputs["Alpha"], b.inputs["Alpha"])
    if mr is not None:
        n = nt.nodes.new("ShaderNodeTexImage")
        n.image = mr
        sep = nt.nodes.new("ShaderNodeSeparateColor")
        nt.links.new(n.outputs["Color"], sep.inputs["Color"])
        nt.links.new(sep.outputs["Green"], b.inputs["Roughness"])
        nt.links.new(sep.outputs["Blue"], b.inputs["Metallic"])
    if alpha is not None:
        b.inputs["Alpha"].default_value = alpha
    if alpha is not None or tex_alpha:
        m.surface_render_method = "BLENDED"
    return m


m_top = principled("FR4 top (bare)", tex=img_top, rough=0.66, specular=0.15)
m_bot = principled("Copper side (isolation-milled)", tex=img_bot, mr=img_bmr)
m_edge = principled("FR4 edge", color=np.array(edge_rgb) * [0.55, 0.50, 0.14], rough=0.78, specular=0.15)
me = pcb.data
me.materials.clear()
for m in (m_top, m_bot, m_edge):
    me.materials.append(m)
for p in me.polygons:
    p.material_index = 0 if p.normal.z > 0.9 else 1 if p.normal.z < -0.9 else 2

# ------------------------------------------------------------------ parts: the scene's materials -> flat ones
ROUGH = {"GLOSSY": 0.18, "SEMI_GLOSSY": 0.3, "SEMI_MATTE": 0.45, "MATTE": 0.7}
tin = principled("Tin (cut lead ends)", lin(L.TIN), 1.0, 0.3)
cache, kinds = {}, {}


def flat(m):
    img = next((n.image for n in m.node_tree.nodes if n.bl_idname == "ShaderNodeTexImage" and n.image),
               None) if m.node_tree else None
    if img is not None and "gltf_rough" in m:                             # markings and the modules' tops
        decal = bool(m.get("decal"))
        kinds["decal" if decal else "textured"] = kinds.get("decal" if decal else "textured", 0) + 1
        return principled(m.name, tex=img, metal=m["gltf_metal"], rough=m["gltf_rough"], tex_alpha=decal), decal
    if "gltf_col" in m:
        kinds["flat"] = kinds.get("flat", 0) + 1
        return principled(m.name, tuple(m["gltf_col"]), m["gltf_metal"], m["gltf_rough"],
                          alpha=m.get("gltf_alpha")), False
    mc = next((n for n in m.node_tree.nodes if n.bl_idname == "ShaderNodeBsdfMat4cad"), None) if m.node_tree else None
    if mc is not None:
        kinds["mat4cad"] = kinds.get("mat4cad", 0) + 1
        return principled(m.name, tuple(mc.inputs["Color"].default_value)[:3], 1.0 if mc.mat_base == "METAL" else 0.0,
                          ROUGH.get(mc.mat_variant, 0.45)), False
    kinds["kept: " + m.name] = 1
    return m, False


lift_obs = []
board_inv = pcb.matrix_world.inverted()
for o in bpy.data.objects:
    if o.type != "MESH" or o == pcb:
        continue
    decal_ob = False
    for slot in o.material_slots:
        m = slot.material
        if m is None:
            continue
        if m not in cache:
            cache[m] = flat(m)
            cache[cache[m][0]] = cache[m]                                # a mesh shared with an object already done
        slot.material, d = cache[m]
        decal_ob |= d or (m.get("decal") == 0)                           # the modules' tops are decal planes too
    if decal_ob:
        lift_obs.append(o)

# lead ends below the board: tin (the scene's shader does this by position; glTF needs it per face)
n_tin, done = 0, set()
for o in bpy.data.objects:
    if o.type != "MESH" or o == pcb or o.data in done or not o.material_slots:
        continue
    done.add(o.data)
    mw = board_inv @ o.matrix_world
    metal_slots = {i for i, s in enumerate(o.material_slots) if s.material and
                   s.material.node_tree.nodes["Principled BSDF"].inputs["Metallic"].default_value > 0.5 and
                   not s.material.node_tree.nodes["Principled BSDF"].inputs["Base Color"].is_linked}
    faces = [p for p in o.data.polygons if p.material_index in metal_slots and
             all((mw @ o.data.vertices[v].co).z < -0.79 * MM for v in p.vertices)]
    if not faces:
        continue
    if tin.name not in [m.name for m in o.data.materials if m]:
        o.data.materials.append(tin)
    ti = [m.name for m in o.data.materials].index(tin.name)
    for p in faces:
        p.material_index = ti
    n_tin += len(faces)

# decals: off their surfaces along their normals (Draco quantisation and the depth buffer)
for o in lift_obs:
    bm = bmesh.new()
    bm.from_mesh(o.data)
    bm.normal_update()
    s = 1.0 / max(o.matrix_world.to_scale())                             # local units per metre
    for v in bm.verts:
        v.co += v.normal * DECAL_LIFT * s
    bm.to_mesh(o.data)
    bm.free()
print("GLB_MATERIALS", kinds, f"tin faces {n_tin}, decal objects lifted {len(lift_obs)}")

# ------------------------------------------------------------------ export
for o in bpy.data.objects:
    o.select_set(o.type in ("MESH", "EMPTY"))
bpy.ops.export_scene.gltf(filepath=OUT, export_format="GLB", use_selection=True, export_apply=True, export_yup=True,
                          export_cameras=False, export_lights=False, export_extras=False,
                          export_draco_mesh_compression_enable=True, export_draco_mesh_compression_level=7,
                          export_draco_position_quantization=16, export_draco_normal_quantization=10,
                          export_draco_texcoord_quantization=12, export_image_format="AUTO")
# where some parts land, in glTF axes (x, y up, z): for the hotspot check against the KiCad GLB
probe = {}
for o in bpy.data.objects:
    if o.type == "MESH" and o.name.split(".")[0] in ("Relay_SPDT_SANYOU_SRD_Series_Form_C", "Module_Teensy40_block",
                                                       "Fuseholder_BLX-A_5x20_open", "TO-220-3_Vertical"):
        vs = [o.matrix_world @ v.co for v in o.data.vertices]
        lo = [min(v[i] for v in vs) for i in range(3)]
        hi = [max(v[i] for v in vs) for i in range(3)]
        probe[o.name] = [round((lo[0] + hi[0]) / 2, 4), round(hi[2], 4), round(-(lo[1] + hi[1]) / 2, 4)]
print("GLB_PROBE", probe)
print(f"GLB {OUT} {os.path.getsize(OUT) / 1e6:.2f} MB")
