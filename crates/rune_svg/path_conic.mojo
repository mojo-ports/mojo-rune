# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/conic.rs.
# Derived from Skia and tiny-skia-path (BSD-3-Clause); see crates/rune-svg/LICENSE-BSD-3-CLAUSE.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Rational quadratic (conic) curve primitives matching Skia's SkConic and SkAutoConicToQuads."""

from std.math import sqrt

from rune_svg.geom import Point, Transform
from rune_svg.path_geom import (
    DIR_CCW,
    DIR_CW,
    SCALAR_NEARLY_ZERO,
    SCALAR_ROOT_2_OVER_2,
    concat_transform,
    pt_almost_equal,
    pt_is_finite,
    pt_scale,
    pt_set_length,
    times_2,
    transform_map_points,
)


@fieldwise_init
struct Conic(Copyable, ImplicitlyCopyable, Movable):
    var p0: Point
    var p1: Point
    var p2: Point
    var weight: Float32


def _conic_points(c: Conic) -> List[Point]:
    var out = List[Point]()
    out.append(c.p0)
    out.append(c.p1)
    out.append(c.p2)
    return out^


def _conic_from_points(pts: List[Point], w: Float32) -> Conic:
    return Conic(pts[0], pts[1], pts[2], w)


def _between(a: Float32, b: Float32, c: Float32) -> Bool:
    return (a - b) * (c - b) <= 0.0


def _chop(c: Conic) -> Tuple[Conic, Conic]:
    var scale = 1.0 / (1.0 + c.weight)
    var new_w = sqrt(0.5 + c.weight * 0.5)
    var p0 = c.p0
    var p1 = c.p1
    var p2 = c.p2
    var wp1 = pt_scale(p1, c.weight)
    var sum = Point(p0.x + times_2(wp1).x, p0.y + times_2(wp1).y)
    sum = Point(sum.x + p2.x, sum.y + p2.y)
    var m_pt = pt_scale(pt_scale(sum, scale), 0.5)
    if not pt_is_finite(m_pt):
        var w_d = Float64(c.weight)
        var w_2 = w_d * 2.0
        var scale_half = 1.0 / (1.0 + w_d) * 0.5
        m_pt = Point(
            Float32((Float64(p0.x) + w_2 * Float64(p1.x) + Float64(p2.x)) * scale_half),
            Float32((Float64(p0.y) + w_2 * Float64(p1.y) + Float64(p2.y)) * scale_half),
        )
    var a_mid = pt_scale(Point(p0.x + wp1.x, p0.y + wp1.y), scale)
    var b_mid = pt_scale(Point(wp1.x + p2.x, wp1.y + p2.y), scale)
    return (
        Conic(p0, a_mid, m_pt, new_w),
        Conic(m_pt, b_mid, p2, new_w),
    )


def _subdivide(src: Conic, mut pts: List[Point], pos: Int, level: Int):
    """Writes the 2 * 2^level points (control, end pairs) of src into pts starting at pos."""
    if level == 0:
        pts[pos] = src.p1
        pts[pos + 1] = src.p2
        return
    var dst = _chop(src)
    var start_y = src.p0.y
    var end_y = src.p2.y
    var d0 = dst[0]
    var d1 = dst[1]
    if _between(start_y, src.p1.y, end_y):
        var mid_y = d0.p2.y
        if not _between(start_y, mid_y, end_y):
            var closer_y: Float32
            if abs(mid_y - start_y) < abs(mid_y - end_y):
                closer_y = start_y
            else:
                closer_y = end_y
            d0.p2 = Point(d0.p2.x, closer_y)
            d1.p0 = Point(d1.p0.x, closer_y)
        if not _between(start_y, d0.p1.y, d0.p2.y):
            d0.p1 = Point(d0.p1.x, start_y)
        if not _between(d1.p0.y, d1.p1.y, end_y):
            d1.p1 = Point(d1.p1.x, end_y)
    _subdivide(d0, pts, pos, level - 1)
    # The first half wrote 2^level points, so the second half starts that far on.
    _subdivide(d1, pts, pos + (1 << level), level - 1)


def _compute_quad_pow2(c: Conic, tolerance: Float32) -> Optional[Int]:
    if tolerance < 0.0 or not (tolerance == tolerance and abs(tolerance) < 3.4028234663852886e38):
        return None
    if not (pt_is_finite(c.p0) and pt_is_finite(c.p1) and pt_is_finite(c.p2)):
        return None
    comptime MAX_CONIC_TO_QUAD_POW2 = 4
    var a = c.weight - 1.0
    var k = a / (4.0 * (2.0 + a))
    var x = k * (c.p0.x - 2.0 * c.p1.x + c.p2.x)
    var y = k * (c.p0.y - 2.0 * c.p1.y + c.p2.y)
    var error = sqrt(x * x + y * y)
    var pow2 = 0
    for _ in range(MAX_CONIC_TO_QUAD_POW2):
        if error <= tolerance:
            break
        error *= 0.25
        pow2 += 1
    return pow2


@fieldwise_init
struct AutoQuads(Copyable, Movable):
    """len quads; points[0] is the start, then (control, end) pairs (64 slots, zero padded)."""

    var len: Int
    var points: List[Point]


def auto_conic_to_quads(
    pt0: Point, pt1: Point, pt2: Point, weight: Float32, tolerance: Float32
) -> Optional[AutoQuads]:
    var c = Conic(pt0, pt1, pt2, weight)
    var pow2_opt = _compute_quad_pow2(c, tolerance)
    if not pow2_opt:
        return None
    var pow2 = pow2_opt.value()
    var points = List[Point]()
    for _ in range(64):
        points.append(Point(0.0, 0.0))
    points[0] = c.p0
    _subdivide(c, points, 1, pow2)
    var quad_count = 1 << pow2
    var pt_count = 2 * quad_count + 1
    var any_bad = False
    for i in range(pt_count):
        if not pt_is_finite(points[i]):
            any_bad = True
    if any_bad:
        for i in range(1, pt_count - 1):
            points[i] = c.p1
    return Optional(AutoQuads(quad_count, points^))


def build_unit_arc(
    u_start: Point,
    u_stop: Point,
    dir: Int,
    user_transform: Transform,
) -> Optional[List[Conic]]:
    var x = u_start.dot(u_stop)
    var y = u_start.cross(u_stop)
    var abs_y = abs(y)
    if abs_y <= SCALAR_NEARLY_ZERO and x > 0.0 and ((y >= 0.0 and dir == DIR_CW) or (y <= 0.0 and dir == DIR_CCW)):
        return None
    if dir == DIR_CCW:
        y = -y
    var quadrant = 0
    if y == 0.0:
        quadrant = 2
    elif x == 0.0:
        quadrant = 1 if y > 0.0 else 3
    else:
        if y < 0.0:
            quadrant += 2
        if (x < 0.0) != (y < 0.0):
            quadrant += 1
    var qp = List[Point]()
    qp.append(Point(1.0, 0.0))
    qp.append(Point(1.0, 1.0))
    qp.append(Point(0.0, 1.0))
    qp.append(Point(-1.0, 1.0))
    qp.append(Point(-1.0, 0.0))
    qp.append(Point(-1.0, -1.0))
    qp.append(Point(0.0, -1.0))
    qp.append(Point(1.0, -1.0))
    var dst = List[Conic]()
    for i in range(quadrant):
        dst.append(Conic(qp[i * 2], qp[i * 2 + 1], qp[i * 2 + 2], SCALAR_ROOT_2_OVER_2))
    var final_pt = Point(x, y)
    var last_q = qp[quadrant * 2]
    var dot = last_q.dot(final_pt)
    if dot < 1.0:
        var off_curve = Point(last_q.x + x, last_q.y + y)
        var cos_theta_over_2 = sqrt((1.0 + dot) / 2.0)
        off_curve = pt_set_length(off_curve, 1.0 / cos_theta_over_2)[1]
        if not pt_almost_equal(last_q, off_curve):
            dst.append(Conic(last_q, off_curve, final_pt, cos_theta_over_2))
    var transform = Transform(u_start.x, u_start.y, -u_start.y, u_start.x, 0.0, 0.0)
    if dir == DIR_CCW:
        transform = concat_transform(transform, Transform.scale(1.0, -1.0))
    transform = concat_transform(user_transform, transform)
    for i in range(len(dst)):
        var pts = _conic_points(dst[i])
        transform_map_points(transform, pts)
        dst[i] = _conic_from_points(pts, dst[i].weight)
    if len(dst) == 0:
        return None
    return Optional(dst^)
