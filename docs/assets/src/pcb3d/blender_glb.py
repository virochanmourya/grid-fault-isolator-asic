"""Export the Blender scene (the board as built) as a GLB for the web viewer (docs/pcb3d/), Draco-compressed.

    blender -b pcb.blend -P blender_glb.py -- <out.glb> [board_texture_px] [OPTIX|CUDA|CPU]

glTF carries only metallic-roughness materials, so the scene's procedural shaders are baked down first:
- the board (blender_look.board_material) is split into its top, bottom and edge faces, with textures made from the
  scene's board masks. The top shows the isolation grooves and faint copper through the bare laminate, and the
  bottom shows the milled copper. Cycles bakes colour, tangent normals and packed occlusion/roughness/metallic;
- every part material made by blender_look.surface becomes a flat Principled one from the values it stores
  (gltf_col, gltf_metal, gltf_rough; the fuse's glass is see-through, gltf_alpha); a lead end below the board
  (the cut leads on the copper side) is tin, as in the renders;
- the markings (printed, laser-etched, the modules' tops) are image textures on their own thin meshes, so they go
  into the GLB as they are; for WebGL's depth buffer they are lifted 0.04 mm off their surfaces here.
The scene's render-only changes come along (the ceramic capacitors, the modules' drawn parts, the leads cut). The board is placed as in the KiCad GLB (x = board X, glTF z = board Y,
both in metres from the board's top-left corner, the board's bottom face at y = 0), so the viewer's hotspot
positions stay valid (the antenna's and the jumper leads' hotspots are placed from the same dimensions).
"""
import os
from pathlib import Path
import sys

import bmesh
import bpy
import numpy as np

args = sys.argv[sys.argv.index("--") + 1:]
OUT = os.path.abspath(args[0])
TEX = int(args[1]) if len(args) > 1 else 2048
BACKEND = args[2] if len(args) > 2 else "OPTIX"
if BACKEND not in ("OPTIX", "CUDA", "CPU"):
    sys.exit("Choose OPTIX, CUDA or CPU for the board bake")
TMP = os.path.join(os.path.dirname(OUT), "_glb_tex")
os.makedirs(TMP, exist_ok=True)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import blender_look as L                    # noqa: E402  (the scene's colours)
from blender_board_bake import bake_board, surface_index, SURFACES  # noqa: E402

MM = 0.001
DECAL_LIFT = 0.04 * MM
STUDIO_HEADING = 90  # Place a studio light in the laminate's reflection in the relay-driver view.


def lin(h):
    return np.array(L.lin(h)[:3], np.float32)


def save_studio_environment(path):
    """Rotate the packed studio environment horizontally, preserving scene-linear radiance."""
    source = bpy.data.images[path.name]
    width, height = source.size
    pixels = np.empty((height, width, 4), dtype=np.float32)
    source.pixels.foreach_get(pixels.ravel())
    shifted = np.roll(pixels, round(width * STUDIO_HEADING / 360), axis=1)
    environment = bpy.data.images.new("Viewer lighting", width, height, float_buffer=True)
    environment.colorspace_settings.name = "Non-Color"
    environment.pixels.foreach_set(shifted.ravel())
    environment.file_format = "HDR"
    environment.filepath_raw = str(path)
    environment.save()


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

# ------------------------------------------------------------------ bake the board under its fitted components
textures = bake_board(pcb, TEX, TMP, BACKEND, tint=(1.05, 0.98, 0.32), edge_tint=(0.41, 0.34, 0.20))

def principled(name, color=None, metal=0.0, rough=0.5, tex=None, orm=None, normal=None, alpha=None, tex_alpha=False,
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
    if orm is not None:
        n = nt.nodes.new("ShaderNodeTexImage")
        n.image = orm
        sep = nt.nodes.new("ShaderNodeSeparateColor")
        nt.links.new(n.outputs["Color"], sep.inputs["Color"])
        nt.links.new(sep.outputs["Green"], b.inputs["Roughness"])
        nt.links.new(sep.outputs["Blue"], b.inputs["Metallic"])
        settings = bpy.data.node_groups.get("glTF Material Output")
        if settings is None:
            settings = bpy.data.node_groups.new("glTF Material Output", "ShaderNodeTree")
            settings.interface.new_socket(name="Occlusion", in_out="INPUT", socket_type="NodeSocketFloat")
        group = nt.nodes.new("ShaderNodeGroup")
        group.node_tree = settings
        nt.links.new(sep.outputs["Red"], group.inputs["Occlusion"])
    if normal is not None:
        tex_node = nt.nodes.new("ShaderNodeTexImage")
        tex_node.image = normal
        normal_map = nt.nodes.new("ShaderNodeNormalMap")
        nt.links.new(tex_node.outputs["Color"], normal_map.inputs["Color"])
        nt.links.new(normal_map.outputs["Normal"], b.inputs["Normal"])
    if alpha is not None:
        b.inputs["Alpha"].default_value = alpha
    if alpha is not None or tex_alpha:
        m.surface_render_method = "BLENDED"
    return m


def baked_image(face, pass_name):
    suffix = "jpg" if pass_name == "base" else "png"
    img = bpy.data.images.load(str(textures / f"board_{face}_{pass_name}.{suffix}"))
    if pass_name != "base":
        img.colorspace_settings.name = "Non-Color"
    return img


me = pcb.data
me.materials.clear()
for face, name, spec in zip(SURFACES, ("FR4 top (bare)", "Copper side (isolation-milled)", "FR4 edge"),
                            (0.27, None, 0.11)):
    me.materials.append(principled(name, tex=baked_image(face, "base"), orm=baked_image(face, "orm"),
                                   normal=baked_image(face, "normal"), specular=spec))
for face in me.polygons:
    face.material_index = surface_index(face)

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
        colour, roughness = tuple(m["gltf_col"]), m["gltf_rough"]
        # Match the sleeves and terminal housing under the viewer's HDRI.
        if m.name.startswith("#1d4fae CP_Radial_"):
            colour, roughness = (0.011, 0.068, 0.31), 0.48
        elif m.name.startswith("#16803a TerminalBlock_"):
            roughness = 0.56
        return principled(m.name, colour, m["gltf_metal"], roughness, alpha=m.get("gltf_alpha")), False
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
save_studio_environment(Path(OUT).with_name("studio_small_09_1k.hdr"))
print(f"GLB {OUT} {os.path.getsize(OUT) / 1e6:.2f} MB")
