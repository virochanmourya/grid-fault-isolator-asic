"""A minimal STEP (ISO 10303-21, AP214) writer for coloured solids: planar polyhedra (boxes, prisms) and true
cylinders. Enough for the 3D models of this board (banded resistors, the fuse holder, the module blocks) that the
KiCad library does not have. Units: mm; axes: KiCad 3D model frame (x right, y away from the viewer = up in the
top view, z up out of the board).

    s = Step("R_MF_150k")
    s.cylinder((0, 0, 1.25), (1, 0, 0), 1.25, 6.3, (0.2, 0.4, 0.8))
    s.box((0, 0, 0), (1, 1, 1), (0.1, 0.1, 0.1))
    s.write("out.step")
"""
import math


def _n(v):
    l = math.sqrt(sum(c * c for c in v))
    return tuple(c / l for c in v)


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def _sub(a, b):
    return tuple(x - y for x, y in zip(a, b))


def _add(a, b):
    return tuple(x + y for x, y in zip(a, b))


def _mul(a, k):
    return tuple(x * k for x in a)


def _f(x):
    s = f"{x:.6f}".rstrip("0")
    return s + "0" if s.endswith(".") else s


class Step:
    def __init__(self, name):
        self.name = name
        self.ents = []
        self.solids = []            # (solid id, colour)

    def add(self, s):
        self.ents.append(s)
        return len(self.ents)

    # --- geometry helpers
    def pt(self, p):
        return self.add(f"CARTESIAN_POINT('',({','.join(_f(c) for c in p)}))")

    def dir(self, d):
        return self.add(f"DIRECTION('',({','.join(_f(c) for c in _n(d))}))")

    def axis2(self, p, z, x):
        return self.add(f"AXIS2_PLACEMENT_3D('',#{self.pt(p)},#{self.dir(z)},#{self.dir(x)})")

    def _line_edge(self, va, vb, pa, pb):
        d = _sub(pb, pa)
        ln = math.sqrt(sum(c * c for c in d))
        vec = self.add(f"VECTOR('',#{self.dir(d)},{_f(ln)})")
        line = self.add(f"LINE('',#{self.pt(pa)},#{vec})")
        return self.add(f"EDGE_CURVE('',#{va},#{vb},#{line},.T.)")

    def _solid(self, faces, colour):
        shell = self.add(f"CLOSED_SHELL('',({','.join(f'#{f}' for f in faces)}))")
        solid = self.add(f"MANIFOLD_SOLID_BREP('{self.name}',#{shell})")
        self.solids.append((solid, colour))
        return solid

    # --- primitives
    def polyhedron(self, verts, faces, colour):
        """verts: list of (x, y, z); faces: lists of vertex indices, counter-clockwise seen from outside."""
        vp = [self.add(f"VERTEX_POINT('',#{self.pt(v)})") for v in verts]
        edges = {}
        out = []
        for f in faces:
            oes = []
            for i in range(len(f)):
                a, b = f[i], f[(i + 1) % len(f)]
                if (b, a) in edges:
                    oes.append(self.add(f"ORIENTED_EDGE('',*,*,#{edges[(b, a)]},.F.)"))
                else:
                    e = self._line_edge(vp[a], vp[b], verts[a], verts[b])
                    edges[(a, b)] = e
                    oes.append(self.add(f"ORIENTED_EDGE('',*,*,#{e},.T.)"))
            loop = self.add(f"EDGE_LOOP('',({','.join(f'#{o}' for o in oes)}))")
            bound = self.add(f"FACE_OUTER_BOUND('',#{loop},.T.)")
            p0, p1, p2 = verts[f[0]], verts[f[1]], verts[f[2]]
            nrm = _cross(_sub(p1, p0), _sub(p2, p0))
            # robust normal for non-convex / collinear starts: Newell's method
            nx = ny = nz = 0.0
            for i in range(len(f)):
                c, d = verts[f[i]], verts[f[(i + 1) % len(f)]]
                nx += (c[1] - d[1]) * (c[2] + d[2]); ny += (c[2] - d[2]) * (c[0] + d[0]); nz += (c[0] - d[0]) * (c[1] + d[1])
            nrm = (nx, ny, nz)
            xd = _sub(p1, p0)
            xd = _sub(xd, _mul(_n(nrm), sum(a * b for a, b in zip(xd, _n(nrm)))))
            plane = self.add(f"PLANE('',#{self.axis2(p0, nrm, xd)})")
            out.append(self.add(f"ADVANCED_FACE('',(#{bound}),#{plane},.T.)"))
        return self._solid(out, colour)

    def box(self, lo, hi, colour):
        x0, y0, z0 = lo; x1, y1, z1 = hi
        v = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
        f = [[0, 3, 2, 1], [4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]]
        return self.polyhedron(v, f, colour)

    def prism(self, poly, z0, z1, colour):
        """Extrude a 2-D polygon (x, y), counter-clockwise, from z0 to z1."""
        n = len(poly)
        v = [(x, y, z0) for x, y in poly] + [(x, y, z1) for x, y in poly]
        f = [list(range(n - 1, -1, -1)), list(range(n, 2 * n))]
        f += [[i, (i + 1) % n, n + (i + 1) % n, n + i] for i in range(n)]
        return self.polyhedron(v, f, colour)

    def oriented_box(self, centre, ax, ay, size, colour):
        """Box of size (sx, sy, sz) along the unit axes ax, ay and ax x ay, centred at centre."""
        az = _cross(ax, ay)
        sx, sy, sz = (s / 2 for s in size)
        v = []
        for k in (-1, 1):
            for j, i in ((-1, -1), (-1, 1), (1, 1), (1, -1)):
                v.append(_add(_add(_add(centre, _mul(ax, i * sx)), _mul(ay, j * sy)), _mul(az, k * sz)))
        f = [[0, 3, 2, 1], [4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]]
        return self.polyhedron(v, f, colour)

    def cylinder(self, base, axis, r, length, colour):
        """A true (analytic) cylinder: base centre, axis direction, radius, length."""
        z = _n(axis)
        x = _n(_cross(z, (0, 0, 1)) if abs(z[2]) < 0.9 else _cross(z, (1, 0, 0)))
        top = _add(base, _mul(z, length))
        pa, pb = _add(base, _mul(x, r)), _add(top, _mul(x, r))
        va = self.add(f"VERTEX_POINT('',#{self.pt(pa)})")
        vb = self.add(f"VERTEX_POINT('',#{self.pt(pb)})")
        ca = self.add(f"CIRCLE('',#{self.axis2(base, z, x)},{_f(r)})")
        cb = self.add(f"CIRCLE('',#{self.axis2(top, z, x)},{_f(r)})")
        ea = self.add(f"EDGE_CURVE('',#{va},#{va},#{ca},.T.)")
        eb = self.add(f"EDGE_CURVE('',#{vb},#{vb},#{cb},.T.)")
        seam = self._line_edge(va, vb, pa, pb)
        # bottom cap (normal -z): circle traversed clockwise seen from outside
        lb = self.add(f"EDGE_LOOP('',(#{self.add(f'ORIENTED_EDGE({chr(39)}{chr(39)},*,*,#{ea},.F.)')}))")
        fb = self.add(f"ADVANCED_FACE('',(#{self.add(f'FACE_OUTER_BOUND({chr(39)}{chr(39)},#{lb},.T.)')}),"
                      f"#{self.add(f'PLANE({chr(39)}{chr(39)},#{self.axis2(base, z, x)})')},.F.)")
        lt = self.add(f"EDGE_LOOP('',(#{self.add(f'ORIENTED_EDGE({chr(39)}{chr(39)},*,*,#{eb},.T.)')}))")
        ft = self.add(f"ADVANCED_FACE('',(#{self.add(f'FACE_OUTER_BOUND({chr(39)}{chr(39)},#{lt},.T.)')}),"
                      f"#{self.add(f'PLANE({chr(39)}{chr(39)},#{self.axis2(top, z, x)})')},.T.)")
        # side: circle a, seam up, circle b backwards, seam down
        o1 = self.add(f"ORIENTED_EDGE('',*,*,#{ea},.T.)")
        o2 = self.add(f"ORIENTED_EDGE('',*,*,#{seam},.T.)")
        o3 = self.add(f"ORIENTED_EDGE('',*,*,#{eb},.F.)")
        o4 = self.add(f"ORIENTED_EDGE('',*,*,#{seam},.F.)")
        ls = self.add(f"EDGE_LOOP('',(#{o1},#{o2},#{o3},#{o4}))")
        surf = self.add(f"CYLINDRICAL_SURFACE('',#{self.axis2(base, z, x)},{_f(r)})")
        fs = self.add(f"ADVANCED_FACE('',(#{self.add(f'FACE_OUTER_BOUND({chr(39)}{chr(39)},#{ls},.T.)')}),#{surf},.T.)")
        return self._solid([fb, ft, fs], colour)

    def write(self, path):
        a = self.add
        uctx = a("( GEOMETRIC_REPRESENTATION_CONTEXT(3) GLOBAL_UNCERTAINTY_ASSIGNED_CONTEXT((#UNC)) "
                 "GLOBAL_UNIT_ASSIGNED_CONTEXT((#LEN,#ANG,#SOL)) REPRESENTATION_CONTEXT('Context3D','3D') )")
        ln = a("( LENGTH_UNIT() NAMED_UNIT(*) SI_UNIT(.MILLI.,.METRE.) )")
        ang = a("( NAMED_UNIT(*) PLANE_ANGLE_UNIT() SI_UNIT($,.RADIAN.) )")
        sol = a("( NAMED_UNIT(*) SI_UNIT($,.STERADIAN.) SOLID_ANGLE_UNIT() )")
        unc = a(f"UNCERTAINTY_MEASURE_WITH_UNIT(LENGTH_MEASURE(1.E-07),#{ln},'distance_accuracy_value','confusion accuracy')")
        self.ents[uctx - 1] = (self.ents[uctx - 1].replace("#UNC", f"#{unc}").replace("#LEN", f"#{ln}")
                               .replace("#ANG", f"#{ang}").replace("#SOL", f"#{sol}"))
        origin = self.axis2((0, 0, 0), (0, 0, 1), (1, 0, 0))
        rep = a(f"ADVANCED_BREP_SHAPE_REPRESENTATION('{self.name}',({','.join(f'#{s}' for s, _ in self.solids)},#{origin}),#{uctx})")
        actx = a("APPLICATION_CONTEXT('core data for automotive mechanical design processes')")
        a(f"APPLICATION_PROTOCOL_DEFINITION('international standard','automotive_design',2000,#{actx})")
        pctx = a(f"PRODUCT_CONTEXT('',#{actx},'mechanical')")
        prod = a(f"PRODUCT('{self.name}','{self.name}','',(#{pctx}))")
        pdf = a(f"PRODUCT_DEFINITION_FORMATION('','',#{prod})")
        pdc = a(f"PRODUCT_DEFINITION_CONTEXT('part definition',#{actx},'design')")
        pd = a(f"PRODUCT_DEFINITION('design','',#{pdf},#{pdc})")
        pds = a(f"PRODUCT_DEFINITION_SHAPE('','',#{pd})")
        a(f"SHAPE_DEFINITION_REPRESENTATION(#{pds},#{rep})")
        prpc = a(f"PRODUCT_RELATED_PRODUCT_CATEGORY('part',$,(#{prod}))")
        styled = []
        cache = {}
        for sid, col in self.solids:
            if col not in cache:
                c = a(f"COLOUR_RGB('',{_f(col[0])},{_f(col[1])},{_f(col[2])})")
                fac = a(f"FILL_AREA_STYLE_COLOUR('',#{c})")
                fa = a(f"FILL_AREA_STYLE('',(#{fac}))")
                ssfa = a(f"SURFACE_STYLE_FILL_AREA(#{fa})")
                sss = a(f"SURFACE_SIDE_STYLE('',(#{ssfa}))")
                ssu = a(f"SURFACE_STYLE_USAGE(.BOTH.,#{sss})")
                cache[col] = a(f"PRESENTATION_STYLE_ASSIGNMENT((#{ssu}))")
            styled.append(a(f"STYLED_ITEM('color',(#{cache[col]}),#{sid})"))
        a(f"MECHANICAL_DESIGN_GEOMETRIC_PRESENTATION_REPRESENTATION('',({','.join(f'#{s}' for s in styled)}),#{uctx})")
        del prpc
        hdr = ("ISO-10303-21;\nHEADER;\nFILE_DESCRIPTION(('generated 3D model'),'2;1');\n"
               f"FILE_NAME('{self.name}.step','2026-12-10T00:00:00',(''),(''),'pcb3d step_writer.py','pcb3d','');\n"
               "FILE_SCHEMA(('AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }'));\nENDSEC;\nDATA;\n")
        with open(path, "w") as f:
            f.write(hdr)
            for i, e in enumerate(self.ents, 1):
                f.write(f"#{i}={e};\n")
            f.write("ENDSEC;\nEND-ISO-10303-21;\n")
