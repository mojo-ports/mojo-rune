# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/stroke_perf_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports of stroke_perf_tests.rs (correctness assertions; the wall-clock budgets are dropped,
and ExpandMode::Hybrid's direct_segs/patch_segs counts are not exposed by this port).

Run: pixi run mojo run --Werror --fp-mode contract=off -I shape_stroke -I alloc -I core \
        shape_stroke/test_stroke_perf.mojo
"""
from std.math import cos, sin, hypot, ceil, isfinite
from std.testing import assert_equal, assert_true, TestSuite
from rune_shape.stroke_core import F2, StrokeStyle, LineCap, LineJoin, Tri
from rune_shape.stroke_expand import MODE_DIRECT, MODE_HYBRID, MODE_PLANAR
from rune_shape.tests.test_stroke_fast import Mesh, run, hits64, all_finite, positive_area, TAU32, P2

comptime PI32: Float32 = 3.1415927


def rnd(x: Float32) -> Float32:
    var a = abs(x)
    var f = Float32(Int(a))
    var r = f + 1.0 if a - f >= 0.5 else f
    return -r if x < 0.0 else r


def assert_valid_mesh(m: Mesh) raises:
    assert_true(len(m.v) > 0 and len(m.t) > 0)
    assert_true(all_finite(m.v))
    for i in range(len(m.t)):
        assert_true(m.t[i].a < len(m.v) and m.t[i].b < len(m.v) and m.t[i].c < len(m.v))
    assert_true(positive_area(m))


def assert_grid_no_double_cover(m: Mesh, cx: Float64, cy: Float64, half_steps: Int, step: Float64, require_covered: Bool) raises:
    var r = Float64(half_steps) * step + 1e-6
    var local = Mesh()
    local.v = m.v.copy()
    for i in range(len(m.t)):
        var pa = m.v[m.t[i].a]
        var pb = m.v[m.t[i].b]
        var pc = m.v[m.t[i].c]
        var x0 = min(pa[0], min(pb[0], pc[0]))
        var x1 = max(pa[0], max(pb[0], pc[0]))
        var y0 = min(pa[1], min(pb[1], pc[1]))
        var y1 = max(pa[1], max(pb[1], pc[1]))
        if Float64(x1) >= cx - r and Float64(x0) <= cx + r and Float64(y1) >= cy - r and Float64(y0) <= cy + r:
            local.t.append(m.t[i])
    var covered = 0
    for iy in range(-half_steps, half_steps + 1):
        for ix in range(-half_steps, half_steps + 1):
            var h = hits64(local, P2(cx + Float64(ix) * step, cy + Float64(iy) * step))
            assert_true(h <= 1)
            if h == 1:
                covered += 1
    if require_covered:
        assert_true(covered > 0)


def quantize_64(v: Float32) -> Float32:
    return rnd(v * 64.0) / 64.0


def subdivided_drag_curve(n: Int, t: Float32) -> List[F2]:
    var r0 = Float32(283.7)
    var anchors = List[F2]()
    for i in range(n):
        var a = TAU32 * Float32(i) / Float32(n)
        var r = r0 if i == 0 else r0 * (0.92 + 0.06 * cos(a * 5.0))
        anchors.append(F2(308.0 + r * cos(a), 351.0 + r * sin(a)))
    anchors[0] = F2(anchors[0][0] + 80.0 * t, anchors[0][1] - 60.0 * t)
    var out = List[F2]()
    for i in range(n):
        var a = anchors[i]
        var b = anchors[(i + 1) % n]
        var steps = Int(min(max(ceil(hypot(a[0] - b[0], a[1] - b[1]) / 2.0), Float32(1.0)), Float32(16.0)))
        for s in range(steps):
            var u = Float32(s) / Float32(steps)
            var p = F2(a[0] + (b[0] - a[0]) * u, a[1] + (b[1] - a[1]) * u)
            var push = len(out) == 0
            if not push:
                var q = out[len(out) - 1]
                push = hypot(p[0] - q[0], p[1] - q[1]) >= 1.5
            if push:
                out.append(p)
    var q = List[F2]()
    for i in range(len(out)):
        q.append(F2(quantize_64(out[i][0] * 2.0), quantize_64(out[i][1] * 2.0)))
    return q^


def wavy_star(n: Int, drag: Bool) -> List[F2]:
    var pts = List[F2]()
    for i in range(n):
        var a = TAU32 * Float32(i) / Float32(n)
        var rad = Float32(568.0) + (Float32(42.5) if i == 0 else (Float32(34.0) if i % 2 == 0 else Float32(-34.0)))
        pts.append(F2(560.0 + rad * cos(a), 660.0 + rad * sin(a)))
    if drag:
        pts[0] = F2(pts[0][0] + 160.0, pts[0][1] - 120.0)
    return pts^


def smooth_rounded_hairpin() -> List[F2]:
    var pts = List[F2]()
    for i in range(200):
        pts.append(F2(Float32(i) * 2.0, -30.0 + sin(Float32(i) * 0.15) * 2.0))
    for i in range(1, 21):
        var t = Float32(i) / 20.0
        pts.append(F2(398.0 + Float32(i) * 2.0, -30.0 + 28.0 * (0.5 - 0.5 * cos(t * PI32))))
    for i in range(1, 16):
        var t = Float32(i) / 15.0
        pts.append(F2(438.0 + Float32(i) * 2.0, -2.0 - 3.0 * (0.5 - 0.5 * cos(t * PI32))))
    for i in range(1, 16):
        var a = -PI32 * 0.5 + PI32 * Float32(i) / 16.0
        pts.append(F2(468.0 + 5.0 * cos(a), 5.0 * sin(a)))
    for i in range(15):
        var t = Float32(i) / 15.0
        pts.append(F2(468.0 - Float32(i) * 2.0, 5.0 - 3.0 * (0.5 - 0.5 * cos(t * PI32))))
    for i in range(20):
        var t = Float32(i) / 20.0
        pts.append(F2(438.0 - Float32(i) * 2.0, 2.0 + 28.0 * (0.5 - 0.5 * cos(t * PI32))))
    for i in range(1, 201):
        pts.append(F2(398.0 - Float32(i) * 2.0, 30.0 + sin(Float32(i) * 0.15) * 2.0))
    return pts^


def cap_join(k: Int) -> StrokeStyle:
    if k == 0:
        return StrokeStyle().with_cap(LineCap.Round).with_join(LineJoin.Round)
    return StrokeStyle().with_cap(LineCap.Butt).with_join(LineJoin.Miter)


def test_subdivided_single_anchor_drag_stays_on_hybrid_fast_path() raises:
    var pts = subdivided_drag_curve(1000, 0.40)
    for wi in range(2):
        var width = Float32(2.4) if wi == 0 else Float32(6.4)
        for k in range(2):
            var m = run(pts, True, width, cap_join(k))
            assert_equal(m.mode, MODE_HYBRID)
            assert_valid_mesh(m)
            assert_grid_no_double_cover(m, Float64(pts[0][0]), Float64(pts[0][1]), 24, 0.5, True)
            assert_grid_no_double_cover(m, Float64(pts[10][0]), Float64(pts[10][1]), 20, 0.5, True)
            var far = pts[len(pts) // 2]
            assert_equal(hits64(m, P2(Float64(far[0]), Float64(far[1]))), 1)
            assert_equal(hits64(m, P2(616.0, 702.0)), 0)


def test_long_diagonal_drag_on_1024_gon_stays_hybrid_without_overlap() raises:
    for di in range(2):
        var dx = Float32(-80.0) if di == 0 else Float32(-40.0)
        var dy = Float32(140.0) if di == 0 else Float32(150.0)
        var pts = List[F2]()
        for i in range(1024):
            var ang = TAU32 * Float32(i) / 1024.0
            pts.append(F2(326.0 + 200.0 * cos(ang), 344.0 + 200.0 * sin(ang)))
        pts[0] = F2(pts[0][0] + dx, pts[0][1] + dy)
        for k in range(2):
            var style = StrokeStyle().with_cap(LineCap.Butt).with_join(LineJoin.Miter) if k == 0 else StrokeStyle().with_cap(LineCap.Round).with_join(LineJoin.Round)
            var m = run(pts, True, 2.66, style)
            assert_equal(m.mode, MODE_HYBRID)
            assert_valid_mesh(m)
            assert_grid_no_double_cover(m, Float64(pts[0][0]), Float64(pts[0][1]), 24, 0.5, True)
            if di == 1:
                assert_grid_no_double_cover(m, 500.0, 444.0, 20, 0.5, True)
            assert_equal(hits64(m, P2(Float64(pts[512][0]), Float64(pts[512][1]))), 1)
            assert_equal(hits64(m, P2(326.0, 344.0)), 0)


def test_locally_rounded_narrow_hairpin_with_valid_corners_stays_hybrid() raises:
    var pts = smooth_rounded_hairpin()
    var m = run(pts, False, 6.0, StrokeStyle().with_cap(LineCap.Round).with_join(LineJoin.Round))
    assert_equal(m.mode, MODE_HYBRID)
    assert_valid_mesh(m)
    assert_grid_no_double_cover(m, 438.0, 0.0, 24, 0.5, True)
    assert_grid_no_double_cover(m, 468.0, 0.0, 20, 0.5, True)
    assert_equal(hits64(m, P2(Float64(pts[50][0]), Float64(pts[50][1]))), 1)
    var l = len(pts) - 50
    assert_equal(hits64(m, P2(Float64(pts[l][0]), Float64(pts[l][1]))), 1)


def test_wavy_star_drag_expands_cleanly_without_double_coverage() raises:
    var style = StrokeStyle().with_cap(LineCap.Round).with_join(LineJoin.Round)
    var ns = List[Int]()
    ns.append(500)
    ns.append(500)
    ns.append(1000)
    var ws = List[Float32]()
    ws.append(6.4)
    ws.append(14.0)
    ws.append(6.4)
    var planar = List[Bool]()
    planar.append(False)
    planar.append(True)
    planar.append(True)
    for k in range(3):
        var n = ns[k]
        var pts = wavy_star(n, True)
        var m = run(pts, True, ws[k], style)
        if planar[k]:
            assert_equal(m.mode, MODE_PLANAR)
        else:
            assert_true(m.mode != MODE_DIRECT)
        assert_valid_mesh(m)
        assert_grid_no_double_cover(m, Float64(pts[0][0]), Float64(pts[0][1]), 16, 0.5, True)
        assert_grid_no_double_cover(m, Float64(pts[n - 3][0]), Float64(pts[n - 3][1]), 16, 0.5, True)
        assert_grid_no_double_cover(m, Float64(pts[n // 2][0]), Float64(pts[n // 2][1]), 12, 0.5, True)
        assert_equal(hits64(m, P2(560.0, 660.0)), 0)


def test_degenerate_overlapping_foldback_fails_closed_to_planar() raises:
    var pts = List[F2]()
    for i in range(64):
        pts.append(F2(Float32(0.0) if i % 2 == 0 else Float32(10.0), 0.0))
    var m = run(pts, False, 4.0, StrokeStyle().with_cap(LineCap.Round).with_join(LineJoin.Round))
    assert_equal(m.mode, MODE_PLANAR)
    assert_valid_mesh(m)
    assert_grid_no_double_cover(m, 5.0, 0.0, 16, 0.5, True)


def test_orthogonal_serpentines_charge_primary_sweep_budget_and_finish_cleanly() raises:
    var pts = List[F2]()
    for r in range(200):
        var y = Float32(r) * 6.0
        if r % 2 == 0:
            pts.append(F2(0.0, y))
            pts.append(F2(500.0, y))
        else:
            pts.append(F2(500.0, y))
            pts.append(F2(0.0, y))
    pts.append(F2(0.0, 1200.0))
    pts.append(F2(500.0, 1200.0))
    pts.append(F2(500.25, 1200.5))
    pts.append(F2(501.0, 1200.0))
    pts.append(F2(990.0, 1200.0))
    pts.append(F2(990.0, 994.0))
    pts.append(F2(1000.0, 994.0))
    for c in range(200):
        var x = 1000.0 + Float32(c) * 6.0
        if c % 2 == 0:
            pts.append(F2(x, 1000.0))
            pts.append(F2(x, 1500.0))
        else:
            pts.append(F2(x, 1500.0))
            pts.append(F2(x, 1000.0))
    var m = run(pts, False, 2.0, StrokeStyle().with_cap(LineCap.Butt).with_join(LineJoin.Bevel))
    assert_equal(m.mode, MODE_PLANAR)
    assert_valid_mesh(m)
    assert_equal(hits64(m, P2(250.0, 0.0)), 1)
    assert_equal(hits64(m, P2(250.0, 3.0)), 0)
    assert_equal(hits64(m, P2(1000.0, 1250.0)), 1)
    assert_equal(hits64(m, P2(1003.0, 1250.0)), 0)
    assert_grid_no_double_cover(m, 500.0, 1200.0, 10, 0.25, True)


def test_open_endpoint_wrap_exceeding_single_patch_limit_fails_closed_to_planar() raises:
    var style = StrokeStyle().with_cap(LineCap.Butt).with_join(LineJoin.Miter)
    for k in range(2):
        var src = 64 if k == 0 else 60
        var dst = 959 if k == 0 else 963
        var pts = List[F2]()
        for i in range(1025):
            var ang = TAU32 * Float32(i % 1024) / 1024.0
            pts.append(F2(326.0 + 200.0 * cos(ang), 344.0 + 200.0 * sin(ang)))
        var target = pts[dst]
        pts[src] = target
        var m = run(pts, False, 2.0, style)
        assert_equal(m.mode, MODE_PLANAR)
        assert_valid_mesh(m)
        assert_grid_no_double_cover(m, Float64(target[0]), Float64(target[1]), 12, 0.5, True)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
