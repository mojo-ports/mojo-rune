# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/triangulate_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of triangulate_tests.rs against the verbatim legacy ear-clipping reference.

Ported: flat_bvh_handles_empty_singleton_zero_span_and_updates (via FlatBvh.find_first_any, the
predicate-free form). Not ported: the ring-stats counters of
ear_clip_ring_scales_subquadratically (only area and AA-edge assertions are kept), and the
usize fallback itself (fallback.rs; its fixtures are compared through `triangulate`).

Run: pixi run mojo run --Werror -I shape_stroke -I alloc -I core shape_stroke/test_triangulate.mojo
"""
from std.math import cos, sin, hypot, isfinite, nan, inf
from std.testing import assert_equal, assert_true, TestSuite
from rune_shape.stroke_core import FillRule, Tri, Key2
from rune_shape.shape_gradient import F2, F4, rounded_rect_points
from rune_shape.stroke_planar import signed_area2, loop_area2, cross2
from rune_shape.stroke_triangulate import (
    triangulate, triangulate_compound, ear_clip_simple, ear_clip_ring, insert_loop_edges,
    try_triangulate_strictly_convex, MAX_FAST_COORD, X_INDEX_MIN_N, FlatBvh, EMPTY_ITEM,
)

comptime P2 = SIMD[DType.float64, 2]
comptime TAU32: Float32 = 6.2831855


def il(*v: Int) -> List[Int]:
    var l = List[Int]()
    for x in v:
        l.append(x)
    return l^


def ul(*v: Int) -> List[UInt64]:
    var l = List[UInt64]()
    for x in v:
        l.append(UInt64(x))
    return l^


def p2l(*v: P2) -> List[P2]:
    var l = List[P2]()
    for x in v:
        l.append(x)
    return l^


def pl(*pts: F2) -> List[F2]:
    var l = List[F2]()
    for p in pts:
        l.append(p)
    return l^


def shoelace(points: List[F2]) -> Float32:
    var n = len(points)
    var area = Float32(0.0)
    for i in range(n):
        var a = points[i]
        var b = points[(i + 1) % n]
        area += a[0] * b[1] - b[0] * a[1]
    return area


def triangulate_legacy(points: List[F2]) -> List[Tri]:
    var out = List[Tri]()
    var n = len(points)
    if n < 3:
        return out^
    var ccw = shoelace(points) > 0.0
    var ring = il()
    for i in range(n):
        ring.append(i)
    var misses = 0
    var i = 0
    while len(ring) > 3:
        var m = len(ring)
        var ia = ring[(i + m - 1) % m]
        var ib = ring[i % m]
        var ic = ring[(i + 1) % m]
        var a = points[ia]
        var b = points[ib]
        var c = points[ic]
        var convex = _cr(a, b, c, ccw) > 0.0
        var empty = convex
        if convex:
            for q in range(m):
                var k = ring[q]
                if k == ia or k == ib or k == ic:
                    continue
                var p = points[k]
                if _cr(a, b, p, ccw) >= 0.0 and _cr(b, c, p, ccw) >= 0.0 and _cr(c, a, p, ccw) >= 0.0:
                    empty = False
                    break
        if empty or (misses >= m and _cr(a, b, c, ccw) == 0.0):
            if empty:
                out.append(Tri(ia, ib, ic, _mask(n, ia, ib, ic)))
            _ = ring.pop(i % m)
            misses = 0
            i = i % len(ring)
        else:
            misses += 1
            if misses > 2 * m:
                for k in range(1, len(ring) - 1):
                    out.append(Tri(ring[0], ring[k], ring[k + 1], _mask(n, ring[0], ring[k], ring[k + 1])))
                return out^
            i = (i + 1) % m
    out.append(Tri(ring[0], ring[1], ring[2], _mask(n, ring[0], ring[1], ring[2])))
    return out^


def _cr(a: F2, b: F2, c: F2, ccw: Bool) -> Float32:
    var v = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
    return v if ccw else -v


def _bd(n: Int, i: Int, j: Int) -> UInt32:
    return UInt32(1) if ((i + 1) % n == j or (j + 1) % n == i) else UInt32(0)


def _mask(n: Int, a: Int, b: Int, c: Int) -> UInt32:
    return _bd(n, a, b) | (_bd(n, b, c) << 1) | (_bd(n, c, a) << 2)


def same(a: List[Tri], b: List[Tri]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i].a != b[i].a or a[i].b != b[i].b or a[i].c != b[i].c or a[i].mask != b[i].mask:
            return False
    return True


def assert_identical_to_legacy(label: String, points: List[F2]) raises:
    var expected = triangulate_legacy(points)
    var actual = triangulate(points)
    assert_true(same(actual, expected), String(label, ": triangle/mask sequence diverged from legacy"))


def convex_fast_path_accepts(points: List[F2]) -> Bool:
    var n = len(points)
    if n < 4:
        return False
    var area = shoelace(points)
    if not isfinite(area) or area == 0.0:
        return False
    var min_x = Float32(inf[DType.float32]())
    var max_x = -inf[DType.float32]()
    var min_y = inf[DType.float32]()
    var max_y = -inf[DType.float32]()
    for i in range(n):
        var p = points[i]
        if not isfinite(p[0]) or not isfinite(p[1]):
            return False
        min_x = min(min_x, p[0])
        max_x = max(max_x, p[0])
        min_y = min(min_y, p[1])
        max_y = max(max_y, p[1])
    var dx = Float64(max_x) - Float64(min_x)
    var dy = Float64(max_y) - Float64(min_y)
    return Bool(try_triangulate_strictly_convex(points, area > 0.0, dx, dy))


struct Lcg(Copyable):
    var s: UInt64

    def __init__(out self, s: UInt64):
        self.s = s

    def next_f32(mut self) -> Float32:
        self.s = self.s * 6364136223846793005 + 1442695040888963407
        return Float32(Int(self.s >> 40)) / Float32(1 << 24)


def regular_polygon(n: Int, rx: Float32, ry: Float32, off: Float32, cx: Float32, cy: Float32) -> List[F2]:
    var v = List[F2]()
    for i in range(n):
        var theta = off + TAU32 * Float32(i) / Float32(n)
        v.append(F2(cx + rx * cos(theta), cy + ry * sin(theta)))
    return v^


def star_polygon(p: Int, q: Int, radius: Float32) -> List[F2]:
    var v = List[F2]()
    for i in range(p):
        var theta = TAU32 * Float32((i * q) % p) / Float32(p)
        v.append(F2(radius * cos(theta), radius * sin(theta)))
    return v^


def sparkline_area(samples: Int, seed: UInt64, baseline_y: Float32) -> List[F2]:
    var rng = Lcg(seed)
    var pts = List[F2]()
    var y = baseline_y * 0.5
    for i in range(samples):
        y = y + (rng.next_f32() - 0.5) * 12.0
        y = min(max(y, Float32(1.5)), baseline_y - 1.5)
        var x = Float32(200.0) * Float32(i) / Float32(samples - 1)
        pts.append(F2(x, y))
    pts.append(F2(200.0, baseline_y))
    pts.append(F2(0.0, baseline_y))
    return pts^


def reversed(p: List[F2]) -> List[F2]:
    var r = p.copy()
    r.reverse()
    return r^


def test_strictly_convex_polygons_match_legacy_ccw_and_cw() raises:
    var ns = il(3, 4, 5, 6, 7, 8, 16, 19, 20, 32, 64, 128, 256, 300)
    for k in range(len(ns)):
        var n = ns[k]
        var poly = regular_polygon(n, 100.0, 65.0, 0.37, 120.0, 80.0)
        assert_identical_to_legacy(String("convex_ccw_", n), poly)
        if n >= 4:
            assert_true(convex_fast_path_accepts(poly))
        poly.reverse()
        assert_identical_to_legacy(String("convex_cw_", n), poly)
        if n >= 4:
            assert_true(convex_fast_path_accepts(poly))
    var rect = pl(F2(0.0, 0.0), F2(80.0, 0.0), F2(80.0, 40.0), F2(0.0, 40.0))
    assert_true(convex_fast_path_accepts(rect))
    assert_true(convex_fast_path_accepts(reversed(rect)))
    assert_identical_to_legacy("rect_ccw", rect)
    assert_identical_to_legacy("rect_cw", reversed(rect))
    var pent = regular_polygon(5, 50.0, 50.0, 0.0, 0.0, 0.0)
    var tris = triangulate(pent)
    assert_equal(len(tris), 3)
    assert_true(tris[0].a == 4 and tris[0].b == 0 and tris[0].c == 1 and tris[0].mask == 0b011)
    assert_true(tris[1].a == 4 and tris[1].b == 1 and tris[1].c == 2 and tris[1].mask == 0b010)
    assert_true(tris[2].a == 2 and tris[2].b == 3 and tris[2].c == 4 and tris[2].mask == 0b011)
    assert_true(same(tris, triangulate_legacy(pent)))


def test_star_and_multi_winding_polygons_reject_convex_fast_path_and_match_legacy() raises:
    var pq = il(5, 2, 7, 2, 7, 3, 9, 2, 9, 4, 11, 5, 13, 5)
    for k in range(0, len(pq), 2):
        var star = star_polygon(pq[k], pq[k + 1], 100.0)
        assert_true(not convex_fast_path_accepts(star))
        assert_identical_to_legacy(String("star_", pq[k], "_", pq[k + 1]), star)
        star.reverse()
        assert_true(not convex_fast_path_accepts(star))
        assert_identical_to_legacy(String("star_rev_", pq[k], "_", pq[k + 1]), star)
    var tri2 = pl(F2(0.0, 0.0), F2(10.0, 0.0), F2(5.0, 10.0), F2(0.0, 0.0), F2(10.0, 0.0), F2(5.0, 10.0))
    assert_true(not convex_fast_path_accepts(tri2))
    assert_identical_to_legacy("double_wrapped_tri", tri2)
    var sq2 = pl(
        F2(0.0, 0.0), F2(10.0, 0.0), F2(10.0, 10.0), F2(0.0, 10.0),
        F2(0.0, 0.0), F2(10.0, 0.0), F2(10.0, 10.0), F2(0.0, 10.0),
    )
    assert_true(not convex_fast_path_accepts(sq2))
    assert_identical_to_legacy("double_wrapped_sq", sq2)


def test_jagged_sparklines_match_legacy_at_60_140_200_and_300_samples() raises:
    var sizes = il(60, 140, 200, 300)
    var seeds = ul(1, 42, 1337, 99991)
    for a in range(4):
        for b in range(4):
            var pts = sparkline_area(sizes[a], seeds[b], 32.0)
            assert_true(not convex_fast_path_accepts(pts))
            assert_identical_to_legacy(String("spark_", sizes[a], "_s", seeds[b]), pts)
            pts.reverse()
            assert_identical_to_legacy(String("spark_rev_", sizes[a], "_s", seeds[b]), pts)
    var top = List[F2]()
    for i in range(200):
        top.append(F2(Float32(i), 20.0 - abs(sin(Float32(i) * 0.2)) * 18.0 - 1.0))
    var env = top.copy()
    for i in range(len(top) - 1, -1, -1):
        env.append(F2(top[i][0], 40.0 - top[i][1]))
    assert_identical_to_legacy("waveform_400", env)
    env.reverse()
    assert_identical_to_legacy("waveform_400_rev", env)


def test_concave_spiral_and_comb_polygons_match_legacy() raises:
    var l_shape = pl(F2(0.0, 0.0), F2(20.0, 0.0), F2(20.0, 10.0), F2(10.0, 10.0), F2(10.0, 30.0), F2(0.0, 30.0))
    assert_identical_to_legacy("l_shape", l_shape)
    assert_identical_to_legacy("l_shape_rev", reversed(l_shape))
    var steps_l = il(12, 30, 80)
    for k in range(3):
        var steps = steps_l[k]
        var outer = List[F2]()
        var inner = List[F2]()
        for i in range(steps):
            var t = Float32(i)
            var theta = t * 0.45
            var r_out = 10.0 + t * 2.5
            var r_in = r_out - 4.0
            outer.append(F2(r_out * cos(theta), r_out * sin(theta)))
            inner.append(F2(r_in * cos(theta), r_in * sin(theta)))
        var spiral = outer.copy()
        for i in range(len(inner) - 1, -1, -1):
            spiral.append(inner[i])
        assert_identical_to_legacy(String("spiral_", steps), spiral)
        spiral.reverse()
        assert_identical_to_legacy(String("spiral_rev_", steps), spiral)
    var comb = pl(F2(0.0, 100.0))
    for i in range(30):
        var x0 = Float32(i) * 6.0
        comb.append(F2(x0, 0.0))
        comb.append(F2(x0 + 3.0, 0.0))
        comb.append(F2(x0 + 3.0, 85.0))
        comb.append(F2(x0 + 6.0, 85.0))
    comb.append(F2(180.0, 100.0))
    assert_identical_to_legacy("comb_122", comb)
    comb.reverse()
    assert_identical_to_legacy("comb_122_rev", comb)


def test_collinear_duplicate_baseline_contact_and_backtracking_match_legacy() raises:
    var col_sq = pl(
        F2(0.0, 0.0), F2(25.0, 0.0), F2(50.0, 0.0), F2(100.0, 0.0),
        F2(100.0, 50.0), F2(100.0, 100.0), F2(50.0, 100.0), F2(0.0, 100.0),
    )
    assert_true(not convex_fast_path_accepts(col_sq))
    assert_identical_to_legacy("collinear_square", col_sq)
    var sl = il(16, 60, 140)
    for k in range(3):
        var samples = sl[k]
        var rng = Lcg(UInt64(777 + samples))
        for mode in range(4):
            var pts = List[F2]()
            var y = Float32(16.0)
            for i in range(samples):
                var r = rng.next_f32()
                if mode == 0 and i % 5 == 0:
                    y = 32.0
                elif mode == 1 and i % 4 == 0:
                    pass
                else:
                    y = min(max(y + (r - 0.5) * 14.0, Float32(0.0)), Float32(32.0))
                var x = Float32(200.0) * Float32(i) / Float32(samples - 1)
                if mode == 2 and i > 0 and i % 7 == 3:
                    x = pts[len(pts) - 1][0] - 2.5
                pts.append(F2(x, y))
                if mode == 3 and i % 6 == 0:
                    pts.append(F2(x, y))
            pts.append(F2(200.0, 32.0))
            pts.append(F2(0.0, 32.0))
            if mode == 3:
                pts.append(pts[0])
            assert_identical_to_legacy(String("edge_spark_", samples, "_m", mode), pts)
            pts.reverse()
            assert_identical_to_legacy(String("edge_spark_rev_", samples, "_m", mode), pts)


def test_degenerate_non_finite_ill_conditioned_and_adversarial_slivers_match_legacy() raises:
    var nan32 = nan[DType.float32]()
    var inf32 = inf[DType.float32]()
    assert_identical_to_legacy("empty", List[F2]())
    assert_identical_to_legacy("one", pl(F2(1.0, 2.0)))
    assert_identical_to_legacy("two", pl(F2(1.0, 2.0), F2(3.0, 4.0)))
    assert_identical_to_legacy("three_nan", pl(F2(nan32, 0.0), F2(1.0, 0.0), F2(0.0, 1.0)))
    assert_identical_to_legacy("with_nan", pl(F2(0.0, 0.0), F2(10.0, 0.0), F2(nan32, 5.0), F2(10.0, 10.0), F2(0.0, 10.0)))
    assert_identical_to_legacy("with_inf", pl(F2(0.0, 0.0), F2(inf32, 0.0), F2(10.0, 10.0), F2(0.0, 10.0)))
    var big = MAX_FAST_COORD * 100.0
    assert_identical_to_legacy("huge_coords", pl(F2(0.0, 0.0), F2(big, 0.0), F2(big, big), F2(0.0, big)))
    assert_identical_to_legacy("bowtie_zero_area", pl(F2(0.0, 0.0), F2(10.0, 10.0), F2(10.0, 0.0), F2(0.0, 10.0)))
    assert_identical_to_legacy("all_collinear", pl(F2(0.0, 0.0), F2(1.0, 1.0), F2(2.0, 2.0), F2(3.0, 3.0), F2(4.0, 4.0)))
    assert_identical_to_legacy("far_offset_sq", pl(F2(1e6, 1e6), F2(1e6 + 1.0, 1e6), F2(1e6 + 1.0, 1e6 + 1.0), F2(1e6, 1e6 + 1.0)))
    assert_identical_to_legacy("tiny_sq", pl(F2(0.0, 0.0), F2(1e-13, 0.0), F2(1e-13, 1e-13), F2(0.0, 1e-13)))
    assert_identical_to_legacy("neg_zero_sq", pl(F2(-0.0, -0.0), F2(10.0, -0.0), F2(10.0, 10.0), F2(-0.0, 10.0)))
    var sliver = pl(F2(0.0, 0.0), F2(1000.0, 1000.0), F2(500.0, 500.0001), F2(-1.0, -1.0))
    for i in range(24):
        sliver.append(F2(-10.0 - Float32(i), 100.0 + Float32(i) * 5.0))
    assert_identical_to_legacy("adversarial_sliver_28", sliver)
    var rng = Lcg(0xC0FFEE)
    for cse in range(24):
        var n = 8 + cse if cse < 12 else 24 + (cse - 12) * 6
        var pts = List[F2]()
        for _ in range(n):
            var x = rng.next_f32() * 100.0 - 50.0
            var y = rng.next_f32() * 100.0 - 50.0
            pts.append(F2(x, y))
        assert_identical_to_legacy(String("random_self_intersect_", cse, "_n", n), pts)


def test_threshold_boundaries_direct_and_x_indexed_match_legacy() raises:
    var STACK_CAP = 256
    var ns = il(X_INDEX_MIN_N - 2, X_INDEX_MIN_N - 1, X_INDEX_MIN_N, X_INDEX_MIN_N + 1, STACK_CAP - 1, STACK_CAP, STACK_CAP + 1)
    for k in range(len(ns)):
        var n = ns[k]
        var pts = sparkline_area(n - 2, UInt64(555 + n), 40.0)
        assert_equal(len(pts), n)
        var expected = triangulate_legacy(pts)
        assert_true(same(triangulate(pts), expected))
        var ccw = shoelace(pts) > 0.0
        var min_x = inf[DType.float32]()
        var max_x = -inf[DType.float32]()
        var min_y = inf[DType.float32]()
        var max_y = -inf[DType.float32]()
        for i in range(n):
            min_x = min(min_x, pts[i][0])
            max_x = max(max_x, pts[i][0])
            min_y = min(min_y, pts[i][1])
            max_y = max(max_y, pts[i][1])
        var dx = Float64(max_x) - Float64(min_x)
        var dy = Float64(max_y) - Float64(min_y)
        assert_true(same(ear_clip_simple(pts, ccw, dx, dy, False), expected))
        assert_true(same(ear_clip_simple(pts, ccw, dx, dy, True), expected))


def test_compound_callers_single_and_multi_contour_match_legacy() raises:
    var rounded = rounded_rect_points(F4(10.0, 20.0, 120.0, 48.0), F4(8.0, 12.0, 6.0, 10.0))
    var spark = sparkline_area(140, 2026, 30.0)
    var contours = List[List[F2]]()
    contours.append(rounded.copy())
    contours.append(reversed(rounded))
    contours.append(spark.copy())
    contours.append(reversed(spark))
    contours.append(regular_polygon(64, 80.0, 40.0, 0.1, 100.0, 100.0))
    for k in range(len(contours)):
        for r in range(2):
            var one = List[List[F2]]()
            one.append(contours[k].copy())
            var m = triangulate_compound(one, FillRule.NonZero if r == 0 else FillRule.EvenOdd)
            assert_true(same(m.tris, triangulate_legacy(m.verts)))
    var outer = pl(F2(0.0, 0.0), F2(100.0, 0.0), F2(100.0, 100.0), F2(0.0, 100.0))
    var hole = pl(F2(30.0, 30.0), F2(70.0, 30.0), F2(70.0, 70.0), F2(30.0, 70.0))
    var two = List[List[F2]]()
    two.append(outer^)
    two.append(hole^)
    var m = triangulate_compound(two, FillRule.EvenOdd)
    assert_true(len(m.verts) > 0 and len(m.tris) > 0)
    var total = Float32(0.0)
    for i in range(len(m.tris)):
        var pa = m.verts[m.tris[i].a]
        var pb = m.verts[m.tris[i].b]
        var pc = m.verts[m.tris[i].c]
        total += abs((pb[0] - pa[0]) * (pc[1] - pa[1]) - (pb[1] - pa[1]) * (pc[0] - pa[0])) * 0.5
    assert_true(abs(total - 8400.0) < 1e-2)


def test_usize_fallback_fixtures_match_legacy() raises:
    var nan32 = nan[DType.float32]()
    var rng = Lcg(0x5EEDF00D)
    var si = List[F2]()
    for _ in range(18):
        var x = rng.next_f32() * 100.0 - 50.0
        var y = rng.next_f32() * 100.0 - 50.0
        si.append(F2(x, y))
    var fx = List[List[F2]]()
    fx.append(List[F2]())
    fx.append(pl(F2(0.0, 0.0), F2(10.0, 0.0), F2(0.0, 10.0)))
    fx.append(regular_polygon(12, 80.0, 50.0, 0.25, 40.0, 40.0))
    fx.append(reversed(regular_polygon(12, 80.0, 50.0, 0.25, 40.0, 40.0)))
    fx.append(sparkline_area(32, 777, 40.0))
    fx.append(pl(F2(0.0, 0.0), F2(10.0, 0.0), F2(20.0, 0.0), F2(20.0, 20.0), F2(0.0, 20.0)))
    fx.append(si^)
    fx.append(pl(F2(0.0, 0.0), F2(10.0, 0.0), F2(nan32, 10.0), F2(0.0, 10.0)))
    for k in range(len(fx)):
        assert_identical_to_legacy(String("fixture_", k), fx[k])


def to64(p: List[F2]) -> List[P2]:
    var v = List[P2]()
    for i in range(len(p)):
        v.append(P2(Float64(p[i][0]), Float64(p[i][1])))
    return v^


def owns(p: P2, u: P2, v: P2, w: P2) -> Bool:
    var swap = u[0] > v[0] or (u[0] == v[0] and u[1] > v[1])
    var lo = v if swap else u
    var hi = u if swap else v
    var e0 = hi[0] - lo[0]
    var e1 = hi[1] - lo[1]
    var side = e0 * (w[1] - lo[1]) - e1 * (w[0] - lo[0])
    var val = e0 * (p[1] - lo[1]) - e1 * (p[0] - lo[0])
    return val >= 0.0 if side > 0.0 else val < 0.0


def hits_at(verts: List[P2], tris: List[Tri], p: P2) -> Int:
    var n = 0
    for i in range(len(tris)):
        var a = verts[tris[i].a]
        var b = verts[tris[i].b]
        var c = verts[tris[i].c]
        if owns(p, a, b, c) and owns(p, b, c, a) and owns(p, c, a, b):
            n += 1
    return n


def mesh_stats(verts: List[P2], tris: List[Tri]) raises -> Tuple[Float64, Int, Float64]:
    var area = Float64(0.0)
    var aa_count = 0
    var aa_len = Float64(0.0)
    for i in range(len(tris)):
        var t = tris[i]
        var pa = verts[t.a]
        var pb = verts[t.b]
        var pc = verts[t.c]
        var a2 = cross2(pa, pb, pc)
        assert_true(isfinite(a2) and a2 > 0.0)
        area += 0.5 * a2
        for e in range(3):
            if (t.mask & UInt32(1 << e)) != 0:
                var u = pa if e == 0 else (pb if e == 1 else pc)
                var v = pb if e == 0 else (pc if e == 1 else pa)
                aa_count += 1
                aa_len += hypot(v[0] - u[0], v[1] - u[1])
    return (area, aa_count, aa_len)


def subdivide(corners: List[F2], per_edge: Int) -> List[F2]:
    var out = List[F2]()
    var n = len(corners)
    for i in range(n):
        var a = corners[i]
        var b = corners[(i + 1) % n]
        for s in range(per_edge):
            var t = Float32(s) / Float32(per_edge)
            out.append(F2(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t))
    return out^


def rect4(x0: Float32, y0: Float32, x1: Float32, y1: Float32) -> List[F2]:
    return pl(F2(x0, y0), F2(x1, y0), F2(x1, y1), F2(x0, y1))


def poly_area64(pts: List[F2]) -> Float64:
    var v = to64(pts)
    return 0.5 * abs(signed_area2(v, 0, len(v)))


def test_compound_bridged_rings_preserve_area_coverage_and_aa_masks() raises:
    var pairs = il(15, 14, 15, 15, 16, 15, 64, 64, 256, 256)
    for k in range(0, len(pairs), 2):
        var n_out = pairs[k]
        var n_in = pairs[k + 1]
        var outer = regular_polygon(n_out, 120.0, 120.0, 0.0, 200.0, 200.0)
        var hole = regular_polygon(n_in, 70.0, 70.0, 0.0, 200.0, 200.0)
        var expected = poly_area64(outer) - poly_area64(hole)
        var cs = List[List[F2]]()
        cs.append(outer^)
        cs.append(hole^)
        var m = triangulate_compound(cs, FillRule.EvenOdd)
        var v64 = to64(m.verts)
        var st = mesh_stats(v64, m.tris)
        assert_true(abs(st[0] - expected) < 1e-1)
        assert_equal(st[1], n_out + n_in)
        assert_equal(hits_at(v64, m.tris, P2(200.0, 200.0)), 0)
        assert_equal(hits_at(v64, m.tris, P2(350.0, 200.0)), 0)
        for j in range(8):
            var a = Float64(6.283185307179586) * (Float64(j) + 0.37) / 8.0
            assert_equal(hits_at(v64, m.tris, P2(200.0 + 95.0 * cos(a), 200.0 + 95.0 * sin(a))), 1)

    var corners = pl(
        F2(0.0, 0.0), F2(80.0, 0.0), F2(80.0, 80.0), F2(120.0, 80.0),
        F2(120.0, 0.0), F2(200.0, 0.0), F2(200.0, 160.0), F2(0.0, 160.0),
    )
    var uc = List[List[F2]]()
    uc.append(subdivide(corners, 4))
    uc.append(rect4(20.0, 20.0, 60.0, 60.0))
    uc.append(rect4(140.0, 20.0, 180.0, 60.0))
    uc.append(rect4(60.0, 100.0, 140.0, 140.0))
    var um = triangulate_compound(uc, FillRule.EvenOdd)
    var uv = to64(um.verts)
    var ust = mesh_stats(uv, um.tris)
    assert_true(abs(ust[0] - 22400.0) < 1e-1)
    assert_true(abs(ust[2] - 1440.0) < 1e-1)
    assert_equal(hits_at(uv, um.tris, P2(40.0, 40.0)), 0)
    assert_equal(hits_at(uv, um.tris, P2(160.0, 40.0)), 0)
    assert_equal(hits_at(uv, um.tris, P2(100.0, 120.0)), 0)
    assert_equal(hits_at(uv, um.tris, P2(100.0, 40.0)), 0)
    assert_equal(hits_at(uv, um.tris, P2(10.0, 80.0)), 1)
    assert_equal(hits_at(uv, um.tris, P2(100.0, 90.0)), 1)

    var bc = List[List[F2]]()
    bc.append(subdivide(rect4(0.0, 0.0, 10000.0, 10000.0), 8))
    bc.append(subdivide(rect4(4999.0, 4999.0, 5001.0, 5001.0), 8))
    var bm = triangulate_compound(bc, FillRule.EvenOdd)
    var bv = to64(bm.verts)
    var bst = mesh_stats(bv, bm.tris)
    assert_true(abs(bst[0] - 99999996.0) < 1.0)
    assert_equal(hits_at(bv, bm.tris, P2(5000.0, 5000.0)), 0)
    assert_equal(hits_at(bv, bm.tris, P2(100.0, 100.0)), 1)

    var col_hole = regular_polygon(32, 20.0, 20.0, 0.0, 50.0, 50.0)
    var hv = to64(col_hole)
    var perim = Float64(0.0)
    for i in range(len(hv)):
        var a = hv[i]
        var b = hv[(i + 1) % len(hv)]
        perim += hypot(b[0] - a[0], b[1] - a[1])
    var col_expected = 10000.0 - 0.5 * abs(signed_area2(hv, 0, len(hv)))
    var cc = List[List[F2]]()
    cc.append(subdivide(rect4(0.0, 0.0, 100.0, 100.0), 32))
    cc.append(col_hole^)
    var cm = triangulate_compound(cc, FillRule.EvenOdd)
    var cv = to64(cm.verts)
    var cst = mesh_stats(cv, cm.tris)
    assert_true(abs(cst[0] - col_expected) < 1e-1)
    assert_true(abs(cst[2] - (400.0 + perim)) < 1e-1)


def sub_sq(x0: Float64, y0: Float64, x1: Float64, y1: Float64, steps: Int, cw: Bool) -> List[P2]:
    var pts = List[P2]()
    var corners = p2l(P2(x0, y0), P2(x1, y0), P2(x1, y1), P2(x0, y1))
    for i in range(4):
        var a = corners[i]
        var b = corners[(i + 1) % 4]
        for s in range(steps):
            var t = Float64(s) / Float64(steps)
            pts.append(P2(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t))
    if cw:
        pts.reverse()
    return pts^


def test_ear_clip_ring_duplicate_bridges_and_degenerate_rings() raises:
    var verts = sub_sq(0.0, 0.0, 100.0, 100.0, 10, False)
    var inner = sub_sq(20.0, 20.0, 80.0, 80.0, 10, True)
    var m_off = 0
    for i in range(len(inner)):
        if abs(inner[i][0] - 80.0) < 1e-9 and abs(inner[i][1] - 50.0) < 1e-9:
            m_off = i
            break
    var rot = List[P2]()
    for i in range(len(inner)):
        rot.append(inner[(i + m_off) % len(inner)])
    for i in range(len(rot)):
        verts.append(rot[i])
    var bnd = Dict[Key2, Int]()
    var l0 = il()
    for i in range(40):
        l0.append(i)
    insert_loop_edges(bnd, l0, 0, 40)
    var l1 = il()
    for i in range(40, 80):
        l1.append(i)
    insert_loop_edges(bnd, l1, 0, 40)
    var bridged = il()
    for i in range(16):
        bridged.append(i)
    for i in range(40, 80):
        bridged.append(i)
    bridged.append(40)
    bridged.append(15)
    bridged.append(16)
    bridged.append(15)
    bridged.append(15)
    for i in range(16, 40):
        bridged.append(i)
    var out = List[Tri]()
    ear_clip_ring(verts, bridged, bnd, True, 1e-4, out)
    var st = mesh_stats(verts, out)
    assert_true(abs(st[0] - 6400.0) < 1e-3)
    assert_true(abs(st[2] - 640.0) < 1e-3)
    assert_equal(hits_at(verts, out, P2(50.0, 50.0)), 0)
    assert_equal(hits_at(verts, out, P2(90.0, 50.0)), 1)
    assert_equal(hits_at(verts, out, P2(10.0, 50.0)), 1)
    for i in range(len(out)):
        var t = out[i]
        for e in range(3):
            var u = t.a if e == 0 else (t.b if e == 1 else t.c)
            var v = t.b if e == 0 else (t.c if e == 1 else t.a)
            if (u == 15 and v == 40) or (u == 40 and v == 15):
                assert_equal(t.mask & UInt32(1 << e), 0)
    var col40 = List[P2]()
    for i in range(40):
        col40.append(P2(Float64(i), 0.0))
    var ring = il()
    for i in range(40):
        ring.append(i)
    var col_out = List[Tri]()
    var e1 = Dict[Key2, Int]()
    ear_clip_ring(col40, ring, e1, False, 1e-3, col_out)
    assert_equal(len(col_out), 0)
    col40[10][0] = nan[DType.float64]()
    col40[20][1] = inf[DType.float64]()
    var ring2 = il()
    for i in range(40):
        ring2.append(i)
    var e2 = Dict[Key2, Int]()
    ear_clip_ring(col40, ring2, e2, True, 1e-3, col_out)


def make_annulus(half: Int, r_out: Float64, r_in: Float64, amp: Float64, mut verts: List[P2], mut ring: List[Int], mut bnd: Dict[Key2, Int]) -> Float64:
    var tau = Float64(6.283185307179586)
    for i in range(half):
        var a = tau * Float64(i) / Float64(half)
        var r = r_out + (amp if i % 2 == 0 else -amp)
        verts.append(P2(r * cos(a), r * sin(a)))
    for i in range(half):
        var a = -tau * Float64(i) / Float64(half)
        var r = r_in + (amp if i % 2 == 0 else -amp)
        verts.append(P2(r * cos(a), r * sin(a)))
    var outer = il()
    var hole = il()
    for i in range(half):
        outer.append(i)
        hole.append(half + i)
    var expected = 0.5 * (loop_area2(verts, outer, 0, half) + loop_area2(verts, hole, 0, half))
    insert_loop_edges(bnd, outer, 0, half)
    insert_loop_edges(bnd, hole, 0, half)
    ring.append(0)
    for i in range(half + 1):
        ring.append(half + (i % half))
    ring.append(0)
    for i in range(1, half):
        ring.append(i)
    return expected


def test_ear_clip_ring_large_bridged_rings_keep_area_and_boundary() raises:
    for variant in range(2):
        var r500 = 250.0 if variant == 0 else 200.0
        var r2000 = 1000.0 if variant == 0 else 200.0
        var amp = 0.0 if variant == 0 else 15.0
        var gap = 6.0 if variant == 0 else 50.0
        for sz in range(2):
            var half = 250 if sz == 0 else 1000
            var rr = r500 if sz == 0 else r2000
            var verts = List[P2]()
            var ring = il()
            var bnd = Dict[Key2, Int]()
            var exp = make_annulus(half, rr, rr - gap, amp, verts, ring, bnd)
            var t = List[Tri]()
            ear_clip_ring(verts, ring, bnd, True, (rr * 2.0) * 1e-6, t)
            var st = mesh_stats(verts, t)
            assert_true(abs(st[0] - exp) < 1e-1)
            assert_equal(st[1], half * 2)


def test_flat_bvh_handles_empty_singleton_zero_span_and_updates() raises:
    comptime B4 = SIMD[DType.float64, 4]
    var full = B4(-inf[DType.float64](), inf[DType.float64](), -inf[DType.float64](), inf[DType.float64]())
    var empty = FlatBvh()
    empty.rebuild_into(List[B4]())
    assert_equal(empty.find_first_any(full), EMPTY_ITEM)

    var one = List[B4]()
    one.append(B4(1.0, 3.0, 2.0, 4.0))
    var single = FlatBvh()
    single.rebuild_into(one)
    assert_equal(single.find_first_any(B4(1.5, 3.5, 1.5, 3.5)), 0)
    single.remove(0)
    assert_equal(single.find_first_any(full), EMPTY_ITEM)

    # Zero-span identical boxes across a non-power-of-two count (padding leaves stay empty).
    var many = List[B4]()
    for _ in range(17):
        many.append(B4(5.0, 5.0, 5.0, 5.0))
    var zero = FlatBvh()
    zero.rebuild_into(many)
    assert_true(zero.find_first_any(full) != EMPTY_ITEM)
    zero.set_box(9, B4(20.0, 22.0, -4.0, -2.0))
    assert_equal(zero.find_first_any(B4(21.0, 21.0, -3.0, -3.0)), 9)
    assert_equal(zero.find_first_any(B4(10.0, 15.0, 0.0, 10.0)), EMPTY_ITEM)
    for i in range(17):
        zero.remove(i)
    assert_equal(zero.find_first_any(full), EMPTY_ITEM)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
