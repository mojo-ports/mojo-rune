# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/bezier.rs.
# Derived from Skia and tiny-skia-path (BSD-3-Clause); see crates/rune-svg/LICENSE-BSD-3-CLAUSE.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Quadratic and cubic Bezier subdivision, root finding, curvature, inflection and cusp math.

Matches Skia's SkGeometry.cpp. Slices are Lists: a quad takes 3 points, a cubic takes 4.
Functions that return a slice in Rust return a List of exactly the same length here.
"""

from std.ffi import external_call
from std.math import cos, sqrt

from rune_svg.geom import Point
from rune_svg.path_stroke.geom import (
    FLOAT_PI,
    NormalizedF32,
    NormalizedF32Exclusive,
    bound,
    interp_pt,
    is_nearly_zero,
    pt_distance_sqd,
    pt_length_sqd,
)
from rune_svg.path_geom import pt_scale, times_2


def _pt_eq(a: Point, b: Point) -> Bool:
    """Point equality as Rust's derived PartialEq: component-wise f32 equality."""
    return a.x == b.x and a.y == b.y


@fieldwise_init
struct _QuadCoeff(Copyable, ImplicitlyCopyable, Movable):
    var a: Point
    var b: Point
    var c: Point

    def eval(self, t: Float32) -> Point:
        return Point(
            (self.a.x * t + self.b.x) * t + self.c.x,
            (self.a.y * t + self.b.y) * t + self.c.y,
        )


@fieldwise_init
struct _CubicCoeff(Copyable, ImplicitlyCopyable, Movable):
    var a: Point
    var b: Point
    var c: Point
    var d: Point

    def eval(self, t: Float32) -> Point:
        return Point(
            ((self.a.x * t + self.b.x) * t + self.c.x) * t + self.d.x,
            ((self.a.y * t + self.b.y) * t + self.c.y) * t + self.d.y,
        )


def _quad_coeff(src: List[Point]) -> _QuadCoeff:
    var c = src[0]
    var p1 = src[1]
    var p2 = src[2]
    var a = p2 - times_2(p1) + c
    return _QuadCoeff(a, times_2(p1 - c), c)


def _cubic_coeff(src: List[Point]) -> _CubicCoeff:
    var p0 = src[0]
    var p1 = src[1]
    var p2 = src[2]
    var p3 = src[3]
    var a = p3 + pt_scale(p1 - p2, 3.0) - p0
    var b = pt_scale(p2 - times_2(p1) + p0, 3.0)
    var c = pt_scale(p1 - p0, 3.0)
    return _CubicCoeff(a, b, c, p0)


def new_t_values() -> List[NormalizedF32Exclusive]:
    var t = List[NormalizedF32Exclusive]()
    for _ in range(3):
        t.append(NormalizedF32Exclusive.half())
    return t^


def valid_unit_divide(numer_in: Float32, denom_in: Float32) -> Optional[NormalizedF32Exclusive]:
    var numer = numer_in
    var denom = denom_in
    if numer < 0.0:
        numer = -numer
        denom = -denom
    if denom == 0.0 or numer == 0.0 or numer >= denom:
        return None
    return NormalizedF32Exclusive.new(numer / denom)


def chop_quad_at(src: List[Point], t: NormalizedF32Exclusive) -> List[Point]:
    """Splits a quad at t into 5 points (two quads sharing the middle point)."""
    var p0 = src[0]
    var p1 = src[1]
    var p2 = src[2]
    var tt = t.get()
    var p01 = interp_pt(p0, p1, tt)
    var p12 = interp_pt(p1, p2, tt)
    var dst = List[Point]()
    dst.append(p0)
    dst.append(p01)
    dst.append(interp_pt(p01, p12, tt))
    dst.append(p12)
    dst.append(p2)
    return dst^


def chop_cubic_at2(src: List[Point], t: NormalizedF32Exclusive) -> List[Point]:
    """Splits a cubic at t into 7 points (two cubics sharing the middle point)."""
    var p0 = src[0]
    var p1 = src[1]
    var p2 = src[2]
    var p3 = src[3]
    var tt = t.get()
    var ab = interp_pt(p0, p1, tt)
    var bc = interp_pt(p1, p2, tt)
    var cd = interp_pt(p2, p3, tt)
    var abc = interp_pt(ab, bc, tt)
    var bcd = interp_pt(bc, cd, tt)
    var dst = List[Point]()
    dst.append(p0)
    dst.append(ab)
    dst.append(abc)
    dst.append(interp_pt(abc, bcd, tt))
    dst.append(bcd)
    dst.append(cd)
    dst.append(p3)
    return dst^


def find_unit_quad_roots(a: Float32, b: Float32, c: Float32) -> List[NormalizedF32Exclusive]:
    """Roots of a*t^2 + b*t + c = 0 strictly inside (0, 1), ascending and deduplicated."""
    var roots = List[NormalizedF32Exclusive]()
    if a == 0.0:
        var r = valid_unit_divide(-c, b)
        if r:
            roots.append(r.value())
        return roots^

    var dr = Float64(b) * Float64(b) - 4.0 * Float64(a) * Float64(c)
    if dr < 0.0:
        return roots^
    dr = sqrt(dr)
    var r = Float32(dr)
    if not (r == r and abs(r) < 3.4028234663852886e38):
        return roots^

    var q: Float32
    if b < 0.0:
        q = -(b - r) / 2.0
    else:
        q = -(b + r) / 2.0

    var first = valid_unit_divide(q, a)
    if first:
        roots.append(first.value())
    var second = valid_unit_divide(c, q)
    if second:
        roots.append(second.value())

    if len(roots) == 2:
        if roots[0].get() > roots[1].get():
            var tmp = roots[0]
            roots[0] = roots[1]
            roots[1] = tmp
        elif roots[0] == roots[1]:
            _ = roots.pop()
    return roots^


def find_quad_max_curvature(src: List[Point]) -> NormalizedF32:
    var ax = src[1].x - src[0].x
    var ay = src[1].y - src[0].y
    var bx = src[0].x - src[1].x - src[1].x + src[2].x
    var by = src[0].y - src[1].y - src[1].y + src[2].y

    var numer = -(ax * bx + ay * by)
    var denom = bx * bx + by * by
    if denom < 0.0:
        numer = -numer
        denom = -denom
    if numer <= 0.0:
        return NormalizedF32.zero()
    if numer >= denom:
        return NormalizedF32.one()
    var n = NormalizedF32.new(numer / denom)
    if n:
        return n.value()
    return NormalizedF32.zero()


def eval_quad_at(src: List[Point], t: NormalizedF32) -> Point:
    return _quad_coeff(src).eval(t.get())


def eval_quad_tangent_at(src: List[Point], tol: NormalizedF32) -> Point:
    if (tol == NormalizedF32.zero() and _pt_eq(src[0], src[1])) or (
        tol == NormalizedF32.one() and _pt_eq(src[1], src[2])
    ):
        return src[2] - src[0]
    var b = src[1] - src[0]
    var a = src[2] - src[1] - b
    return times_2(pt_scale(a, tol.get()) + b)


def _formulate_f1_dot_f2(s0: Float32, s1: Float32, s2: Float32, s3: Float32) -> List[Float32]:
    var a = s1 - s0
    var b = s2 - 2.0 * s1 + s0
    var c = s3 + 3.0 * (s1 - s2) - s0
    var out = List[Float32]()
    out.append(c * c)
    out.append(3.0 * b * c)
    out.append(2.0 * b * b + c * a)
    out.append(a * b)
    return out^


def _sort_array3(mut arr: List[NormalizedF32]):
    if arr[0] > arr[1]:
        var tmp = arr[0]
        arr[0] = arr[1]
        arr[1] = tmp
    if arr[1] > arr[2]:
        var tmp = arr[1]
        arr[1] = arr[2]
        arr[2] = tmp
    if arr[0] > arr[1]:
        var tmp = arr[0]
        arr[0] = arr[1]
        arr[1] = tmp


def _collapse_duplicates3(mut arr: List[NormalizedF32]) -> Int:
    var n = 3
    if arr[1] == arr[2]:
        n = 2
    if arr[0] == arr[1]:
        if n == 3:
            arr[1] = arr[2]
        n -= 1
    return n


def _solve_cubic_poly(coeff: List[Float32]) -> List[NormalizedF32]:
    var out = List[NormalizedF32]()
    if is_nearly_zero(coeff[0]):
        var roots = find_unit_quad_roots(coeff[1], coeff[2], coeff[3])
        for i in range(len(roots)):
            out.append(roots[i].to_normalized())
        return out^

    var inva = 1.0 / coeff[0]
    var a = coeff[1] * inva
    var b = coeff[2] * inva
    var c = coeff[3] * inva

    var q = (a * a - b * 3.0) / 9.0
    var r = (2.0 * a * a * a - 9.0 * a * b + 27.0 * c) / 54.0
    var q3 = q * q * q
    var r2_minus_q3 = r * r - q3
    var adiv3 = a / 3.0

    if r2_minus_q3 < 0.0:
        # libm acosf, as Rust f32::acos calls; the std.math acos differs by one ulp on some inputs.
        var theta = external_call["acosf", Float32](bound(r / sqrt(q3), -1.0, 1.0))
        var neg2_root_q = -2.0 * sqrt(q)
        var t = List[NormalizedF32]()
        t.append(NormalizedF32.new_clamped(neg2_root_q * cos(theta / 3.0) - adiv3))
        t.append(NormalizedF32.new_clamped(neg2_root_q * cos((theta + 2.0 * FLOAT_PI) / 3.0) - adiv3))
        t.append(NormalizedF32.new_clamped(neg2_root_q * cos((theta - 2.0 * FLOAT_PI) / 3.0) - adiv3))
        _sort_array3(t)
        var n = _collapse_duplicates3(t)
        for i in range(n):
            out.append(t[i])
        return out^

    # libm powf, as Rust f32::powf calls; the std.math pow rounds differently on many inputs.
    var root = external_call["powf", Float32](abs(r) + sqrt(r2_minus_q3), Float32(0.3333333))
    if r > 0.0:
        root = -root
    if root != 0.0:
        root += q / root
    out.append(NormalizedF32.new_clamped(root - adiv3))
    return out^


def find_cubic_max_curvature(src: List[Point]) -> List[NormalizedF32]:
    var fx = _formulate_f1_dot_f2(src[0].x, src[1].x, src[2].x, src[3].x)
    var fy = _formulate_f1_dot_f2(src[0].y, src[1].y, src[2].y, src[3].y)
    var coeff = List[Float32]()
    for i in range(4):
        coeff.append(fx[i] + fy[i])
    return _solve_cubic_poly(coeff)


def eval_cubic_pos_at(src: List[Point], t: NormalizedF32) -> Point:
    return _cubic_coeff(src).eval(t.get())


def _eval_cubic_derivative(src: List[Point], t: NormalizedF32) -> Point:
    var coeff = _QuadCoeff(
        src[3] + pt_scale(src[1] - src[2], 3.0) - src[0],
        times_2(src[2] - times_2(src[1]) + src[0]),
        src[1] - src[0],
    )
    return coeff.eval(t.get())


def eval_cubic_tangent_at(src: List[Point], t: NormalizedF32) -> Point:
    if (t.get() == 0.0 and _pt_eq(src[0], src[1])) or (t.get() == 1.0 and _pt_eq(src[2], src[3])):
        var tangent: Point
        if t.get() == 0.0:
            tangent = src[2] - src[0]
        else:
            tangent = src[3] - src[1]
        if tangent.x == 0.0 and tangent.y == 0.0:
            tangent = src[3] - src[0]
        return tangent
    return _eval_cubic_derivative(src, t)


def find_cubic_inflections(src: List[Point]) -> List[NormalizedF32Exclusive]:
    var ax = src[1].x - src[0].x
    var ay = src[1].y - src[0].y
    var bx = src[2].x - 2.0 * src[1].x + src[0].x
    var by = src[2].y - 2.0 * src[1].y + src[0].y
    var cx = src[3].x + 3.0 * (src[1].x - src[2].x) - src[0].x
    var cy = src[3].y + 3.0 * (src[1].y - src[2].y) - src[0].y
    return find_unit_quad_roots(bx * cy - by * cx, ax * cy - ay * cx, ax * by - ay * bx)


def _on_same_side(src: List[Point], test_index: Int, line_index: Int) -> Bool:
    var origin = src[line_index]
    var line = src[line_index + 1] - origin
    var c0 = line.cross(src[test_index] - origin)
    var c1 = line.cross(src[test_index + 1] - origin)
    return c0 * c1 >= 0.0


def _calc_cubic_precision(src: List[Point]) -> Float32:
    return (
        pt_distance_sqd(src[1], src[0])
        + pt_distance_sqd(src[2], src[1])
        + pt_distance_sqd(src[3], src[2])
    ) * 1e-8


def find_cubic_cusp(src: List[Point]) -> Optional[NormalizedF32Exclusive]:
    if _pt_eq(src[0], src[1]) or _pt_eq(src[2], src[3]):
        return None
    if _on_same_side(src, 0, 2) or _on_same_side(src, 2, 0):
        return None
    var max_curvature = find_cubic_max_curvature(src)
    for i in range(len(max_curvature)):
        var test_t = max_curvature[i]
        if 0.0 >= test_t.get() or test_t.get() >= 1.0:
            continue
        var d_pt = _eval_cubic_derivative(src, test_t)
        if pt_length_sqd(d_pt) < _calc_cubic_precision(src):
            return NormalizedF32Exclusive.new_bounded(test_t.get())
    return None
