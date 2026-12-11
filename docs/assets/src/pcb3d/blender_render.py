"""Render views of a scene made by blender_scene.py (Cycles on the GPU, OptiX, denoised).

    blender -b <scene.blend> -P blender_render.py -- <out_dir> <view>[,<view>...] [WxH] [samples]

A view is a camera name without its CAM_ prefix (hero, relay, teensy, copper_close, copper), or 'turntable' for the
240 frames of the 8 s turntable (30 fps; the board turns once, the camera and lights stay), written as
<out_dir>/turntable/f%03d.png and skipped when a frame exists. The copper views turn the board over (about its long
axis) and lower the floor under it (it rests on its tallest parts); 'copper' is the plan view, lit by one soft
overhead light instead of the studio lights. The fuse holder's lid (open in the scene) is closed for the copper
views, and the render-only extras (the jumper leads to the Basys and the Ra-02's antenna) are left out of them: the
board is turned over unplugged, resting where it rests without them.
"""
import json
import math
import os
import sys
import time

import bpy

args = sys.argv[sys.argv.index("--") + 1:]
out_dir, views = os.path.abspath(args[0]), args[1].split(",")
size = tuple(int(v) for v in args[2].split("x")) if len(args) > 2 else (1920, 1080)
samples = int(args[3]) if len(args) > 3 else 256
os.makedirs(out_dir, exist_ok=True)

sc = bpy.context.scene
prefs = bpy.context.preferences.addons["cycles"].preferences
for backend in ("OPTIX", "CUDA"):
    prefs.compute_device_type = backend
    prefs.refresh_devices()
    gpus = [d for d in prefs.devices if d.type == backend]
    if gpus:
        for d in prefs.devices:
            d.use = d.type == backend
        break
else:
    sys.exit("no OptiX or CUDA device")
sc.cycles.device = "GPU"
sc.cycles.samples = samples
sc.render.resolution_x, sc.render.resolution_y = size
sc.render.image_settings.file_format = "PNG"
sc.render.image_settings.color_mode = "RGB"
pivot = bpy.data.objects["Turntable"]
lights = {o.name: o for o in bpy.data.objects if o.type == "LIGHT"}
STUDIO = {k: not o.hide_render for k, o in lights.items()}           # as saved: every light but the plan light
sweep = bpy.data.objects["Sweep"]
FR4 = os.environ.get("PCB_FR4")                  # preview: another laminate colour (the board's 'FR4' node)
if FR4:
    c = [int(FR4.lstrip("#")[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    bpy.data.objects["PCB_pcb"].data.materials[0].node_tree.nodes["FR4"].outputs[0].default_value = tuple(
        x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c) + (1.0,)
    print("FR4 override", FR4)
ST = os.environ.get("PCB_SEE_THROUGH")           # preview: the see-through option ('net' or 'grooves')
if ST:
    nd = bpy.data.objects["PCB_pcb"].data.materials[0].node_tree.nodes
    nd["See-through net"].outputs[0].default_value = 1.0 if ST == "net" else 0.0
    if os.environ.get("PCB_SEE_THROUGH_K"):
        nd["See-through strength"].outputs[0].default_value = float(os.environ["PCB_SEE_THROUGH_K"])
    print("see-through override", ST)
z_floor = sweep.location.z
extras = [o for o in bpy.data.objects if o.get("render_extra")]
times = {}

for view in views:
    t0 = time.time()
    if view == "turntable":
        sc.camera = bpy.data.objects["CAM_turntable"]
        d = os.path.join(out_dir, "turntable")
        os.makedirs(d, exist_ok=True)
        n = sc.frame_end - sc.frame_start + 1
        done = 0
        for i in range(n):
            f = os.path.join(d, f"f{i:03d}.png")
            if os.path.exists(f) and os.path.getsize(f) > 0:
                continue
            pivot.rotation_euler.z = math.radians(-360.0 * i / n)
            sc.render.filepath = f
            bpy.ops.render.render(write_still=True)
            done += 1
        pivot.rotation_euler.z = 0.0
        times[view] = (round(time.time() - t0, 1), done)
        continue
    sc.camera = bpy.data.objects[f"CAM_{view}"]
    plan = view == "copper"                    # plan view: one soft overhead light (+ the metals' card), no shadows
    for k, o in lights.items():
        o.hide_render = (k not in ("Top", "Card", "Softbox")) if plan else not (STUDIO[k] or (k == "Card copper" and view == "copper_close"))
        if k == "Fuse light" and view.startswith("copper"):            # the lid is closed: nothing for it to light
            o.hide_render = True
    bg = sc.world.node_tree.nodes["Background"].inputs["Strength"]
    uni = sc.world.node_tree.nodes["Uniform"].outputs[0]
    bg0 = bg.default_value
    bgc = sc.world.node_tree.nodes["Background"].inputs["Color"]
    bgc0 = tuple(bgc.default_value)
    if plan:                                   # even and shadow-free: the solder cones' sides reflect a light-grey
        bg.default_value = 1.0                 # surround, not the black studio
        bgc.default_value = (0.32, 0.32, 0.33, 1.0)
        uni.default_value = 1.0
    lid = bpy.data.objects.get("F2 lid")       # the fuse holder's lid: closed for the copper views (the board would
    if view.startswith("copper") and lid:      # rest on it open)
        lid.rotation_euler.y = math.radians(100)
        lid.location.z += 0.0008
    for o in extras:
        o.hide_render = view.startswith("copper")
    if view.startswith("copper"):              # turned over about the board's long (x) axis; the floor goes down
        pivot.rotation_euler.x = math.pi       # under the parts, which now point down
        bpy.context.view_layer.update()
        low = min((o.matrix_world @ v.co).z for o in bpy.data.objects if o.type == "MESH" and o != sweep
                  and not o.get("render_extra") for v in o.data.vertices)
        sweep.location.z = low - 0.0002
    sc.render.filepath = os.path.join(out_dir, f"{view}.png")
    bpy.ops.render.render(write_still=True)
    pivot.rotation_euler.x = 0.0
    if view.startswith("copper") and lid:
        lid.rotation_euler.y = 0.0
        lid.location.z -= 0.0008
    sweep.location.z = z_floor
    bg.default_value = bg0
    bgc.default_value = bgc0
    uni.default_value = 0.0
    for k, o in lights.items():
        o.hide_render = not STUDIO[k]
    for o in extras:
        o.hide_render = False
    times[view] = round(time.time() - t0, 1)
    print(f"rendered {view} {size[0]}x{size[1]} {samples} spp in {times[view]} s")

dev = [d.name for d in prefs.devices if d.use]
log = os.path.join(out_dir, "render_times.json")
old = json.load(open(log)) if os.path.exists(log) else {}
old.update({v: dict(seconds=t if not isinstance(t, tuple) else t[0], frames=t[1] if isinstance(t, tuple) else 1,
                    size=list(size), samples=samples, backend=prefs.compute_device_type, device=dev)
            for v, t in times.items()})
json.dump(old, open(log, "w"), indent=1)
print("RENDER_TIMES", json.dumps(times), prefs.compute_device_type, dev)
