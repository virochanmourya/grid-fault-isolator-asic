"""Export the Blender scene (the board as built) as a GLB for the web viewer (docs/pcb3d/), Draco-compressed.

    blender -b pcb.blend -P blender_glb.py -- <out.glb> [texture_px]

glTF carries only metallic-roughness materials, so the scene's shaders are turned into plain ones first:
- the board (pcb2blender's layered shader) is split into its top, bottom and edge faces, each with textures made from
  the importer's rasterised layers: the top is bare FR4 with the bottom copper showing faintly through, the bottom is
  FR4 and lightly oxidised copper (metallic), the edges and hole walls FR4, in the scene's colours;
- the parts keep the scene's Principled materials (any mat4cad one left becomes a Principled BSDF);
- the scene's render-only changes come along: the fuse holder's lid closed, the ceramic discs raised, the leads cut.
The board is placed as in the KiCad GLB (x = board X, glTF z = board Y, both in metres from the board's top-left
corner, the board's bottom face at y = 0), so the viewer's 65 hotspot positions stay valid.
"""
import os
import sys

import bpy
import numpy as np

args = sys.argv[sys.argv.index("--") + 1:]
OUT = os.path.abspath(args[0])
TEX = int(args[1]) if len(args) > 1 else 2048
TMP = os.path.join(os.path.dirname(OUT), "_glb_tex")
os.makedirs(TMP, exist_ok=True)


def lin(h):
    c = np.array([int(h.lstrip("#")[i:i + 2], 16) / 255 for i in (0, 2, 4)])
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


# ------------------------------------------------------------------ stage off, board into the KiCad GLB frame
for o in list(bpy.data.objects):
    if o.type in ("LIGHT", "CAMERA") or o.name == "Sweep" or o.name.startswith("FOCUS_"):
        bpy.data.objects.remove(o)
pivot = bpy.data.objects["Turntable"]
pivot.rotation_euler = (0, 0, 0)
pivot.location = (0.065, -0.05, 0.0008)
bpy.context.view_layer.update()
pcb = bpy.data.objects["PCB_pcb"]

# ------------------------------------------------------------------ board textures from the rasterised layers
cu_img = bpy.data.images["pcb_Cu.png"]
w, h = cu_img.size
cu = np.array(cu_img.pixels[:], dtype=np.float32).reshape(h, w, 4)       # bottom row first (Blender order)
f_cu, b_cu = cu[..., 0], cu[..., 1]
fr4, fr4_shadow = lin("#c2c584"), lin("#a3a66a")       # as blender_scene.py: FR4, FR4_THROUGH, COPPER, COPPER_DULL
copper, tarnish = lin("#d68a5c"), lin("#bb7550")
rng = np.random.default_rng(7)
# tarnish: smooth noise (a few mm), as the Blender shader's noise texture
small = rng.random((h // 96 + 2, w // 96 + 2)).astype(np.float32)
from PIL import Image  # noqa: E402  (Pillow comes with the pcb2blender importer extension)


def upsample(a, shape):
    im = Image.fromarray((a * 255).astype(np.uint8)).resize((shape[1], shape[0]), Image.BICUBIC)
    return np.asarray(im, dtype=np.float32) / 255


def save(rgb, name, quality=88):
    """rgb: linear 0..1, bottom row first -> sRGB file, top row first; returns a Blender image"""
    srgb = np.where(rgb <= 0.0031308, rgb * 12.92, 1.055 * np.power(np.clip(rgb, 0, 1), 1 / 2.4) - 0.055)
    im = Image.fromarray((np.clip(srgb, 0, 1) * 255 + 0.5).astype(np.uint8)[::-1]).resize((TEX, round(TEX * h / w)), Image.LANCZOS)
    p = os.path.join(TMP, name)
    im.save(p, quality=quality) if p.endswith(".jpg") else im.save(p, optimize=True)
    return bpy.data.images.load(p)


def save_data(arr3, name):
    """non-colour data (metallic-roughness): stored as is"""
    im = Image.fromarray((np.clip(arr3, 0, 1) * 255 + 0.5).astype(np.uint8)[::-1]).resize((TEX, round(TEX * h / w)), Image.LANCZOS)
    p = os.path.join(TMP, name)
    im.save(p, optimize=True)
    img = bpy.data.images.load(p)
    img.colorspace_settings.name = "Non-Color"
    return img


noise = upsample(small, (h, w))
t = np.clip((noise - 0.38) / 0.30, 0, 1)[..., None]
cu_col = copper * (1 - t) + tarnish * t

top_rgb = fr4 * (1 - 0.5 * b_cu[..., None]) + fr4_shadow * (0.5 * b_cu[..., None])
bot_rgb = fr4 * (1 - b_cu[..., None]) + cu_col * b_cu[..., None]
bot_mr = np.stack([np.zeros_like(b_cu), 0.6 * (1 - b_cu) + (0.28 + 0.12 * t[..., 0]) * b_cu, b_cu], -1)
img_top = save(top_rgb, "board_top.jpg")
img_bot = save(bot_rgb, "board_bottom.jpg")
img_bmr = save_data(bot_mr, "board_bottom_mr.png")
del cu, f_cu, small, noise


def principled(name, color=None, metal=0.0, rough=0.5, tex=None, mr=None):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    b = nt.nodes["Principled BSDF"]
    b.inputs["Metallic"].default_value, b.inputs["Roughness"].default_value = metal, rough
    if color is not None:
        b.inputs["Base Color"].default_value = tuple(color) + (1.0,)
    if tex is not None:
        n = nt.nodes.new("ShaderNodeTexImage"); n.image = tex
        nt.links.new(n.outputs["Color"], b.inputs["Base Color"])
    if mr is not None:
        n = nt.nodes.new("ShaderNodeTexImage"); n.image = mr
        sep = nt.nodes.new("ShaderNodeSeparateColor")
        nt.links.new(n.outputs["Color"], sep.inputs["Color"])
        nt.links.new(sep.outputs["Green"], b.inputs["Roughness"])
        nt.links.new(sep.outputs["Blue"], b.inputs["Metallic"])
    return m


m_top = principled("FR4 top (bare)", tex=img_top, rough=0.6)
m_bot = principled("FR4 bottom with copper", tex=img_bot, mr=img_bmr)
m_edge = principled("FR4 edge", color=lin("#b3b57c"), rough=0.65)
me = pcb.data
me.materials.clear()
for m in (m_top, m_bot, m_edge):
    me.materials.append(m)
for p in me.polygons:
    p.material_index = 0 if p.normal.z > 0.9 else 1 if p.normal.z < -0.9 else 2

# ------------------------------------------------------------------ parts: mat4cad -> Principled
ROUGH = {"GLOSSY": 0.18, "SEMI_GLOSSY": 0.3, "SEMI_MATTE": 0.45, "MATTE": 0.7}
cache = {}
for o in bpy.data.objects:
    if o.type != "MESH" or o == pcb:
        continue
    for slot in o.material_slots:
        m = slot.material
        if m is None or m in cache:
            continue
        nodes = m.node_tree.nodes if m.node_tree else []
        mc = next((n for n in nodes if n.bl_idname == "ShaderNodeBsdfMat4cad"), None)
        if m.name.startswith("Solder Joint"):
            cache[m] = principled("Solder (tin)", lin("#c4c6c8"), 1.0, 0.22)
        elif mc is not None:
            c = tuple(mc.inputs["Color"].default_value)[:3]
            metal = 1.0 if mc.mat_base == "METAL" else 0.0
            cache[m] = principled(m.name, c, metal, ROUGH.get(mc.mat_variant, 0.45))
        else:
            cache[m] = m
    for slot in o.material_slots:
        if slot.material in cache:
            slot.material = cache[slot.material]

# ------------------------------------------------------------------ export
for o in bpy.data.objects:
    o.select_set(o.type in ("MESH", "EMPTY"))
bpy.ops.export_scene.gltf(filepath=OUT, export_format="GLB", use_selection=True, export_apply=True, export_yup=True,
                          export_cameras=False, export_lights=False, export_extras=False,
                          export_draco_mesh_compression_enable=True, export_draco_mesh_compression_level=7,
                          export_draco_position_quantization=14, export_draco_normal_quantization=10,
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
