"""Shrink the GLB that kicad-cli writes (one glTF primitive per CAD face: megabytes of JSON) without changing what it
shows: bake the node transforms, merge the primitives by material (chunks of < 65536 vertices, 16-bit indices),
drop duplicate vertices, and quantize (KHR_mesh_quantization: positions 16-bit, normals 8-bit). The scene keeps
KiCad's frame and units (metres; x = board x, y = up, z = board y), so hotspot positions need no conversion.

    python3 glb_pack.py IN.glb OUT.glb            packed GLB
    python3 glb_pack.py IN.glb - --stl OUT.stl    binary STL (mm, z up) of the same mesh
"""
import json, struct, sys
import numpy as np

CT = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
NC = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def read(path):
    d = open(path, "rb").read()
    jl = struct.unpack("<I", d[12:16])[0]
    j = json.loads(d[20:20 + jl])
    o = 20 + jl
    bl = struct.unpack("<I", d[o:o + 4])[0]
    return j, d[o + 8:o + 8 + bl]


def accessor(j, b, i):
    a = j["accessors"][i]; v = j["bufferViews"][a["bufferView"]]
    n, c = a["count"], NC[a["type"]]
    dt = np.dtype(CT[a["componentType"]])
    off = v.get("byteOffset", 0) + a.get("byteOffset", 0)
    stride = v.get("byteStride", 0) or dt.itemsize * c
    if stride == dt.itemsize * c:
        return np.frombuffer(b, dt, n * c, off).reshape(n, c) if c > 1 else np.frombuffer(b, dt, n, off)
    raw = np.frombuffer(b, np.uint8, stride * (n - 1) + dt.itemsize * c, off)
    return np.stack([np.frombuffer(raw[k * stride:k * stride + dt.itemsize * c].tobytes(), dt) for k in range(n)])


def node_matrix(n):
    if "matrix" in n: return np.array(n["matrix"], float).reshape(4, 4).T
    t = np.eye(4)
    if "translation" in n: t[:3, 3] = n["translation"]
    r = np.eye(4)
    if "rotation" in n:
        x, y, z, w = n["rotation"]
        r[:3, :3] = [[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]]
    s = np.eye(4)
    if "scale" in n: s[0, 0], s[1, 1], s[2, 2] = n["scale"]
    return t @ r @ s


# Board-level meshes (direct children of the scene root, not footprint models) take the colours of the renders: kicad-cli
# writes the board body black and the pads grey. FR4 #C9B98A, bare copper; the silkscreen keeps its stackup colour.
FR4 = {"name": "board FR4", "pbrMetallicRoughness": {"baseColorFactor": [0.584, 0.485, 0.254, 1.0], "metallicFactor": 0.0,
                                                     "roughnessFactor": 0.75}, "doubleSided": True}
COPPER = {"name": "copper", "pbrMetallicRoughness": {"baseColorFactor": [0.80, 0.38, 0.17, 1.0], "metallicFactor": 0.9,
                                                     "roughnessFactor": 0.35}, "doubleSided": True}


def pbr(mat):
    """kicad-cli leaves metallicFactor out of the part materials, and glTF then means fully metallic: plastics, resistor
    bodies and bands would look like tinted metal. Silver and gold colours (leads, pins, clips, tabs) stay metal; the
    rest is plastic."""
    m = json.loads(json.dumps(mat))
    c = m.setdefault("pbrMetallicRoughness", {})
    if "metallicFactor" in c: return m
    r, g, b = c.get("baseColorFactor", [1, 1, 1, 1])[:3]
    hi, lo = max(r, g, b), min(r, g, b)
    sat = (hi - lo) / hi if hi else 0
    silver = sat < 0.12 and hi > 0.4
    gold = r > 0.6 and 0.4 < g < 0.8 and b < 0.35 and g / r > 0.6
    c["metallicFactor"], c["roughnessFactor"] = (0.85, 0.35) if silver or gold else (0.0, 0.55)
    return m


def board_material(mat):
    c = mat["pbrMetallicRoughness"]
    if c.get("metallicFactor", 1.0) >= 0.99: return "copper"                # tracks, pads and hole walls
    if c["baseColorFactor"][:3] == [0.0, 0.0, 0.0]: return "fr4"            # the board body
    return None


def gather(j, b):
    """material key -> list of (positions, normals, triangle indices) in world space"""
    out = {}
    roots = set(j["scenes"][j.get("scene", 0)]["nodes"])
    top = {c for r in roots for c in j["nodes"][r].get("children", [])}

    def walk(i, m):
        n = j["nodes"][i]; w = m @ node_matrix(n)
        if "mesh" in n:
            for p in j["meshes"][n["mesh"]]["primitives"]:
                if p.get("mode", 4) != 4: continue
                pos = accessor(j, b, p["attributes"]["POSITION"]).astype(float)
                nor = accessor(j, b, p["attributes"]["NORMAL"]).astype(float) if "NORMAL" in p["attributes"] else np.zeros_like(pos)
                idx = accessor(j, b, p["indices"]).astype(np.int64) if "indices" in p else np.arange(len(pos))
                pos = pos @ w[:3, :3].T + w[:3, 3]
                nm = np.linalg.inv(w[:3, :3]).T
                nor = nor @ nm.T
                ln = np.linalg.norm(nor, axis=1, keepdims=True); ln[ln == 0] = 1
                key = p.get("material", -1)
                if i in top and "mesh" in n:
                    key = board_material(j["materials"][key]) or key
                out.setdefault(key, []).append((pos, nor / ln, idx.reshape(-1, 3)))
        for c in n.get("children", []): walk(c, w)

    for r in j["scenes"][j.get("scene", 0)]["nodes"]: walk(r, np.eye(4))
    return out


def pack(src, dst, stl=None, stl_skip=()):
    j, b = read(src)
    groups = gather(j, b)
    allpos = np.concatenate([p for g in groups.values() for p, _, _ in g])
    lo, hi = allpos.min(0), allpos.max(0)
    ext = np.maximum(hi - lo, 1e-9)
    bins, views, accs, prims = [], [], [], []
    off = 0

    def add(data, target=None):
        nonlocal off
        raw = data.tobytes()
        pad = (-len(raw)) % 4
        bins.append(raw + b"\0" * pad)
        v = {"buffer": 0, "byteOffset": off, "byteLength": len(raw)}
        if target: v["target"] = target
        views.append(v); off += len(raw) + pad
        return len(views) - 1

    stl_tris = []
    mats = [pbr(m) for m in j["materials"]]
    extra = {"fr4": FR4, "copper": COPPER}
    keymap = {}
    for k in groups:
        if isinstance(k, str): mats.append(extra[k]); keymap[k] = len(mats) - 1
        else: keymap[k] = k
    for mat, parts in sorted(groups.items(), key=lambda kv: keymap[kv[0]]):
        pos = np.concatenate([p for p, _, _ in parts])
        nor = np.concatenate([n for _, n, _ in parts])
        base = np.cumsum([0] + [len(p) for p, _, _ in parts[:-1]])
        tri = np.concatenate([t + o for (_, _, t), o in zip(parts, base)])
        mat = keymap[mat]
        if stl is not None and mats[mat].get("name") not in stl_skip:
            stl_tris.append(pos[tri])
        q = np.round((pos - lo) / ext * 65535).astype(np.uint16)
        qn = np.round(np.clip(nor, -1, 1) * 127).astype(np.int8)
        key = np.concatenate([q.view(np.uint8).reshape(len(q), -1), qn.view(np.uint8).reshape(len(qn), -1)], 1)
        uniq, first, inv = np.unique(key, axis=0, return_index=True, return_inverse=True)
        inv = inv.reshape(-1)
        q, qn, tri = q[first], qn[first], inv[tri]
        # split into chunks of < 65536 vertices
        done = np.zeros(len(tri), bool)
        start = 0
        while start < len(tri):
            used = {}
            k = start
            while k < len(tri):
                new = [v for v in tri[k] if v not in used]
                if len(used) + len(new) > 65535: break
                for v in new: used[v] = len(used)
                k += 1
            verts = np.array(list(used.keys()))
            remap = np.vectorize(used.get)(tri[start:k]).astype(np.uint16)
            qp = np.zeros((len(verts), 4), np.uint16); qp[:, :3] = q[verts]
            nn = np.zeros((len(verts), 4), np.int8); nn[:, :3] = qn[verts]
            vp = add(qp, 34962); views[vp]["byteStride"] = 8
            vn = add(nn, 34962); views[vn]["byteStride"] = 4
            vi = add(remap.reshape(-1), 34963)
            accs.append({"bufferView": vp, "componentType": 5123, "normalized": True, "count": len(verts), "type": "VEC3",
                         "min": qp[:, :3].min(0).tolist(), "max": qp[:, :3].max(0).tolist()})
            accs.append({"bufferView": vn, "componentType": 5120, "normalized": True, "count": len(verts), "type": "VEC3"})
            accs.append({"bufferView": vi, "componentType": 5123, "count": remap.size, "type": "SCALAR"})
            prims.append({"attributes": {"POSITION": len(accs) - 3, "NORMAL": len(accs) - 2}, "indices": len(accs) - 1,
                          "material": mat})
            start = k
    out = {"asset": {"version": "2.0", "generator": "kicad-cli + glb_pack.py"},
           "extensionsUsed": ["KHR_mesh_quantization"], "extensionsRequired": ["KHR_mesh_quantization"],
           "scene": 0, "scenes": [{"nodes": [0]}],
           "nodes": [{"name": "pcb", "mesh": 0, "translation": lo.tolist(), "scale": ext.tolist()}],
           "meshes": [{"name": "pcb", "primitives": prims}], "materials": mats,
           "accessors": accs, "bufferViews": views, "buffers": [{"byteLength": off}]}
    js = json.dumps(out, separators=(",", ":")).encode()
    js += b" " * ((-len(js)) % 4)
    blob = b"".join(bins)
    total = 12 + 8 + len(js) + 8 + len(blob)
    with open(dst, "wb") if dst else open("/dev/null", "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, total))
        f.write(struct.pack("<II", len(js), 0x4E4F534A)); f.write(js)
        f.write(struct.pack("<II", len(blob), 0x004E4942)); f.write(blob)
    if stl is not None:
        t = np.concatenate(stl_tris) * 1000.0                    # mm
        t = t[:, :, [0, 2, 1]] * np.array([1, -1, 1])           # back to z up, y = -board y (right-handed)
        n = np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0])
        ln = np.linalg.norm(n, axis=1, keepdims=True); ln[ln == 0] = 1
        rec = np.zeros(len(t), dtype=[("n", "<f4", 3), ("v", "<f4", (3, 3)), ("a", "<u2")])
        rec["n"] = n / ln; rec["v"] = t
        with open(stl, "wb") as f:
            f.write(b"metering PCB (board A), 3D model from the design files".ljust(80, b" "))
            f.write(struct.pack("<I", len(t))); f.write(rec.tobytes())
    return len(prims), len(accs)


if __name__ == "__main__":
    a = sys.argv[1:]
    stl = a[a.index("--stl") + 1] if "--stl" in a else None
    skip = [a[i + 1] for i, x in enumerate(a) if x == "--stl-skip"]
    print(pack(a[0], None if a[1] == "-" else a[1], stl, skip))


def bboxes(path):
    """World-space bounding box (metres, glTF frame) of every named node's meshes: {name: (min xyz, max xyz)}."""
    j, b = read(path)
    out = {}

    def walk(i, m, name):
        n = j["nodes"][i]; w = m @ node_matrix(n)
        nm = n.get("name") if n.get("name") and not n["name"].startswith("=>") else name
        if "mesh" in n:
            for p in j["meshes"][n["mesh"]]["primitives"]:
                a = j["accessors"][p["attributes"]["POSITION"]]
                c = np.array([[x, y, z] for x in (a["min"][0], a["max"][0]) for y in (a["min"][1], a["max"][1])
                              for z in (a["min"][2], a["max"][2])], float) @ w[:3, :3].T + w[:3, 3]
                lo, hi = out.get(nm, (np.full(3, 1e9), np.full(3, -1e9)))
                out[nm] = (np.minimum(lo, c.min(0)), np.maximum(hi, c.max(0)))
        for ch in n.get("children", []): walk(ch, w, nm)

    for r in j["scenes"][j.get("scene", 0)]["nodes"]: walk(r, np.eye(4), None)
    return out
