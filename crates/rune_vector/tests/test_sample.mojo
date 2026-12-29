# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/player/sample.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Checks for the `LottiePlayer` sampling functions in `sample.mojo` (no upstream tests exist for them).

Each check compares the player's output with the scene sampled directly at the same position.
"""
from std.testing import TestSuite, assert_equal, assert_true
from rune_core.color import Color
from rune_shape.live import LiveShape
from rune_shape.shape import Shape
from rune_vector.item.mod import VectorShape
from rune_vector.lottie.anim import LottieAnimation
from rune_vector.lottie.dotlottie.mod import LottieImageAsset
from rune_vector.lottie.limits import LottieMarker, LottieWarning
from rune_vector.lottie.player.mod import LottiePlayer
from rune_vector.sample import sample_into, sample_into_in, sample_shape, step_and_sync, sync_live_shape
from rune_vector.scene import VectorFit, VectorScene
from rune_vector.track import Track


def _fade_scene() -> VectorScene:
    return VectorScene(200.0, 100.0).shape(
        VectorShape.rect(SIMD[DType.float32, 4](0.0, 0.0, 100.0, 50.0))
        .fill_color(Track[Color].constant(Color.WHITE()))
        .set_opacity(Track[Float32].at(0.0, 0.1).linear(1.0, 1.0))
    )


def _anim() -> LottieAnimation:
    # 60 frames at 60 fps: a 1.0 s clip.
    return LottieAnimation.from_parts(
        Optional[String](),
        60.0,
        0.0,
        60.0,
        _fade_scene(),
        List[LottieMarker](),
        List[LottieWarning](),
        List[LottieImageAsset](),
        0,
    )


def test_sample_shape_matches_scene_at_player_position() raises:
    var player = LottiePlayer(_anim())
    _ = player.step(0.5, False, True)
    var st = player.current_sample_state()
    var want = player.anim.scene.sample_shape(st[0])
    assert_true(sample_shape(player) == want, "sample_shape")
    assert_true(sample_into(player, Shape()) == want, "sample_into")


def test_sample_into_in_matches_scene_fit() raises:
    var player = LottiePlayer(_anim())
    _ = player.step(0.25, False, True)
    var st = player.current_sample_state()
    var viewport = SIMD[DType.float32, 2](400.0, 300.0)
    var want = player.anim.scene.sample_shape_in(viewport, st[0], VectorFit.CONTAIN)
    assert_true(sample_into_in(player, viewport, VectorFit.CONTAIN, Shape()) == want, "sample_into_in")


def test_sync_live_shape_updates_only_on_change() raises:
    var player = LottiePlayer(_anim())
    var live = LiveShape(Shape())
    _ = player.step(0.5, False, True)
    assert_true(sync_live_shape(player, live), "first sync changes")
    assert_equal(live.rev, UInt64(1))
    assert_true(not sync_live_shape(player, live), "same position does not change")
    assert_equal(live.rev, UInt64(1))


def test_step_and_sync_syncs_only_when_stepped_changed() raises:
    var player = LottiePlayer(_anim())
    var live = LiveShape(Shape())
    var s = step_and_sync(player, 0.5, False, True, live)
    assert_true(s.changed, "step changed")
    assert_equal(live.rev, UInt64(1))
    assert_true(live.get() == sample_shape(player), "live holds the sampled frame")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
