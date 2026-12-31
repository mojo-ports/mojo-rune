# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of `src/tests.rs` (10 upstream tests, all ported and passing): affine2 composition, track
sampling, track activity, morph and trim, vector scene recursion guards, color lerp sanitizing,
reverse activity and time-range groups, color and gradient lerp, vector scene hierarchy with the
custom sink, and area transform. `test_evaluate_shape_stroke_first_through_custom_sink` is a helper
test for the stroke-first evaluate path, not an upstream test."""

from std.testing import assert_true, assert_false, TestSuite
from std.math import nan, pi, sqrt
from rune_core.color import Color
from rune_motion.easing import Easing
from rune_motion.playback import AnimPlayback
from rune_motion.spring import Spring
from rune_motion.value import Transform, Vec2
from rune_shape.shape import Shape, OP_FILL, OP_RECT_GRADIENT, OP_STROKE
from rune_shape.path import Path
from rune_vector.morph.mod import (
    MorphPath,
    circle_path,
    morph_paths,
    regular_polygon_path,
    star_path,
    trim_path,
)
from rune_vector.item.mod import VectorShape
from rune_vector.player import VectorPlayer
from rune_vector.scene import MAX_GROUP_DEPTH, VectorFit, VectorGroup, VectorScene
from rune_vector.track import (
    Track,
    TrackActivity,
    TrackEasing,
    TrackKey,
    lerp_color,
    track_activity_at,
    track_from_keys,
    track_is_constant,
)
from rune_shape.shape_gradient import Gradient, F2, InlineArrayF6, KIND_LINEAR, KIND_RADIAL
from rune_shape.shape_area import Area
from rune_shape.stroke_core import FillRule, LineCap, StrokeStyle
from rune_vector.item.emit import StyledStrokeSink, evaluate_shape
from rune_vector.sink.mod import ResolvedPaint, VectorMatteMode, VectorSink
from rune_vector.style import (
    VectorFill,
    VectorStroke,
    gradient_kind,
    gradient_stops,
    gradient_transformed,
    lerp_gradient,
    sample_f32_track,
)
from rune_vector.transform import Affine2, Transform2D

comptime V2 = SIMD[DType.float32, 2]
comptime V4 = SIMD[DType.float32, 4]
comptime FRAC_PI_2: Float32 = 1.5707963267948966
comptime ACT_STATIC: Int = 0
comptime ACT_HOLD: Int = 1
comptime ACT_CHANGING: Int = 2


def approx(a: Float32, b: Float32, eps: Float32) -> Bool:
    return abs(a - b) <= eps


def approx_pt(a: SIMD[DType.float32, 2], b: SIMD[DType.float32, 2], eps: Float32) -> Bool:
    return approx(a[0], b[0], eps) and approx(a[1], b[1], eps)


def nan64() -> Float64:
    return Float64(0.0) / Float64(0.0)


def inf64() -> Float64:
    return Float64(1.0) / Float64(0.0)


def nan32() -> Float32:
    return Float32(0.0) / Float32(0.0)


def inf32() -> Float32:
    return Float32(1.0) / Float32(0.0)


def col(r: Float32, g: Float32, b: Float32, a: Float32) -> Color:
    var c = Color()
    c.r = r
    c.g = g
    c.b = b
    c.a = a
    return c^


def is_hold_at(a: TrackActivity, until: Float64) -> Bool:
    return a.kind == ACT_HOLD and abs(a.until - until) < 1e-9


def is_kind(a: TrackActivity, kind: Int) -> Bool:
    return a.kind == kind


def key(time: Float32, value: Float32, var easing: TrackEasing) -> TrackKey[Float32]:
    return TrackKey[Float32](time, value, easing^)


def rect_points(x0: Float32, y0: Float32, x1: Float32, y1: Float32) -> List[V2]:
    var pts = List[V2]()
    pts.append(V2(x0, y0))
    pts.append(V2(x1, y0))
    pts.append(V2(x1, y1))
    pts.append(V2(x0, y1))
    return pts^


def test_affine2_composition_inverse_and_parity_with_motion_transform() raises:
    var t = (
        Transform2D.new()
        .translated(SIMD[DType.float32, 2](12.0, -7.5))
        .scaled_xy(SIMD[DType.float32, 2](2.0, 0.5))
        .rotated(0.75)
        .with_pivot(SIMD[DType.float32, 2](10.0, 20.0))
    )
    var mt = Transform(Vec2(12.0, -7.5), Vec2(2.0, 0.5), 0.75)
    var a = t.to_affine()
    var ma = mt.to_affine(Vec2(10.0, 20.0))
    for i in range(6):
        assert_true(approx(a.m[i], ma[i], 1e-5), "lane " + String(i))

    var inv = a.inverse().value()
    var p = SIMD[DType.float32, 2](33.0, -14.0)
    assert_true(approx_pt(inv.transform_point(a.transform_point(p)), p, 1e-4))

    # Parent * child applies child first, then parent.
    var parent = Affine2.translate(100.0, 0.0).concat(Affine2.uniform_scale(2.0))
    var child = Affine2.translate(5.0, 3.0)
    var combined = parent.concat(child)
    assert_true(approx_pt(combined.transform_point(SIMD[DType.float32, 2](1.0, 2.0)), SIMD[DType.float32, 2](112.0, 10.0), 1e-5))
    assert_true(approx_pt(child.then(parent).transform_point(SIMD[DType.float32, 2](1.0, 2.0)), SIMD[DType.float32, 2](112.0, 10.0), 1e-5))

    # Singular matrix has no inverse; non-finite skew sanitizes safely.
    assert_false(Affine2.scale(0.0, 2.0).inverse().__bool__())
    var nan = nan32()
    var inf = inf32()
    var sk = Affine2.skew(nan, inf)
    assert_true(sk.is_finite())
    assert_true(sk.is_identity())

    # Non-finite Transform2D components fall back to identity values.
    var bad = Transform2D(
        SIMD[DType.float32, 2](nan, 4.0),
        SIMD[DType.float32, 2](inf, 2.0),
        nan,
        SIMD[DType.float32, 2](-inf, 0.0),
        SIMD[DType.float32, 2](nan, 0.0),
    )
    assert_true(approx_pt(bad.to_affine().transform_point(SIMD[DType.float32, 2](3.0, 5.0)), SIMD[DType.float32, 2](3.0, 14.0), 1e-5))


def test_affine2_storage_padding_lanes_are_zero() raises:
    var raw = Affine2(2.0, -3.0, 4.0, 5.0, 6.0, -7.0).as_array()
    assert_true(raw[0] == 2.0 and raw[1] == -3.0 and raw[2] == 4.0)
    assert_true(raw[3] == 5.0 and raw[4] == 6.0 and raw[5] == -7.0)
    assert_true(raw[6] == 0.0 and raw[7] == 0.0)


def test_track_sampling_curves_out_of_order_and_step_discontinuities() raises:
    var linear = Track[Float32].at(0.0, 10.0).linear(1.0, 30.0)
    assert_true(approx(sample_f32_track(linear, -1.0), 10.0, 1e-6))
    assert_true(approx(sample_f32_track(linear, nan64()), 10.0, 1e-6))
    assert_true(approx(sample_f32_track(linear, 0.5), 20.0, 1e-6))
    assert_true(approx(sample_f32_track(linear, 2.0), 30.0, 1e-6))
    assert_true(linear.key_count() == 2)
    assert_false(track_is_constant(linear))

    # Constant -> .to() anchors at t = 0.0.
    var promoted = Track[Float32].constant(5.0).to(1.0, 15.0, TrackEasing.Curve(Easing.ease_out()))
    assert_true(sample_f32_track(promoted, 0.5) > 10.0)

    # Out-of-order insertion keeps ascending key timestamps and attaches easing to preceding key.
    var reordered = Track[Float32].at(0.0, 0.0).linear(1.0, 100.0).hold(0.5, 40.0)
    assert_true(approx(sample_f32_track(reordered, 0.25), 0.0, 1e-6))
    assert_true(approx(sample_f32_track(reordered, 0.5), 40.0, 1e-6))
    assert_true(approx(sample_f32_track(reordered, 0.75), 70.0, 1e-6))

    # Underdamped spring keyframe overshoots 1.0 mid-segment and lands cleanly at end.
    var bouncy = Spring(0.4, 0.45)
    var sp = Track[Float32].at(0.0, 0.0).spring(0.8, 100.0, bouncy)
    var peak: Float32 = 0.0
    for i in range(1, 40):
        var v = sample_f32_track(sp, Float64(i) * 0.02)
        if v > peak:
            peak = v
    assert_true(peak > 100.0, "underdamped spring should overshoot target")
    assert_true(approx(sample_f32_track(sp, 0.8), 100.0, 1e-5))

    # Same-timestamp step pair selects the last key at the jump instant.
    var step_keys = List[TrackKey[Float32]]()
    step_keys.append(key(0.0, 0.0, TrackEasing.Linear()))
    step_keys.append(key(0.5, 10.0, TrackEasing.Linear()))
    step_keys.append(key(0.5, 90.0, TrackEasing.Linear()))
    step_keys.append(key(1.0, 100.0, TrackEasing.Linear()))
    step_keys.append(key(nan32(), 999.0, TrackEasing.Linear()))
    var step = track_from_keys[Float32](step_keys^).value().copy()
    assert_true(step.key_count() == 4)
    assert_true(approx(sample_f32_track(step, 0.25), 5.0, 1e-5))
    assert_true(approx(sample_f32_track(step, 0.5), 90.0, 1e-5))
    assert_true(approx(sample_f32_track(step, 0.75), 95.0, 1e-5))
    var nan_only = List[TrackKey[Float32]]()
    nan_only.append(key(nan32(), 1.0, TrackEasing.Linear()))
    assert_false(track_from_keys[Float32](nan_only^).__bool__())


def test_track_activity_detects_flat_holds_and_piecewise_plateaus() raises:
    var track = Track[Float32].at(0.2, 0.0).linear(0.4, 1.0).linear(1.2, 1.0).hold(1.6, 2.0).linear(2.0, 2.0)

    # Forward direction.
    assert_true(is_hold_at(track_activity_at(track, 0.0, True), Float64(Float32(0.2))))
    assert_true(is_kind(track_activity_at(track, 0.3, True), ACT_CHANGING))
    assert_true(is_hold_at(track_activity_at(track, 0.5, True), Float64(Float32(1.6))))
    assert_true(is_kind(track_activity_at(track, 1.6, True), ACT_STATIC))

    # Backward direction.
    assert_true(is_hold_at(track_activity_at(track, 2.5, False), Float64(Float32(2.0))))
    assert_true(is_hold_at(track_activity_at(track, 1.8, False), Float64(Float32(1.6))))
    assert_true(is_kind(track_activity_at(track, 1.6, False), ACT_CHANGING))
    assert_true(is_hold_at(track_activity_at(track, 1.4, False), Float64(Float32(0.4))))
    assert_true(is_kind(track_activity_at(track, 0.3, False), ACT_CHANGING))
    assert_true(is_kind(track_activity_at(track, 0.1, False), ACT_STATIC))

    # Constant & equal-value tracks are always Static.
    assert_true(is_kind(track_activity_at(Track[Float32].constant(3.0), 0.0, True), ACT_STATIC))
    var flat = Track[Float32].at(0.0, 7.0).linear(1.0, 7.0)
    assert_true(track_is_constant(flat))
    assert_true(is_kind(track_activity_at(flat, 0.5, True), ACT_STATIC))

    # Piecewise flat plateau reports exact end timestamp.
    var stops = List[Float32]()
    stops.append(0.0)
    stops.append(0.0)
    stops.append(0.25)
    stops.append(0.5)
    stops.append(0.75)
    stops.append(0.5)
    stops.append(1.0)
    stops.append(1.0)
    var pw = Track[Float32].at(0.0, 0.0).to(2.0, 10.0, TrackEasing.Curve(Easing.Piecewise(stops^)))
    var pa = track_activity_at(pw, 0.8, True)
    assert_true(pa.kind == ACT_HOLD and abs(pa.until - 1.5) < 1e-4, "expected HoldUntil(1.5)")


def test_morph_path_aligns_closed_rings_collapses_extra_subpaths_and_trims_with_wrap() raises:
    var square = regular_polygon_path(V2(50.0, 50.0), 20.0, 4, 0.0)
    var shifted_square = regular_polygon_path(V2(50.0, 50.0), 20.0, 4, FRAC_PI_2)
    # Cyclic alignment matches rotated identical square vertices without collapsing through center.
    var mid = morph_paths(square, shifted_square, 0.5)
    for i in range(len(mid.subpaths[0].points)):
        var p = mid.subpaths[0].points[i]
        var r = sqrt((p[0] - 50.0) * (p[0] - 50.0) + (p[1] - 50.0) * (p[1] - 50.0))
        assert_true(r > 19.5, "cyclic alignment should avoid twisting inward")

    # MorphPath between square and circle produces smooth intermediate vertices.
    var circle = circle_path(V2(50.0, 50.0), 20.0)
    var morph = MorphPath.between(square.copy(), circle.copy(), 1.0, TrackEasing.Linear())
    assert_true(morph.sample(0.0) == square)
    assert_true(morph.sample(1.0) == circle)
    var half = morph.sample(0.5)
    assert_true(len(half.subpaths) == 1)
    assert_true(half.subpaths[0].closed)
    assert_true(len(half.subpaths[0].points) >= 4)

    # Extra subpath collapses smoothly toward its centroid.
    var two = Path.new().polygon(rect_points(0.0, 0.0, 10.0, 10.0)).polygon(rect_points(20.0, 20.0, 30.0, 30.0))
    var one = Path.new().polygon(rect_points(0.0, 0.0, 10.0, 10.0))
    var halfway = morph_paths(two, one, 0.5)
    assert_true(len(halfway.subpaths) == 2)
    assert_true(approx_pt(halfway.subpaths[1].points[0], V2(22.5, 22.5), 1e-4))

    # trim_path wrapping offset splits [0.75, 1.25] into [0.75, 1.0] and [0.0, 0.25].
    var line = Path.new().move_to(V2(0.0, 0.0)).line_to(V2(100.0, 0.0))
    assert_true(len(trim_path(line, 0.5, 0.5, 0.0).subpaths) == 0)
    assert_true(len(trim_path(line, 0.8, 0.2, 0.0).subpaths) == 0)
    var wrapped = trim_path(line, 0.0, 0.5, 0.75)
    assert_true(len(wrapped.subpaths) == 2)
    assert_true(approx_pt(wrapped.subpaths[0].points[0], V2(75.0, 0.0), 1e-4))
    assert_true(approx_pt(wrapped.subpaths[0].points[1], V2(100.0, 0.0), 1e-4))
    assert_true(approx_pt(wrapped.subpaths[1].points[0], V2(0.0, 0.0), 1e-4))
    assert_true(approx_pt(wrapped.subpaths[1].points[1], V2(25.0, 0.0), 1e-4))

    # Star helper builds 2 * points vertices.
    var star = star_path(V2(0.0, 0.0), 10.0, 4.0, 5, -FRAC_PI_2)
    assert_true(len(star.subpaths[0].points) == 10)


def test_vector_scene_guards_recursion_depth_and_hidden_nodes() raises:
    var leaf = VectorGroup().shape(
        VectorShape.rect(V4(0.0, 0.0, 10.0, 10.0))
        .fill_color(Track[Color].constant(Color.WHITE()))
        .set_opacity(Track[Float32].at(0.0, 0.0).linear(5.0, 1.0))
    )
    for _ in range(MAX_GROUP_DEPTH + 4):
        leaf = VectorGroup().group(leaf^)
    var deep = VectorScene(10.0, 10.0).group(leaf^)
    assert_true(deep.sample_shape(1.0).is_empty(), "nodes past MAX_GROUP_DEPTH are skipped")

    var hidden = VectorScene(10.0, 10.0).shape(
        VectorShape.rect(V4(0.0, 0.0, 10.0, 10.0))
        .fill_color(Track[Color].constant(Color.WHITE()))
        .set_opacity(Track[Float32].at(0.0, 0.0).linear(3.0, 1.0))
        .set_visible(False)
    )
    assert_true(hidden.is_static())
    assert_true(hidden.duration() == 0.0)
    assert_true(hidden.sample_shape(1.5).is_empty())


def test_reverse_activity_handles_same_timestamp_step_pairs_and_group_time_ranges() raises:
    # Same-timestamp step pair between flat holds stays Changing at the jump instant in reverse.
    var mk1 = List[TrackKey[Float32]]()
    mk1.append(key(0.0, 0.0, TrackEasing.Linear()))
    mk1.append(key(0.5, 0.0, TrackEasing.Linear()))
    mk1.append(key(0.5, 1.0, TrackEasing.Linear()))
    mk1.append(key(1.0, 1.0, TrackEasing.Linear()))
    var mid_step = track_from_keys[Float32](mk1^).value().copy()
    assert_true(is_hold_at(track_activity_at(mid_step, 1.0, False), 0.5))
    assert_true(is_kind(track_activity_at(mid_step, 0.5, False), ACT_CHANGING))
    assert_true(is_kind(track_activity_at(mid_step, 0.5 - 1e-4, False), ACT_STATIC))

    # Leading step pair wakes when `t > 0.0`, while a cluster at `0.0` stays Static.
    var mk2 = List[TrackKey[Float32]]()
    mk2.append(key(0.5, 0.0, TrackEasing.Linear()))
    mk2.append(key(0.5, 1.0, TrackEasing.Linear()))
    mk2.append(key(1.0, 1.0, TrackEasing.Linear()))
    var lead_step = track_from_keys[Float32](mk2^).value().copy()
    assert_true(is_hold_at(track_activity_at(lead_step, 0.75, False), 0.5))
    assert_true(is_kind(track_activity_at(lead_step, 0.5, False), ACT_CHANGING))
    assert_true(is_kind(track_activity_at(lead_step, 0.25, False), ACT_STATIC))

    var mk3 = List[TrackKey[Float32]]()
    mk3.append(key(0.0, 0.0, TrackEasing.Linear()))
    mk3.append(key(0.0, 1.0, TrackEasing.Linear()))
    mk3.append(key(1.0, 1.0, TrackEasing.Linear()))
    var origin_step = track_from_keys[Float32](mk3^).value().copy()
    assert_true(is_kind(track_activity_at(origin_step, 0.0, False), ACT_STATIC))

    # Trailing step pair reports Changing at the jump instant in reverse.
    var mk4 = List[TrackKey[Float32]]()
    mk4.append(key(0.0, 0.0, TrackEasing.Linear()))
    mk4.append(key(1.0, 0.0, TrackEasing.Linear()))
    mk4.append(key(1.0, 1.0, TrackEasing.Linear()))
    var end_step = track_from_keys[Float32](mk4^).value().copy()
    assert_true(is_hold_at(track_activity_at(end_step, 1.25, False), 1.0))
    assert_true(is_kind(track_activity_at(end_step, 1.0, False), ACT_CHANGING))
    assert_true(is_kind(track_activity_at(end_step, 0.75, False), ACT_STATIC))

    var mk5 = List[TrackKey[Float32]]()
    mk5.append(key(0.0, 0.0, TrackEasing.Hold()))
    mk5.append(key(0.5, 1.0, TrackEasing.Linear()))
    mk5.append(key(0.5, 1.0, TrackEasing.Linear()))
    mk5.append(key(1.0, 1.0, TrackEasing.Linear()))
    var hold_dup = track_from_keys[Float32](mk5^).value().copy()
    assert_true(is_hold_at(track_activity_at(hold_dup, 0.75, False), 0.5))
    assert_true(is_kind(track_activity_at(hold_dup, 0.5, False), ACT_CHANGING))
    assert_true(is_kind(track_activity_at(hold_dup, 0.25, False), ACT_STATIC))

    # Trailing Hold and step jumps at `0.5` stay Changing just below the jump.
    var edge: Float64 = 0.4999999
    var mk6 = List[TrackKey[Float32]]()
    mk6.append(key(0.0, 0.0, TrackEasing.Hold()))
    mk6.append(key(0.5, 1.0, TrackEasing.Linear()))
    var trailing_hold = track_from_keys[Float32](mk6^).value().copy()
    assert_true(approx(sample_f32_track(trailing_hold, edge), 1.0, 1e-6))
    assert_true(is_kind(track_activity_at(trailing_hold, edge, False), ACT_CHANGING))
    assert_true(is_kind(track_activity_at(trailing_hold, edge - 1e-12, False), ACT_STATIC))

    var mk7 = List[TrackKey[Float32]]()
    mk7.append(key(0.0, 0.0, TrackEasing.Linear()))
    mk7.append(key(0.5, 0.0, TrackEasing.Linear()))
    mk7.append(key(0.5, 1.0, TrackEasing.Linear()))
    var trailing_step = track_from_keys[Float32](mk7^).value().copy()
    assert_true(approx(sample_f32_track(trailing_step, edge), 1.0, 1e-6))
    assert_true(is_kind(track_activity_at(trailing_step, edge, False), ACT_CHANGING))
    assert_true(is_kind(track_activity_at(hold_dup, edge, False), ACT_CHANGING))

    var step_scene = VectorScene(20.0, 20.0).shape(
        VectorShape.rect(V4(0.0, 0.0, 10.0, 10.0))
        .fill_color(Track[Color].constant(Color.WHITE()))
        .set_opacity(mid_step.copy())
    )
    var step_player = VectorPlayer(step_scene^).with_playback(AnimPlayback.play().once().speed(-1.0))
    var st0 = step_player.step(0.0, False, True)
    assert_true(st0.advancing and st0.next_wake_at.value() == 0.5)
    var st_jump = step_player.step(0.5, False, True)
    assert_true(st_jump.advancing and st_jump.next_wake_at.value() == 0.5)
    var st_after = step_player.step(0.75, False, True)
    assert_true(not st_after.advancing and not Bool(st_after.next_wake_at))

    # Half-open group `[0.25, 0.75)` wakes at both `end` (appearing) and `start` (disappearing).
    var range_scene = VectorScene(20.0, 20.0).set_duration_secs(1.0).group(
        VectorGroup()
        .set_time_range(0.25, 0.75)
        .shape(VectorShape.rect(V4(0.0, 0.0, 10.0, 10.0)).fill_color(Track[Color].constant(Color.WHITE())))
    )
    var player = VectorPlayer(range_scene^).with_playback(AnimPlayback.progress(1.0))
    assert_false(player.step(0.0, False, True).advancing)
    player.set_playback(AnimPlayback.play().once().speed(-1.0))
    var s0 = player.step(0.0, False, True)
    assert_true(s0.advancing and s0.next_wake_at.value() == 0.25)
    var s_end = player.step(0.25, False, True)
    assert_true(s_end.advancing and s_end.next_wake_at.value() == 0.25)
    assert_true(player.sample_shape().is_empty())
    var s_mid = player.step(0.5, False, True)
    assert_true(s_mid.advancing and s_mid.next_wake_at.value() == 0.75)
    assert_false(player.sample_shape().is_empty())
    var s_start = player.step(0.75, False, True)
    assert_true(s_start.advancing and s_start.next_wake_at.value() == 0.75)
    assert_false(player.sample_shape().is_empty())
    var s_before = player.step(0.875, False, True)
    assert_true(not s_before.advancing and not Bool(s_before.next_wake_at))
    assert_true(player.sample_shape().is_empty())

    var zero_start = VectorScene(20.0, 20.0).set_duration_secs(1.0).group(
        VectorGroup()
        .set_time_range(0.0, 0.75)
        .shape(VectorShape.rect(V4(0.0, 0.0, 10.0, 10.0)).fill_color(Track[Color].constant(Color.WHITE())))
    )
    assert_true(is_kind(zero_start.activity_at(0.75, False), ACT_CHANGING))
    assert_true(is_kind(zero_start.activity_at(0.5, False), ACT_STATIC))
    assert_true(is_kind(zero_start.activity_at(0.0, False), ACT_STATIC))


def test_color_vector_lerp_sanitizes_non_finite_channels_and_alpha() raises:
    var nan = nan32()
    var inf = inf32()
    var dirty_a = col(nan, -inf, inf, nan)
    var dirty_b = col(inf, nan, -inf, 2.5)

    assert_true(lerp_color(dirty_a, Color.WHITE(), 0.0) == col(0.0, 0.0, 1.0, 0.0))
    assert_true(lerp_color(dirty_a, Color.WHITE(), nan) == col(0.0, 0.0, 1.0, 0.0))
    assert_true(lerp_color(dirty_a, dirty_a, 0.5) == col(0.0, 0.0, 1.0, 0.0))
    assert_true(lerp_color(Color.BLACK(), dirty_b, 1.0) == col(1.0, 0.0, 0.0, 1.0))
    assert_true(lerp_color(Color.BLACK(), col(0.5, 0.5, 0.5, -1.0), 1.5) == col(0.5, 0.5, 0.5, 0.0))

    var mid = lerp_color(dirty_a, dirty_b, 0.5)
    assert_true(approx(mid.a, 0.5, 1e-4), "mid alpha")
    assert_true(mid.r == mid.r and mid.g == mid.g and mid.b == mid.b, "finite channels")

    var opaque_a = col(nan, inf, -inf, inf)
    var opaque_mid = lerp_color(opaque_a, dirty_b, 0.5)
    assert_true(approx(opaque_mid.a, 1.0, 1e-4), "opaque alpha")

    var faded = lerp_color(col(0.25, 0.5, 0.75, nan), Color.WHITE(), 0.5)
    assert_true(approx(faded.a, 0.5, 1e-4))
    assert_true(faded.r > 0.99 and faded.g > 0.99 and faded.b > 0.99)

    assert_true(lerp_color(dirty_a, col(1.0, 0.0, 0.0, -inf), 0.5) == Color.TRANSPARENT())

    var p3_red = Color.p3(1.0, 0.0, 0.0)
    var p3_mix = lerp_color(p3_red, Color.WHITE(), 0.05)
    assert_true(p3_mix.r > 1.0)
    assert_true(lerp_color(p3_red, Color.WHITE(), 0.0) == p3_red)


def test_color_and_gradient_lerp_preserve_premul_oklab_and_mixed_stops() raises:
    var half = lerp_color(Color.WHITE(), Color.TRANSPARENT(), 0.5)
    assert_true(approx(half.a, 0.5, 1e-4))
    assert_true(half.r > 0.99 and half.g > 0.99 and half.b > 0.99)
    var p3_red = Color.p3(1.0, 0.0, 0.0)
    assert_true(lerp_color(p3_red, p3_red, 0.5) == p3_red)

    var pos0: List[Float32] = [0.0, 1.0]
    var col0: List[Color] = [Color.BLACK(), Color.WHITE()]
    var g0 = Gradient.linear(F2(0.0, 0.0), F2(10.0, 0.0), pos0, col0)
    var pos1: List[Float32] = [0.0, 0.5, 1.0]
    var col1: List[Color] = [Color.WHITE(), col(1.0, 0.0, 0.0, 1.0), Color.BLACK()]
    var g1 = Gradient.linear(F2(0.0, 10.0), F2(20.0, 10.0), pos1, col1)
    var gm = lerp_gradient(g0, g1, 0.5)
    assert_true(len(gradient_stops(gm)) == 3)
    assert_true(gradient_kind(gm) == KIND_LINEAR)
    assert_true(approx_pt(gm.start, F2(0.0, 5.0), 1e-4) and approx_pt(gm.end, F2(15.0, 5.0), 1e-4))
    assert_true(approx(gradient_stops(gm)[1].position, 0.5, 1e-6))

    var xf = Affine2.translate(10.0, 20.0).concat(Affine2.uniform_scale(2.0))
    var gl = gradient_transformed(g0, xf)
    assert_true(gradient_kind(gl) == KIND_LINEAR)
    assert_true(approx_pt(gl.start, F2(10.0, 20.0), 1e-4) and approx_pt(gl.end, F2(30.0, 20.0), 1e-4))

    var rpos: List[Float32] = [0.0, 1.0]
    var rcol: List[Color] = [Color.WHITE(), Color.BLACK()]
    var gr = gradient_transformed(Gradient.radial(F2(5.0, 5.0), F2(10.0, 10.0), rpos, rcol), xf)
    assert_true(gradient_kind(gr) == KIND_RADIAL)
    assert_true(approx_pt(gr.center, F2(20.0, 30.0), 1e-4) and approx_pt(gr.radius, F2(20.0, 20.0), 1e-4))
    assert_true(approx(gr.rotation, 0.0, 1e-6))

    var collapsed = gradient_transformed(
        Gradient.radial(F2(0.0, 0.0), F2(10.0, 10.0), rpos, rcol), Affine2.scale(0.0, 1.0)
    )
    assert_true(collapsed.is_empty())


struct _EventSink(StyledStrokeSink, VectorSink, Movable):
    """Counting `StyledStrokeSink` that records the order of the primitives it receives."""

    var events: List[String]
    var stroke_opacity: Float32
    var stroke_width: Float32

    def __init__(out self):
        self.events = List[String]()
        self.stroke_opacity = -1.0
        self.stroke_width = -1.0

    def begin_scene(mut self, view_box: V2):
        pass

    def begin_group(mut self, world_transform: Affine2, opacity: Float32):
        pass

    def end_group(mut self):
        pass

    def push_clip(mut self, path: Path, rule: FillRule, world_transform: Affine2):
        pass

    def pop_clip(mut self):
        pass

    def push_matte(mut self, mode: VectorMatteMode, path: Path, rule: FillRule, world_transform: Affine2):
        pass

    def pop_matte(mut self):
        pass

    def fill_path(
        mut self,
        path: Path,
        rule: FillRule,
        anti_alias: Bool,
        paint: ResolvedPaint,
        world_transform: Affine2,
        opacity: Float32,
    ):
        self.events.append("fill")

    def fill_area(
        mut self,
        area: Area,
        anti_alias: Bool,
        paint: ResolvedPaint,
        world_transform: Affine2,
        opacity: Float32,
    ):
        self.events.append("fill")

    def fill_rect(
        mut self,
        rect: SIMD[DType.float32, 4],
        radii: SIMD[DType.float32, 4],
        anti_alias: Bool,
        paint: ResolvedPaint,
        world_transform: Affine2,
        opacity: Float32,
    ):
        self.events.append("fill")

    def stroke_path(
        mut self,
        path: Path,
        width: Float32,
        cap: LineCap,
        color: Color,
        scale_width: Bool,
        world_transform: Affine2,
        opacity: Float32,
    ):
        self.events.append("stroke")
        self.stroke_width = width
        self.stroke_opacity = opacity

    def stroke_path_styled(
        mut self,
        path: Path,
        width: Float32,
        style: StrokeStyle,
        color: Color,
        scale_width: Bool,
        world_transform: Affine2,
        opacity: Float32,
    ):
        self.events.append("stroke")
        self.stroke_width = width
        self.stroke_opacity = opacity

    def end_scene(mut self):
        pass


def test_evaluate_shape_stroke_first_through_custom_sink() raises:
    var white = Track[Color].constant(Color.WHITE())
    var stroke = VectorStroke(white.copy(), Track[Float32].constant(2.0))
    stroke.scale_width = False
    var shape = (
        VectorShape.rounded_rect(SIMD[DType.float32, 4](0.0, 0.0, 20.0, 10.0), 4.0)
        .set_fill(VectorFill.solid(white.copy()))
        .set_stroke(stroke^)
        .set_stroke_first(True)
        .set_opacity(Track[Float32].constant(0.5))
    )
    var sink = _EventSink()
    evaluate_shape(shape, 0.0, Affine2(), 0.5, sink)
    assert_true(len(sink.events) == 2)
    assert_true(sink.events[0] == "stroke" and sink.events[1] == "fill")
    assert_true(approx(sink.stroke_width, 2.0, 1e-5))
    assert_true(approx(sink.stroke_opacity, 0.25, 1e-4))


def _non_scaling_white_stroke() -> VectorStroke:
    """White 2-unit stroke with `scale_width` off (upstream `VectorStroke::new(WHITE, 2.0).non_scaling(true)`)."""
    var stroke = VectorStroke(Track[Color].constant(Color.WHITE()), Track[Float32].constant(2.0))
    stroke.scale_width = False
    return stroke^


struct _TraceSink(StyledStrokeSink, VectorSink, Movable):
    """Records the order of the group, scene and primitive hooks it receives (upstream `TraceSink`)."""

    var events: List[String]

    def __init__(out self):
        self.events = List[String]()

    def begin_scene(mut self, view_box: V2):
        self.events.append("begin_scene")

    def begin_group(mut self, world_transform: Affine2, opacity: Float32):
        self.events.append("begin_group")

    def end_group(mut self):
        self.events.append("end_group")

    def push_clip(mut self, path: Path, rule: FillRule, world_transform: Affine2):
        pass

    def pop_clip(mut self):
        pass

    def push_matte(mut self, mode: VectorMatteMode, path: Path, rule: FillRule, world_transform: Affine2):
        pass

    def pop_matte(mut self):
        pass

    def fill_path(
        mut self,
        path: Path,
        rule: FillRule,
        anti_alias: Bool,
        paint: ResolvedPaint,
        world_transform: Affine2,
        opacity: Float32,
    ):
        self.events.append("fill_path")

    def fill_area(
        mut self,
        area: Area,
        anti_alias: Bool,
        paint: ResolvedPaint,
        world_transform: Affine2,
        opacity: Float32,
    ):
        self.events.append("fill_area")

    def fill_rect(
        mut self,
        rect: SIMD[DType.float32, 4],
        radii: SIMD[DType.float32, 4],
        anti_alias: Bool,
        paint: ResolvedPaint,
        world_transform: Affine2,
        opacity: Float32,
    ):
        self.events.append("fill_rect")

    def stroke_path(
        mut self,
        path: Path,
        width: Float32,
        cap: LineCap,
        color: Color,
        scale_width: Bool,
        world_transform: Affine2,
        opacity: Float32,
    ):
        self.events.append("stroke_path")

    def stroke_path_styled(
        mut self,
        path: Path,
        width: Float32,
        style: StrokeStyle,
        color: Color,
        scale_width: Bool,
        world_transform: Affine2,
        opacity: Float32,
    ):
        self.events.append("stroke_path")

    def end_scene(mut self):
        self.events.append("end_scene")


def test_vector_scene_hierarchy_fast_paths_stroke_order_fit_and_custom_sink() raises:
    var grad = Gradient.vertical(Color.WHITE(), Color.BLACK())
    var root_xf = Transform2D.new().translated(V2(10.0, 20.0)).scaled(2.0)
    var root = (
        VectorGroup()
        .set_name("root")
        .set_opacity(Track[Float32].constant(0.5))
        .set_transform(Track[Transform2D].constant(root_xf^))
        .shape(
            VectorShape.rounded_rect(V4(0.0, 0.0, 20.0, 10.0), 4.0)
            .set_fill(VectorFill.gradient(Track[Gradient].constant(grad^)))
            .set_stroke(_non_scaling_white_stroke())
            .set_stroke_first(True)
            .set_opacity(Track[Float32].constant(0.5))
        )
    )
    var rot_xf = Transform2D.new().rotated(pi * 0.25)
    var scene = (
        VectorScene(100.0, 100.0)
        .group(root^)
        .shape(
            VectorShape.rect(V4(0.0, 0.0, 10.0, 10.0))
            .set_transform(Track[Transform2D].constant(rot_xf^))
            .fill_color(Track[Color].constant(Color.WHITE()))
        )
    )

    assert_true(scene.node_count() == 3)
    assert_true(scene.is_static())

    var shape = scene.sample_into(0.0, Shape())
    assert_true(shape.has_view_box and approx_pt(shape.view_box_size, V2(100.0, 100.0), 1e-4))
    assert_true(len(shape.ops) == 3)

    # 1. Stroke emitted before fill (`stroke_first`), non-scaling width stays 2.0, alpha = 0.25.
    assert_true(shape.ops[0].kind == OP_STROKE)
    assert_true(approx(shape.ops[0].width, 2.0, 1e-5))
    assert_true(approx(shape.ops[0].color.a, 0.25, 1e-4))
    # 2. Axis-aligned positive transform takes the rect-gradient fast path.
    assert_true(shape.ops[1].kind == OP_RECT_GRADIENT)
    assert_true(approx(shape.ops[1].rect[0], 10.0, 1e-4) and approx(shape.ops[1].rect[1], 20.0, 1e-4))
    assert_true(approx(shape.ops[1].rect[2], 40.0, 1e-4) and approx(shape.ops[1].rect[3], 20.0, 1e-4))
    for i in range(4):
        assert_true(approx(shape.ops[1].radii[i], 8.0, 1e-4))
    assert_true(approx(shape.gradient(shape.ops[1].gradient).colors[0].a, 0.25, 1e-4))
    # 3. Rotated rect falls back to a polygon fill.
    assert_true(shape.ops[2].kind == OP_FILL)

    # VectorFit.CONTAIN centers the 100x100 scene inside a 400x200 viewport at x=100..300.
    var fit_shape = scene.sample_shape_in(V2(400.0, 200.0), 0.0, VectorFit.CONTAIN)
    assert_false(fit_shape.has_view_box)
    assert_true(approx(fit_shape.ops[1].rect[0], 120.0, 1e-4))
    assert_true(approx(fit_shape.ops[1].rect[1], 40.0, 1e-4))
    assert_true(approx(fit_shape.ops[1].rect[2], 80.0, 1e-4))
    assert_true(approx(fit_shape.ops[1].rect[3], 40.0, 1e-4))
    assert_true(scene.sample_shape_in(V2(0.0, 200.0), 0.0, VectorFit.CONTAIN).is_empty())

    # A custom sink observes group nesting and painter order independently of Shape.
    var trace = _TraceSink()
    scene.evaluate(0.0, trace)
    var want: List[String] = [
        "begin_scene", "begin_group", "stroke_path", "fill_rect", "end_group", "fill_rect", "end_scene",
    ]
    assert_true(len(trace.events) == len(want))
    for i in range(len(want)):
        assert_true(trace.events[i] == want[i])


def test_area_transformed_reuses_triangulation_flips_reflection_and_rejects_singular() raises:
    # Upstream `shares` (Arc identity) is not in rune_shape Area; the identity case checks value
    # equality of the returned copy instead.
    var ring = Path.new().polygon(rect_points(0.0, 0.0, 40.0, 40.0)).polygon(rect_points(10.0, 10.0, 30.0, 30.0))
    var area = Area.new(ring, FillRule.EvenOdd)
    var ident = area.transformed(InlineArrayF6.of(1.0, 0.0, 0.0, 1.0, 0.0, 0.0))
    assert_true(ident == area)

    var moved = area.transformed(InlineArrayF6.of(1.0, 0.0, 0.0, 1.0, 100.0, 50.0))
    assert_true(len(moved.tris) == len(area.tris))
    assert_true(moved.contains(F2(105.0, 55.0)))
    assert_false(moved.contains(F2(120.0, 70.0)))

    var reflected = area.transformed(InlineArrayF6.of(-1.0, 0.0, 0.0, 1.0, 0.0, 0.0))
    assert_true(len(reflected.tris) == len(area.tris))
    assert_true(reflected.contains(F2(-5.0, 5.0)))
    assert_false(reflected.contains(F2(-20.0, 20.0)))
    # First triangle swaps b/c and the AA bits 0 <-> 2.
    var orig = area.tris[0].copy()
    var refl = reflected.tris[0].copy()
    assert_true(refl.a == orig.a and refl.b == orig.c and refl.c == orig.b)
    var aa = orig.mask
    var want_mask = (aa & 0b010) | ((aa & 0b001) << 2) | ((aa & 0b100) >> 2)
    assert_true(refl.mask == want_mask)

    assert_true(area.transformed(InlineArrayF6.of(0.0, 0.0, 0.0, 1.0, 0.0, 0.0)).is_empty())
    assert_true(area.transformed(InlineArrayF6.of(nan[DType.float32](), 0.0, 0.0, 1.0, 0.0, 0.0)).is_empty())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
