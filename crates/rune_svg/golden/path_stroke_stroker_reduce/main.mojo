# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/stroker/reduce.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Stroker reduce golden driver (step 69.15): prints the same text as src/main.rs; run.sh diffs them."""

from std.memory import bitcast

from rune_svg.geom import Point
from rune_svg.path_stroke.geom import NormalizedF32, NormalizedF32Exclusive
from rune_svg.path_stroke.stroker.reduce import (
    QuadConstruct,
    check_conic_linear,
    check_cubic_linear,
    check_quad_linear,
    conic_eval,
    conic_eval_tangent,
    intersect_quad_ray,
    points_within_dist,
    pt_in_quad_bounds,
    pt_to_line,
    pt_to_tangent_line,
    reduction_name,
    sharp_angle,
)

comptime N: Int = 300


def _next(mut s: UInt64) -> UInt64:
    var x = s
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    s = x
    return x


def _hex8(bits: UInt32) -> String:
    var out = String()
    for i in range(8):
        var shift = UInt32(28 - 4 * i)
        var nib = Int((bits >> shift) & UInt32(15))
        var c = nib + 48 if nib < 10 else nib + 87
        out += chr(c)
    return out


def _h(x: Float32) -> String:
    return _hex8(bitcast[DType.uint32](x))


def _p(q: Point) -> String:
    return _h(q.x) + "," + _h(q.y)


def _b(v: Bool) -> String:
    return "1" if v else "0"


def _coord(mut s: UInt64) -> Float32:
    return (Float32(Int(_next(s) % 2001)) - 1000.0) / 16.0


def _rpt(mut s: UInt64) -> Point:
    var x = _coord(s)
    var y = _coord(s)
    return Point(x, y)


def _wt(mut s: UInt64) -> Float32:
    return Float32(Int(_next(s) % 1000 + 1)) / 500.0


def _small(mut s: UInt64) -> Float32:
    return Float32(Int(_next(s) % 1000 + 1)) / 1000.0


def _tval(mut s: UInt64) -> NormalizedF32:
    var k = _next(s) % 4
    if k == 0:
        return NormalizedF32.zero()
    if k == 1:
        return NormalizedF32.one()
    return NormalizedF32.new_clamped(Float32(Int(_next(s) % 1001)) / 1000.0)


def _q3(a: Point, b: Point, c: Point) -> List[Point]:
    var out = List[Point]()
    out.append(a)
    out.append(b)
    out.append(c)
    return out^


def _c4(a: Point, b: Point, c: Point, d: Point) -> List[Point]:
    var out = List[Point]()
    out.append(a)
    out.append(b)
    out.append(c)
    out.append(d)
    return out^


def _l2(a: Point, b: Point) -> List[Point]:
    var out = List[Point]()
    out.append(a)
    out.append(b)
    return out^


def _qpts(mut s: UInt64) -> List[Point]:
    var a = _rpt(s)
    var dx = _coord(s) / 8.0
    var dy = _coord(s) / 8.0
    var d = Point(dx, dy)
    var k = _next(s) % 5
    if k == 0:
        return _q3(a, Point(a.x + d.x, a.y + d.y), Point(a.x + d.x * 2.0, a.y + d.y * 2.0))
    if k == 1:
        var r = _rpt(s)
        return _q3(a, a, r)
    if k == 2:
        var r = _rpt(s)
        return _q3(a, r, a)
    if k == 3:
        var r1 = _rpt(s)
        var r2 = _rpt(s)
        return _q3(a, r1, r2)
    var r = _rpt(s)
    return _q3(a, Point(a.x + d.x, a.y + d.y), r)


def _cpts(mut s: UInt64) -> List[Point]:
    var a = _rpt(s)
    var dx = _coord(s) / 8.0
    var dy = _coord(s) / 8.0
    var d = Point(dx, dy)
    var k = _next(s) % 6
    if k == 0:
        var r1 = _rpt(s)
        var r2 = _rpt(s)
        var r3 = _rpt(s)
        return _c4(a, r1, r2, r3)
    if k == 1:
        var r1 = _rpt(s)
        var r2 = _rpt(s)
        return _c4(a, a, r1, r2)
    if k == 2:
        var k1 = Float32(Int(_next(s) % 7)) - 3.0
        var k2 = Float32(Int(_next(s) % 7)) - 3.0
        var k3 = Float32(Int(_next(s) % 7)) - 3.0
        return _c4(
            a,
            Point(a.x + d.x * k1, a.y + d.y * k1),
            Point(a.x + d.x * k2, a.y + d.y * k2),
            Point(a.x + d.x * k3, a.y + d.y * k3),
        )
    if k == 3:
        var r1 = _rpt(s)
        var r2 = _rpt(s)
        return _c4(a, r1, r2, a)
    if k == 4:
        var r1 = _rpt(s)
        var r2 = _rpt(s)
        return _c4(a, r1, a, r2)
    var r1 = _rpt(s)
    return _c4(a, Point(a.x + d.x, a.y + d.y), Point(a.x + d.x * 2.0, a.y + d.y * 2.0), r1)


def _qs(q: QuadConstruct) -> String:
    var out = (
        _p(q.quad[0])
        + " "
        + _p(q.quad[1])
        + " "
        + _p(q.quad[2])
        + " "
        + _p(q.tangent_start)
        + " "
        + _p(q.tangent_end)
        + " "
        + _h(q.start_t.get())
        + " "
        + _h(q.mid_t.get())
        + " "
        + _h(q.end_t.get())
        + " "
    )
    out += _b(q.start_set) + _b(q.end_set) + _b(q.opposite_tangents)
    return out


def main():
    var s: UInt64 = 0x9E3779B97F4A7C15
    for _ in range(N):
        var q = _qpts(s)
        var quad_res = check_quad_linear(q)
        print("cql " + reduction_name(quad_res[1]) + " " + _p(quad_res[0]))

        var c = _qpts(s)
        var w = _wt(s)
        var conic_res = check_conic_linear(c, w)
        print("ccl " + reduction_name(conic_res[1]) + " " + _p(conic_res[0]))

        var t = _tval(s).get()
        print("ce " + _p(conic_eval(c, w, t)) + " " + _p(conic_eval_tangent(c, w, t)))

        var a = _rpt(s)
        var b = _rpt(s)
        var pt = _rpt(s)
        print("ptl " + _h(pt_to_tangent_line(pt, a, b)) + " " + _h(pt_to_line(pt, a, b)))

        var roots = intersect_quad_ray(_l2(a, b), q)
        var rs = String()
        for i in range(len(roots)):
            if i > 0:
                rs += " "
            rs += _h(roots[i].get())
        print("irq " + String(len(roots)) + " " + rs)

        var lim = _small(s)
        var wd = points_within_dist(a, b, lim)
        var sa = sharp_angle(q)
        var pib = pt_in_quad_bounds(q, pt, _small(s) / 10.0)
        print("wd " + _b(wd) + " sa " + _b(sa) + " pib " + _b(pib))

        var cu = _cpts(s)
        var red = _q3(Point.zero(), Point.zero(), Point.zero())
        var cub = check_cubic_linear(cu, red)
        print(
            "ccub "
            + reduction_name(cub[0])
            + " "
            + _p(cub[1])
            + " "
            + _p(red[0])
            + " "
            + _p(red[1])
            + " "
            + _p(red[2])
        )

        var parent = QuadConstruct()
        var t1 = _tval(s)
        var t2 = _tval(s)
        _ = parent.init(t1, t2)
        parent.quad[0] = q[0]
        parent.quad[1] = q[1]
        parent.quad[2] = q[2]
        parent.tangent_start = a
        parent.tangent_end = b
        var c1 = QuadConstruct()
        var r1 = c1.init_with_start(parent)
        var c2 = QuadConstruct()
        var r2 = c2.init_with_end(parent)
        print("qcs " + _b(r1) + " " + _qs(c1) + " " + _b(r2) + " " + _qs(c2))

        var init_only = QuadConstruct()
        var t3 = _tval(s)
        var t4 = _tval(s)
        var ok = init_only.init(t3, t4)
        print("qci " + _b(ok) + " " + _qs(init_only))
