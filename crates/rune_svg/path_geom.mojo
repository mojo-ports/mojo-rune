# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/geom.rs
# (the helpers used by the path data model and conics; the stroker's helpers are step 69).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Point and transform helpers with Skia-matched precision (f64 where Rust widens)."""

from std.math import sqrt

from rune_svg.geom import Point, Transform

comptime SCALAR_NEARLY_ZERO: Float32 = 1.0 / 4096.0
comptime SCALAR_ROOT_2_OVER_2: Float32 = 0.70710677

comptime DIR_CW = 0
comptime DIR_CCW = 1


def _fin(v: Float32) -> Bool:
    return v == v and abs(v) < Float32(3.4028234663852886e38)


def pt_is_finite(p: Point) -> Bool:
    return _fin(p.x) and _fin(p.y)


def pt_can_normalize(p: Point) -> Bool:
    return _fin(p.x) and _fin(p.y) and (p.x != 0.0 or p.y != 0.0)


def pt_almost_equal(a: Point, b: Point) -> Bool:
    return not pt_can_normalize(Point(a.x - b.x, a.y - b.y))


def pt_scale(p: Point, s: Float32) -> Point:
    return Point(p.x * s, p.y * s)


def pt_neg(p: Point) -> Point:
    return Point(-p.x, -p.y)


def times_2(p: Point) -> Point:
    return Point(p.x + p.x, p.y + p.y)


def pt_length(p: Point) -> Float32:
    """Euclidean length with an f64 fallback on overflow (Skia SkPoint::Length)."""
    var mag2 = p.x * p.x + p.y * p.y
    if _fin(mag2):
        return sqrt(mag2)
    var xx = Float64(p.x)
    var yy = Float64(p.y)
    return Float32(sqrt(xx * xx + yy * yy))


def set_point_length(x: Float32, y: Float32, length: Float32) -> Tuple[Bool, Point]:
    """Scales (x, y) to length in f64 with one rounding to f32 (Skia set_point_length).

    Returns (False, ZERO) on a zero or non-finite result.
    """
    var xx = Float64(x)
    var yy = Float64(y)
    var dmag = sqrt(xx * xx + yy * yy)
    var dscale = Float64(length) / dmag
    var nx = Float32(xx * dscale)
    var ny = Float32(yy * dscale)
    if not (_fin(nx) and _fin(ny)) or (nx == 0.0 and ny == 0.0):
        return (False, Point(0.0, 0.0))
    return (True, Point(nx, ny))


def pt_set_length(p: Point, length: Float32) -> Tuple[Bool, Point]:
    return set_point_length(p.x, p.y, length)


def transform_is_identity(ts: Transform) -> Bool:
    return ts.xx == 1.0 and ts.xy == 0.0 and ts.yx == 0.0 and ts.yy == 1.0 and ts.x == 0.0 and ts.y == 0.0


def transform_map_points(ts: Transform, mut points: List[Point]):
    """Transforms points in place with the same fast paths as Skia."""
    if len(points) == 0 or transform_is_identity(ts):
        return
    if ts.xy == 0.0 and ts.yx == 0.0:
        if ts.xx == 1.0 and ts.yy == 1.0:
            for i in range(len(points)):
                points[i] = Point(points[i].x + ts.x, points[i].y + ts.y)
        else:
            for i in range(len(points)):
                points[i] = Point(points[i].x * ts.xx + ts.x, points[i].y * ts.yy + ts.y)
    else:
        for i in range(len(points)):
            var p = points[i]
            var x = p.x * ts.xx + p.y * ts.yx + ts.x
            var y = p.x * ts.xy + p.y * ts.yy + ts.y
            points[i] = Point(x, y)


def _mul_add_mul(a: Float32, b: Float32, c: Float32, d: Float32) -> Float32:
    return Float32(Float64(a) * Float64(b) + Float64(c) * Float64(d))


def concat_transform(a: Transform, b: Transform) -> Transform:
    if transform_is_identity(a):
        return b
    if transform_is_identity(b):
        return a
    if a.xy == 0.0 and a.yx == 0.0 and b.xy == 0.0 and b.yx == 0.0:
        return Transform(
            a.xx * b.xx,
            0.0,
            0.0,
            a.yy * b.yy,
            a.xx * b.x + a.x,
            a.yy * b.y + a.y,
        )
    return Transform(
        _mul_add_mul(a.xx, b.xx, a.yx, b.xy),
        _mul_add_mul(a.xy, b.xx, a.yy, b.xy),
        _mul_add_mul(a.xx, b.yx, a.yx, b.yy),
        _mul_add_mul(a.xy, b.yx, a.yy, b.yy),
        _mul_add_mul(a.xx, b.x, a.yx, b.y) + a.x,
        _mul_add_mul(a.xy, b.x, a.yy, b.y) + a.y,
    )
