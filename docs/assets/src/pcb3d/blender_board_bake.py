"""Bake the PCB's texture inputs for the interactive viewer with Cycles."""

from collections import defaultdict
import math
from pathlib import Path
from time import perf_counter

import bpy
import numpy as np
from PIL import Image, ImageFilter

import blender_look as L

SURFACES = ("top", "bottom", "edge")
BAKE_UV = "Board bake"
MM = L.MM


def surface_index(face):
    if face.normal.z > 0.9:
        return 0
    if face.normal.z < -0.9:
        return 1
    return 2


def unwrap_board(mesh):
    """Keep the mask alignment on flat faces and give the rim and holes real UV area."""
    source = mesh.uv_layers.active.name
    uv = mesh.uv_layers.new(name=BAKE_UV, do_init=True)
    mesh.uv_layers.active = uv
    uv.active_render = True
    vertices = [v.co for v in mesh.vertices]
    bottom, top = (f(v.z for v in vertices) for f in (min, max))
    holes = {}
    by_vertex = defaultdict(list)

    def place(face, positions, column, row, width, height, image_height=512):
        for loop, (u, v) in zip(face.loop_indices, positions):
            uv.data[loop].uv = ((column + u * width) / 2048, (row + v * height) / image_height)

    for face in mesh.polygons:
        face.material_index = surface_index(face)
        if face.material_index != 2:
            continue
        points = [vertices[i] for i in face.vertices]
        lo, hi = (tuple(f(v[a] for v in points) for a in (0, 1)) for f in (min, max))
        axis = 0 if hi[0] - lo[0] > hi[1] - lo[1] else 1
        if hi[axis] - lo[axis] > 10 * MM:
            side = 2 * axis + int(face.normal[1 - axis] > 0)
            positions = [((v[axis] - lo[axis]) / (hi[axis] - lo[axis]), (v.z - bottom) / (top - bottom))
                         for v in points]
            place(face, positions, 8, 8 + side * 32, 2028, 16)
        else:
            holes[face.index] = face
            for v in face.vertices:
                by_vertex[v].append(face.index)

    chart = 0
    while holes:
        connected = [holes.pop(min(holes))]
        for face in connected:
            for vertex in face.vertices:
                for neighbor in by_vertex[vertex]:
                    if neighbor in holes:
                        connected.append(holes.pop(neighbor))
        points = [vertices[i] for i in {i for face in connected for i in face.vertices}]
        cx = sum(v.x for v in points) / len(points)
        cy = sum(v.y for v in points) / len(points)
        angles = {tuple(v): math.atan2(v.y - cy, v.x - cx) for v in points}
        # Put the seam at an existing drill-wall vertex and unwrap each quad across it.
        start = min(angles.values())
        require_row = 144 + (chart // 20) * 32
        if require_row + 16 > 512:
            raise ValueError("Drill walls exceed the edge atlas")
        for face in connected:
            points = [vertices[i] for i in face.vertices]
            u = [(angles[tuple(v)] - start) / (2 * math.pi) for v in points]
            if max(u) - min(u) > 0.5:
                u = [x + 1 if x < 0.5 else x for x in u]
            place(face, zip(u, ((v.z - bottom) / (top - bottom) for v in points)),
                  8 + (chart % 20) * 100, require_row, 84, 16)
        chart += 1
    return source


def bake_material(face, width, height, source_uv, original, masks):
    """Set up unlit colour, packed material properties and groove relief."""
    material, nodes, bsdf = L.new_material(f"Bake {face}")
    output = material.node_tree.nodes["Material Output"].inputs["Surface"]
    source = nodes.new("ShaderNodeUVMap")
    source.uv_map = source_uv
    image = nodes.new("ShaderNodeTexImage")
    image.image, image.interpolation = masks, "Cubic"
    nodes.link(source.outputs["UV"], image.inputs["Vector"])
    channels = nodes.new("ShaderNodeSeparateColor")
    nodes.link(image.outputs["Color"], channels.inputs["Color"])
    copper, transmitted, net = (channels.outputs[name] for name in ("Red", "Green", "Blue"))
    groove = nodes.math("SUBTRACT", 1, copper)
    laminate = tuple(original.nodes["FR4"].outputs[0].default_value)
    recess = tuple(a * 0.6 + b * 0.4 for a, b in zip(laminate, L.lin4(L.FR4_MILLED)))
    relief = copper

    if face == "top":
        light = nodes.new("ShaderNodeHueSaturation")
        light.inputs["Color"].default_value = laminate
        light.inputs["Value"].default_value = 1.13
        light.inputs["Saturation"].default_value = 0.85
        faded = nodes.math("MULTIPLY", nodes.math("SUBTRACT", 1, transmitted), 0.55)
        base = nodes.mix(faded, laminate, light.outputs["Color"])
        dark = nodes.new("ShaderNodeHueSaturation")
        nodes.link(base, dark.inputs["Color"])
        dark.inputs["Saturation"].default_value = 1.15
        dark.inputs["Value"].default_value = 0.88
        mode = original.nodes["See-through net"].outputs[0].default_value
        strength = original.nodes["See-through strength"].outputs[0].default_value / 0.12
        base = nodes.mix(nodes.math("MULTIPLY", net, strength * mode), base, dark.outputs["Color"])
        roughness = nodes.mixf(groove, 0.32, 0.72)
        metallic = 0
    elif face == "bottom":
        base = nodes.mix(copper, recess, L.lin4(L.COPPER))
        roughness = nodes.mixf(copper, 0.80, 0.37)
        metallic = copper
    else:
        position = nodes.new("ShaderNodeTexCoord").outputs["Object"]
        xyz = nodes.new("ShaderNodeSeparateXYZ")
        nodes.link(position, xyz.inputs["Vector"])
        film = nodes.ramp(xyz.outputs["Z"], -0.799 * MM, -0.764 * MM, 1, 0)
        metallic = nodes.math("MULTIPLY", copper, film)
        edge = tuple(a * 0.88 + b * 0.12 for a, b in zip(laminate, (0.25, 0.24, 0.16, 1)))
        base = nodes.mix(metallic, edge, L.lin4(L.COPPER))
        roughness = nodes.mixf(metallic, 0.74, 0.37)
        relief = metallic

    bump = nodes.new("ShaderNodeBump")
    bump.inputs["Distance"].default_value = 0.035 * MM
    nodes.link(relief, bump.inputs["Height"])
    nodes.link(bump.outputs["Normal"], bsdf.inputs["Normal"])

    ao = nodes.new("ShaderNodeAmbientOcclusion")
    ao.samples, ao.only_local = 12, False
    ao.inputs["Distance"].default_value = 3 * MM
    orm = nodes.new("ShaderNodeCombineColor")
    nodes.link(nodes.mixf(0.82, 1, ao.outputs["AO"]), orm.inputs["Red"])
    nodes.put(orm.inputs["Green"], roughness)
    nodes.put(orm.inputs["Blue"], metallic)
    emission = nodes.new("ShaderNodeEmission")
    image_target = nodes.new("ShaderNodeTexImage")
    material.node_tree.nodes.active = image_target
    target = bpy.data.images.new(f"{face} bake", width, height, alpha=True, float_buffer=True)
    target.colorspace_settings.name = "Non-Color"
    image_target.image = target
    return material, nodes, bsdf, output, emission, base, orm.outputs["Color"], target


def save_texture(baked, path, pass_name, tint=None):
    width, height = baked.size
    rgba = np.empty(width * height * 4, np.float32)
    baked.pixels.foreach_get(rgba)
    rgba = rgba.reshape(height, width, 4)[::-1]
    rgb = rgba[..., :3]
    empty = rgba[..., 3] < 0.01
    if pass_name == "base":
        if tint is not None:
            rgb *= tint
        rgb = np.where(rgb <= 0.0031308, rgb * 12.92, 1.055 * np.power(np.clip(rgb, 0, 1), 1 / 2.4) - 0.055)
    elif pass_name == "normal":
        rgb[empty] = (0.5, 0.5, 1)
        # Four-code steps in the lateral channels preserve the groove slopes and reduce PNG entropy.
        rgb[..., :2] = np.rint(rgb[..., :2] * 64) / 64
    else:
        rgb[empty] = (1, 0.7, 0)
        # Smooth the stochastic AO channel by one texel and leave the material masks sharp.
        ao = Image.fromarray(np.rint(rgb[..., 0] * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(0.9))
        rgb[..., 0] = np.rint(np.asarray(ao) * (63 / 255)) / 63
    out = Image.fromarray(np.rint(np.clip(rgb, 0, 1) * 255).astype(np.uint8))
    if pass_name == "base":
        out.save(path, quality=92, subsampling=0, optimize=True)
    else:
        out.save(path, optimize=True)


def bake_board(board, size, directory, backend, tint, edge_tint):
    """Bake each pass on the real board, with the assembly present for AO."""
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.samples = 16
    if backend == "CPU":
        scene.cycles.device = "CPU"
    else:
        prefs = bpy.context.preferences.addons["cycles"].preferences
        prefs.compute_device_type = backend
        prefs.refresh_devices()
        devices = [d for d in prefs.devices if d.type == backend]
        if not devices:
            raise RuntimeError(f"Cycles has no {backend} device")
        for device in prefs.devices:
            device.use = device.type == backend
        scene.cycles.device = "GPU"
        print(f"BOARD_BAKE_DEVICE {backend}: {', '.join(d.name for d in devices)}", flush=True)

    mesh = board.data
    original = mesh.materials[0].node_tree
    masks = bpy.data.images["board_masks"]
    source_uv = unwrap_board(mesh)
    sizes = [(size, round(size * masks.size[1] / masks.size[0]))] * 2 + [(size, max(128, size // 4))]
    setups = [bake_material(face, *dimensions, source_uv, original, masks)
              for face, dimensions in zip(SURFACES, sizes)]
    # Replacing material slots resets polygon indices.
    mesh.materials.clear()
    for setup in setups:
        mesh.materials.append(setup[0])
    for face in mesh.polygons:
        face.material_index = surface_index(face)

    bpy.ops.object.select_all(action="DESELECT")
    board.select_set(True)
    bpy.context.view_layer.objects.active = board
    scene.render.bake.margin = max(1, size // 512)
    scene.render.bake.margin_type = "EXTEND"
    scene.render.bake.normal_space = "TANGENT"
    directory = Path(directory)
    for name, kind in (("base", "EMIT"), ("orm", "EMIT"), ("normal", "NORMAL")):
        for _, nodes, bsdf, output, emission, base, orm, _ in setups:
            if name == "normal":
                nodes.link(bsdf.outputs["BSDF"], output)
            else:
                nodes.put(emission.inputs["Color"], base if name == "base" else orm)
                nodes.link(emission.outputs[0], output)
        start = perf_counter()
        bpy.ops.object.bake(type=kind)
        duration = perf_counter() - start
        for face, setup, colour_tint in zip(SURFACES, setups, (tint, None, edge_tint)):
            path = directory / f"board_{face}_{name}{'.jpg' if name == 'base' else '.png'}"
            save_texture(setup[-1], path, name, colour_tint)
        print(f"BOARD_BAKE {name} {duration:.2f} s ({size}px, {backend})", flush=True)

    mesh.uv_layers.remove(mesh.uv_layers[source_uv])
    return directory
