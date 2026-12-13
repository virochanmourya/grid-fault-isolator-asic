"""Build the LTGFI-180 concept geometry, studio cameras, and Draco GLB in Blender."""

import argparse
import base64
import json
import math
from pathlib import Path
import sys
from xml.etree import ElementTree

import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
sys.path.insert(0, str(HERE / "pcb3d"))

import blender_look as look
from blender_parts import wire_path

PACKAGE = ROOT / "asic/package"
MM = look.MM
STATUS = "Concept package render: chip signed off, not fabricated"
# Z dimensions and loop rises are illustration choices. XY comes from Stage 1.
BODY_HEIGHT = 0.90
METAL_TOP = 0.16
ATTACH_TOP = 0.18
DIE_TOP = 0.38
DIE_PAD_TOP = DIE_TOP + 0.0004
WIRE_RADIUS = 0.0125
NORMALS = {"W": (-1, 0), "S": (0, -1), "E": (1, 0), "N": (0, 1)}


def material(name, colour, metallic, roughness):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    mat.diffuse_color = look.lin4(colour)
    bsdf = mat.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = mat.diffuse_color
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    return mat


def bevel(obj, width):
    modifier = obj.modifiers.new("Edge radius", "BEVEL")
    modifier.width = width * MM
    modifier.segments = 3
    modifier.harden_normals = True
    normal = obj.modifiers.new("Face normals", "WEIGHTED_NORMAL")
    normal.keep_sharp = True


def cylinder(name, x, y, z, radius, depth, mat=None):
    bpy.ops.mesh.primitive_cylinder_add(
        vertices=48, radius=radius * MM, depth=depth * MM, location=(x * MM, y * MM, z * MM),
    )
    obj = bpy.context.object
    obj.name = name
    if mat is not None:
        obj.data.materials.append(mat)
    return obj


def carve(obj, tool):
    mod = obj.modifiers.new("Mould recess", "BOOLEAN")
    mod.operation = "DIFFERENCE"
    mod.object = tool
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.modifier_apply(modifier=mod.name)
    bpy.data.objects.remove(tool, do_unlink=True)


def terminal_bounds(terminal, dims):
    x, y = terminal["lead_tip_mm"]
    nx, ny = NORMALS[terminal["side"]]
    length = dims["lead_length_mm"]
    half_width = dims["lead_width_mm"] / 2
    lo = (min(x, x + nx * length) - abs(ny) * half_width,
          min(y, y + ny * length) - abs(nx) * half_width)
    hi = (max(x, x + nx * length) + abs(ny) * half_width,
          max(y, y + ny * length) + abs(nx) * half_width)
    return lo, hi


def lead_frame(data, tin):
    dims = data["dimensions"]
    ep = dims["ep_mm"] / 2
    bounds = [("EP · GND (VSS)", (-ep, -ep), (ep, ep))]
    for terminal in data["terminals"]:
        lo, hi = terminal_bounds(terminal, dims)
        bounds.append((f"Pin {terminal['pin']:02d}", lo, hi))
    for name, lo, hi in bounds:
        obj = look.box(name, None, (*lo, 0), (*hi, METAL_TOP), tin)
        bevel(obj, 0.006)
    return bounds


def mould(data, frame):
    half = data["dimensions"]["body_mm"] / 2
    compound = material("Mould compound", "#17181b", 0.0, 0.78)
    nodes = look.Nodes(compound.node_tree)
    bsdf = compound.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Specular IOR Level"].default_value = 0.16
    coordinates = nodes.new("ShaderNodeTexCoord").outputs["Generated"]
    grain = nodes.noise(coordinates, 280, 2, 0.7)
    bump = nodes.new("ShaderNodeBump", Strength=0.19, Distance=0.002 * MM)
    nodes.link(grain, bump.inputs["Height"])
    nodes.link(bump.outputs["Normal"], bsdf.inputs["Normal"])
    obj = look.box("Mould body", None, (-half, -half, 0.018), (half, half, BODY_HEIGHT), compound)
    # Each recess is open on the seating plane. Extra cutter clearance avoids coincident faces.
    for _, lo, hi in frame:
        clearance = 0.005
        tool = look.box("Terminal pocket", None, (lo[0] - clearance, lo[1] - clearance, -0.05),
                        (hi[0] + clearance, hi[1] + clearance, METAL_TOP - 0.018), None)
        carve(obj, tool)
    # Engraved pin-1 dot and surface laser marking share a material for the viewer toggle.
    dot_x, dot_y = -half + 0.65, half - 0.65
    carve(obj, cylinder("Index recess", dot_x, dot_y, BODY_HEIGHT + 0.03, 0.23, 0.12))
    bevel(obj, 0.045)
    ink = material("Laser marking", "#a1a4a9", 0.0, 0.70)
    dot = cylinder("Pin 1 dot", dot_x, dot_y, BODY_HEIGHT - 0.023, 0.155, 0.008, ink)
    curve = bpy.data.curves.new("Chip marking", "FONT")
    curve.body = data["chip"]
    curve.align_x = "CENTER"
    curve.align_y = "CENTER"
    curve.size = 0.62 * MM
    font = look.font_path()
    if font:
        curve.font = bpy.data.fonts.load(font)
    label = bpy.data.objects.new("Laser name", curve)
    bpy.context.scene.collection.objects.link(label)
    label.location.z = (BODY_HEIGHT + 0.001) * MM
    curve.materials.append(ink)
    bpy.ops.object.select_all(action="DESELECT")
    label.select_set(True)
    bpy.context.view_layer.objects.active = label
    bpy.ops.object.convert(target="MESH")
    return obj, dot, label


def die_texture(work):
    """Use the embedded, registered top-metal PNG from the Stage 1 bonding SVG."""
    svg = ElementTree.parse(PACKAGE / "bonding_dark.svg")
    image, = svg.findall(".//{http://www.w3.org/2000/svg}image")
    uri = image.attrib["{http://www.w3.org/1999/xlink}href"]
    prefix = "data:image/png;base64,"
    if not uri.startswith(prefix):
        raise ValueError("Expected the Stage 1 GDS image as an embedded PNG")
    path = work / "die-top-metal.png"
    path.write_bytes(base64.b64decode(uri[len(prefix):], validate=True))
    texture = bpy.data.images.load(str(path))
    texture.pack()
    return texture


def die_stack(data, work):
    side = data["dimensions"]["die_mm"]
    half = side / 2
    for name, bottom, top, colour in (
        ("Die attach", METAL_TOP, ATTACH_TOP, "#878685"),
        ("GF180MCU die", ATTACH_TOP, DIE_TOP, "#273546"),
    ):
        look.box(name, None, (-half, -half, bottom), (half, half, top),
                 material(name, colour, 0.35, 0.4))
    mat = material("Full16 GDS top metal", "#ffffff", 0.18, 0.32)
    nodes = mat.node_tree
    texture = nodes.nodes.new("ShaderNodeTexImage")
    texture.image = die_texture(work)
    bsdf = nodes.nodes["Principled BSDF"]
    nodes.links.new(texture.outputs["Color"], bsdf.inputs["Base Color"])
    nodes.links.new(texture.outputs["Color"], bsdf.inputs["Emission Color"])
    bsdf.inputs["Emission Strength"].default_value = 0.20
    return look.plane_decal("GDS die texture", None, (0, 0, DIE_PAD_TOP * MM),
                            (1, 0, 0), (0, 1, 0), side * MM, side * MM, mat, lift=0)


def cubic(start, neck, heel, end, samples=40):
    points = []
    for sample in range(samples + 1):
        t = sample / samples
        u = 1 - t
        points.append(u**3 * start + 3 * u**2 * t * neck + 3 * u * t**2 * heel + t**3 * end)
    return points


def down_bond(start, end, instance, gold):
    planar = Vector((end.x - start.x, end.y - start.y, 0))
    bearing = math.atan2(planar.y, planar.x)
    stitch = look.box(f"Stitch · {instance}", None, (-0.0425, -0.025, 0), (0.0425, 0.025, 0.015), gold)
    stitch.location = end * MM
    stitch.rotation_euler.z = bearing
    bevel(stitch, 0.004)

    # Carry the loop past the die edge before dropping to the horizontal stitch.
    launch = start + Vector((0, 0, 0.009))
    crest = start + planar * 0.32 + Vector((0, 0, 0.047))
    landing = end + Vector((0, 0, WIRE_RADIUS))
    takeoff = cubic(launch, launch + planar * 0.02 + Vector((0, 0, 0.052)),
                    crest - planar * 0.13, crest, samples=20)
    descent = cubic(crest, crest + planar * 0.16, landing - planar * 0.22, landing, samples=20)
    return takeoff + descent[1:], stitch


def bond_wires(data):
    gold = material("Gold bond wire", "#edb258", 0.86, 0.23)
    joints = []
    for bond in data["wires"]:
        instance, pin = bond["pad_instance"], bond["pin"]
        start = Vector((*bond["start_mm"], DIE_TOP))
        end = Vector((*bond["end_mm"], METAL_TOP))
        stitch = None
        if pin == "EP":
            points, stitch = down_bond(start, end, instance, gold)
        else:
            planar = Vector((end.x - start.x, end.y - start.y, 0))
            neck = start + planar * 0.045 + Vector((0, 0, 0.30))
            heel = end - planar * 0.31 + Vector((0, 0, 0.12))
            points = cubic(start, neck, heel, end)
        verts, faces = wire_path(points, WIRE_RADIUS, 12)
        wire = look.mesh_object(f"{instance} → {pin}", verts, faces, mat=gold, smooth=True)
        ball = cylinder(f"Ball · {instance}", start.x, start.y, DIE_TOP + 0.005, 0.020, 0.011, gold)
        joints.append((bond, ball, wire, stitch))
    return joints


def check_landings(joints, pad_surface, die_mm):
    """Measure contact at each landing using the evaluated mesh surfaces, including lead bevels."""
    bpy.context.view_layer.update()
    graph = bpy.context.evaluated_depsgraph_get()

    def surface(obj):
        evaluated = obj.evaluated_get(graph)
        mesh = evaluated.data
        return BVHTree.FromPolygons([evaluated.matrix_world @ v.co for v in mesh.vertices],
                                    [p.vertices[:] for p in mesh.polygons])

    def gap(landing, nominal, bond_mesh):
        location = landing.find_nearest(nominal * MM)[0]
        return surface(bond_mesh).find_nearest(location)[3] * 1e6

    pad = surface(pad_surface)
    ep = surface(bpy.data.objects["EP · GND (VSS)"])
    limit_um = 5
    print("BOND_GAP pad instance | destination | pad gap (um) | destination gap (um)")
    worst = 0.0
    loop_tops = {"EP": [], "lead": []}
    edge_clearances = []
    for bond, ball, wire, stitch in joints:
        pin = bond["pin"]
        target = ep if stitch else surface(bpy.data.objects[f"Pin {pin:02d}"])
        a = gap(pad, Vector((*bond["start_mm"], DIE_PAD_TOP)), ball)
        b = gap(target, Vector((*bond["end_mm"], METAL_TOP)), stitch or wire)
        worst = max(worst, a, b)
        print(f"BOND_GAP {bond['pad_instance']} | {pin} | {a:.3f} | {b:.3f}")
        loop_tops["EP" if stitch else "lead"].append(max(v.co.z / MM for v in wire.data.vertices))
        if stitch:
            normal = Vector(NORMALS[bond["side"]])
            offset = Vector(bond["end_mm"]).dot(normal) - die_mm / 2
            assert 0.25 - 1e-6 <= offset <= 0.40 + 1e-6, (bond["pad_instance"], offset)
            clearance = min(v.co.z / MM - DIE_PAD_TOP for v in wire.data.vertices
                            if abs(v.co.xy.dot(normal) / MM - die_mm / 2) <= WIRE_RADIUS)
            edge_clearances.append(clearance)
    assert len(loop_tops["EP"]) == 5 and len(loop_tops["lead"]) == 31
    down_top, lead_top = max(loop_tops["EP"]), min(loop_tops["lead"])
    assert down_top < lead_top - 0.05 and min(edge_clearances) > 0
    print(f"BOND_LOOP EP max {down_top * 1000:.1f} um; lead min {lead_top * 1000:.1f} um; "
          f"EP die-edge clearance min {min(edge_clearances) * 1000:.1f} um")
    print(f"BOND_GAP_MAX {worst:.3f} um / limit {limit_um} um")
    if worst > limit_um:
        raise ValueError("Bond landing clearance exceeds 5 µm")


def studio(hdri):
    scene = bpy.context.scene
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "AgX - Medium High Contrast"
    scene.view_settings.exposure = 0
    world = bpy.data.worlds.new("Neutral studio")
    world.use_nodes = True
    scene.world = world
    nodes = world.node_tree.nodes
    output = nodes["World Output"]
    fill = nodes["Background"]
    fill.inputs["Color"].default_value = look.lin4("#c4c9d7")
    fill.inputs["Strength"].default_value = 0.33
    if hdri.is_file():
        env = nodes.new("ShaderNodeTexEnvironment")
        env.image = bpy.data.images.load(str(hdri))
        env.image.pack()
        world.node_tree.links.new(env.outputs["Color"], fill.inputs["Color"])
        fill.inputs["Strength"].default_value = 0.24
    backdrop = nodes.new("ShaderNodeBackground")
    backdrop.inputs["Color"].default_value = look.lin4("#363941")
    ray = nodes.new("ShaderNodeLightPath")
    mix = nodes.new("ShaderNodeMixShader")
    for socket, target in ((ray.outputs["Is Camera Ray"], mix.inputs[0]), (fill.outputs[0], mix.inputs[1]),
                           (backdrop.outputs[0], mix.inputs[2]), (mix.outputs[0], output.inputs["Surface"])):
        world.node_tree.links.new(socket, target)
    floor = look.box("Studio floor", None, (-500, -500, -2.7), (500, 500, -1.5),
                     material("Charcoal studio sweep", "#44474d", 0.04, 0.58))

    def area(name, position, size, energy, colour):
        light = bpy.data.lights.new(name, "AREA")
        light.shape = "RECTANGLE"
        light.size, light.size_y = (part * MM for part in size)
        light.energy = energy
        light.color = colour
        obj = bpy.data.objects.new(name, light)
        scene.collection.objects.link(obj)
        obj.location = Vector(position) * MM
        obj.rotation_euler = (-obj.location).to_track_quat("-Z", "Y").to_euler()

    area("Key softbox", (-7, -4, 11), (13, 9), 0.0015, (1.0, 0.95, 0.88))
    area("Fill softbox", (8, -3, 6), (11, 7), 0.00065, (0.85, 0.91, 1.0))
    area("Rim strip", (1, 8, 5), (11, 2.5), 0.0013, (0.89, 0.93, 1.0))
    area("Underside key", (-5, -3, -10), (14, 9), 0.0018, (0.94, 0.97, 1.0))
    area("Underside rim", (5, 6, -7), (9, 3), 0.00075, (1.0, 0.93, 0.85))
    return floor


def camera(view, position, width, target_z):
    data = bpy.data.cameras.new(view.title())
    data.type = "ORTHO"
    data.ortho_scale = width * MM
    data.clip_start = 0.0001
    data.clip_end = 2
    obj = bpy.data.objects.new(data.name, data)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = Vector(position) * MM
    obj.rotation_euler = (Vector((0, 0, target_z * MM)) - obj.location).to_track_quat("-Z", "Y").to_euler()
    return obj


def select_device(scene, backend):
    if backend == "CPU":
        scene.cycles.device = "CPU"
        return
    prefs = bpy.context.preferences.addons["cycles"].preferences
    prefs.compute_device_type = backend
    prefs.refresh_devices()
    available = [device.name for device in prefs.devices if device.type == backend]
    if not available:
        raise RuntimeError(f"No {backend} device visible to Cycles")
    for device in prefs.devices:
        device.use = device.type == backend
    scene.cycles.device = "GPU"
    print(f"Cycles {backend}: {', '.join(available)}", flush=True)


def render(args, lid, floor):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    select_device(scene, args.device)
    scene.cycles.samples = args.samples
    scene.cycles.use_denoising = True
    scene.render.resolution_x, scene.render.resolution_y = args.width, args.height
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    views = {
        "hero": ((-4.5, -8, 9), 12.65, 0.45),
        "bottom": ((3.3, -5.5, -13), 14.6, 0.35),
        "cutaway": ((3.1, -5.5, 11), 12.65, 0.24),
    }
    if args.detail:
        views["downbonds"] = ((1.7, -2.5, 11), 5.4, 0.24)
    selected = (args.view,) if args.view else tuple(views)
    for view in selected:
        position, width, target_z = views[view]
        for obj in lid:
            obj.hide_render = view in ("cutaway", "downbonds")
        floor.hide_render = view == "bottom"
        scene.camera = camera(view, position, width, target_z)
        scene.render.filepath = str(args.out / f"{view}.png")
        bpy.ops.render.render(write_still=True)
    for obj in lid:
        obj.hide_render = False
    floor.hide_render = False
    scene.camera = bpy.data.objects[selected[0].title()]
    bpy.ops.wm.save_as_mainfile(filepath=str(args.out / "package.blend"))


def export_glb(path, mould_body):
    # The viewer's neutral environment places less light on the top face
    # than the studio softboxes. Calibrate that face for the export only.
    mould_top = mould_body.data.materials[0].copy()
    mould_top.name = "Mould top"
    mould_top.diffuse_color = look.lin4("#35383c")
    mould_top.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = mould_top.diffuse_color
    mould_body.data.materials.append(mould_top)
    top_slot = len(mould_body.data.materials) - 1
    assigned = []
    for face in mould_body.data.polygons:
        if face.normal.z > 0.99 and math.isclose(face.center.z, BODY_HEIGHT * MM, abs_tol=1e-7):
            assigned.append((face.index, face.material_index))
            face.material_index = top_slot
    try:
        write_glb(path)
    finally:
        # Restore the faces before removing the export slot. An empty slot
        # on the top faces renders with Blender's pale default material.
        for index, material_index in assigned:
            mould_body.data.polygons[index].material_index = material_index
        mould_body.data.materials.pop(index=top_slot)
        mould_body.data.update()


def write_glb(path):
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.export_scene.gltf(
        filepath=str(path), export_format="GLB", use_selection=True, export_apply=True,
        export_yup=True, export_draco_mesh_compression_enable=True,
        export_draco_mesh_compression_level=7, export_draco_position_quantization=16,
        export_draco_normal_quantization=10, export_draco_texcoord_quantization=12,
        export_image_format="AUTO", export_extras=True,
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path)
    parser.add_argument("--glb", type=Path)
    parser.add_argument("--device", choices=("CPU", "OPTIX", "CUDA"))
    parser.add_argument("--width", type=int, default=960)
    parser.add_argument("--height", type=int, default=640)
    parser.add_argument("--samples", type=int, default=12)
    parser.add_argument("--detail", action="store_true")
    parser.add_argument("--view", choices=("hero", "bottom", "cutaway"))
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:])
    args.out.mkdir(parents=True, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    data = json.loads((PACKAGE / "bonding.json").read_text())
    tin = material("Tinned lead frame", "#c7cbd0", 0.91, 0.30)
    frame = lead_frame(data, tin)
    lid = mould(data, frame)
    lid[0]["status"] = STATUS
    lid[0]["chip"] = data["chip"]
    pad_surface = die_stack(data, args.out)
    check_landings(bond_wires(data), pad_surface, data["dimensions"]["die_mm"])
    if args.glb:
        export_glb(args.glb, lid[0])
    if args.device:
        floor = studio(ROOT / "docs/pcb3d/studio_small_09_1k.hdr")
        render(args, lid, floor)


if __name__ == "__main__":
    main()
