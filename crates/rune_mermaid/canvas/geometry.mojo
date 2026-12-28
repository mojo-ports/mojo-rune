# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/canvas/geometry.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Geometry primitives for canvas shapes: Bezier, polygons, arcs, arrowheads, smooth curves.

Deviations: points are `Point` (SIMD[float32, 2]); Rust `Vec<[f32; 2]>` is `List[Point]`;
`f32::to_radians` is `deg * (pi / 180)` in f32, as in Rust. `rounded_rect` uses `max`/`min`
on finite inputs as Rust's `f32::min` / `max`.
"""
from std.math import ceil, cos, sin, isfinite
from rune_mermaid.canvas.cut import Point, dist, lerp


def to_radians(deg: Float32) -> Float32:
    return deg * (Float32(3.14159265358979323846) / Float32(180.0))


def bezier(a: Point, c1: Point, c2: Point, b: Point, t: Float32) -> Point:
    """The point at `t` along the cubic from `a` to `b` with controls `c1` and `c2`."""
    var u = 1.0 - t
    var k0 = u * u * u
    var k1 = 3.0 * u * u * t
    var k2 = 3.0 * u * t * t
    var k3 = t * t * t
    return Point(
        k0 * a[0] + k1 * c1[0] + k2 * c2[0] + k3 * b[0],
        k0 * a[1] + k1 * c1[1] + k2 * c2[1] + k3 * b[1],
    )


def contains_polygon(poly: List[Point], p: Point) -> Bool:
    """Whether `p` is inside `poly` (even-odd rule); `False` for an empty polygon."""
    var odd = False
    var n = len(poly)
    for i in range(n):
        var a = poly[i]
        var b = poly[(i + 1) % n]
        if (a[1] > p[1]) != (b[1] > p[1]) and p[0] < a[0] + (b[0] - a[0]) * (p[1] - a[1]) / (b[1] - a[1]):
            odd = not odd
    return odd


def unit(a: Point, b: Point) -> Point:
    var d = max(dist(a, b), Float32(1e-6))
    return Point((b[0] - a[0]) / d, (b[1] - a[1]) / d)


def arc(c: Point, rx: Float32, ry: Float32, a0: Float32, a1: Float32, steps: Int) -> List[Point]:
    """An ellipse's arc from `a0` to `a1` degrees (clockwise on screen), as points."""
    var out = List[Point]()
    for i in range(steps + 1):
        var a = to_radians(a0 + (a1 - a0) * Float32(i) / Float32(steps))
        out.append(Point(c[0] + rx * cos(a), c[1] + ry * sin(a)))
    return out^


def ellipse(c: Point, rx: Float32, ry: Float32) -> List[Point]:
    var pts = arc(c, rx, ry, 0.0, 360.0, 48)
    _ = pts.pop()
    return pts^


def rounded_rect(x0: Float32, y0: Float32, x1: Float32, y1: Float32, r_in: Float32) -> List[Point]:
    """A rectangle with corners of radius `r_in`, as a polygon."""
    var r = Float32(0.0)
    if isfinite(r_in):
        r = max(min(min(r_in, (x1 - x0) / 2.0), (y1 - y0) / 2.0), Float32(0.0))
    if r < 0.5:
        return [Point(x0, y0), Point(x1, y0), Point(x1, y1), Point(x0, y1)]
    var steps = 6
    var pts = List[Point]()
    var cx = [x1 - r, x1 - r, x0 + r, x0 + r]
    var cy = [y0 + r, y1 - r, y1 - r, y0 + r]
    var starts = [-90.0, 0.0, 90.0, 180.0]
    for corner in range(4):
        for i in range(steps + 1):
            var a = to_radians(Float32(starts[corner]) + 90.0 * Float32(i) / Float32(steps))
            pts.append(Point(cx[corner] + r * cos(a), cy[corner] + r * sin(a)))
    return pts^


def arrowhead(tip: Point, dir: Point, length: Float32, width: Float32) -> List[Point]:
    """A filled arrowhead with its tip at `tip`, pointing along `dir` (a unit vector)."""
    var base = Point(tip[0] - dir[0] * length, tip[1] - dir[1] * length)
    var n = Point(-dir[1] * width / 2.0, dir[0] * width / 2.0)
    return [tip, Point(base[0] + n[0], base[1] + n[1]), Point(base[0] - n[0], base[1] - n[1])]


def diamond_head(tip: Point, dir: Point, length: Float32, width: Float32) -> List[Point]:
    """A diamond head (UML composition and aggregation) with its tip at `tip`, along `dir`."""
    var mid = Point(tip[0] - dir[0] * length / 2.0, tip[1] - dir[1] * length / 2.0)
    var tail = Point(tip[0] - dir[0] * length, tip[1] - dir[1] * length)
    var n = Point(-dir[1] * width / 2.0, dir[0] * width / 2.0)
    return [tip, Point(mid[0] + n[0], mid[1] + n[1]), tail, Point(mid[0] - n[0], mid[1] - n[1])]


def _tangent(pts: List[Point], i: Int) -> Point:
    var n = len(pts)
    var a: Point
    var b: Point
    if i == 0:
        a = pts[0]
        b = pts[1]
    elif i == n - 1:
        a = pts[n - 2]
        b = pts[n - 1]
    else:
        a = pts[i - 1]
        b = pts[i + 1]
    var k = Float32(1.0) if (i == 0 or i == n - 1) else Float32(0.5)
    return Point((b[0] - a[0]) * k, (b[1] - a[1]) * k)


def smooth(pts: List[Point]) -> List[Point]:
    """A smooth curve through `pts` (Catmull-Rom, as flattened cubics)."""
    if len(pts) < 3:
        return pts.copy()
    var n = len(pts)
    var out = List[Point]()
    out.append(pts[0])
    for i in range(n - 1):
        var a = pts[i]
        var b = pts[i + 1]
        var ta = _tangent(pts, i)
        var tb = _tangent(pts, i + 1)
        var c1 = Point(a[0] + ta[0] / 3.0, a[1] + ta[1] / 3.0)
        var c2 = Point(b[0] - tb[0] / 3.0, b[1] - tb[1] / 3.0)
        var len_est = (dist(a, c1) + dist(c1, c2) + dist(c2, b)) / 4.0
        var steps = Int(min(max(ceil(len_est), Float32(2.0)), Float32(48.0)))
        for s in range(1, steps + 1):
            out.append(bezier(a, c1, c2, b, Float32(s) / Float32(steps)))
    return out^
