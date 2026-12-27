# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/stroke_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of stroke_fast_tests.rs. Hybrid segment counts are exposed via expand_stroke_with_stats
(test_hybrid_segment_counts_are_exposed). Not ported: the scratch-pool trim test
(stroke_scratch_trims_on_active_trim_and_clears_to_zero), since the port has no thread-local pools.

Run: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_shape/tests/test_stroke_fast.mojo
"""
from std.math import cos, sin, isfinite, hypot
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_shape.stroke_core import F2, StrokeStyle, LineCap, LineJoin, Tri, tri_area2_f64, f32_next_up
from rune_shape.stroke_expand import (
    expand_stroke, expand_stroke_into_impl, expand_stroke_with_stats, ExpandStats, MODE_DIRECT, MODE_HYBRID, MODE_PLANAR,
)
from rune_shape.stroke_simple import segments_touch_or_cross

comptime P2 = SIMD[DType.float64, 2]
comptime TAU32: Float32 = 6.2831855


struct Mesh(Copyable):
    var v: List[F2]
    var t: List[Tri]
    var mode: Int

    def __init__(out self):
        self.v = List[F2]()
        self.t = List[Tri]()
        self.mode = 0


def run(pts: List[F2], closed: Bool, width: Float32, style: StrokeStyle) -> Mesh:
    var m = Mesh()
    _ = expand_stroke_into_impl(pts, closed, width, style, m.v, m.t, False, SIMD[DType.float32, 4](0.0), m.mode)
    return m^


def _f64l(*v: Float64) -> List[Float64]:
    var l = List[Float64]()
    for x in v:
        l.append(x)
    return l^


def fl(*v: Float32) -> List[Float32]:
    var l = List[Float32]()
    for x in v:
        l.append(x)
    return l^


def pts(*v: Float32) -> List[F2]:
    var l = List[F2]()
    for i in range(0, len(v), 2):
        l.append(F2(v[i], v[i + 1]))
    return l^


def owns(p: P2, u: P2, v: P2, w: P2) -> Bool:
    var swap = u[0] > v[0] or (u[0] == v[0] and u[1] > v[1])
    var lo = v if swap else u
    var hi = u if swap else v
    var e0 = hi[0] - lo[0]
    var e1 = hi[1] - lo[1]
    var side = e0 * (w[1] - lo[1]) - e1 * (w[0] - lo[0])
    var val = e0 * (p[1] - lo[1]) - e1 * (p[0] - lo[0])
    return val >= 0.0 if side > 0.0 else val < 0.0


def to64(p: F2) -> P2:
    return P2(Float64(p[0]), Float64(p[1]))


def hits64(m: Mesh, p: P2) -> Int:
    var n = 0
    for i in range(len(m.t)):
        var a = to64(m.v[m.t[i].a])
        var b = to64(m.v[m.t[i].b])
        var c = to64(m.v[m.t[i].c])
        if owns(p, a, b, c) and owns(p, b, c, a) and owns(p, c, a, b):
            n += 1
    return n


def hits_at(m: Mesh, p: F2) -> Int:
    # f32 ownership test; the f32 inputs are exact in f64 and the products below are done in f32.
    var n = 0
    for i in range(len(m.t)):
        var a = m.v[m.t[i].a]
        var b = m.v[m.t[i].b]
        var c = m.v[m.t[i].c]
        if owns32(p, a, b, c) and owns32(p, b, c, a) and owns32(p, c, a, b):
            n += 1
    return n


def owns32(p: F2, u: F2, v: F2, w: F2) -> Bool:
    var swap = u[0] > v[0] or (u[0] == v[0] and u[1] > v[1])
    var lo = v if swap else u
    var hi = u if swap else v
    var e0 = hi[0] - lo[0]
    var e1 = hi[1] - lo[1]
    var side = e0 * (w[1] - lo[1]) - e1 * (w[0] - lo[0])
    var val = e0 * (p[1] - lo[1]) - e1 * (p[0] - lo[0])
    return val >= 0.0 if side > 0.0 else val < 0.0


def all_finite(v: List[F2]) -> Bool:
    for i in range(len(v)):
        if not isfinite(v[i][0]) or not isfinite(v[i][1]):
            return False
    return True


def positive_area(m: Mesh) -> Bool:
    for i in range(len(m.t)):
        var a2 = tri_area2_f64(m.v[m.t[i].a], m.v[m.t[i].b], m.v[m.t[i].c])
        if not (isfinite(a2) and a2 > 0.0):
            return False
    return True


def no_double_cover_grid(m: Mesh, cx: Float64, cy: Float64, n: Int, step: Float64) raises -> Int:
    var covered = 0
    for iy in range(-n, n + 1):
        for ix in range(-n, n + 1):
            var h = hits64(m, P2(cx + Float64(ix) * step, cy + Float64(iy) * step))
            assert_true(h <= 1)
            if h == 1:
                covered += 1
    return covered


def test_large_1024_segment_open_and_closed_polylines_expand_in_linear_tri_count_without_overlap() raises:
    var open_wave = List[F2]()
    for i in range(1025):
        var t = Float32(i)
        open_wave.append(F2(t * 2.5, 40.0 + sin(t * 0.04) * 24.0))
    var closed_loop = List[F2]()
    for i in range(1024):
        var ang = TAU32 * Float32(i) / 1024.0
        var r = 320.0 + sin(ang * 5.0) * 18.0
        closed_loop.append(F2(400.0 + r * cos(ang), 400.0 + r * sin(ang)))
    var open_idx = List[Int]()
    open_idx.append(1)
    open_idx.append(128)
    open_idx.append(512)
    open_idx.append(896)
    open_idx.append(1023)
    var closed_idx = List[Int]()
    closed_idx.append(0)
    closed_idx.append(256)
    closed_idx.append(512)
    closed_idx.append(768)
    for ci in range(3):
        var cap = LineCap.Butt if ci == 0 else (LineCap.Round if ci == 1 else LineCap.Square)
        for ji in range(3):
            var join = LineJoin.Miter if ji == 0 else (LineJoin.Round if ji == 1 else LineJoin.Bevel)
            var style = StrokeStyle().with_cap(cap).with_join(join)
            var o = run(open_wave, False, 3.0, style)
            assert_equal(o.mode, MODE_DIRECT)
            assert_true(all_finite(o.v))
            assert_true(len(o.t) > 0 and len(o.t) <= 6 * 1024 + 128)
            for i in range(len(o.t)):
                assert_true(o.t[i].a < len(o.v) and o.t[i].b < len(o.v) and o.t[i].c < len(o.v))
            for k in range(len(open_idx)):
                assert_equal(hits_at(o, open_wave[open_idx[k]]), 1)
            var c = run(closed_loop, True, 3.0, style)
            assert_equal(c.mode, MODE_DIRECT)
            assert_true(all_finite(c.v))
            assert_true(len(c.t) > 0 and len(c.t) <= 6 * 1024 + 128)
            for k in range(len(closed_idx)):
                assert_equal(hits_at(c, closed_loop[closed_idx[k]]), 1)
            assert_equal(hits_at(c, F2(400.0, 400.0)), 0)


def test_large_self_crossing_hairpin_and_coincident_polylines_never_double_cover() raises:
    var fig8 = List[F2]()
    for i in range(1024):
        var t = TAU32 * Float32(i) / 1024.0
        fig8.append(F2(200.0 + 140.0 * sin(t), 200.0 + 70.0 * sin(2.0 * t)))
    var round = StrokeStyle().with_cap(LineCap.Round).with_join(LineJoin.Round)
    var f = run(fig8, True, 4.0, round)
    assert_equal(f.mode, MODE_PLANAR)
    assert_true(all_finite(f.v) and len(f.t) > 0)
    assert_equal(hits_at(f, F2(200.0, 200.0)), 1)
    assert_equal(hits_at(f, fig8[128]), 1)
    assert_equal(hits_at(f, fig8[640]), 1)
    var zig = List[F2]()
    for i in range(32):
        var x = Float32(i) * 2.0
        var y = Float32(0.0) if i % 2 == 0 else Float32(18.0)
        zig.append(F2(x, y))
        if i % 5 == 0:
            zig.append(F2(x, y))
    var z = run(zig, False, 6.0, round)
    assert_equal(z.mode, MODE_PLANAR)
    assert_true(all_finite(z.v) and len(z.t) > 0)
    var probes = pts(4.0, 9.0, 16.0, 9.0, 32.0, 9.0, 56.0, 9.0)
    for i in range(4):
        assert_true(hits_at(z, probes[i]) <= 1)


def test_dashed_1024_segment_polyline_and_buffer_reuse_match() raises:
    var p = List[F2]()
    for i in range(1025):
        p.append(F2(Float32(i) * 3.0, 30.0 + sin(Float32(i) * 0.05) * 14.0))
    var dashed = StrokeStyle().with_cap(LineCap.Square).with_join(LineJoin.Bevel).with_dash_array(fl(12.0, 8.0)).with_dash_offset(3.0)
    var m1 = run(p, False, 3.0, dashed)
    assert_equal(m1.mode, MODE_DIRECT)
    assert_true(all_finite(m1.v) and len(m1.t) > 0)
    var rv = List[F2]()
    var rt = List[Tri]()
    for _ in range(3):
        var md = 0
        _ = expand_stroke_into_impl(p, False, 3.0, dashed, rv, rt, False, SIMD[DType.float32, 4](0.0), md)
        assert_equal(len(rv), len(m1.v))
        for i in range(len(rv)):
            assert_true(rv[i][0] == m1.v[i][0] and rv[i][1] == m1.v[i][1])
        assert_equal(len(rt), len(m1.t))
        for i in range(len(rt)):
            assert_true(rt[i].a == m1.t[i].a and rt[i].b == m1.t[i].b and rt[i].c == m1.t[i].c and rt[i].mask == m1.t[i].mask)


def test_large_coordinate_post_anchor_f32_rounding_never_flips_or_overlaps_triangles() raises:
    var px = Float32(8388624.0)
    var p = pts(px - 2.0, px - 4.0, px, px, px - 4.0, px - 3.0)
    var style = StrokeStyle().with_cap(LineCap.Butt).with_join(LineJoin.Bevel)
    var m = run(p, False, 2.0, style)
    assert_true(m.mode != MODE_DIRECT)
    assert_true(all_finite(m.v) and len(m.t) > 0)
    assert_true(positive_area(m))
    assert_true(no_double_cover_grid(m, Float64(px) - 2.0, Float64(px) - 2.0, 24, 0.25) > 0)


def test_serpentine_parallel_runs_verify_on_direct_path() raises:
    var p = List[F2]()
    for row in range(64):
        var y = Float32(row) * 8.0
        if row % 2 == 0:
            p.append(F2(0.0, y))
            p.append(F2(400.0, y))
        else:
            p.append(F2(400.0, y))
            p.append(F2(0.0, y))
    for ji in range(3):
        var join = LineJoin.Miter if ji == 0 else (LineJoin.Bevel if ji == 1 else LineJoin.Round)
        var m = run(p, False, 2.0, StrokeStyle().with_cap(LineCap.Butt).with_join(join))
        assert_equal(m.mode, MODE_DIRECT)
        assert_true(all_finite(m.v) and len(m.t) > 0)
        assert_equal(hits_at(m, F2(200.0, 0.0)), 1)
        assert_equal(hits_at(m, F2(200.0, 248.0)), 1)
        assert_equal(hits_at(m, F2(200.0, 4.0)), 0)


def test_axis_aligned_square_cap_segment_matches_legacy_quad_diagonal_and_aa_masks() raises:
    var p = pts(3.25, 3.25, 9.25, 3.25)
    var m = run(p, False, 2.0, StrokeStyle().with_cap(LineCap.Square).with_join(LineJoin.Miter))
    assert_equal(m.mode, MODE_DIRECT)
    assert_equal(len(m.t), 2)
    var r0 = F2(2.25, 2.25)
    var r1 = F2(10.25, 2.25)
    var l1 = F2(10.25, 4.25)
    var l0 = F2(2.25, 4.25)
    assert_true(m.v[m.t[0].a] == l0 and m.v[m.t[0].b] == r0 and m.v[m.t[0].c] == r1)
    assert_equal(m.t[0].mask, 0b011)
    assert_true(m.v[m.t[1].a] == r1 and m.v[m.t[1].b] == l1 and m.v[m.t[1].c] == l0)
    assert_equal(m.t[1].mask, 0b011)


def test_large_coordinate_dashed_f32_ulp_rounding_never_double_covers() raises:
    var px = Float32(8388624.0)
    var p = pts(px, px, px + 15.0, px + 20.0, px + 15.0, px + 24.0, px, px + 4.0)
    var style = StrokeStyle().with_cap(LineCap.Butt).with_join(LineJoin.Bevel).with_dash_array(fl(25.0, 4.0))
    var r = expand_stroke(p, False, 2.0, style)
    var m = Mesh()
    m.v = r[0].copy()
    m.t = r[1].copy()
    assert_true(all_finite(m.v) and len(m.t) > 0)
    assert_true(positive_area(m))
    var ex = P2(Float64(px) + 5.5, Float64(px) + 9.5)
    assert_true(hits64(m, ex) <= 1)
    assert_true(no_double_cover_grid(m, ex[0], ex[1], 24, 0.25) > 0)
    var horiz = pts(px, px, px + 20.0, px, px + 20.0, px + 2.0, px, px + 2.0)
    var hr = expand_stroke(horiz, False, 1.9, StrokeStyle().with_cap(LineCap.Butt).with_dash_array(fl(20.0, 2.0)))
    var hm = Mesh()
    hm.v = hr[0].copy()
    hm.t = hr[1].copy()
    assert_true(all_finite(hm.v) and len(hm.t) > 0)
    for ix in range(41):
        for iy in range(-4, 13):
            assert_true(hits64(hm, P2(Float64(px) + Float64(ix) * 0.5, Float64(px) + Float64(iy) * 0.25)) <= 1)


def test_collinear_midpoint_square_cap_collapses_to_exact_legacy_aa_coverage() raises:
    var pm = pts(3.25, 3.25, 6.25, 3.25, 9.25, 3.25)
    var pr = pts(3.25, 3.25, 9.25, 3.25)
    var style = StrokeStyle().with_cap(LineCap.Square).with_join(LineJoin.Miter)
    var m = run(pm, False, 2.0, style)
    var rf = run(pr, False, 2.0, style)
    assert_equal(m.mode, MODE_DIRECT)
    assert_equal(rf.mode, MODE_DIRECT)
    assert_equal(len(m.v), len(rf.v))
    for i in range(len(m.v)):
        assert_true(m.v[i][0] == rf.v[i][0] and m.v[i][1] == rf.v[i][1])
    assert_equal(len(m.t), len(rf.t))
    for i in range(len(m.t)):
        assert_true(m.t[i].a == rf.t[i].a and m.t[i].b == rf.t[i].b and m.t[i].c == rf.t[i].c and m.t[i].mask == rf.t[i].mask)
    assert_equal(len(m.t), 2)
    var probe = F2(9.5, 2.5)
    var cov = Float64(0.0)
    for i in range(len(m.t)):
        var a = m.v[m.t[i].a]
        var b = m.v[m.t[i].b]
        var c = m.v[m.t[i].c]
        if not (owns32(probe, a, b, c) and owns32(probe, b, c, a) and owns32(probe, c, a, b)):
            continue
        var min_d = Float64(1e300)
        for e in range(3):
            if (m.t[i].mask & UInt32(1 << e)) == 0:
                continue
            var u = a if e == 0 else (b if e == 1 else c)
            var w = b if e == 0 else (c if e == 1 else a)
            var ex = Float64(w[0]) - Float64(u[0])
            var ey = Float64(w[1]) - Float64(u[1])
            var d = (ex * (Float64(probe[1]) - Float64(u[1])) - ey * (Float64(probe[0]) - Float64(u[0]))) / hypot(ex, ey)
            min_d = min(min_d, d)
        cov += min(max(min_d + 0.5, 0.0), 1.0)
    assert_true(abs(cov - 1.0) <= 1e-6)
    var reversal = pts(0.0, 0.0, 10.0, 0.0, 0.0, 0.0)
    var rr = run(reversal, False, 4.0, StrokeStyle().with_cap(LineCap.Butt).with_join(LineJoin.Round))
    assert_true(all_finite(rr.v))
    assert_equal(hits_at(rr, F2(11.0, 0.0)), 1)


def test_collinear_subdivisions_collapse_and_hit_direct_fast_path() raises:
    var p = List[F2]()
    for i in range(101):
        p.append(F2(Float32(i) * 0.001, 0.0))
    p.append(F2(1000.1, 0.0))
    for ci in range(3):
        var cap = LineCap.Butt if ci == 0 else (LineCap.Square if ci == 1 else LineCap.Round)
        var m = run(p, False, 2.0, StrokeStyle().with_cap(cap).with_join(LineJoin.Miter))
        assert_equal(m.mode, MODE_DIRECT)
        assert_true(all_finite(m.v))
        if ci != 2:
            assert_equal(len(m.t), 2)
        assert_equal(hits_at(m, F2(0.05, 0.0)), 1)
        assert_equal(hits_at(m, F2(500.0, 0.0)), 1)
    p.append(F2(1000.1, 50.0))
    var b = run(p, False, 2.0, StrokeStyle().with_cap(LineCap.Butt).with_join(LineJoin.Bevel))
    assert_equal(b.mode, MODE_DIRECT)
    assert_true(all_finite(b.v))
    assert_equal(len(b.t), 5)
    assert_equal(hits_at(b, F2(1000.1, 25.0)), 1)


def test_moderate_coordinate_dashed_f32_rounding_never_double_covers() raises:
    var p = pts(520.0, 520.0, 523.0, 524.0, 523.0, 529.0, 520.0, 525.0)
    var width = Float32(3.0) - Float32(1.0) / 65536.0
    var r = expand_stroke(p, False, width, StrokeStyle().with_cap(LineCap.Butt).with_dash_array(fl(5.0, 5.0)))
    var m = Mesh()
    m.v = r[0].copy()
    m.t = r[1].copy()
    assert_true(all_finite(m.v) and len(m.t) > 0)
    assert_true(positive_area(m))
    var center = P2(521.5, 524.5)
    assert_true(hits64(m, center) <= 1)
    assert_true(no_double_cover_grid(m, center[0], center[1], 24, 0.125) > 0)
    _ = no_double_cover_grid(m, center[0], center[1], 8, 1e-5)


def ring1024(cx: Float32, cy: Float32, r: Float32, n: Int) -> List[F2]:
    var l = List[F2]()
    for i in range(n):
        var ang = TAU32 * Float32(i) / 1024.0
        l.append(F2(cx + r * cos(ang), cy + r * sin(ang)))
    return l^


def test_closed_1024_miter_near_straight_and_displaced_anchor_avoid_full_planar_without_overlap() raises:
    var miter = StrokeStyle().with_cap(LineCap.Butt).with_join(LineJoin.Miter)
    var clean = ring1024(326.0, 344.0, 260.0, 1024)
    clean[0] = F2(clean[0][0] + 12.0, clean[0][1])
    var d = run(clean, True, 2.0, miter)
    assert_equal(d.mode, MODE_DIRECT)
    assert_true(all_finite(d.v) and len(d.t) <= 2 * 1024 + 64 and positive_area(d))
    var idx = List[Int]()
    idx.append(0)
    idx.append(1)
    idx.append(2)
    idx.append(256)
    idx.append(512)
    idx.append(768)
    idx.append(1023)
    for k in range(len(idx)):
        assert_equal(hits_at(d, clean[idx[k]]), 1)
    assert_equal(hits_at(d, F2(326.0, 344.0)), 0)

    var drags = pts(20.0, 0.0, 40.0, 20.0, 0.0, 25.0, -24.0, 8.0)
    for k in range(4):
        var pp = ring1024(326.0, 344.0, 200.0, 1024)
        pp[0] = F2(pp[0][0] + drags[k][0], pp[0][1] + drags[k][1])
        var h = run(pp, True, 2.66, miter)
        assert_equal(h.mode, MODE_HYBRID)
        assert_true(all_finite(h.v) and len(h.t) > 0 and positive_area(h))
        assert_true(no_double_cover_grid(h, Float64(pp[0][0]), Float64(pp[0][1]), 24, 0.5) > 0)
        var ai = List[Int]()
        ai.append(64)
        ai.append(256)
        ai.append(512)
        ai.append(768)
        for j in range(4):
            assert_equal(hits_at(h, pp[ai[j]]), 1)
        assert_equal(hits_at(h, F2(326.0, 344.0)), 0)

    var open_loop = List[F2]()
    for i in range(1025):
        var ang = TAU32 * Float32(i % 1024) / 1024.0
        open_loop.append(F2(326.0 + 200.0 * cos(ang), 344.0 + 200.0 * sin(ang)))
    var o = run(open_loop, False, 2.0, miter)
    assert_equal(o.mode, MODE_HYBRID)
    assert_true(all_finite(o.v))
    assert_true(hits_at(o, open_loop[0]) <= 1)
    assert_equal(hits_at(o, F2(open_loop[0][0] - 0.25, open_loop[0][1])), 1)
    assert_equal(hits_at(o, open_loop[512]), 1)

    var crossed = ring1024(326.0, 344.0, 200.0, 1024)
    crossed[0] = F2(crossed[0][0] - 480.0, crossed[0][1])
    var x = run(crossed, True, 2.66, miter)
    assert_equal(x.mode, MODE_PLANAR)
    assert_true(all_finite(x.v) and len(x.t) > 0)
    for iy in range(-8, 9):
        for ix in range(-8, 9):
            assert_true(hits64(x, P2(126.0 + Float64(ix) * 0.5, 344.0 + Float64(iy) * 0.5)) <= 1)


def test_grazing_angle_65536_span_crossing_fails_closed_to_planar_without_double_cover() raises:
    var eps_y = Float64(1.4901161193847656e-08)  # 2^-26
    assert_true(segments_touch_or_cross(P2(0.0, 0.0), P2(65536.0, 0.0), P2(0.0, -eps_y), P2(65536.0, eps_y)))
    assert_false(segments_touch_or_cross(P2(0.0, 0.0), P2(65536.0, 0.0), P2(0.0, 2.0), P2(65536.0, 2.0)))
    assert_false(segments_touch_or_cross(P2(0.0, 0.0), P2(65536.0, 65536.0), P2(1.0, -1.0), P2(65537.0, 65535.0)))
    var p = pts(0.0, -0.25, 65536.0, -0.25, 65536.0, 4.0, 65520.0, 4.0, 65520.0, f32_next_up(0.25), 0.0, (-f32_next_up(-0.25)))
    var m = run(p, False, 0.5, StrokeStyle().with_cap(LineCap.Butt).with_join(LineJoin.Bevel))
    assert_equal(m.mode, MODE_PLANAR)
    assert_true(all_finite(m.v) and len(m.t) > 0 and positive_area(m))
    var xs = _f64l(1000.0, 10000.0, 21840.0, 32768.0, 50000.0)
    var ys = _f64l(-0.25, -0.05, 0.0, 0.05, 0.25)
    var covered = 0
    for i in range(5):
        for j in range(5):
            var h = hits64(m, P2(xs[i], ys[j]))
            assert_true(h <= 1)
            if h == 1:
                covered += 1
    assert_true(covered > 0)


def test_tight_overlapping_spiral_fails_closed_without_double_cover() raises:
    var p = List[F2]()
    for i in range(256):
        var t = TAU32 * 4.0 * Float32(i) / 255.0
        var r = 6.0 + 3.0 * (t / TAU32)
        p.append(F2(100.0 + r * cos(t), 100.0 + r * sin(t)))
    var m = run(p, False, 5.0, StrokeStyle().with_cap(LineCap.Round).with_join(LineJoin.Round))
    assert_equal(m.mode, MODE_PLANAR)
    assert_true(all_finite(m.v) and len(m.t) > 0 and positive_area(m))
    assert_true(no_double_cover_grid(m, 100.0, 100.0, 22, 1.0) > 0)


def test_hybrid_segment_counts_are_exposed() raises:
    """Upstream stroke_fast_tests: ExpandMode::Hybrid carries direct_segs and patch_segs."""
    var miter = StrokeStyle().with_cap(LineCap.Butt).with_join(LineJoin.Miter)
    var drags = pts(20.0, 0.0, 40.0, 20.0, 0.0, 25.0, -24.0, 8.0)
    for k in range(4):
        var pp = ring1024(326.0, 344.0, 200.0, 1024)
        pp[0] = F2(pp[0][0] + drags[k][0], pp[0][1] + drags[k][1])
        var r = expand_stroke_with_stats(pp, True, 2.66, miter)
        var st = r[2]
        assert_equal(st.mode, MODE_HYBRID)
        assert_true(st.direct_segs >= 950 and st.patch_segs <= 74)
        assert_equal(st.direct_segs + st.patch_segs, 1024)
    var open_loop = List[F2]()
    for i in range(1025):
        var ang = TAU32 * Float32(i % 1024) / 1024.0
        open_loop.append(F2(326.0 + 200.0 * cos(ang), 344.0 + 200.0 * sin(ang)))
    var o = expand_stroke_with_stats(open_loop, False, 2.0, miter)
    assert_equal(o[2].mode, MODE_HYBRID)
    assert_true(o[2].direct_segs >= 990 and o[2].patch_segs <= 34)
    # Non-hybrid results carry zero counts.
    var plain = List[F2]()
    plain.append(F2(0.0, 0.0))
    plain.append(F2(40.0, 0.0))
    plain.append(F2(40.0, 30.0))
    var d = expand_stroke_with_stats(plain, False, 4.0, miter)
    assert_equal(d[2].mode, MODE_DIRECT)
    assert_equal(d[2].direct_segs, 0)
    assert_equal(d[2].patch_segs, 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
