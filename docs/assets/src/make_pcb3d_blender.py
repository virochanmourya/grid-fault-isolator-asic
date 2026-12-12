"""Blender renders, turntable and the web viewer's GLB of the metering PCB (board A), as built, from the same KiCad
board as make_pcb3d.py (hardware/3d/pcb.kicad_pcb; its placement is not changed here).

    python3 docs/assets/src/make_pcb3d_blender.py export     .pcb3d with the pcb2blender exporter (KiCad 10 Flatpak)
    python3 docs/assets/src/make_pcb3d_blender.py scene      hardware/3d/blender/pcb.blend (the studio scene)
    python3 docs/assets/src/make_pcb3d_blender.py stills     the labelled stills in docs/assets
    python3 docs/assets/src/make_pcb3d_blender.py turntable  8 s turntable: MP4 in .notes/pcb3d/ (not committed), GIF
    python3 docs/assets/src/make_pcb3d_blender.py viewer-model  docs/pcb3d/: GLB, lighting and page
    python3 docs/assets/src/make_pcb3d_blender.py viewer     docs/pcb3d/: GLB, poster, Open Graph image, page
    python3 docs/assets/src/make_pcb3d_blender.py all

Tools: Blender 5.1.2 (`blender` on the PATH) with the pcb2blender importer 2.17.5; KiCad 10 as the Flatpak
org.kicad.KiCad with the pcb2blender exporter 2.17.5 in its third-party plugin folder; Cycles on the GPU (OptiX).
The KiCad renders (the assembly reference figures, *_kicad.png) are made by make_pcb3d.py.
"""
import json, math, os, shutil, subprocess, sys, time
from tempfile import TemporaryDirectory

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import make_pcb3d as K                         # noqa: E402  (card style, fonts, hotspots, viewer page)
from PIL import Image, ImageDraw               # noqa: E402
import style                                   # noqa: E402

ROOT = K.ROOT
SRC = os.path.join(HERE, "pcb3d")
BL = os.path.join(ROOT, "hardware/3d/blender")
PCB3D = os.path.join(BL, "pcb.pcb3d")
SCENE = os.path.join(BL, "pcb.blend")
WORK = os.path.join(ROOT, ".notes/pcb3d/blender")        # raw renders and frames (not committed)
RENDER = os.path.join(WORK, "render", "studio")
ASSETS, VIEWER = K.ASSETS, K.VIEWER
LABEL = K.LABEL                                          # "3D render from the design files"
BOARD = "Metering PCB (board A), as built"
COPPER = "Copper side (isolation-milled)"
OUT_W = 1600                                             # 2x the README's display width
STILL = (2400, 1350)                                     # rendered at 1.5x, then scaled down
PLAN = (2720, 2120)                                      # orthographic, 20 px/mm: the board 130 x 100 mm + 3 mm margin
TT = (1920, 1080)
MP4 = os.path.join(ROOT, ".notes/pcb3d/pcb_3d_turntable.mp4")


def run(cmd, **kw):
    print("$", " ".join(cmd) if isinstance(cmd, list) else cmd, flush=True)
    r = subprocess.run(cmd, capture_output=True, text=True, **kw)
    if r.returncode != 0:
        sys.exit(f"failed ({r.returncode}):\n{r.stdout[-3000:]}\n{r.stderr[-3000:]}")
    return r.stdout


def blender(*args, blend=None):
    cmd = ["blender", "-b", "--python-exit-code", "1"] + ([blend] if blend else []) + list(args)
    out = run(cmd)
    for line in out.splitlines():
        if line.startswith(("saved ", "rendered ", "RENDER_TIMES", "BOARD_BAKE", "GLB", "MP4", "DOF")):
            print("  " + line)
    return out


# ------------------------------------------------------------------ export, scene
def export():
    os.makedirs(BL, exist_ok=True)
    out = run(["flatpak", "run", "--command=sh", "org.kicad.KiCad", "-c",
               f"cd '{K.OUT3D}' && python3 '{SRC}/export_pcb3d.py' pcb.kicad_pcb '{PCB3D}'"])
    print("  " + [l for l in out.splitlines() if l.startswith("pcb2blender")][-1])


# the studio HDRI: Poly Haven "Studio Small 09" by Sergej Majboroda, CC0 (https://polyhaven.com/a/studio_small_09);
# fetched once into .notes/ (not committed); the scene packs it into pcb.blend
HDRI = os.path.join(ROOT, ".notes/pcb3d/cache/studio_small_09_1k.hdr")
HDRI_URL = "https://dl.polyhaven.org/file/ph-assets/HDRIs/hdr/1k/studio_small_09_1k.hdr"


def fetch_hdri():
    if os.path.exists(HDRI) and os.path.getsize(HDRI) > 1e6:
        return
    import urllib.request
    os.makedirs(os.path.dirname(HDRI), exist_ok=True)
    print(f"  fetching {HDRI_URL}")
    req = urllib.request.Request(HDRI_URL, headers={"User-Agent": "pcb3d-build"})
    with urllib.request.urlopen(req, timeout=60) as r, open(HDRI + ".part", "wb") as f:
        shutil.copyfileobj(r, f)
    os.replace(HDRI + ".part", HDRI)


def scene():
    fetch_hdri()
    os.environ["PCB_HDRI"] = HDRI
    blender("-P", os.path.join(SRC, "blender_scene.py"), "--", PCB3D, SCENE)
    shutil.rmtree(os.path.join(BL, "pcb"), ignore_errors=True)        # the importer's unpacked .pcb3d
    print(f"  {os.path.relpath(SCENE, ROOT)} {os.path.getsize(SCENE) / 1e6:.2f} MB")


def render(views, size, samples, out=RENDER):
    blender("-P", os.path.join(SRC, "blender_render.py"), "--", out, ",".join(views), f"{size[0]}x{size[1]}",
            str(samples), blend=SCENE)
    return out


# ------------------------------------------------------------------ labels
def font(w, s):
    return K.font(w, s)


def pill(d, xy, text, f, anchor="rb", fg=(230, 237, 243), bg=(13, 17, 23, 170)):
    """a rounded, semi-transparent label at a corner: anchor rb = its bottom-right at xy, lt = its top-left"""
    tw = d.textlength(text, font=f)
    asc, desc = f.getmetrics()
    px, py = round(f.size * 0.6), round(f.size * 0.38)
    w, h = tw + 2 * px, asc + desc + 2 * py
    x0, y0 = (xy[0] - w, xy[1] - h) if anchor == "rb" else xy
    d.rounded_rectangle([x0, y0, x0 + w, y0 + h], radius=h / 2, fill=bg)
    d.text((x0 + px, y0 + py), text, font=f, fill=fg)


def vignette(img, strength=0.30):
    """a subtle darkening towards the corners (the studio look); the same in every perspective shot and frame"""
    import numpy as np
    a = np.asarray(img.convert("RGB"), dtype=np.float32)
    h, w = a.shape[:2]
    y, x = np.ogrid[:h, :w]
    r = np.sqrt(((x - w / 2) / (w / 2)) ** 2 + ((y - h / 2) / (h / 2)) ** 2) / math.sqrt(2)
    a *= (1 - strength * np.clip(r, 0, 1) ** 2.2)[..., None]
    return Image.fromarray(np.clip(a + 0.5, 0, 255).astype(np.uint8))


def finish(img, out, top_label):
    """scale to OUT_W, label (corner label + '3D render from the design files'), round the corners, under 2 MB"""
    if img.width != OUT_W:
        img = img.resize((OUT_W, round(img.height * OUT_W / img.width)), Image.LANCZOS)
    img = img.convert("RGBA")
    ov = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(ov)
    m = 22
    pill(d, (img.width - m, img.height - m), LABEL, font(500, 22))
    pill(d, (m, m), top_label, font(600, 26), anchor="lt")
    img = Image.alpha_composite(img, ov)
    img.save(out)
    style.round_corners(out)
    K.shrink(out)
    print(f"  {os.path.relpath(out, ROOT):40s} {Image.open(out).size} {os.path.getsize(out) / 1e6:.2f} MB")
    return out


# ------------------------------------------------------------------ stills
STILLS = [  # view, output, corner label
    ("hero", "pcb_3d_hero.png", BOARD),
    ("relay", "pcb_3d_relay_driver.png", "Relay driver: Q1, K1, D_FLY1, R_G1, R_GPD1"),
    ("teensy", "pcb_3d_teensy_adc.png", "Teensy 4.0 and the ADC inputs"),
    ("radio", "pcb_3d_radio_link.png", "Ra-02 docked; jumper leads to Basys 3 board A"),
    ("copper_close", "pcb_3d_copper_closeup.png", f"{COPPER}: solder joints"),
]


def stills():
    t = {}
    t0 = time.time(); render([v for v, _, _ in STILLS], STILL, 384); t["perspective stills"] = time.time() - t0
    t0 = time.time(); render(["copper"], PLAN, 256); t["copper side, plan"] = time.time() - t0
    for view, out, lab in STILLS:
        finish(vignette(Image.open(os.path.join(RENDER, f"{view}.png"))), os.path.join(ASSETS, out), lab)
    s = PLAN[0] / 136.0
    ox, oy = PLAN[0] / 2 - 65 * s, PLAN[1] / 2 - 50 * s
    pad = 2 * s
    cop = Image.open(os.path.join(RENDER, "copper.png")).convert("RGBA")
    finish(cop.crop((round(ox - pad), round(oy - pad), round(ox + 130 * s + pad), round(oy + 100 * s + pad))),
           os.path.join(ASSETS, "pcb_3d_copper_side.png"), f"{COPPER}, the board turned over")
    json.dump({k: round(v, 1) for k, v in t.items()}, open(os.path.join(WORK, "stills_times.json"), "w"), indent=1)
    print("  render times (s):", {k: round(v, 1) for k, v in t.items()})


# ------------------------------------------------------------------ turntable
def label_frames(src, dst):
    shutil.rmtree(dst, ignore_errors=True)
    os.makedirs(dst)
    f1, f2 = font(500, 26), font(600, 30)
    for f in sorted(os.listdir(src)):
        if not f.endswith(".png"):
            continue
        im = vignette(Image.open(os.path.join(src, f))).convert("RGBA")
        ov = Image.new("RGBA", im.size, (0, 0, 0, 0))
        d = ImageDraw.Draw(ov)
        pill(d, (im.width - 28, im.height - 28), LABEL, f1)
        pill(d, (28, 28), BOARD, f2, anchor="lt")
        Image.alpha_composite(im, ov).convert("RGB").save(os.path.join(dst, f))


def turntable():
    frames = os.path.join(RENDER, "turntable")
    if os.environ.get("RESUME") != "1":                    # frames are skipped when they exist: start clean
        shutil.rmtree(frames, ignore_errors=True)
    t0 = time.time()
    render(["turntable"], TT, 64)
    secs = round(time.time() - t0, 1)
    lab = os.path.join(WORK, "turntable_labelled")
    label_frames(frames, lab)
    for kbps in (8000, 6500, 5000):
        blender("--factory-startup", "-P", os.path.join(SRC, "blender_encode.py"), "--", lab, MP4, "30", str(kbps))
        if os.path.getsize(MP4) < 9.5e6:
            break
    print(f"  {os.path.relpath(MP4, ROOT)} {os.path.getsize(MP4) / 1e6:.2f} MB")
    gif = os.path.join(ASSETS, "pcb_3d_turntable.gif")
    for width, colours in ((720, 256), (640, 192), (560, 128)):
        run(["flatpak", "run", "--command=sh", "org.kicad.KiCad", "-c",
             f"ffmpeg -y -loglevel error -framerate 30 -i '{lab}/f%03d.png' -vf \"select='not(mod(n\\,2))',"
             f"setpts=N/15/TB,scale={width}:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors={colours}:"
             f"stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle\" -r 15 "
             f"-loop 0 '{gif}'"])
        if os.path.getsize(gif) < 8e6:
            break
    print(f"  {os.path.relpath(gif, ROOT)} {os.path.getsize(gif) / 1e6:.2f} MB")
    json.dump({"turntable": secs}, open(os.path.join(WORK, "turntable_times.json"), "w"), indent=1)
    print("  turntable render time (s):", secs)


# ------------------------------------------------------------------ viewer
def viewer_model():
    os.makedirs(WORK, exist_ok=True)
    os.makedirs(VIEWER, exist_ok=True)
    with TemporaryDirectory(dir=WORK, prefix="viewer-") as export_dir:
        glb = os.path.join(export_dir, "pcb.glb")
        blender("-P", os.path.join(SRC, "blender_glb.py"), "--", glb, blend=SCENE)
        if os.path.getsize(glb) > 8e6:
            sys.exit("the GLB is over 8 MB")
        for filename in ("pcb.glb", "studio_small_09_1k.hdr"):
            os.replace(os.path.join(export_dir, filename), os.path.join(VIEWER, filename))
    K.viewer()


def viewer():
    viewer_model()
    hero = vignette(Image.open(os.path.join(RENDER, "hero.png")))
    # Open Graph image: 1200 x 627 (LinkedIn's large preview), the hero cropped to 1.91:1, labelled
    w = hero.width
    h = round(w * 627 / 1200)
    y0 = (hero.height - h) // 2
    og = hero.crop((0, y0, w, y0 + h)).resize((1200, 627), Image.LANCZOS).convert("RGBA")
    ov = Image.new("RGBA", og.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(ov)
    pill(d, (24, 24), "Low-Tension Grid Fault Isolator ASIC: 3D PCB", font(600, 28), anchor="lt")
    pill(d, (1200 - 20, 627 - 20), LABEL, font(500, 19))
    Image.alpha_composite(og, ov).convert("RGB").save(os.path.join(VIEWER, "og.jpg"), quality=88, optimize=True,
                                                      progressive=True)
    # poster, shown while the GLB loads (no label: the page says it is a 3D model)
    hero.resize((1200, round(hero.height * 1200 / hero.width)), Image.LANCZOS).save(
        os.path.join(VIEWER, "poster.jpg"), quality=82, optimize=True, progressive=True)
    for f in ("pcb.glb", "poster.jpg", "og.jpg", "index.html"):
        print(f"  docs/pcb3d/{f:12s} {os.path.getsize(os.path.join(VIEWER, f)) / 1e6:.2f} MB")


if __name__ == "__main__":
    steps = {"export": export, "scene": scene, "stills": stills, "turntable": turntable, "viewer": viewer}
    todo = list(steps) if sys.argv[1:] == ["all"] else sys.argv[1:]
    steps["viewer-model"] = viewer_model
    for s in todo:
        print(f"== {s}")
        steps[s]()
