# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/area.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`Area`: a path's subpaths filled together under a FillRule, triangulated once, hit-tested.

Deviation: Arc sharing, the `Contours` enum (Empty / SameAsVerts / Flat) and the lazy nested
cache collapse to one flat CSR layout (`pts` + `ends`); `shares`, `ptr_id`, `retained_bytes` are
not ported (no reference counting). All results are identical.
"""
from std.math import isfinite
from rune_shape.stroke_core import FillRule, Tri, fmin32, fmax32
from rune_shape.stroke_planar import is_filled, winding_number
from rune_shape.stroke_triangulate import triangulate, triangulate_compound
from rune_shape.shape_gradient import rounded_rect_points, rotate_point, F2, F4, InlineArrayF6
from std.math import sin, cos
from rune_shape.path import Path

comptime P2 = SIMD[DType.float64, 2]


def contour_bounds(pts: List[F2]) -> Optional[F4]:
    var have = False
    var b = F4(0.0, 0.0, 0.0, 0.0)
    for i in range(len(pts)):
        var p = pts[i]
        if not (isfinite(p[0]) and isfinite(p[1])):
            continue
        if not have:
            b = F4(p[0], p[1], p[0], p[1])
            have = True
        else:
            b = F4(fmin32(b[0], p[0]), fmin32(b[1], p[1]), fmax32(b[2], p[0]), fmax32(b[3], p[1]))
    if have:
        return Optional[F4](b)
    return None


struct Area(Copyable):
    var pts: List[F2]
    var ends: List[Int]
    var rule: FillRule
    var has_bounds: Bool
    var bounds_v: F4
    var verts: List[F2]
    var tris: List[Tri]
    var has_rect: Bool
    var rect: F4
    var radii: F4

    def __init__(out self, rule: FillRule):
        self.pts = List[F2]()
        self.ends = List[Int]()
        self.rule = rule
        self.has_bounds = False
        self.bounds_v = F4(0.0, 0.0, 0.0, 0.0)
        self.verts = List[F2]()
        self.tris = List[Tri]()
        self.has_rect = False
        self.rect = F4(0.0, 0.0, 0.0, 0.0)
        self.radii = F4(0.0, 0.0, 0.0, 0.0)

    @staticmethod
    def empty(rule: FillRule) -> Area:
        return Area(rule)

    @staticmethod
    def from_contours(contours: List[List[F2]], rule: FillRule) -> Area:
        """`contours` are the subpaths with >= 3 points (callers filter, like `Area::new`)."""
        var a = Area(rule)
        if len(contours) == 0:
            return a^
        var m = triangulate_compound(contours, rule)
        for i in range(len(contours)):
            for j in range(len(contours[i])):
                a.pts.append(contours[i][j])
            a.ends.append(len(a.pts))
        var b = contour_bounds(a.pts)
        if b:
            a.has_bounds = True
            a.bounds_v = b.value()
        a.verts = m.verts.copy()
        a.tris = m.tris.copy()
        return a^

    @staticmethod
    def new(path: Path, rule: FillRule) -> Area:
        """Subpaths of fewer than three points add nothing."""
        var cs = List[List[F2]]()
        for i in range(len(path.subpaths)):
            if len(path.subpaths[i].points) >= 3:
                cs.append(path.subpaths[i].points.copy())
        return Area.from_contours(cs, rule)

    @staticmethod
    def from_rounded_rect_points(rect: F4, radii: F4, var pts: List[F2], rule: FillRule) -> Area:
        var x = rect[0]
        var y = rect[1]
        var w = rect[2]
        var h = rect[3]
        if not (
            w > 0.0 and h > 0.0 and isfinite(x) and isfinite(y) and isfinite(w) and isfinite(h)
            and isfinite(x + w) and isfinite(y + h)
        ) or len(pts) < 3:
            return Area(rule)
        var clean = F4(0.0, 0.0, 0.0, 0.0)
        for i in range(4):
            clean[i] = fmax32(radii[i], 0.0) if isfinite(radii[i]) else Float32(0.0)
        var tris = triangulate(pts)
        if len(tris) == 0:
            return Area(rule)
        var a = Area(rule)
        var b = contour_bounds(pts)
        if b:
            a.has_bounds = True
            a.bounds_v = b.value()
        for i in range(len(pts)):
            a.pts.append(pts[i])
        a.ends.append(len(pts))
        a.verts = pts^
        a.tris = tris^
        a.has_rect = True
        a.rect = rect
        a.radii = clean
        return a^

    @staticmethod
    def from_rounded_rect(rect: F4, radii: F4, rule: FillRule) -> Area:
        var x = rect[0]
        var y = rect[1]
        var w = rect[2]
        var h = rect[3]
        if not (
            w > 0.0 and h > 0.0 and isfinite(x) and isfinite(y) and isfinite(w) and isfinite(h)
            and isfinite(x + w) and isfinite(y + h)
        ):
            return Area(rule)
        var clean = F4(0.0, 0.0, 0.0, 0.0)
        for i in range(4):
            clean[i] = fmax32(radii[i], 0.0) if isfinite(radii[i]) else Float32(0.0)
        var pts = rounded_rect_points(rect, clean)
        return Area.from_rounded_rect_points(rect, clean, pts^, rule)

    def is_empty(self) -> Bool:
        return len(self.tris) == 0

    def retained_bytes(self) -> Int:
        """Owned bytes of the point, range, vertex and triangle buffers (capacity times element size)."""
        return (
            self.pts.capacity() * 8 + self.ends.capacity() * 8 + self.verts.capacity() * 8
            + self.tris.capacity() * 12
        )

    def contour_count(self) -> Int:
        return len(self.ends)

    def contour(self, index: Int) -> List[F2]:
        var start = 0 if index == 0 else self.ends[index - 1]
        var out = List[F2]()
        for i in range(start, self.ends[index]):
            out.append(self.pts[i])
        return out^

    def vertex_count(self) -> Int:
        return max(len(self.pts), len(self.verts))

    def contains(self, p: F2) -> Bool:
        if not self.has_bounds:
            return False
        var b = self.bounds_v
        if not (p[0] >= b[0] and p[0] <= b[2] and p[1] >= b[1] and p[1] <= b[3]):
            return False
        var q = P2(Float64(p[0]), Float64(p[1]))
        var wn = 0
        var start = 0
        for ci in range(len(self.ends)):
            var poly = List[P2]()
            for i in range(start, self.ends[ci]):
                var pt = self.pts[i]
                if isfinite(pt[0]) and isfinite(pt[1]):
                    poly.append(P2(Float64(pt[0]), Float64(pt[1])))
            wn += winding_number(poly, 0, len(poly), q)
            start = self.ends[ci]
        return is_filled(wn, self.rule)

    def rotated(self, radians: Float32, pivot: F2) -> Area:
        if self.is_empty() or not isfinite(radians) or abs(radians) <= 1e-6 or not isfinite(pivot[0]) or not isfinite(pivot[1]):
            return self.copy()
        var s = sin(radians)
        var c = cos(radians)
        var a = Area(self.rule)
        for i in range(len(self.verts)):
            a.verts.append(rotate_point(self.verts[i], pivot, s, c))
        for i in range(len(self.pts)):
            a.pts.append(rotate_point(self.pts[i], pivot, s, c))
        a.ends = self.ends.copy()
        var b = contour_bounds(a.pts)
        if b:
            a.has_bounds = True
            a.bounds_v = b.value()
        a.tris = self.tris.copy()
        return a^

    def transformed(self, affine: InlineArrayF6) -> Area:
        if self.is_empty():
            return self.copy()
        for i in range(6):
            if not isfinite(affine.v[i]):
                return Area(self.rule)
        var a = affine.v[0]
        var b = affine.v[1]
        var c = affine.v[2]
        var d = affine.v[3]
        var tx = affine.v[4]
        var ty = affine.v[5]
        if (
            abs(a - 1.0) <= 1e-6 and abs(b) <= 1e-6 and abs(c) <= 1e-6 and abs(d - 1.0) <= 1e-6
            and abs(tx) <= 1e-6 and abs(ty) <= 1e-6
        ):
            return self.copy()
        var det = a * d - b * c
        if not isfinite(det) or abs(det) <= 1e-12:
            return Area(self.rule)
        var out = Area(self.rule)
        for i in range(len(self.verts)):
            var p = self.verts[i]
            out.verts.append(F2(a * p[0] + c * p[1] + tx, b * p[0] + d * p[1] + ty))
        for i in range(len(self.pts)):
            var p = self.pts[i]
            out.pts.append(F2(a * p[0] + c * p[1] + tx, b * p[0] + d * p[1] + ty))
        out.ends = self.ends.copy()
        var bb = contour_bounds(out.pts)
        if bb:
            out.has_bounds = True
            out.bounds_v = bb.value()
        if det < 0.0:
            for i in range(len(self.tris)):
                var t = self.tris[i]
                var aa = t.mask
                var flipped = (aa & 0b010) | ((aa & 0b001) << 2) | ((aa & 0b100) >> 2)
                out.tris.append(Tri(t.a, t.c, t.b, flipped))
        else:
            out.tris = self.tris.copy()
        return out^

    def __eq__(self, o: Area) -> Bool:
        if self.rule != o.rule or len(self.ends) != len(o.ends):
            return False
        for i in range(len(self.ends)):
            var x = self.contour(i)
            var y = o.contour(i)
            if len(x) != len(y):
                return False
            for j in range(len(x)):
                if x[j][0] != y[j][0] or x[j][1] != y[j][1]:
                    return False
        return True
