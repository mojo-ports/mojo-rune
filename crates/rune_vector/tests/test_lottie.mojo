# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Checks for the 78.10 port: repeater helpers (78.10a) and `LottiePlayer` transport, step and
`LottieControl` (78.10a/b). The 12 upstream tests of src/lottie/tests.rs are in
test_lottie_upstream.mojo (they build through parse_lottie_slice, which is ported). The player tests
here build a `LottieAnimation` with `from_parts`.

Run from the repo root: `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_vector/tests/test_lottie.mojo`.
"""

from std.testing import TestSuite, assert_equal, assert_true
from rune_core.color import Color
from rune_motion.playback import AnimLoop
from rune_vector.item.mod import VectorShape
from rune_vector.lottie.anim import LottieAnimation
from rune_vector.lottie.control import LottieControl
from rune_vector.lottie.dotlottie.mod import LottieImageAsset
from rune_vector.lottie.limits import LottieMarker, LottieWarning
from rune_vector.lottie.player.mod import LottiePlayer
from rune_vector.scene import VectorScene
from rune_vector.track import Track
from rune_vector.lottie.shapes.repeater import (
    finite_or_zero,
    repeater_copy_count,
    repeater_copy_frac,
    repeater_copy_opacity,
    repeater_copy_transform,
    repeater_scale,
    round_half_away,
)
from rune_vector.transform import Transform2D


def _inf() -> Float32:
    # Runtime division: a literal `1.0 / 0.0` folds to NaN in Mojo.
    var one = Float32(1.0)
    var zero = Float32(0.0)
    return one / zero


def test_finite_or_zero() raises:
    assert_equal(finite_or_zero(2.5), 2.5)
    assert_equal(finite_or_zero(0.0), 0.0)


def test_round_half_away() raises:
    assert_equal(round_half_away(2.5), 3.0)
    assert_equal(round_half_away(-2.5), -3.0)
    assert_equal(round_half_away(0.49), 0.0)
    assert_equal(round_half_away(-0.49), 0.0)


def test_repeater_scale_positive_base() raises:
    assert_true(abs(repeater_scale(2.0, 3.0) - 8.0) < 1e-5)


def test_repeater_scale_negative_base_parity() raises:
    # (-2)^2 = 4 (even rounded exponent), (-2)^3 = -8 (odd).
    assert_true(abs(repeater_scale(-2.0, 2.0) - 4.0) < 1e-5)
    assert_true(abs(repeater_scale(-2.0, 3.0) + 8.0) < 1e-5)


def test_repeater_scale_negative_base_tie_rounds_away() raises:
    # k = 2.5 rounds to 3 (odd), so the sign is negative. Half-to-even would give +.
    assert_true(repeater_scale(-2.0, 2.5) < 0.0)


def test_repeater_scale_non_finite_inputs() raises:
    assert_equal(repeater_scale(_inf(), 2.0), 1.0)
    assert_equal(repeater_scale(2.0, 0.0 / 0.0), 1.0)


def test_repeater_copy_count() raises:
    assert_equal(repeater_copy_count(2.5, 64), 3)
    assert_equal(repeater_copy_count(0.4, 64), 0)
    assert_equal(repeater_copy_count(-3.0, 64), 0)
    assert_equal(repeater_copy_count(0.0 / 0.0, 64), 0)
    assert_equal(repeater_copy_count(1000.0, 64), 64)
    assert_equal(repeater_copy_count(_inf(), 64), 64)


def test_repeater_copy_frac() raises:
    assert_equal(repeater_copy_frac(0, 1), 0.0)
    assert_equal(repeater_copy_frac(0, 3), 0.0)
    assert_equal(repeater_copy_frac(1, 3), 0.5)
    assert_equal(repeater_copy_frac(2, 3), 1.0)


def test_repeater_copy_opacity() raises:
    # Lerp 1 -> 0 across 3 copies, then clamped.
    assert_equal(repeater_copy_opacity(1.0, 0.0, 0, 3), 1.0)
    assert_equal(repeater_copy_opacity(1.0, 0.0, 1, 3), 0.5)
    assert_equal(repeater_copy_opacity(1.0, 0.0, 2, 3), 0.0)
    # Out-of-range endpoints clamp to 0..=1.
    assert_equal(repeater_copy_opacity(200.0, 200.0, 0, 1), 1.0)
    assert_equal(repeater_copy_opacity(-5.0, -5.0, 0, 1), 0.0)
    # Non-finite lerp result returns 1.
    assert_equal(repeater_copy_opacity(_inf(), 0.0, 0, 1), 1.0)


def test_repeater_copy_transform() raises:
    var step = Transform2D()
    step.translate = SIMD[DType.float32, 2](2.0, 3.0)
    step.scale = SIMD[DType.float32, 2](-2.0, 1.0)
    step.rotate = 10.0
    step.skew = SIMD[DType.float32, 2](1.0, -1.0)
    step.pivot = SIMD[DType.float32, 2](5.0, 7.0)
    var out = repeater_copy_transform(step, 2.0)
    assert_true(abs(out.translate[0] - 4.0) < 1e-5)
    assert_true(abs(out.translate[1] - 6.0) < 1e-5)
    assert_true(abs(out.scale[0] - 4.0) < 1e-5)
    assert_true(abs(out.scale[1] - 1.0) < 1e-5)
    assert_true(abs(out.rotate - 20.0) < 1e-5)
    assert_true(abs(out.skew[0] - 2.0) < 1e-5)
    assert_true(abs(out.skew[1] + 2.0) < 1e-5)
    assert_equal(out.pivot[0], 5.0)
    assert_equal(out.pivot[1], 7.0)


def test_repeater_copy_transform_non_finite_translate() raises:
    var step = Transform2D()
    step.translate = SIMD[DType.float32, 2](_inf(), 3.0)
    var out = repeater_copy_transform(step, 2.0)
    assert_equal(out.translate[0], 0.0)
    assert_equal(out.translate[1], 6.0)


def _near(a: Float64, b: Float64, tol: Float64) -> Bool:
    return abs(a - b) <= tol


def _fade_scene() -> VectorScene:
    # Opacity changes over 0..1 s, so the scene is not static and step reports changing activity.
    return VectorScene(200.0, 100.0).shape(
        VectorShape.rect(SIMD[DType.float32, 4](0.0, 0.0, 100.0, 50.0))
        .fill_color(Track[Color].constant(Color.WHITE()))
        .set_opacity(Track[Float32].at(0.0, 0.1).linear(1.0, 1.0))
    )


def _timing(var scene: VectorScene, var markers: List[LottieMarker]) -> LottieAnimation:
    # 60 frames at 60 fps: a 1.0 s clip with authored frames 0..60.
    return LottieAnimation.from_parts(
        Optional[String](),
        60.0,
        0.0,
        60.0,
        scene^,
        markers^,
        List[LottieWarning](),
        List[LottieImageAsset](),
        0,
    )


def _outro_timing() -> LottieAnimation:
    var markers = List[LottieMarker]()
    markers.append(LottieMarker("outro", 30.0, 30.0))
    return _timing(_fade_scene(), markers^)


def test_lottie_player_timing_conversions() raises:
    var t = _outro_timing()
    assert_true(_near(t.duration_secs(), 1.0, 1e-9))
    assert_true(_near(t.frame_to_secs(30.0), 0.5, 1e-9))
    assert_true(_near(t.frame_to_secs(-5.0), 0.0, 1e-9))
    assert_true(_near(t.secs_to_frame(0.25), 15.0, 1e-9))
    assert_true(Bool(t.marker("outro")))
    assert_true(not Bool(t.marker("missing")))


def test_lottie_player_transport_once_completes_and_holds() raises:
    var player = LottiePlayer(_outro_timing())
    var s0 = player.step(0.0, False, True)
    assert_true(s0.advancing and s0.changed and not s0.completed)
    assert_true(s0.next_wake_at.value() == 0.0)
    var s_mid = player.step(0.5, False, True)
    assert_true(s_mid.advancing and s_mid.changed and not s_mid.completed)
    assert_true(_near(s_mid.frame, 30.0, 1e-3))
    var s_end = player.step(1.2, False, True)
    assert_true(not s_end.advancing and s_end.completed and not Bool(s_end.next_wake_at))
    assert_true(player.is_completed())
    var s_after = player.step(2.0, False, True)
    assert_true(not s_after.completed and not s_after.advancing and not s_after.changed)


def test_lottie_player_stop_seek_and_paused_step() raises:
    var player = LottiePlayer(_outro_timing())
    _ = player.step(0.0, False, True)
    _ = player.step(0.5, False, True)
    player.stop()
    assert_true(not player.is_playing())
    assert_true(_near(player.current_frame(), 0.0, 1e-6))
    player.seek_frame(45.0)
    assert_true(_near(player.current_frame(), 45.0, 1e-3))
    var paused = player.step(3.0, False, True)
    assert_true(not paused.advancing and not Bool(paused.next_wake_at))
    assert_true(_near(paused.frame, 45.0, 1e-3))


def test_lottie_player_markers_segments_and_loop() raises:
    var player = LottiePlayer(_outro_timing())
    assert_true(player.play_marker("outro"))
    assert_true(not player.play_marker("nonexistent"))
    player.set_looping(True)
    assert_true(player.is_looping())
    # Segment [30, 60] frames is [0.5, 1.0] s, a 0.5 s window that loops.
    var m0 = player.step(4.0, False, True)
    assert_true(_near(m0.frame, 30.0, 1e-3))
    var m1 = player.step(4.25, False, True)
    assert_true(_near(m1.frame, 45.0, 1e-3))
    var m_wrap = player.step(4.75, False, True)
    assert_true(m_wrap.advancing and _near(m_wrap.frame, 45.0, 1e-2))
    player.clear_segment()
    player.set_loop_mode(AnimLoop.PingPong)
    player.set_speed(2.0)
    _ = player.step(5.0, False, True)
    var p_back = player.step(5.75, False, True)
    assert_true(p_back.advancing and p_back.velocity < 0.0)


def test_lottie_player_reduced_motion_hidden_and_live_progress() raises:
    var player = LottiePlayer(_outro_timing())
    player.set_reduced_motion_frame(12.0)
    var rm = player.step(6.0, True, True)
    assert_true(not rm.advancing and not Bool(rm.next_wake_at))
    assert_true(_near(rm.frame, 12.0, 1e-3))
    var scrub = player.step_with_progress(0.5, 6.5, True, True)
    assert_true(not scrub.advancing and _near(scrub.frame, 30.0, 1e-3))
    var hidden = player.step(7.0, False, False)
    assert_true(not hidden.advancing and not hidden.changed and not Bool(hidden.next_wake_at))


def test_lottie_player_static_scene_completes_on_first_step() raises:
    var player = LottiePlayer(_timing(VectorScene(100.0, 100.0), List[LottieMarker]()))
    var first = player.step(0.0, False, True)
    assert_true(first.completed and first.changed and not first.advancing)
    var second = player.step(1.0, False, True)
    assert_true(not second.completed and not second.changed)


def test_lottie_player_seek_progress_and_setter_guards() raises:
    var player = LottiePlayer(_outro_timing())
    player.seek_progress(0.5)
    assert_true(_near(player.current_frame(), 30.0, 1e-3))
    assert_true(_near(Float64(player.progress()), 0.5, 1e-6))
    player.seek_secs(10.0)
    assert_true(_near(player.position_secs(), 1.0, 1e-9))
    player.set_reduced_motion_frame(Float64(_nan()))
    assert_true(_near(player.reduced_motion_frame, 0.0, 1e-9))
    player.set_speed(_nan())
    assert_true(_near(Float64(player.speed()), 1.0, 1e-9))


def test_lottie_control_forwards_to_player() raises:
    var ctrl = LottieControl(_outro_timing())
    ctrl.seek_frame(15.0)
    assert_true(_near(ctrl.current_frame(), 15.0, 1e-3))
    ctrl.pause()
    assert_true(not ctrl.is_playing())
    ctrl.play()
    assert_true(ctrl.is_playing())
    assert_true(ctrl.play_marker("outro"))
    var st = ctrl.step(0.0, False, True)
    assert_true(_near(st.frame, 30.0, 1e-3))


def _nan() -> Float32:
    var zero = Float32(0.0)
    return zero / zero


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
