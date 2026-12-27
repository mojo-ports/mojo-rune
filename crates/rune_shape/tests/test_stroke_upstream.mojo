# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/stroke_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of stroke_tests.rs. shape_styled_builders_overlaps_rotate_and_trim exercises the Shape
styled-stroke builders (test_shape_styled_builders_overlaps_rotate_and_trim, last in this file).

Run: pixi run mojo run --Werror --fp-mode contract=off -I shape_stroke -I alloc -I core \
        shape_stroke/test_stroke_upstream.mojo
"""
from std.math import abs, hypot, isfinite, nan, inf, sin, cos
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_shape.stroke_core import (
    F2, StrokeStyle, LineCap, LineJoin, Tri, MAX_STROKE_COORD, MAX_STROKE_SPAN, MAX_STROKE_WIDTH,
    MAX_MITER_LIMIT, DEFAULT_MITER_LIMIT, MAX_STROKE_DASH_ARRAY,
)
from rune_shape.stroke_expand import expand_stroke, expand_stroke_into_impl, expand_opaque_dashed_stroke_into_impl
from rune_core.color import Color
from rune_shape.shape import Shape, OP_STROKE_STYLED
from rune_shape.svg_path import path_from_svg
from rune_shape.stroke_dash import DashScratch, dash_polyline_into, dash_straight_segment, prefix_period_jump, DASH_SOLID, STRAIGHT_SOLID

comptime P2 = SIMD[DType.float64, 2]
comptime B4 = SIMD[DType.float64, 4]
comptime C4 = SIMD[DType.float32, 4]


def pts(*v: Float32) -> List[F2]:
    var l = List[F2]()
    for i in range(0, len(v), 2):
        l.append(F2(v[i], v[i + 1]))
    return l^


def fl(*v: Float32) -> List[Float32]:
    var l = List[Float32]()
    for x in v:
        l.append(x)
    return l^


def owns(p: F2, u: F2, v: F2, w: F2) -> Bool:
    var swap = u[0] > v[0] or (u[0] == v[0] and u[1] > v[1])
    var lo = v if swap else u
    var hi = u if swap else v
    var e0 = hi[0] - lo[0]
    var e1 = hi[1] - lo[1]
    var side = e0 * (w[1] - lo[1]) - e1 * (w[0] - lo[0])
    var val = e0 * (p[1] - lo[1]) - e1 * (p[0] - lo[0])
    return val >= 0.0 if side > 0.0 else val < 0.0


def hits_at(verts: List[F2], tris: List[Tri], p: F2) -> Int:
    var n = 0
    for i in range(len(tris)):
        var a = verts[tris[i].a]
        var b = verts[tris[i].b]
        var c = verts[tris[i].c]
        if owns(p, a, b, c) and owns(p, b, c, a) and owns(p, c, a, b):
            n += 1
    return n


def mesh_area(verts: List[F2], tris: List[Tri]) -> Float64:
    var s = Float64(0.0)
    for i in range(len(tris)):
        var pa = verts[tris[i].a]
        var pb = verts[tris[i].b]
        var pc = verts[tris[i].c]
        var cross = (Float64(pb[0]) - Float64(pa[0])) * (Float64(pc[1]) - Float64(pa[1])) - (Float64(pb[1]) - Float64(pa[1])) * (Float64(pc[0]) - Float64(pa[0]))
        s += abs(cross) * 0.5
    return s


def dist_to_seg(p: P2, a: P2, b: P2) -> Float64:
    var dx = b[0] - a[0]
    var dy = b[1] - a[1]
    var l2 = dx * dx + dy * dy
    if l2 == 0.0:
        return hypot(p[0] - a[0], p[1] - a[1])
    var t = ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / l2
    t = min(max(t, 0.0), 1.0)
    return hypot(p[0] - (a[0] + t * dx), p[1] - (a[1] + t * dy))


def dist_to_polyline(p: List[F2], closed: Bool, q: P2) -> Float64:
    var best = Float64(1e300)
    var n = len(p)
    var edges = n if closed else n - 1
    for i in range(edges):
        var a = P2(Float64(p[i][0]), Float64(p[i][1]))
        var b = P2(Float64(p[(i + 1) % n][0]), Float64(p[(i + 1) % n][1]))
        best = min(best, dist_to_seg(q, a, b))
    return best


def all_finite(v: List[F2]) -> Bool:
    for i in range(len(v)):
        if not isfinite(v[i][0]) or not isfinite(v[i][1]):
            return False
    return True


def cap_style(cap: LineCap) -> StrokeStyle:
    return StrokeStyle().with_cap(cap)


def test_square_cap_extends_by_half_width_and_matches_area() raises:
    var line = pts(10.0, 20.0, 30.0, 20.0)
    var width = Float32(6.0)
    var b = expand_stroke(line, False, width, cap_style(LineCap.Butt))
    var s = expand_stroke(line, False, width, cap_style(LineCap.Square))
    var r = expand_stroke(line, False, width, cap_style(LineCap.Round))
    assert_true(all_finite(s[0]))
    assert_true(abs(mesh_area(b[0], b[1]) - 120.0) < 1e-2)
    assert_true(abs(mesh_area(s[0], s[1]) - 156.0) < 1e-2)
    var ra = mesh_area(r[0], r[1])
    assert_true(ra > 142.0 and ra < 150.0)
    var probes = pts(7.5, 17.5, 7.5, 22.5, 32.5, 17.5, 32.5, 22.5)
    for i in range(4):
        assert_equal(hits_at(b[0], b[1], probes[i]), 0)
        assert_equal(hits_at(s[0], s[1], probes[i]), 1)
        assert_equal(hits_at(r[0], r[1], probes[i]), 0)
    assert_equal(hits_at(s[0], s[1], F2(6.5, 20.0)), 0)
    assert_equal(hits_at(s[0], s[1], F2(33.5, 20.0)), 0)
    var dot = pts(15.0, 15.0, 15.0, 15.0)
    assert_equal(len(expand_stroke(dot, False, width, cap_style(LineCap.Butt))[1]), 0)
    var ds = expand_stroke(dot, False, width, cap_style(LineCap.Square))
    assert_true(abs(mesh_area(ds[0], ds[1]) - 36.0) < 1e-2)
    assert_equal(hits_at(ds[0], ds[1], F2(17.5, 17.5)), 1)
    var dr = expand_stroke(dot, False, width, cap_style(LineCap.Round))
    assert_true(len(dr[1]) > 0)
    assert_equal(hits_at(dr[0], dr[1], F2(15.0, 15.0)), 1)
    assert_equal(hits_at(dr[0], dr[1], F2(17.8, 17.8)), 0)


def join_style(j: LineJoin) -> StrokeStyle:
    return StrokeStyle().with_cap(LineCap.Butt).with_join(j)


def test_miter_round_bevel_joins_and_miter_limit_threshold() raises:
    var left = pts(0.0, 10.0, 20.0, 10.0, 20.0, 30.0)
    var m = expand_stroke(left, False, 8.0, join_style(LineJoin.Miter))
    var r = expand_stroke(left, False, 8.0, join_style(LineJoin.Round))
    var b = expand_stroke(left, False, 8.0, join_style(LineJoin.Bevel))
    var c = expand_stroke(left, False, 8.0, join_style(LineJoin.Miter).with_miter_limit(1.4))
    var tip = F2(23.5, 6.5)
    assert_equal(hits_at(m[0], m[1], tip), 1)
    assert_equal(hits_at(r[0], r[1], tip), 0)
    assert_equal(hits_at(b[0], b[1], tip), 0)
    assert_equal(hits_at(c[0], c[1], tip), 0)
    var arc = F2(22.5, 7.5)
    assert_equal(hits_at(m[0], m[1], arc), 1)
    assert_equal(hits_at(r[0], r[1], arc), 1)
    assert_equal(hits_at(b[0], b[1], arc), 0)
    var am = mesh_area(m[0], m[1])
    var ar = mesh_area(r[0], r[1])
    var ab = mesh_area(b[0], b[1])
    var ac = mesh_area(c[0], c[1])
    assert_true(ab < ar and ar < am)
    assert_true(abs(ac - ab) < 1e-2)
    var right = pts(0.0, 30.0, 20.0, 30.0, 20.0, 10.0)
    var rm = expand_stroke(right, False, 8.0, join_style(LineJoin.Miter))
    var rb = expand_stroke(right, False, 8.0, join_style(LineJoin.Bevel))
    assert_equal(hits_at(rm[0], rm[1], F2(23.5, 33.5)), 1)
    assert_equal(hits_at(rb[0], rb[1], F2(23.5, 33.5)), 0)
    var rad = Float32(20.0) * Float32(0.017453292)
    var acute = pts(0.0, 0.0, 40.0, 0.0, 40.0 - 40.0 * cos(rad), 40.0 * sin(rad))
    var d = expand_stroke(acute, False, 4.0, StrokeStyle().with_join(LineJoin.Miter))
    var h = expand_stroke(acute, False, 4.0, StrokeStyle().with_join(LineJoin.Miter).with_miter_limit(6.0))
    assert_true(mesh_area(h[0], h[1]) > mesh_area(d[0], d[1]) + 5.0)
    assert_equal(StrokeStyle().with_miter_limit(0.25).miter_limit, 1.0)
    assert_equal(StrokeStyle().with_miter_limit(1e9).miter_limit, MAX_MITER_LIMIT)
    assert_equal(StrokeStyle().with_miter_limit(nan[DType.float32]()).miter_limit, DEFAULT_MITER_LIMIT)
    assert_equal(StrokeStyle().with_miter_limit(inf[DType.float32]()).miter_limit, DEFAULT_MITER_LIMIT)


def test_non_overlapping_triangles_and_round_coverage_parity() raises:
    var cases = List[List[F2]]()
    cases.append(pts(0.0, 0.0, 16.0, 0.0, 16.0, 16.0))
    cases.append(pts(0.0, 0.0, 16.0, 0.0, 0.0, 12.0, 18.0, 12.0))
    cases.append(pts(0.0, 0.0, 16.0, 0.0, 4.0, 0.0))
    cases.append(pts(0.0, 0.0, 16.0, 0.0, 16.0, 16.0, 0.0, 16.0))
    cases.append(pts(0.0, 0.0, 0.0, 16.0, 16.0, 16.0, 16.0, 0.0))
    cases.append(pts(0.0, 0.0, 10.0, 0.0, 10.0, 10.0, 0.0, 10.0))
    cases.append(pts(0.0, 0.0, 14.0, 0.0))
    cases.append(pts(0.0, 0.0, 16.0, 16.0, 16.0, 0.0, 0.0, 16.0))
    var closed: List[Bool] = [False, False, False, True, True, True, True, True]
    var widths = fl(6.0, 4.0, 4.0, 4.0, 4.0, 14.0, 4.0, 3.6)
    var style = StrokeStyle().with_cap(LineCap.Round).with_join(LineJoin.Round)
    for k in range(8):
        var r = expand_stroke(cases[k], closed[k], widths[k], style)
        assert_true(len(r[1]) > 0)
        assert_true(all_finite(r[0]))
        var hw = Float64(widths[k]) * 0.5
        var x = Float32(-10.0)
        while x <= 26.0:
            var y = Float32(-10.0)
            while y <= 26.0:
                var hits = hits_at(r[0], r[1], F2(x, y))
                assert_true(hits <= 1)
                var d = dist_to_polyline(cases[k], closed[k], P2(Float64(x), Float64(y)))
                if abs(d - hw) > 0.35:
                    var want = 1 if d < hw else 0
                    assert_equal(hits, want)
                y += 1.13
            x += 1.07


def test_dash_array_normalization_offset_and_zero_length_dots() raises:
    var nan32 = nan[DType.float32]()
    var inf32 = inf[DType.float32]()
    var st1 = StrokeStyle().with_dash_array(fl(5.0))
    var a1 = st1.dash_array.copy()
    assert_equal(len(a1), 2)
    assert_true(a1[0] == 5.0 and a1[1] == 5.0)
    var st3 = StrokeStyle().with_dash_array(fl(2.0, 4.0, 6.0))
    var a3 = st3.dash_array.copy()
    assert_equal(len(a3), 6)
    assert_true(a3[0] == 2.0 and a3[3] == 2.0 and a3[5] == 6.0)
    var solids = List[List[Float32]]()
    solids.append(List[Float32]())
    solids.append(fl(0.0))
    solids.append(fl(0.0, 0.0))
    solids.append(fl(4.0, 0.0))
    solids.append(fl(3.0, 0.0, 5.0, 0.0))
    solids.append(fl(-1.0, 2.0))
    solids.append(fl(nan32, 2.0))
    solids.append(fl(inf32, 2.0))
    solids.append(fl(-inf32, 2.0))
    for k in range(len(solids)):
        assert_false(StrokeStyle().with_dash_array(solids[k]).is_dashed())
    var over_even = List[Float32]()
    for _ in range(MAX_STROKE_DASH_ARRAY + 2):
        over_even.append(1.0)
    var over_odd = List[Float32]()
    for _ in range(MAX_STROKE_DASH_ARRAY // 2 + 1):
        over_odd.append(1.0)
    assert_false(StrokeStyle().with_dash_array(over_even).is_dashed())
    assert_false(StrokeStyle().with_dash_array(over_odd).is_dashed())
    assert_equal(StrokeStyle().with_dash_offset(nan32).dash_offset, 0.0)
    assert_equal(StrokeStyle().with_dash_offset(inf32).dash_offset, 0.0)

    var line = pts(0.0, 0.0, 18.0, 0.0)
    var s0 = cap_style(LineCap.Butt).with_dash_array(fl(4.0, 2.0))
    var r0 = expand_stroke(line, False, 2.0, s0)
    assert_equal(hits_at(r0[0], r0[1], F2(2.0, 0.0)), 1)
    assert_equal(hits_at(r0[0], r0[1], F2(5.0, 0.0)), 0)
    assert_equal(hits_at(r0[0], r0[1], F2(8.0, 0.0)), 1)
    assert_equal(hits_at(r0[0], r0[1], F2(11.0, 0.0)), 0)
    var rp = expand_stroke(line, False, 2.0, s0.copy().with_dash_offset(4.0))
    var rn = expand_stroke(line, False, 2.0, s0.copy().with_dash_offset(-2.0))
    var xs = fl(1.0, 4.0, 7.0, 10.0, 13.0, 16.0)
    for i in range(6):
        assert_equal(hits_at(rp[0], rp[1], F2(xs[i], 0.0)), hits_at(rn[0], rn[1], F2(xs[i], 0.0)))
    assert_equal(hits_at(rp[0], rp[1], F2(1.0, 0.0)), 0)
    assert_equal(hits_at(rp[0], rp[1], F2(4.0, 0.0)), 1)

    var line16 = pts(0.0, 0.0, 16.0, 0.0)
    var dot_butt = cap_style(LineCap.Butt).with_dash_array(fl(0.0, 8.0))
    assert_equal(len(expand_stroke(line16, False, 4.0, dot_butt)[1]), 0)
    for k in range(2):
        var cap = LineCap.Round if k == 0 else LineCap.Square
        var rd = expand_stroke(line16, False, 4.0, cap_style(cap).with_dash_array(fl(0.0, 8.0)))
        assert_equal(hits_at(rd[0], rd[1], F2(0.0, 0.0)), 1)
        assert_equal(hits_at(rd[0], rd[1], F2(4.0, 0.0)), 0)
        assert_equal(hits_at(rd[0], rd[1], F2(8.0, 0.0)), 1)
        assert_equal(hits_at(rd[0], rd[1], F2(12.0, 0.0)), 0)
        assert_equal(hits_at(rd[0], rd[1], F2(16.0, 0.0)), 1)


def test_closed_dash_wraps_with_proper_join_and_microscopic_dashes_fall_back() raises:
    var sq = pts(0.0, 0.0, 10.0, 0.0, 10.0, 10.0, 0.0, 10.0)
    var style = join_style(LineJoin.Miter).with_dash_array(fl(10.0, 10.0)).with_dash_offset(5.0)
    var r = expand_stroke(sq, True, 4.0, style)
    assert_equal(hits_at(r[0], r[1], F2(-1.5, -1.5)), 1)
    assert_equal(hits_at(r[0], r[1], F2(11.5, 11.5)), 1)
    assert_equal(hits_at(r[0], r[1], F2(10.0, 0.0)), 0)
    var l = expand_stroke(sq, True, 4.0, join_style(LineJoin.Miter).with_dash_array(fl(100.0, 10.0)))
    assert_equal(hits_at(l[0], l[1], F2(-1.5, -1.5)), 1)
    var line = pts(0.0, 0.0, 100.0, 0.0)
    var m = expand_stroke(line, False, 2.0, cap_style(LineCap.Butt).with_dash_array(fl(1e-3, 1e-3)))
    assert_true(abs(mesh_area(m[0], m[1]) - 200.0) < 1e-1)
    assert_equal(len(expand_stroke(line, False, 2.0, cap_style(LineCap.Butt).with_dash_array(fl(0.0, 1e-3)))[1]), 0)


def test_hostile_nan_zero_and_huge_coordinate_bounds_are_safe() raises:
    var style = cap_style(LineCap.Square).with_dash_array(fl(4.0, 2.0))
    var nan32 = nan[DType.float32]()
    var inf32 = inf[DType.float32]()
    var ok2 = pts(0.0, 0.0, 10.0, 0.0)
    var cases = List[List[F2]]()
    var widths = List[Float32]()
    cases.append(List[F2]())
    widths.append(2.0)
    cases.append(pts(0.0, 0.0))
    widths.append(2.0)
    for w in fl(0.0, -3.0, nan32, inf32, MAX_STROKE_WIDTH + 1.0):
        cases.append(ok2.copy())
        widths.append(w)
    cases.append(pts(nan32, 0.0, 10.0, 0.0))
    widths.append(2.0)
    cases.append(pts(0.0, inf32, 10.0, 0.0))
    widths.append(2.0)
    cases.append(pts(0.0, -inf32, 10.0, 0.0))
    widths.append(2.0)
    cases.append(pts(0.0, 0.0, MAX_STROKE_SPAN + 10.0, 0.0))
    widths.append(2.0)
    cases.append(pts(MAX_STROKE_COORD * 2.0, 0.0, MAX_STROKE_COORD * 2.0 + 10.0, 0.0))
    widths.append(2.0)
    cases.append(pts(Float32.max_finite, 0.0, -Float32.max_finite, 0.0))
    widths.append(2.0)
    for k in range(len(cases)):
        var r = expand_stroke(cases[k], False, widths[k], style)
        assert_true(len(r[0]) == 0 and len(r[1]) == 0)
    var base = Float32(1000000.0)
    var far = pts(base, base, base + 20.0, base)
    var f = expand_stroke(far, False, 4.0, cap_style(LineCap.Butt))
    assert_true(all_finite(f[0]))
    assert_true(abs(mesh_area(f[0], f[1]) - 80.0) < 1e-1)


def test_styled_stroke_dash_offset_advance() raises:
    # Shape::trimmed advances the style's dash_offset (period 10): 40 units * 10% = 4 -> 1.0 + 4.0.
    var style = cap_style(LineCap.Square).with_join(LineJoin.Miter).with_dash_array(fl(6.0, 4.0)).with_dash_offset(1.0)
    var a = style.copy()
    a.advance_dash_offset(4.0)
    assert_true(abs(a.dash_offset - 5.0) < 1e-3)
    var b = style.copy()
    b.advance_dash_offset(10.0)
    assert_true(abs(b.dash_offset - 1.0) < 1e-3)


struct Clipped(Copyable):
    var ok: Bool
    var culled: Bool
    var segs: List[F2]
    var verts: List[F2]
    var tris: List[Tri]

    def __init__(out self):
        self.ok = False
        self.culled = False
        self.segs = List[F2]()
        self.verts = List[F2]()
        self.tris = List[Tri]()

    def nsegs(self) -> Int:
        return len(self.segs) // 2


def dashed(line: List[F2], width: Float32, cap: LineCap, join: LineJoin, dash: List[Float32], off: Float32, has_clip: Bool, clip: C4) -> Clipped:
    var c = Clipped()
    c.ok = expand_opaque_dashed_stroke_into_impl(
        line, False, width, cap, join, 4.0, dash, off, c.segs, c.verts, c.tris, has_clip, clip, c.culled,
    )
    return c^


def stroke_clipped(line: List[F2], closed: Bool, width: Float32, style: StrokeStyle, mut v: List[F2], mut t: List[Tri], has_clip: Bool, clip: C4) -> Bool:
    var md = 0
    return expand_stroke_into_impl(line, closed, width, style, v, t, has_clip, clip, md)


def test_clipped_dashed_strokes_preserve_phase_and_cull_offscreen() raises:
    var style = cap_style(LineCap.Butt).with_dash_array(fl(2.0, 4.0))
    var clip = C4(0.0, 0.0, 1500.0, 200.0)
    for k in range(2):
        var line = pts(-6000.0, 100.0, 7000.0, 100.0) if k == 0 else pts(-100000.0, 100.0, 100000.0, 100.0)
        var c = dashed(line, 1.0, LineCap.Butt, LineJoin.Miter, fl(2.0, 4.0), 0.0, True, clip)
        assert_true(c.ok and c.culled and len(c.tris) == 0)
        assert_true(c.nsegs() >= 248 and c.nsegs() <= 258)
        assert_true(abs(c.segs[0][0] - (-6.0)) <= 6.0 and abs(c.segs[1][0] - c.segs[0][0] - 2.0) < 1e-4)
        var v = List[F2]()
        var t = List[Tri]()
        assert_true(stroke_clipped(line, False, 1.0, style, v, t, True, clip))
        var area = mesh_area(v, t)
        assert_true(area > 450.0 and area < 560.0)

    var lines = List[List[F2]]()
    lines.append(pts(0.0, 10.0, 600.0, 10.0))
    lines.append(pts(-120.0, -40.0, 480.0, 260.0))
    lines.append(pts(0.0, 20.0, 400.0, 20.0))
    var dashes = List[List[Float32]]()
    dashes.append(fl(2.0, 4.0))
    dashes.append(fl(3.5, 1.5))
    dashes.append(fl(1.3, 2.7))
    var offs = fl(0.0, 0.75, 0.35)
    var x0s = fl(40.0, 103.25, 217.5)
    for k in range(3):
        var rf = dashed(lines[k], 2.0, LineCap.Butt, LineJoin.Miter, dashes[k], offs[k], False, C4(0.0, 0.0, 0.0, 0.0))
        assert_true(rf.ok)
        for xi in range(3):
            var x0 = x0s[xi]
            var got = dashed(lines[k], 2.0, LineCap.Butt, LineJoin.Miter, dashes[k], offs[k], True, C4(x0, -200.0, x0 + 90.0, 400.0))
            assert_true(got.ok and got.culled and got.nsegs() > 0)
            for g in range(got.nsegs()):
                var found = False
                for r in range(rf.nsegs()):
                    var ga = got.segs[2 * g]
                    var gb = got.segs[2 * g + 1]
                    var ra = rf.segs[2 * r]
                    var rb = rf.segs[2 * r + 1]
                    if abs(ga[0] - ra[0]) < 1e-3 and abs(ga[1] - ra[1]) < 1e-3 and abs(gb[0] - rb[0]) < 1e-3 and abs(gb[1] - rb[1]) < 1e-3:
                        found = True
                        break
                assert_true(found)

    var reenter = pts(-50.0, 10.0, 50.0, 10.0, 50.0, 30.0, -50.0, 30.0, -50.0, 50.0, 50.0, 50.0)
    var s4 = cap_style(LineCap.Butt).with_dash_array(fl(4.0, 4.0))
    var cv = List[F2]()
    var ct = List[Tri]()
    var uv = List[F2]()
    var ut = List[Tri]()
    var none = C4(0.0, 0.0, 0.0, 0.0)
    var culled = stroke_clipped(reenter, False, 2.0, s4, cv, ct, True, C4(-10.0, 0.0, 10.0, 60.0))
    _ = stroke_clipped(reenter, False, 2.0, s4, uv, ut, False, none)
    assert_true(culled and len(ct) < len(ut))
    var ys = fl(10.0, 30.0, 50.0)
    var xs = fl(-9.0, -5.0, -1.0, 3.0, 7.0)
    for yi in range(3):
        for xi in range(5):
            assert_equal(hits_at(cv, ct, F2(xs[xi], ys[yi])), hits_at(uv, ut, F2(xs[xi], ys[yi])))
    var miter_poly = pts(0.0, 0.0, 20.0, 2.0, 0.0, 4.0)
    var miter_style = cap_style(LineCap.Butt).with_join(LineJoin.Miter).with_miter_limit(12.0).with_dash_array(fl(50.0, 2.0))
    _ = stroke_clipped(miter_poly, False, 4.0, miter_style, cv, ct, True, C4(21.0, -10.0, 50.0, 14.0))
    _ = stroke_clipped(miter_poly, False, 4.0, miter_style, uv, ut, False, none)
    assert_equal(hits_at(uv, ut, F2(25.0, 2.0)), 1)
    assert_equal(hits_at(cv, ct, F2(25.0, 2.0)), 1)

    var sq = pts(0.0, 0.0, 100.0, 0.0, 100.0, 100.0, 0.0, 100.0)
    var wrap = cap_style(LineCap.Butt).with_join(LineJoin.Miter).with_dash_array(fl(12.0, 8.0)).with_dash_offset(6.0)
    assert_true(stroke_clipped(sq, True, 4.0, wrap, cv, ct, True, C4(-10.0, -10.0, 20.0, 20.0)))
    assert_equal(hits_at(cv, ct, F2(-1.5, -1.5)), 1)
    assert_true(stroke_clipped(sq, True, 4.0, wrap, cv, ct, True, C4(80.0, 80.0, 110.0, 110.0)))
    assert_equal(hits_at(cv, ct, F2(50.0, 50.0)), 0)
    assert_equal(hits_at(cv, ct, F2(0.0, 0.0)), 0)

    var bad = List[C4]()
    bad.append(C4(500.0, 500.0, 600.0, 600.0))
    bad.append(C4(10.0, 10.0, 10.0, 10.0))
    bad.append(C4(20.0, 0.0, 10.0, 10.0))
    var l100 = pts(0.0, 0.0, 100.0, 0.0)
    for k in range(3):
        var c = dashed(l100, 2.0, LineCap.Butt, LineJoin.Miter, fl(2.0, 4.0), 0.0, True, bad[k])
        assert_true(c.ok and c.culled and c.nsegs() == 0 and len(c.tris) == 0)
        assert_true(stroke_clipped(l100, False, 2.0, style, cv, ct, True, bad[k]))
        assert_equal(len(ct), 0)

    var enc = dashed(pts(10.0, 10.0, 30.0, 10.0), 2.0, LineCap.Butt, LineJoin.Miter, fl(2.0, 4.0), 0.0, True, C4(0.0, 0.0, 100.0, 100.0))
    assert_true(enc.ok and not enc.culled and enc.nsegs() == 4)

    var rd = dashed(l100, 2.0, LineCap.Round, LineJoin.Round, fl(0.0, 4.0), 0.0, True, C4(0.0, -5.0, 10.0, 5.0))
    assert_true(rd.ok and rd.culled)
    for i in range(rd.nsegs()):
        assert_true(rd.segs[2 * i][0] <= 16.0)
    var mg = dashed(l100, 2.0, LineCap.Butt, LineJoin.Miter, fl(2.0, 0.0, 2.0, 4.0), 0.0, True, C4(10.0, -5.0, 20.0, 5.0))
    assert_true(mg.ok and mg.culled)
    for i in range(mg.nsegs()):
        assert_true(abs(mg.segs[2 * i + 1][0] - mg.segs[2 * i][0] - 4.0) < 1e-4)

    var micro = cap_style(LineCap.Butt).with_dash_array(fl(1e-3, 1e-3))
    var wide = pts(-1000.0, 0.0, 1000.0, 0.0)
    var mc = dashed(wide, 2.0, LineCap.Butt, LineJoin.Miter, fl(1e-3, 1e-3), 0.0, True, C4(0.0, -5.0, 50.0, 5.0))
    assert_true(not mc.ok and not mc.culled)
    assert_false(stroke_clipped(wide, False, 2.0, micro, cv, ct, True, C4(0.0, -5.0, 50.0, 5.0)))
    assert_true(abs(mesh_area(cv, ct) - 4000.0) < 1.0)

    var ulp_line = pts(-100005.0, 99995.0, 99995.0, -100005.0)
    var tiny = Float32(1.8189894e-12)  # 2^-39
    var ulp_clip = C4(0.0, 0.0, 100.0, 100.0)
    var uc = dashed(ulp_line, 2.0, LineCap.Butt, LineJoin.Round, fl(tiny, tiny), 0.0, True, ulp_clip)
    assert_true(not uc.ok and not uc.culled)
    var ulp_style = cap_style(LineCap.Butt).with_join(LineJoin.Round).with_dash_array(fl(tiny, tiny))
    assert_false(stroke_clipped(ulp_line, False, 2.0, ulp_style, cv, ct, True, ulp_clip))
    assert_true(mesh_area(cv, ct) > 500000.0)

    var end_line = pts(-200005.0, 0.0, -5.0, 0.0)
    for k in range(2):
        var cap = LineCap.Butt if k == 0 else LineCap.Round
        var ec = dashed(end_line, 2.0, cap, LineJoin.Round, fl(tiny, tiny), 0.0, True, ulp_clip)
        assert_true(not ec.ok and not ec.culled)
        var st = cap_style(cap).with_join(LineJoin.Round).with_dash_array(fl(tiny, tiny))
        assert_false(stroke_clipped(end_line, False, 2.0, st, cv, ct, True, ulp_clip))
        assert_true(mesh_area(cv, ct) > 350000.0)

    var scratch = DashScratch()
    var clipped = False
    var near_rect = B4(100000.0 - 1.4551915228366852e-11, -1.0, 100005.0, 1.0)
    var big = List[P2]()
    big.append(P2(-100000.0, 0.0))
    big.append(P2(100000.0, 0.0))
    for k in range(2):
        var cap = LineCap.Butt if k == 0 else LineCap.Round
        assert_equal(dash_polyline_into(big, False, fl(tiny, tiny), 0.0, cap, True, near_rect, clipped, scratch), DASH_SOLID)
        assert_false(clipped)
        var sg = List[F2]()
        assert_equal(dash_straight_segment(end_line[0], end_line[1], fl(tiny, tiny), 0.0, cap, True, near_rect, clipped, sg), STRAIGHT_SOLID)
        assert_false(clipped)
    assert_false(Bool(prefix_period_jump(200000.0 - 1e-12, 200000.0, 3.637978807091713e-12)))

    var merged_line = pts(0.0, 0.0, 40000.0, 0.0)
    var merged_style = cap_style(LineCap.Butt).with_dash_array(fl(2.0, 0.0, 2.0, 4.0))
    for k in range(2):
        var has = k == 1
        var mclip = C4(-100.0, -100.0, 40100.0, 100.0)
        var mm = dashed(merged_line, 2.0, LineCap.Butt, LineJoin.Miter, fl(2.0, 0.0, 2.0, 4.0), 0.0, has, mclip)
        assert_true(mm.ok and not mm.culled and mm.nsegs() == 5000)
        assert_false(stroke_clipped(merged_line, False, 2.0, merged_style, cv, ct, has, mclip))
        assert_true(abs(mesh_area(cv, ct) - 40000.0) < 1.0)

    var sub_eps = cap_style(LineCap.Butt).with_dash_array(fl(2.0, 1e-13))
    var clips = List[C4]()
    clips.append(C4(500.0, 500.0, 600.0, 600.0))
    clips.append(C4(10.0, 10.0, 10.0, 10.0))
    for k in range(2):
        var sc = dashed(l100, 2.0, LineCap.Butt, LineJoin.Miter, fl(2.0, 1e-13), 0.0, True, clips[k])
        assert_true(sc.ok and sc.culled and sc.nsegs() == 0 and len(sc.tris) == 0)
        assert_true(stroke_clipped(l100, False, 2.0, sub_eps, cv, ct, True, clips[k]))
        assert_equal(len(ct), 0)
    var se = dashed(l100, 2.0, LineCap.Butt, LineJoin.Miter, fl(2.0, 1e-13), 0.0, True, C4(0.0, -5.0, 50.0, 5.0))
    assert_true(not se.ok and not se.culled)
    assert_false(stroke_clipped(l100, False, 2.0, sub_eps, cv, ct, True, C4(0.0, -5.0, 50.0, 5.0)))
    assert_true(abs(mesh_area(cv, ct) - 200.0) < 1.0)


def test_shape_styled_builders_overlaps_rotate_and_trim() raises:
    var style = StrokeStyle().with_cap(LineCap.Square).with_join(LineJoin.Miter).with_dash_array([6.0, 4.0]).with_dash_offset(1.0)
    var d = "M 0 0 L 20 0 L 20 20"
    var svg = Shape().stroke_svg_styled(d, 2.0, style.copy(), Color.WHITE())
    var path = Shape().stroke_path_styled(path_from_svg(d), 2.0, style.copy(), Color.WHITE())
    assert_true(svg == path)
    assert_false(svg.overlaps(), "single styled stroke expands cleanly without layer isolation")

    # Non-positive or NaN width is dropped.
    var line = List[F2]()
    line.append(F2(0.0, 0.0))
    line.append(F2(10.0, 0.0))
    var line2 = List[F2]()
    line2.append(F2(0.0, 0.0))
    line2.append(F2(10.0, 0.0))
    assert_true(Shape().stroke_styled(line^, False, 0.0, style.copy(), Color.WHITE()).is_empty())
    assert_true(Shape().stroke_styled(line2^, False, Float32(nan[DType.float32]()), style.copy(), Color.WHITE()).is_empty())

    # Rotation preserves style and transforms points.
    var rot = svg.rotated(Float32(1.5707964), F2(0.0, 0.0))
    assert_equal(len(rot.ops), 1)
    assert_equal(rot.ops[0].kind, OP_STROKE_STYLED)
    assert_true(rot.ops[0].style == style)

    # Trimming from 10% (= 4 units of 40) advances dash_offset from 1.0 -> 5.0.
    var trimmed = svg.trimmed(0.1, 0.9)
    assert_equal(len(trimmed.ops), 1)
    assert_equal(trimmed.ops[0].kind, OP_STROKE_STYLED)
    assert_false(trimmed.ops[0].closed)
    assert_true(abs(trimmed.ops[0].style.dash_offset - 5.0) < 1e-3, "got offset " + String(trimmed.ops[0].style.dash_offset))
    assert_true(svg.drawn(0.0).is_empty())
    assert_true(svg.drawn(1.0) == svg)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
