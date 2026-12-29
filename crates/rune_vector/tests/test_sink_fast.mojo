# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/sink_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream sink_fast_tests.rs: 7 tests.

Ported and passing: rounded_rect_points_into_matches_rune_shape_bit_exact,
extract_convex_clip_into_matches_reference_and_recycles_on_reject (pool identity asserts dropped),
shape_sink_parity_and_100_consecutive_frames (including the scene block).

Deferred (one reason each):
- shape_sink_parity: the thread-local pool rest/trim hook calls are dropped (no pool).
- sink_scratch_lifecycle_reuse_caps_trim_rest_and_epochs: the thread-local scratch pool, its
  pointer-identity reuse and the rest/trim hooks are not ported (results do not depend on them).
- sink_scratch_reentrancy_and_borrow_contention: thread-local pool and borrow contention.
- sink_scratch_discards_on_unwind: Mojo 1.3 has no unwinding.
- sink_scratch_isolated_across_threads: Mojo 1.3 has no threads.
Markers with these reasons are at the end of the file.

Run: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_vector/tests/test_sink_fast.mojo
Needs `--fp-mode contract=off`: the parity checks compare points transformed at two call sites, and
FMA contraction differs between them. Result: 3 of 3 passed.
"""
from std.math import inf, nan
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.color import Color
from rune_shape.path import Path
from rune_shape.shape import OP_FILL, OP_FILL_GRADIENT, Shape
from rune_shape.shape_area import Area
from rune_shape.shape_gradient import Gradient, rounded_rect_points
from rune_shape.stroke_core import FillRule, LineCap, LineJoin, StrokeStyle
from rune_vector.clip import dist_sq, extract_convex_clip_into
from rune_vector.sink.mod import ResolvedPaint, VectorMatteMode
from rune_vector.sink.shape_sink import ShapeSink, rounded_rect_points_into
from rune_vector.transform import Affine2, Transform2D
from rune_vector.scene import VectorClip, VectorGroup, VectorMatte, VectorScene
from rune_vector.item.mod import VectorShape
from rune_vector.track import Track


def _assert_pts_bit_exact(
    got: List[SIMD[DType.float32, 2]],
    want: List[SIMD[DType.float32, 2]],
    label: String,
) raises:
    assert_equal(len(got), len(want), label + ": length")
    for i in range(len(want)):
        var gx = got[i][0].to_bits[DType.uint32]()
        var wx = want[i][0].to_bits[DType.uint32]()
        var gy = got[i][1].to_bits[DType.uint32]()
        var wy = want[i][1].to_bits[DType.uint32]()
        assert_true(gx == wx and gy == wy, label + ": point " + String(i))


def _f4(a: Float32, b: Float32, c: Float32, d: Float32) -> SIMD[DType.float32, 4]:
    return SIMD[DType.float32, 4](a, b, c, d)


def _v2(x: Float32, y: Float32) -> SIMD[DType.float32, 2]:
    return SIMD[DType.float32, 2](x, y)


def _square(x: Float32, y: Float32, w: Float32, h: Float32) -> Path:
    var pts = List[SIMD[DType.float32, 2]]()
    pts.append(_v2(x, y))
    pts.append(_v2(x + w, y))
    pts.append(_v2(x + w, y + h))
    pts.append(_v2(x, y + h))
    return Path.new().polygon(pts^)


def _concave_l() -> Path:
    var pts = List[SIMD[DType.float32, 2]]()
    pts.append(_v2(0.0, 0.0))
    pts.append(_v2(40.0, 0.0))
    pts.append(_v2(40.0, 10.0))
    pts.append(_v2(10.0, 10.0))
    pts.append(_v2(10.0, 40.0))
    pts.append(_v2(0.0, 40.0))
    return Path.new().polygon(pts^)


def _poly(pts: List[SIMD[DType.float32, 2]]) -> Path:
    return Path.new().polygon(pts.copy())


def _ref_extract_convex_clip(path: Path, xf: Affine2) -> Optional[List[SIMD[DType.float32, 2]]]:
    """Reference for `extract_convex_clip_into` (the upstream test's `ref_extract_convex_clip`)."""
    if not xf.is_finite():
        return None
    for s in range(len(path.subpaths)):
        if len(path.subpaths[s].points) < 3:
            continue
        var pts = List[SIMD[DType.float32, 2]]()
        for i in range(len(path.subpaths[s].points)):
            var q = xf.transform_point(path.subpaths[s].points[i])
            if not (q[0] - q[0] == 0.0 and q[1] - q[1] == 0.0):
                return None
            if len(pts) == 0 or dist_sq(pts[len(pts) - 1], q) > 1e-10:
                pts.append(q)
        while len(pts) > 2 and dist_sq(pts[0], pts[len(pts) - 1]) <= 1e-10:
            _ = pts.pop()
        if len(pts) < 3:
            return None
        var area2: Float64 = 0.0
        var n = len(pts)
        for i in range(n):
            var a = pts[i]
            var b = pts[(i + 1) % n]
            area2 += Float64(a[0]) * Float64(b[1]) - Float64(b[0]) * Float64(a[1])
        if not (area2 - area2 == 0.0) or abs(area2) <= 1e-6:
            return None
        if area2 < 0.0:
            pts.reverse()
        for i in range(n):
            var a = pts[i]
            var b = pts[(i + 1) % n]
            var c = pts[(i + 2) % n]
            var cr = (Float64(b[0]) - Float64(a[0])) * (Float64(c[1]) - Float64(a[1])) - (
                Float64(b[1]) - Float64(a[1])
            ) * (Float64(c[0]) - Float64(a[0]))
            if cr < -1e-3:
                return None
        return pts^
    return None


def _assert_bits_equal(a: SIMD[DType.float32, 2], b: SIMD[DType.float32, 2], label: String) raises:
    var ax = a[0].to_bits[DType.uint32]()
    var bx = b[0].to_bits[DType.uint32]()
    var ay = a[1].to_bits[DType.uint32]()
    var by = b[1].to_bits[DType.uint32]()
    assert_true(ax == bx and ay == by, label)


def test_extract_convex_clip_into_matches_reference_and_recycles_on_reject() raises:
    var paths = List[Path]()
    paths.append(Path.new())
    paths.append(Path.new().move_to(_v2(0.0, 0.0)).line_to(_v2(10.0, 0.0)))
    paths.append(_square(0.0, 0.0, 20.0, 20.0))
    var tri = List[SIMD[DType.float32, 2]]()
    tri.append(_v2(0.0, 0.0))
    tri.append(_v2(0.0, 20.0))
    tri.append(_v2(20.0, 0.0))
    paths.append(_poly(tri))
    var collinear = List[SIMD[DType.float32, 2]]()
    collinear.append(_v2(0.0, 0.0))
    collinear.append(_v2(10.0, 0.0))
    collinear.append(_v2(20.0, 0.0))
    paths.append(_poly(collinear))
    paths.append(_concave_l())
    var nan_tri = List[SIMD[DType.float32, 2]]()
    nan_tri.append(_v2(nan[DType.float32](), 0.0))
    nan_tri.append(_v2(10.0, 0.0))
    nan_tri.append(_v2(0.0, 10.0))
    paths.append(_poly(nan_tri))
    var xfs = List[Affine2]()
    xfs.append(Affine2.IDENTITY())
    xfs.append(Affine2.translate(5.0, -3.0))
    xfs.append(Affine2.rotate(0.7))
    xfs.append(Affine2.scale(-2.0, 1.5))
    xfs.append(Affine2.scale(nan[DType.float32](), 1.0))
    var spare = List[List[SIMD[DType.float32, 2]]]()
    for pi in range(len(paths)):
        for xi in range(len(xfs)):
            var got = extract_convex_clip_into(paths[pi], xfs[xi], spare)
            var want = _ref_extract_convex_clip(paths[pi], xfs[xi])
            var got_some = got.__bool__()
            assert_true(got_some == want.__bool__(), "p" + String(pi) + "/x" + String(xi) + ": presence")
            if got_some:
                var g = got.value().copy()
                var w = want.value().copy()
                assert_equal(len(g), len(w), "p" + String(pi) + "/x" + String(xi) + ": len")
                for i in range(len(w)):
                    _assert_bits_equal(g[i], w[i], "p" + String(pi) + "/x" + String(xi) + ": point " + String(i))
    # Rejected clips hand their buffer back to the spare list (pointer identity not checked).
    spare.clear()
    var seed = List[SIMD[DType.float32, 2]]()
    seed.reserve(64)
    spare.append(seed^)
    for k in range(3):
        var rejected: Path
        if k == 0:
            rejected = _concave_l()
        elif k == 1:
            var colin = List[SIMD[DType.float32, 2]]()
            colin.append(_v2(0.0, 0.0))
            colin.append(_v2(1.0, 0.0))
            colin.append(_v2(2.0, 0.0))
            rejected = _poly(colin)
        else:
            rejected = Path.new().polygon(nan_tri.copy())
        assert_true(not extract_convex_clip_into(rejected, Affine2.IDENTITY(), spare), "rejected " + String(k))
        assert_equal(len(spare), 1, "rejected " + String(k) + ": spare kept")
        assert_equal(len(spare[0]), 0, "rejected " + String(k) + ": spare cleared")


def _populate(var out: Shape) raises -> Shape:
    """One frame of the upstream `populate` closure, lowered onto a `ShapeSink`."""
    var outer_clip = _square(5.0, 5.0, 150.0, 120.0)
    var diamond_pts = List[SIMD[DType.float32, 2]]()
    diamond_pts.append(_v2(80.0, 10.0))
    diamond_pts.append(_v2(140.0, 65.0))
    diamond_pts.append(_v2(80.0, 120.0))
    diamond_pts.append(_v2(20.0, 65.0))
    var diamond = _poly(diamond_pts)
    var bad_clip = _concave_l()
    var multi_inner = List[SIMD[DType.float32, 2]]()
    multi_inner.append(_v2(30.0, 30.0))
    multi_inner.append(_v2(70.0, 30.0))
    multi_inner.append(_v2(70.0, 70.0))
    multi_inner.append(_v2(30.0, 70.0))
    var multi = _square(10.0, 10.0, 100.0, 90.0).polygon(multi_inner^)
    var area = Area.new(multi, FillRule.EvenOdd)
    var open_path = (
        Path.new().move_to(_v2(0.0, 65.0)).line_to(_v2(60.0, 20.0)).line_to(_v2(160.0, 65.0))
    )
    var grad = Gradient.vertical(Color.WHITE(), Color.BLACK())
    var dashes = List[Float32]()
    dashes.append(6.0)
    dashes.append(4.0)
    var styled = (
        StrokeStyle()
        .with_cap(LineCap.Square)
        .with_join(LineJoin.Bevel)
        .with_dash_array(dashes.copy())
        .with_dash_offset(1.5)
    )
    var rot = Affine2.rotate(0.45)
    var skew = Affine2.skew(0.2, -0.1)
    var flip = Affine2.scale(-1.0, 1.0)
    var translucent = Color(0.2, 0.6, 0.9, 0.5)
    var white = Color.WHITE()
    var black = Color.BLACK()
    var ident = Affine2.IDENTITY()

    var sink = ShapeSink(out^, True)
    sink.begin_scene(_v2(200.0, 160.0))
    sink.fill_rect(_f4(0.0, 0.0, 40.0, 20.0), _f4(0.0, 0.0, 0.0, 0.0), True, ResolvedPaint.solid(white), ident, 1.0)
    sink.fill_rect(_f4(2.0, 2.0, 30.0, 15.0), _f4(3.0, 3.0, 3.0, 3.0), True, ResolvedPaint.linear_gradient(grad.copy()), Affine2.translate(4.0, 5.0), 0.9)
    sink.fill_rect(_f4(10.0, 10.0, 30.0, 20.0), _f4(0.0, 0.0, 0.0, 0.0), True, ResolvedPaint.solid(translucent), rot, 1.0)
    sink.fill_rect(_f4(10.0, 10.0, 30.0, 20.0), _f4(4.0, 2.0, 6.0, 0.0), True, ResolvedPaint.linear_gradient(grad.copy()), skew, 0.8)
    sink.fill_rect(_f4(10.0, 10.0, 30.0, 20.0), _f4(2.0, 2.0, 2.0, 2.0), False, ResolvedPaint.solid(black), flip, 1.0)
    sink.fill_rect(_f4(0.0, 0.0, 0.0, 10.0), _f4(0.0, 0.0, 0.0, 0.0), True, ResolvedPaint.solid(white), rot, 1.0)
    sink.fill_rect(_f4(nan[DType.float32](), 0.0, 10.0, 10.0), _f4(0.0, 0.0, 0.0, 0.0), True, ResolvedPaint.solid(white), rot, 1.0)
    sink.fill_path(Path.new(), FillRule.NonZero, True, ResolvedPaint.solid(white), ident, 1.0)
    sink.fill_path(multi, FillRule.EvenOdd, True, ResolvedPaint.solid(translucent), ident, 1.0)
    sink.fill_area(area, True, ResolvedPaint.linear_gradient(grad.copy()), ident, 0.7)
    sink.stroke_path(open_path, 2.0, LineCap.Butt, white, True, ident, 1.0)
    sink.stroke_path_styled(open_path, 2.5, styled, black, True, ident, 0.9)
    sink.push_clip(outer_clip, FillRule.NonZero, ident)
    sink.push_clip(bad_clip, FillRule.NonZero, ident)
    sink.push_matte(VectorMatteMode.ALPHA, diamond, FillRule.NonZero, ident)
    sink.push_matte(VectorMatteMode.ALPHA_INVERTED, outer_clip, FillRule.NonZero, ident)
    sink.push_matte(VectorMatteMode.LUMA, outer_clip, FillRule.NonZero, ident)
    sink.push_matte(VectorMatteMode.LUMA_INVERTED, outer_clip, FillRule.NonZero, ident)
    sink.fill_rect(_f4(0.0, 0.0, 200.0, 160.0), _f4(0.0, 0.0, 0.0, 0.0), True, ResolvedPaint.solid(white), ident, 1.0)
    sink.fill_rect(_f4(25.0, 25.0, 110.0, 80.0), _f4(10.0, 4.0, 14.0, 6.0), True, ResolvedPaint.linear_gradient(grad.copy()), rot, 1.0)
    sink.fill_rect(_f4(500.0, 500.0, 20.0, 20.0), _f4(3.0, 3.0, 3.0, 3.0), True, ResolvedPaint.solid(white), ident, 1.0)
    sink.fill_path(multi, FillRule.EvenOdd, True, ResolvedPaint.solid(translucent), ident, 0.6)
    sink.fill_area(area, True, ResolvedPaint.solid(black), ident, 0.5)
    sink.stroke_path(open_path, 1.5, LineCap.Round, white, True, ident, 1.0)
    sink.stroke_path_styled(multi, 2.0, styled, white, False, ident, 1.0)
    for _ in range(4):
        sink.pop_matte()
    for _ in range(3):
        sink.pop_clip()
    sink.pop_matte()
    assert_true(len(sink.out.ops) > 0, "populate: ops")
    sink.end_scene()
    return sink^.finish()


def test_shape_sink_parity_and_100_consecutive_frames() raises:
    var rot = Affine2.rotate(0.45)
    var skew = Affine2.skew(0.2, -0.1)
    var baseline = _populate(Shape())
    var want_sharp = rounded_rect_points(_f4(10.0, 10.0, 30.0, 20.0), _f4(0.0, 0.0, 0.0, 0.0))
    var want_round = rounded_rect_points(_f4(10.0, 10.0, 30.0, 20.0), _f4(4.0, 2.0, 6.0, 0.0))
    for i in range(len(want_sharp)):
        want_sharp[i] = rot.transform_point(want_sharp[i])
    for i in range(len(want_round)):
        want_round[i] = skew.transform_point(want_round[i])
    assert_equal(baseline.ops[2].kind, OP_FILL, "ops[2] kind")
    assert_equal(baseline.ops[3].kind, OP_FILL_GRADIENT, "ops[3] kind")
    _assert_pts_bit_exact(baseline.ops[2].points, want_sharp, "rot sharp")
    _assert_pts_bit_exact(baseline.ops[3].points, want_round, "skew round")

    var frame = Shape()
    for i in range(100):
        frame.clear()
        frame = _populate(frame^)
        assert_true(frame == baseline, "frame " + String(i))

    # An explicit viewport placement keeps the view box the caller set.
    var keep_vb = Shape()
    keep_vb.has_view_box = True
    keep_vb.view_box_size = _v2(77.0, 88.0)
    var keep_sink = ShapeSink(keep_vb^, False)
    keep_sink.begin_scene(_v2(160.0, 120.0))
    var keep_out = keep_sink^.finish()
    assert_true(keep_out.has_view_box and keep_out.view_box_size[0] == 77.0 and keep_out.view_box_size[1] == 88.0, "keep view box")

    # Scene block: VectorScene.sample_into must match sample_shape on every repeat.
    var scene = VectorScene(100.0, 100.0).group(
        VectorGroup()
        .set_transform(Track[Transform2D].constant(Transform2D.new().translated(_v2(4.0, 4.0))))
        .set_clip(VectorClip(Track[Path].constant(_square(0.0, 0.0, 80.0, 80.0))))
        .set_matte(VectorMatte(VectorMatteMode.ALPHA, Track[Path].constant(_square(10.0, 10.0, 60.0, 60.0))))
        .shape(VectorShape.rounded_rect(_f4(0.0, 0.0, 90.0, 90.0), 8.0).fill_color(Track[Color].constant(Color.WHITE())))
    )
    var want_scene = scene.sample_shape(0.0)
    var got_scene = Shape()
    for _ in range(5):
        got_scene = scene.sample_into(0.0, got_scene^)
        assert_true(got_scene == want_scene, "scene sample_into")


def test_rounded_rect_points_into_matches_rune_shape_bit_exact() raises:
    var cases = List[Tuple[SIMD[DType.float32, 4], SIMD[DType.float32, 4]]]()
    cases.append((SIMD[DType.float32, 4](0.0, 0.0, 0.0, 10.0), SIMD[DType.float32, 4](0.0)))
    cases.append((SIMD[DType.float32, 4](0.0, 0.0, 10.0, -1.0), SIMD[DType.float32, 4](2.0)))
    cases.append((SIMD[DType.float32, 4](nan[DType.float32](), 0.0, 10.0, 10.0), SIMD[DType.float32, 4](0.0)))
    cases.append((SIMD[DType.float32, 4](0.0, 0.0, inf[DType.float32](), 10.0), SIMD[DType.float32, 4](4.0)))
    cases.append((SIMD[DType.float32, 4](3.0, -4.0, 40.0, 20.0), SIMD[DType.float32, 4](0.0)))
    cases.append((
        SIMD[DType.float32, 4](3.0, -4.0, 40.0, 20.0),
        SIMD[DType.float32, 4](-0.0, -5.0, nan[DType.float32](), inf[DType.float32]()),
    ))
    cases.append((SIMD[DType.float32, 4](0.0, 0.0, 50.0, 30.0), SIMD[DType.float32, 4](6.0)))
    cases.append((SIMD[DType.float32, 4](5.0, 7.0, 80.0, 40.0), SIMD[DType.float32, 4](0.0, 12.0, 1e-5, 25.0)))
    cases.append((SIMD[DType.float32, 4](0.0, 0.0, 20.0, 10.0), SIMD[DType.float32, 4](100.0)))
    cases.append((SIMD[DType.float32, 4](0.0, 0.0, 10.0, 20.0), SIMD[DType.float32, 4](8.0, 8.0, 2.0, 2.0)))
    cases.append((
        SIMD[DType.float32, 4](-12.5, 4.25, 1000.0, 800.0),
        SIMD[DType.float32, 4](400.0, 50.0, 300.0, 150.0),
    ))
    cases.append((SIMD[DType.float32, 4](0.0, 0.0, 50000.0, 50000.0), SIMD[DType.float32, 4](20000.0)))

    var buf = List[SIMD[DType.float32, 2]]()
    for i in range(len(cases)):
        rounded_rect_points_into(cases[i][0], cases[i][1], buf)
        var want = rounded_rect_points(cases[i][0], cases[i][1])
        _assert_pts_bit_exact(buf, want, "case " + String(i))


# Markers for the 4 upstream sink scratch tests (sink_fast_tests.rs). Not discovered by TestSuite (no
# `test_` prefix). Each reason is the mechanism the port cannot express; the recorded deviation is in
# sink/scratch.mojo (no thread-local pool, no rest/trim hooks, no RAII guard).


def marker_sink_scratch_lifecycle_reuse_caps_trim_rest_and_epochs() raises:
    """Upstream sink_scratch_lifecycle_reuse_caps_trim_rest_and_epochs. Reason: asserts that buffers
    parked in the thread-local sink pool are reused by pointer identity, that caps trim them, and
    that the rest and trim hook epochs advance. The port has no thread-local pool or hooks
    (sink/scratch.mojo); the output of `ShapeSink` is checked by test_shape_sink_parity above."""
    pass


def marker_sink_scratch_reentrancy_and_borrow_contention() raises:
    """Upstream sink_scratch_reentrancy_and_borrow_contention. Reason: holds a `RefCell` borrow of the
    thread-local sink scratch and runs a nested sink inside it, expecting distinct buffers. Needs the
    TLS cell, which the port does not have (sink/scratch.mojo)."""
    pass


def marker_sink_scratch_discards_on_unwind() raises:
    """Upstream sink_scratch_discards_on_unwind. Reason: `catch_unwind` around a `panic!` inside the
    sink scratch checkout, expecting the scratch to be discarded. Mojo 1.3 has no unwinding and no
    `catch_unwind`."""
    pass


def marker_sink_scratch_isolated_across_threads() raises:
    """Upstream sink_scratch_isolated_across_threads. Reason: a spawned OS thread must see an empty
    thread-local sink pool while the main thread keeps its own. Mojo 1.3 has no threads and the port
    has no thread-local storage."""
    pass


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
