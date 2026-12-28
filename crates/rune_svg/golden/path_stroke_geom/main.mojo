# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/{geom,bezier,conic}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Path stroke geom golden driver (step 69.5): prints the same text as src/main.rs; run.sh diffs them."""

from std.memory import bitcast

from rune_svg.geom import Point, Transform
from rune_svg.path_geom import (
    DIR_CCW,
    DIR_CW,
    pt_almost_equal,
    pt_length,
    pt_set_length,
    transform_map_points,
)
from rune_svg.path_stroke.bezier import (
    chop_cubic_at2,
    chop_quad_at,
    eval_cubic_pos_at,
    eval_cubic_tangent_at,
    eval_quad_at,
    eval_quad_tangent_at,
    find_cubic_cusp,
    find_cubic_inflections,
    find_cubic_max_curvature,
    find_quad_max_curvature,
    find_unit_quad_roots,
    valid_unit_divide,
)
from rune_svg.path_stroke.conic import AutoQuads, Conic, auto_conic_to_quads, build_unit_arc
from rune_svg.path_stroke.geom import (
    NormalizedF32,
    NormalizedF32Exclusive,
    bound,
    compute_resolution_scale,
    interp_pt,
    is_nearly_zero,
    is_nearly_zero_within,
    pt_distance,
    pt_distance_sqd,
    pt_equals_within_tolerance,
    pt_is_zero,
    pt_length_sqd,
    pt_rotate_ccw,
    pt_rotate_cw,
    pt_set_normalize,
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


def _on_n(o: Optional[NormalizedF32]) -> String:
    if o:
        return _h(o.value().get())
    return "none"


def _on_e(o: Optional[NormalizedF32Exclusive]) -> String:
    if o:
        return _h(o.value().get())
    return "none"


def _join(items: List[String], sep: String) -> String:
    var out = String()
    for i in range(len(items)):
        if i > 0:
            out += sep
        out += items[i]
    return out


def _coord(mut s: UInt64) -> Float32:
    return (Float32(Int(_next(s) % 2001)) - 1000.0) / 16.0


def _zc(mut s: UInt64) -> Float32:
    if _next(s) % 5 == 0:
        return 0.0
    return _coord(s)


def _rpt(mut s: UInt64) -> Point:
    var x = _coord(s)
    var y = _coord(s)
    return Point(x, y)


def _rtr(mut s: UInt64) -> Transform:
    var v = List[Float32]()
    for _ in range(6):
        if _next(s) % 5 == 0:
            v.append(0.0)
        else:
            v.append(_coord(s) / 8.0)
    return Transform(v[0], v[1], v[2], v[3], v[4], v[5])


def _ncoord(mut s: UInt64) -> Float32:
    return (Float32(Int(_next(s) % 1200)) - 100.0) / 1000.0


def _tval(mut s: UInt64) -> NormalizedF32:
    var k = _next(s) % 4
    if k == 0:
        return NormalizedF32.zero()
    if k == 1:
        return NormalizedF32.one()
    return NormalizedF32.new_clamped(Float32(Int(_next(s) % 1001)) / 1000.0)


def _excl(mut s: UInt64) -> NormalizedF32Exclusive:
    return NormalizedF32Exclusive.new_bounded(Float32(Int(_next(s) % 999 + 1)) / 1000.0)


def main():
    var s: UInt64 = 0x9E3779B97F4A7C15
    for _ in range(N):
        # Scalar helpers and normalized wrappers.
        var v = _ncoord(s)
        var t = Float32(Int(_next(s) % 100)) / 100000.0
        print("nn " + _on_n(NormalizedF32.new(v)) + " " + _h(NormalizedF32.new_clamped(v).get()))
        print("bound " + _h(bound(v, -0.5, 0.5)))
        print("nearly " + _b(is_nearly_zero(v)) + _b(is_nearly_zero_within(v, t)))

        # Point helpers.
        var k = _next(s) % 7
        var a = _rpt(s)
        var b = _rpt(s)
        if k == 0:
            b = a
        print(
            "pl " + _h(pt_length(a)) + " " + _h(pt_length_sqd(a)) + " " + _h(pt_distance(a, b))
            + " " + _h(pt_distance_sqd(a, b))
        )
        print(
            "pz " + _b(pt_is_zero(a)) + _b(pt_equals_within_tolerance(a, b, t))
            + _b(pt_almost_equal(a, b))
        )
        print("rot " + _p(pt_rotate_cw(a)) + " " + _p(pt_rotate_ccw(a)) + " " + _p(interp_pt(a, b, v)))
        var nr = pt_set_normalize(a.x, a.y)
        print("norm " + _b(nr[0]) + " " + _p(nr[1]))
        var sl = pt_set_length(a, v * 10.0)
        print("setlen " + _b(sl[0]) + " " + _p(sl[1]))

        # Transforms.
        var tr = _rtr(s)
        print("res " + _h(compute_resolution_scale(tr)))
        var c = _rpt(s)
        var pts = List[Point]()
        pts.append(a)
        pts.append(b)
        pts.append(c)
        transform_map_points(tr, pts)
        print("map " + _p(pts[0]) + " " + _p(pts[1]) + " " + _p(pts[2]))

        # Bezier: unit divide, chops, roots, curvature, eval, inflection and cusp.
        var x = _coord(s)
        var y = _coord(s)
        print("vud " + _on_e(valid_unit_divide(x, y)))

        k = _next(s) % 6
        var qa = _rpt(s)
        var qb = _rpt(s)
        var qc = _rpt(s)
        if k == 0:
            qb = qa
        var src3 = List[Point]()
        src3.append(qa)
        src3.append(qb)
        src3.append(qc)
        var te = _excl(s)
        var d5 = chop_quad_at(src3, te)
        var d5s = List[String]()
        for i in range(len(d5)):
            d5s.append(_p(d5[i]))
        print("chopq " + _join(d5s, " "))

        var qd = _rpt(s)
        var src4 = List[Point]()
        src4.append(qa)
        src4.append(qb)
        src4.append(qc)
        src4.append(qd)
        if k == 1:
            src4[1] = src4[0]
        if k == 2:
            src4[3] = src4[2]
        var d7 = chop_cubic_at2(src4, te)
        var d7s = List[String]()
        for i in range(len(d7)):
            d7s.append(_p(d7[i]))
        print("chopc " + _join(d7s, " "))

        var ca = _zc(s)
        var cb = _zc(s)
        var cc = _zc(s)
        var rts = find_unit_quad_roots(ca, cb, cc)
        var rss = List[String]()
        for i in range(len(rts)):
            rss.append(_h(rts[i].get()))
        print("roots " + String(len(rts)) + " " + _join(rss, " "))

        print("qmc " + _h(find_quad_max_curvature(src3).get()))
        var tn = _tval(s)
        print("qev " + _p(eval_quad_at(src3, tn)) + " " + _p(eval_quad_tangent_at(src3, tn)))

        var cms = find_cubic_max_curvature(src4)
        var cmss = List[String]()
        for i in range(len(cms)):
            cmss.append(_h(cms[i].get()))
        print("cmc " + String(len(cms)) + " " + _join(cmss, " "))
        tn = _tval(s)
        print("cev " + _p(eval_cubic_pos_at(src4, tn)) + " " + _p(eval_cubic_tangent_at(src4, tn)))
        var cis = find_cubic_inflections(src4)
        var ciss = List[String]()
        for i in range(len(cis)):
            ciss.append(_h(cis[i].get()))
        print("cinf " + String(len(cis)) + " " + _join(ciss, " "))
        print("ccusp " + _on_e(find_cubic_cusp(src4)))

        # Conic: quad approximation and unit arcs.
        k = _next(s) % 6
        var cw = Float32(Int(_next(s) % 1000)) / 1000.0 + 0.5
        var ctol = Float32(Int(_next(s) % 50 + 1)) / 10.0
        var cp0 = _rpt(s)
        var cp1 = _rpt(s)
        var cp2 = cp0
        if k != 0:
            cp2 = _rpt(s)
        var aq = auto_conic_to_quads(cp0, cp1, cp2, cw, ctol)
        if aq:
            var ac = aq.value().copy()
            var n = 2 * ac.len + 1
            var aps = List[String]()
            for i in range(n):
                aps.append(_p(ac.points[i]))
            print("acq " + String(ac.len) + " " + _join(aps, " "))
        else:
            print("acq none")

        var kd = _next(s) % 2
        var dir = DIR_CW if kd == 0 else DIR_CCW
        var us = _rpt(s)
        var ue = _rpt(s)
        var ki = _next(s) % 2
        var utr: Transform
        if ki == 0:
            utr = Transform(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)
        else:
            utr = _rtr(s)
        var arc = build_unit_arc(us, ue, dir, utr)
        if arc:
            var cs = arc.value().copy()
            var parts = List[String]()
            for i in range(len(cs)):
                parts.append(
                    _p(cs[i].p0) + " " + _p(cs[i].p1) + " " + _p(cs[i].p2) + " " + _h(cs[i].weight)
                )
            print("arc " + String(len(cs)) + " " + _join(parts, " ; "))
        else:
            print("arc none")
