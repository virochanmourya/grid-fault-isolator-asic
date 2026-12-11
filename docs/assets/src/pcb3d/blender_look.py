"""The look of the board as built, for blender_scene.py (renders) and blender_glb.py (the viewer's GLB): colours,
the board's masks and shader, the parts' surface materials, the printed and laser-etched markings, and helpers.

Everything here is procedural or made from the design data (pcb2blender's rasterised bottom copper, the solder-joint
positions); the only downloaded asset is the studio HDRI (Poly Haven, CC0), loaded by blender_scene.py.

Markings are image textures (made with Pillow from text) on thin decal meshes with their own UVs, so the same
textures go into the GLB.
"""
import math
import os
import tempfile

import bpy
import numpy as np
from mathutils import Matrix, Vector

MM = 0.001

# ------------------------------------------------------------------ colours (sRGB hex)
FR4_CHOICES = {"A": "#A8B16A", "B": "#B0B773", "C": "#B8BE7C"}      # the three candidates (preview)
FR4_DEFAULT = FR4_CHOICES["A"]                                       # chosen
FR4_MILLED = "#d6d3b4"          # FR4 at the bottom of a milled groove: cut glass fibre, whitish and rough
COPPER = "#c26b3a"              # bare copper, lightly oxidised
COPPER_OX = "#9a4e2a"           # oxidised patches (darker, redder)
COPPER_TARNISH = "#8c5a4c"      # faint violet-brown tarnish
TIN = "#c3c6c9"                 # tin-lead solder and tinned lead ends, satin
FLUX = "#c8902e"                # rosin flux residue: amber


def lin(h):
    """'#rrggbb' -> linear (r, g, b)"""
    c = [int(h.lstrip("#")[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return tuple(x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c)


def lin4(h):
    return lin(h) + (1.0,)


def font_path(bold=True, mono=False):
    cands = (["/usr/share/fonts/dejavu-sans-mono-fonts/DejaVuSansMono-Bold.ttf"] if mono else []) + [
        "/usr/share/fonts/dejavu-sans-fonts/DejaVuSansCondensed-Bold.ttf" if bold else
        "/usr/share/fonts/dejavu-sans-fonts/DejaVuSansCondensed.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSansCondensed-Bold.ttf" if bold else
        "/usr/share/fonts/truetype/dejavu/DejaVuSansCondensed.ttf"]
    for c in cands:
        if os.path.exists(c):
            return c
    raise SystemExit("DejaVu Sans Condensed not found (fonts-dejavu)")


# ------------------------------------------------------------------ node helpers
class Nodes:
    def __init__(self, nt):
        self.nt, self.N, self.L = nt, nt.nodes, nt.links

    def new(self, kind, **inputs):
        n = self.N.new(kind)
        for k, v in inputs.items():
            n.inputs[k].default_value = v
        return n

    def link(self, a, b):
        self.L.new(a, b)

    def put(self, sock, v):
        if isinstance(v, (int, float, tuple)):
            sock.default_value = v
        else:
            self.L.new(v, sock)

    def math(self, op, a, b=None, clamp=False):
        n = self.N.new("ShaderNodeMath")
        n.operation, n.use_clamp = op, clamp
        for i, x in enumerate((a, b)):
            if x is not None:
                self.put(n.inputs[i], x)
        return n.outputs[0]

    def mix(self, fac, a, b):
        n = self.N.new("ShaderNodeMix")
        n.data_type = "RGBA"
        self.put(n.inputs["Factor"], fac)
        self.put(n.inputs["A"], a if not isinstance(a, tuple) or len(a) == 4 else a + (1.0,))
        self.put(n.inputs["B"], b if not isinstance(b, tuple) or len(b) == 4 else b + (1.0,))
        return n.outputs["Result"]

    def mixf(self, fac, a, b):
        n = self.N.new("ShaderNodeMix")
        n.data_type = "FLOAT"
        self.put(n.inputs["Factor"], fac)
        self.put(n.inputs[2], a)
        self.put(n.inputs[3], b)
        return n.outputs[0]

    def ramp(self, v, lo, hi, to_lo=0.0, to_hi=1.0, smooth=True):
        n = self.N.new("ShaderNodeMapRange")
        n.interpolation_type = "SMOOTHSTEP" if smooth else "LINEAR"
        n.clamp = True
        self.put(n.inputs["Value"], v)
        n.inputs["From Min"].default_value, n.inputs["From Max"].default_value = lo, hi
        n.inputs["To Min"].default_value, n.inputs["To Max"].default_value = to_lo, to_hi
        return n.outputs["Result"]

    def noise(self, vec, scale, detail=2.0, rough=0.5, distortion=0.0, w=None):
        n = self.N.new("ShaderNodeTexNoise")
        if w is not None:
            n.noise_dimensions = "4D"
            n.inputs["W"].default_value = w
        n.inputs["Scale"].default_value, n.inputs["Detail"].default_value = scale, detail
        n.inputs["Roughness"].default_value, n.inputs["Distortion"].default_value = rough, distortion
        if vec is not None:
            self.link(vec, n.inputs["Vector"])
        return n.outputs["Fac"]

    def vscale(self, vec, s):
        n = self.N.new("ShaderNodeVectorMath")
        n.operation = "MULTIPLY"
        self.link(vec, n.inputs[0])
        n.inputs[1].default_value = s
        return n.outputs[0]

    def vadd(self, vec, v):
        n = self.N.new("ShaderNodeVectorMath")
        n.operation = "ADD"
        self.link(vec, n.inputs[0])
        self.put(n.inputs[1], v)
        return n.outputs[0]

    def rot(self, vec, angle_socket_or_value, axis=(0, 0, 1)):
        n = self.N.new("ShaderNodeVectorRotate")
        n.rotation_type = "AXIS_ANGLE"
        self.link(vec, n.inputs["Vector"])
        n.inputs["Axis"].default_value = axis
        self.put(n.inputs["Angle"], angle_socket_or_value)
        return n.outputs[0]


def new_material(name):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    return m, Nodes(m.node_tree), m.node_tree.nodes["Principled BSDF"]


# ------------------------------------------------------------------ part surfaces
def surface(name, col, metal=0.0, rough=0.45, bevel=0.0, var=0.06, scratches=0.0, dust=0.0, coat=0.0,
            coat_rough=0.08, spec=0.45, tin_below=None, sss=0.0, sss_radius=(1.0, 0.6, 0.35), aniso=0.0,
            cvar=0.05, gltf=None):
    """A Principled material with what real parts have: a slight variation of tone and roughness (no visible
    repeat: 3D noise in the object's own space), optional micro-scratches (metals), a faint dust on upward faces,
    rounded edges (Cycles Bevel node, radius in mm), optional lacquer coat.
    tin_below: the board object: faces below its copper (the cut lead ends on the copper side) turn to tin.
    m['gltf'] = the flat values the GLB uses: (linear colour, metallic, roughness)."""
    m, n, b = new_material(name)
    base = lin4(col)
    tc = n.new("ShaderNodeTexCoord")
    oi = n.new("ShaderNodeObjectInfo")
    p = n.vadd(tc.outputs["Object"], n.math("MULTIPLY", oi.outputs["Random"], 7.31))   # each instance its own pattern
    big = n.noise(p, 180.0, 3.0, 0.55)                                    # ~5 mm patches
    fine = n.noise(p, 2600.0, 2.0, 0.6)                                   # ~0.4 mm
    colour = n.mix(n.ramp(big, 0.25, 0.75), tuple(c * (1 - cvar) for c in base[:3]) + (1,),
                   tuple(min(1, c * (1 + cvar)) for c in base[:3]) + (1,))
    r = n.math("ADD", rough, n.math("MULTIPLY", n.math("SUBTRACT", big, 0.5), 2 * var))
    r = n.math("ADD", r, n.math("MULTIPLY", n.math("SUBTRACT", fine, 0.5), var))
    if scratches > 0:                                                      # fine straight scratches, two directions
        sc = None
        for ang, s in ((0.6, (1.0, 70.0, 1.0)), (2.1, (1.0, 55.0, 1.0))):
            q = n.N.new("ShaderNodeVectorMath")
            q.operation = "MULTIPLY"
            n.link(n.rot(p, ang), q.inputs[0])
            q.inputs[1].default_value = s
            line = n.ramp(n.noise(q.outputs[0], 5200.0, 1.0, 0.5), 0.62, 0.68)
            sc = line if sc is None else n.math("MAXIMUM", sc, line)
        sc = n.math("MULTIPLY", sc, n.ramp(n.noise(p, 300.0, 1.0), 0.35, 0.65))   # in patches, not everywhere
        r = n.math("ADD", r, n.math("MULTIPLY", sc, scratches))
    if dust > 0:
        nz = n.new("ShaderNodeSeparateXYZ")
        n.link(tc.outputs["Normal"], nz.inputs["Vector"])
        up = n.ramp(nz.outputs["Z"], 0.55, 0.95)
        specks = n.ramp(n.noise(p, 9000.0, 1.0, 0.5), 0.66, 0.74)
        film = n.ramp(n.noise(p, 90.0, 2.0), 0.4, 0.8)
        d = n.math("MULTIPLY", up, n.math("ADD", n.math("MULTIPLY", specks, 0.8), n.math("MULTIPLY", film, 0.25)))
        d = n.math("MULTIPLY", d, dust, clamp=True)
        colour = n.mix(d, colour, lin4("#8d8a83"))
        r = n.mixf(d, r, 0.95)
    if tin_below is not None:
        tb = n.new("ShaderNodeTexCoord")
        tb.object = tin_below
        z = n.new("ShaderNodeSeparateXYZ")
        n.link(tb.outputs["Object"], z.inputs["Vector"])
        below = n.math("LESS_THAN", z.outputs["Z"], -0.79 * MM)
        colour = n.mix(below, colour, lin4(TIN))
        r = n.mixf(below, r, n.math("ADD", 0.26, n.math("MULTIPLY", fine, 0.12)))
        n.link(n.mixf(below, metal, 1.0), b.inputs["Metallic"])
    else:
        b.inputs["Metallic"].default_value = metal
    n.link(colour, b.inputs["Base Color"])
    n.link(n.math("MAXIMUM", r, 0.03), b.inputs["Roughness"])
    b.inputs["Specular IOR Level"].default_value = spec if metal < 0.5 else 0.5
    b.inputs["Coat Weight"].default_value = coat
    b.inputs["Coat Roughness"].default_value = coat_rough
    if sss > 0:
        b.subsurface_method = "RANDOM_WALK"
        b.inputs["Subsurface Weight"].default_value = sss
        b.inputs["Subsurface Radius"].default_value = sss_radius
        b.inputs["Subsurface Scale"].default_value = 0.4 * MM
    if bevel > 0:
        bv = n.new("ShaderNodeBevel")
        bv.samples = 6
        bv.inputs["Radius"].default_value = bevel * MM
        n.link(bv.outputs["Normal"], b.inputs["Normal"])
    g = gltf or (base[:3], metal, rough)
    m["gltf_col"], m["gltf_metal"], m["gltf_rough"] = list(g[0]), float(g[1]), float(g[2])
    return m


# ------------------------------------------------------------------ text textures and decals
_TMP = tempfile.mkdtemp(prefix="pcb_look_")


def text_image(name, w_mm, h_mm, lines, ppm=90, fg=(235, 235, 235), bg=None, blur=0.55, etched=False, draw=None):
    """An RGBA texture of w_mm x h_mm with lines of text, centred: lines = [(text, cap height mm, bold), ...] or
    [(text, cap height mm, bold, dy_mm)]. fg: the ink (alpha = coverage). draw(img, ppm): extra drawing.
    etched: laser marking: a slightly uneven grey, no hard alpha edge."""
    from PIL import Image, ImageDraw, ImageFilter, ImageFont
    W, H = max(8, round(w_mm * ppm)), max(8, round(h_mm * ppm))
    ink = Image.new("L", (W, H), 0)
    d = ImageDraw.Draw(ink)
    blocks = []
    for ln in lines:
        text, cap, bold = ln[:3]
        f = ImageFont.truetype(font_path(bold), max(6, round(cap * ppm / 0.73)))     # DejaVu caps ~0.73 em
        bb = d.textbbox((0, 0), text, font=f)
        blocks.append((text, f, bb, cap))
    gap = 0.38
    total = sum(c for *_, c in blocks) + gap * sum(c for *_, c in blocks[1:])
    y = (h_mm - total) / 2
    for text, f, bb, cap in blocks:
        tw = bb[2] - bb[0]
        asc = f.getbbox("H")
        d.text(((W - tw) / 2 - bb[0], y * ppm - asc[1]), text, font=f, fill=255)
        y += cap * (1 + gap)
    if draw:
        draw(ink, ppm)
    if blur:
        ink = ink.filter(ImageFilter.GaussianBlur(blur))
    a = np.asarray(ink, dtype=np.float32) / 255
    if etched:
        rng = np.random.default_rng(len(name))
        a = a * (0.75 + 0.25 * rng.random(a.shape))
    rgba = np.zeros((H, W, 4), np.float32)
    if bg is None:
        rgba[..., :3] = np.array(fg, np.float32) / 255
        rgba[..., 3] = a
    else:
        bgc, fgc = np.array(bg, np.float32) / 255, np.array(fg, np.float32) / 255
        rgba[..., :3] = bgc * (1 - a[..., None]) + fgc * a[..., None]
        rgba[..., 3] = 1.0
    return image_from_array(name, rgba)


def image_from_array(name, rgba, colorspace="sRGB"):
    """rgba: H x W x 4 float 0..1, top row first (as a picture) -> packed Blender image"""
    from PIL import Image
    pth = os.path.join(_TMP, name + ".png")
    Image.fromarray((np.clip(rgba, 0, 1) * 255 + 0.5).astype(np.uint8), "RGBA").save(pth)
    img = bpy.data.images.load(pth)
    img.name = name
    img.colorspace_settings.name = colorspace
    img.pack()
    img.filepath_raw = "//textures/" + name + ".png"
    return img


def decal_material(name, img, rough=0.5, metal=0.0, spec=0.4, opaque=False, gltf_rough=None):
    """ink on a surface: colour and alpha from the texture"""
    m, n, b = new_material(name)
    t = n.new("ShaderNodeTexImage")
    t.image, t.interpolation, t.extension = img, "Cubic", "CLIP"
    n.link(t.outputs["Color"], b.inputs["Base Color"])
    if not opaque:
        n.link(t.outputs["Alpha"], b.inputs["Alpha"])
    b.inputs["Roughness"].default_value = rough
    b.inputs["Metallic"].default_value = metal
    b.inputs["Specular IOR Level"].default_value = spec
    m["gltf_metal"], m["gltf_rough"] = float(metal), float(gltf_rough if gltf_rough is not None else rough)
    m["decal"] = 1
    return m


def mesh_object(name, verts, faces, uvs=None, parent=None, mat=None, smooth=False):
    """verts in the parent's local frame (the decal then follows the part)"""
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], [], faces)
    if uvs is not None:
        uv = me.uv_layers.new(name="UVMap")
        for poly in me.polygons:
            for li, vi in zip(poly.loop_indices, poly.vertices):
                uv.data[li].uv = uvs[vi]
    me.update()
    if smooth:
        for p in me.polygons:
            p.use_smooth = True
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    if parent is not None:
        ob.parent = parent
        ob.matrix_parent_inverse = Matrix.Identity(4)
        for c in parent.users_collection:
            if c != bpy.context.scene.collection and ob.name not in c.objects:
                c.objects.link(ob)
    if mat is not None:
        me.materials.append(mat)
    ob.visible_shadow = False if mat is not None and mat.get("decal") else True
    return ob


def plane_decal(name, parent, centre, xdir, ydir, w, h, mat, lift=0.006 * MM):
    """a w x h quad at centre (local metres), x along xdir (the text's right), y along ydir (the text's up)"""
    c, x, y = Vector(centre), Vector(xdir).normalized() * (w / 2), Vector(ydir).normalized() * (h / 2)
    nrm = x.cross(y).normalized()
    c = c + nrm * lift
    v = [c - x - y, c + x - y, c + x + y, c - x + y]
    return mesh_object(name, v, [(0, 1, 2, 3)], [(0, 0), (1, 0), (1, 1), (0, 1)], parent, mat)


def cyl_decal(name, parent, centre, axis, ref, radius, a0, a1, length, mat, text_along="angle", seg=32,
              lift=0.006 * MM):
    """a patch of a cylinder (local frame): axis through centre, angles a0..a1 (radians) from ref towards
    axis x ref, length along the axis (centred). text_along='angle': u runs round the cylinder (text across the
    axis, e.g. a can's sleeve); 'axis': u runs along the axis (e.g. a diode's body)."""
    ax, r0 = Vector(axis).normalized(), Vector(ref).normalized()
    r1 = ax.cross(r0)
    c = Vector(centre)
    R = radius + lift
    verts, uvs, faces = [], [], []
    for i in range(seg + 1):
        t = i / seg
        a = a0 + (a1 - a0) * t
        rd = r0 * math.cos(a) + r1 * math.sin(a)
        for j, s in enumerate((-0.5, 0.5)):
            verts.append(c + rd * R + ax * (s * length))
            uvs.append((t, j) if text_along == "angle" else (j, t))
    for i in range(seg):
        a, b = 2 * i, 2 * i + 2
        faces.append((a, b, b + 1, a + 1))
    ob = mesh_object(name, verts, faces, uvs, parent, mat, smooth=True)
    # outward normals
    me = ob.data
    p = me.polygons[0]
    if p.normal.dot(Vector(p.center) - c - ax * ax.dot(Vector(p.center) - c)) < 0:
        for poly in me.polygons:
            poly.flip()
    return ob


def box_mesh(lo, hi):
    (x0, y0, z0), (x1, y1, z1) = lo, hi
    v = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
    f = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    return v, f


def box(name, parent, lo_mm, hi_mm, mat):
    v, f = box_mesh([x * MM for x in lo_mm], [x * MM for x in hi_mm])
    return mesh_object(name, v, f, None, parent, mat)


def frustum(name, parent, centre_mm, r0, r1, h, mat, seg=24, z_up=True):
    """a cone frustum (mm): radius r0 at the base, r1 at the top, height h (negative: downwards)"""
    cx, cy, cz = centre_mm
    v, f = [], []
    for i in range(seg):
        a = 2 * math.pi * i / seg
        v.append(((cx + r0 * math.cos(a)) * MM, (cy + r0 * math.sin(a)) * MM, cz * MM))
        v.append(((cx + r1 * math.cos(a)) * MM, (cy + r1 * math.sin(a)) * MM, (cz + h) * MM))
    for i in range(seg):
        j = (i + 1) % seg
        f.append((2 * i, 2 * j, 2 * j + 1, 2 * i + 1) if h > 0 else (2 * i, 2 * i + 1, 2 * j + 1, 2 * j))
    f.append(tuple(2 * i + 1 for i in range(seg)) if h > 0 else tuple(2 * i + 1 for i in reversed(range(seg))))
    return mesh_object(name, v, f, None, parent, mat, smooth=True)


def delete_faces(ob, mat_indices):
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.material_index in mat_indices], context="FACES")
    for v in [v for v in bm.verts if not v.link_faces]:
        bm.verts.remove(v)
    bm.to_mesh(ob.data)
    bm.free()


# ------------------------------------------------------------------ board masks
def board_uv_map(pcb):
    """(x, y) in the board object's frame (metres) -> (u, v) of its UV map: an axis-aligned affine fit"""
    me = pcb.data
    uv = me.uv_layers.active.data
    xs, ys, us, vs = [], [], [], []
    for p in me.polygons:
        if p.normal.z > 0.9:
            for li, vi in zip(p.loop_indices, p.vertices):
                co = me.vertices[vi].co
                xs.append(co.x); ys.append(co.y); us.append(uv[li].uv.x); vs.append(uv[li].uv.y)
    ax, bx = np.polyfit(xs, us, 1)
    ay, by = np.polyfit(ys, vs, 1)
    res = max(np.max(np.abs(np.polyval((ax, bx), xs) - us)), np.max(np.abs(np.polyval((ay, by), ys) - vs)))
    assert res < 1e-4, f"board UV is not an axis-aligned map (residual {res})"
    return ax, bx, ay, by


def board_masks(pcb, cu_img, joints, groove_mm=0.2, seed=11):
    """From pcb2blender's rasterised bottom copper (green channel = the Gerber's net copper):
    R = copper left on the board (isolation milling: everything but a groove_mm groove round each net),
    G = the same, blurred (what shows through 1.6 mm of laminate, seen from the top),
    B = rosin flux residue round some joints (thickness 0..1).
    joints: (x, y) of the solder joints in the board object's frame (metres). Returns (image, px per mm)."""
    from PIL import Image, ImageDraw, ImageFilter
    w, h = cu_img.size
    px = np.empty(w * h * 4, np.float32)
    cu_img.pixels.foreach_get(px)
    net = px.reshape(h, w, 4)[..., 1] > 0.5                  # Blender order: bottom row first
    del px
    ax, bx, ay, by = board_uv_map(pcb)
    ppm = abs(ax) * w * MM                                   # pixels per mm
    r = groove_mm * ppm
    ri = int(math.ceil(r))
    dil = net.copy()
    for dy in range(-ri, ri + 1):
        for dx in range(-ri, ri + 1):
            if dx * dx + dy * dy > r * r or (dx == 0 and dy == 0):
                continue
            src = net[max(0, -dy):h - max(0, dy), max(0, -dx):w - max(0, dx)]
            dil[max(0, dy):h - max(0, -dy), max(0, dx):w - max(0, -dx)] |= src
    groove = dil & ~net
    copper = Image.fromarray(((~groove) * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(0.6))
    shown = copper.filter(ImageFilter.GaussianBlur(0.45 * ppm))
    # flux: irregular blobs round about a third of the joints, darker at the rim (where rosin dries)
    rng = np.random.default_rng(seed)
    flux = Image.new("L", (w, h), 0)
    d = ImageDraw.Draw(flux)
    for (x, y) in joints:
        if rng.random() > 0.45:
            continue
        cx, cy = ax * x + bx, ay * y + by
        cx, cy = cx * w, cy * h
        rad = rng.uniform(1.1, 2.6) * ppm
        k = rng.uniform(0, 2 * math.pi, 4)
        amp = rng.uniform(0.05, 0.22, 4)
        off = rng.normal(0, 0.35 * ppm, 2)
        pts = []
        for i in range(72):
            a = 2 * math.pi * i / 72
            rr = rad * (1 + sum(amp[j] * math.sin((j + 2) * a + k[j]) for j in range(4)))
            pts.append((cx + off[0] + rr * math.cos(a), cy + off[1] + rr * math.sin(a)))
        d.polygon(pts, fill=int(rng.uniform(120, 230)))
        for _ in range(rng.integers(0, 4)):                  # a few spatters
            a, dd = rng.uniform(0, 2 * math.pi), rng.uniform(1.2, 2.2) * rad
            rs = rng.uniform(0.1, 0.3) * ppm
            sx, sy = cx + dd * math.cos(a), cy + dd * math.sin(a)
            d.ellipse([sx - rs, sy - rs, sx + rs, sy + rs], fill=int(rng.uniform(90, 180)))
    soft = flux.filter(ImageFilter.GaussianBlur(0.12 * ppm))
    inner = flux.filter(ImageFilter.GaussianBlur(0.45 * ppm))
    f = np.asarray(soft, np.float32) / 255
    fi = np.asarray(inner, np.float32) / 255
    rim = np.clip((f - fi) * 2.5, 0, 1)
    fl = np.clip(0.55 * f + 0.6 * rim, 0, 1)
    rgba = np.empty((h, w, 4), np.float32)
    rgba[..., 0] = np.asarray(copper, np.float32) / 255
    rgba[..., 1] = np.asarray(shown, np.float32) / 255
    rgba[..., 2] = fl
    rgba[..., 3] = 1.0
    img = bpy.data.images.new("board_masks", w, h, alpha=False)
    img.colorspace_settings.name = "Non-Color"
    img.pixels.foreach_set(rgba.ravel())                     # (already bottom row first)
    img.file_format = "PNG"
    img.pack()
    img.filepath_raw = "//textures/board_masks.png"
    return img, ppm, rgba


def board_material(pcb, masks, fr4_hex):
    """bare FR4 (satin, slightly translucent, faint glass weave, slight colour variation), isolation-milled copper
    on the bottom (warm, lightly oxidised, scrubbed), rosin flux round some joints."""
    m = pcb.data.materials[0]
    nt = m.node_tree
    for nd in list(nt.nodes):
        nt.nodes.remove(nd)
    n = Nodes(nt)
    out = n.new("ShaderNodeOutputMaterial")
    tc = n.new("ShaderNodeTexCoord")
    p = tc.outputs["Object"]
    nz = n.new("ShaderNodeSeparateXYZ")
    n.link(tc.outputs["Normal"], nz.inputs["Vector"])
    pz = n.new("ShaderNodeSeparateXYZ")
    n.link(p, pz.inputs["Vector"])
    top = n.math("GREATER_THAN", nz.outputs["Z"], 0.5)
    bot = n.math("LESS_THAN", nz.outputs["Z"], -0.5)
    edge = n.math("SUBTRACT", 1.0, n.math("ADD", top, bot), clamp=True)
    mk = n.new("ShaderNodeTexImage")
    mk.name = mk.label = "masks"
    mk.image, mk.interpolation = masks, "Cubic"
    sep = n.new("ShaderNodeSeparateColor")
    n.link(mk.outputs["Color"], sep.inputs["Color"])
    cu, shown, flux = sep.outputs["Red"], sep.outputs["Green"], sep.outputs["Blue"]

    fr4 = n.new("ShaderNodeRGB")
    fr4.name = fr4.label = "FR4"
    fr4.outputs[0].default_value = lin4(fr4_hex)
    # colour variation across the board: broad and faint (resin and glass content vary)
    v1 = n.noise(p, 9.0, 3.0, 0.5)
    v2 = n.noise(p, 55.0, 2.0, 0.5)
    hsv = n.new("ShaderNodeHueSaturation")
    n.link(fr4.outputs[0], hsv.inputs["Color"])
    n.link(n.math("ADD", 0.5, n.math("MULTIPLY", n.math("SUBTRACT", v1, 0.5), 0.035)), hsv.inputs["Hue"])
    n.link(n.math("ADD", 1.0, n.math("MULTIPLY", n.math("SUBTRACT", v2, 0.5), 0.14)), hsv.inputs["Saturation"])
    n.link(n.math("ADD", 1.0, n.math("MULTIPLY", n.math("SUBTRACT", v1, 0.5), 0.12)), hsv.inputs["Value"])
    base = hsv.outputs["Color"]
    # glass-fibre weave (7628 style, ~0.55 mm pitch): over-under bundles, visible only close and in the light
    pitch = 0.55 * MM
    k = 2 * math.pi / pitch
    sx = n.math("SINE", n.math("MULTIPLY", pz.outputs["X"], k))
    sy = n.math("SINE", n.math("MULTIPLY", pz.outputs["Y"], k))
    over = n.math("MULTIPLY", sx, sy)                                     # -1..1: which bundle is on top
    fib = n.noise(n.vscale(p, (1.0, 1.0, 1.0)), 9000.0, 1.0, 0.6)
    weave = n.math("ADD", n.math("MULTIPLY", n.math("ABSOLUTE", over), 0.7), n.math("MULTIPLY", fib, 0.3))
    base = n.mix(n.math("MULTIPLY", n.math("SUBTRACT", weave, 0.5), 0.07), base, (1.0, 1.0, 0.92, 1.0))
    # seen from the top: over the bottom copper the laminate is the chosen colour; over a groove a touch lighter
    lightc = n.new("ShaderNodeHueSaturation")
    n.link(base, lightc.inputs["Color"])
    lightc.inputs["Saturation"].default_value, lightc.inputs["Value"].default_value = 0.85, 1.13
    top_col = n.mix(n.math("MULTIPLY", n.math("SUBTRACT", 1.0, shown), 0.55), base, lightc.outputs["Color"])
    # contact shadow: occlusion close to the parts (a few mm), on the top face
    ao = n.new("ShaderNodeAmbientOcclusion")
    ao.samples = 8
    ao.inputs["Distance"].default_value = 2.5 * MM
    ao.only_local = False
    top_col = n.mix(n.math("MULTIPLY", n.math("SUBTRACT", 1.0, ao.outputs["AO"]), 0.45), top_col, (0.0, 0.0, 0.0, 1.0))
    # edges: milled edge, rougher and a shade darker
    edge_col = n.mix(0.12, base, (0.25, 0.24, 0.16, 1.0))
    milled = n.mix(n.math("MULTIPLY", fib, 0.4), lin4(FR4_MILLED), base)
    fr4_col = n.mix(edge, n.mix(bot, top_col, milled), edge_col)
    fr4_rough = n.math("ADD", n.mixf(edge, n.mixf(bot, 0.52, 0.8), 0.72),
                       n.math("MULTIPLY", n.math("SUBTRACT", v2, 0.5), 0.12))
    fr4_rough = n.math("ADD", fr4_rough, n.math("MULTIPLY", n.math("ABSOLUTE", over), 0.06))
    # bump: the weave (very slight), the copper's 35 um step at the groove edges
    bmp_w = n.new("ShaderNodeBump")
    bmp_w.inputs["Strength"].default_value, bmp_w.inputs["Distance"].default_value = 0.25, 0.004 * MM
    n.link(weave, bmp_w.inputs["Height"])
    bmp_c = n.new("ShaderNodeBump")
    bmp_c.inputs["Strength"].default_value, bmp_c.inputs["Distance"].default_value = 1.0, 0.035 * MM
    n.link(cu, bmp_c.inputs["Height"])
    n.link(bmp_w.outputs["Normal"], bmp_c.inputs["Normal"])
    fr4b = n.new("ShaderNodeBsdfPrincipled")
    fr4b.subsurface_method = "RANDOM_WALK"
    n.link(fr4_col, fr4b.inputs["Base Color"])
    n.link(fr4_rough, fr4b.inputs["Roughness"])
    fr4b.inputs["Specular IOR Level"].default_value = 0.36
    fr4b.inputs["Subsurface Weight"].default_value = 0.22
    fr4b.inputs["Subsurface Radius"].default_value = (1.0, 0.9, 0.45)
    fr4b.inputs["Subsurface Scale"].default_value = 0.5 * MM
    n.link(bmp_c.outputs["Normal"], fr4b.inputs["Normal"])

    # copper: warm, oxidised in soft patches, a faint violet-brown tarnish, scrubbed (fine straight scratches)
    c1 = n.noise(p, 40.0, 4.0, 0.6, distortion=0.4)
    c2 = n.noise(p, 260.0, 3.0, 0.55)
    ox = n.ramp(c1, 0.42, 0.72)
    cu_col = n.mix(n.math("MULTIPLY", ox, 0.45), lin4(COPPER), lin4(COPPER_OX))
    cu_col = n.mix(n.math("MULTIPLY", n.ramp(c2, 0.55, 0.8), 0.35), cu_col, lin4(COPPER_TARNISH))
    q = n.N.new("ShaderNodeVectorMath"); q.operation = "MULTIPLY"
    n.link(n.rot(p, n.math("MULTIPLY", n.noise(p, 6.0, 0.0), 2.0)), q.inputs[0])
    q.inputs[1].default_value = (1.0, 45.0, 1.0)
    scr = n.ramp(n.noise(q.outputs[0], 4200.0, 1.0, 0.5), 0.6, 0.67)
    cu_rough = n.math("ADD", n.math("ADD", 0.33, n.math("MULTIPLY", ox, 0.17)), n.math("MULTIPLY", scr, 0.12))
    fl = n.math("MULTIPLY", flux, bot)                                    # flux only on the copper side
    cu_col = n.mix(n.math("MULTIPLY", fl, 0.7), cu_col, n.mix(0.45, cu_col, lin4("#7a4c12")))
    cub = n.new("ShaderNodeBsdfPrincipled")
    n.link(cu_col, cub.inputs["Base Color"])
    cub.inputs["Metallic"].default_value = 1.0
    n.link(cu_rough, cub.inputs["Roughness"])
    n.link(bmp_c.outputs["Normal"], cub.inputs["Normal"])
    for b_ in (cub, fr4b):                                                # rosin: an amber glossy film
        n.link(n.math("MULTIPLY", fl, 2.0, clamp=True), b_.inputs["Coat Weight"])
        b_.inputs["Coat Roughness"].default_value = 0.06
        b_.inputs["Coat Tint"].default_value = lin4(FLUX)
        b_.inputs["Coat IOR"].default_value = 1.55
    mixs = n.new("ShaderNodeMixShader")
    n.link(n.math("MULTIPLY", cu, n.math("MAXIMUM", bot, n.math("MULTIPLY", edge, n.math(
        "LESS_THAN", pz.outputs["Z"], -0.765 * MM)))), mixs.inputs["Fac"])  # copper: bottom, and its 35 um on the edge
    n.link(fr4b.outputs["BSDF"], mixs.inputs[1])
    n.link(cub.outputs["BSDF"], mixs.inputs[2])
    n.link(mixs.outputs["Shader"], out.inputs["Surface"])
    m["look"] = f"bare FR4 {fr4_hex}, isolation-milled copper {COPPER}"
    return m
