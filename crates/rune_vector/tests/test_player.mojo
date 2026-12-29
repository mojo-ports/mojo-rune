# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/player_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of `player_tests.rs` (4 tests). All 4 pass: playback controls, sampling rate and pacing,
flat-hold sleep and loop wrap, reduced motion with live progress and LiveShape sync.
"""
from std.testing import assert_true, TestSuite
from rune_core.color import Color
from rune_motion.playback import AnimPlayback
from rune_motion.rate import AnimRate
from rune_vector.item.mod import VectorShape
from rune_vector.player import VectorPlayer
from rune_vector.scene import VectorScene
from rune_core.live_store import LiveStore
from rune_core.live import Live
from rune_shape.live import LiveShape
from rune_shape.shape import OP_RECT, Shape
from rune_vector.track import Track


def near(a: Float64, b: Float64) -> Bool:
    return abs(a - b) < 1e-6


def fade_scene(indefinite: Bool) -> VectorScene:
    return (
        VectorScene(200.0, 100.0)
        .set_indefinite(indefinite)
        .shape(
            VectorShape.rect(SIMD[DType.float32, 4](0.0, 0.0, 100.0, 50.0)).fill_color(Track[Color].constant(Color.WHITE())).set_opacity(
                Track[Float32].at(0.0, 0.1).linear(1.0, 1.0)
            )
        )
    )


def hold_scene() -> VectorScene:
    return (
        VectorScene(100.0, 100.0)
        .set_duration_secs(2.5)
        .shape(
            VectorShape.rect(SIMD[DType.float32, 4](0.0, 0.0, 50.0, 50.0)).fill_color(Track[Color].constant(Color.WHITE())).set_opacity(
                Track[Float32].at(0.0, 0.2).linear(0.2, 1.0).linear(1.5, 1.0).linear(2.0, 0.2)
            )
        )
    )


def test_player_playback_controls_mid_flight_pause_reverse_restart_and_end_hold() raises:
    var player = VectorPlayer(fade_scene(False)).with_playback(AnimPlayback.play().once())

    var s0 = player.step(0.0, False, True)
    assert_true(s0.changed and s0.advancing)
    assert_true(s0.next_wake_at.value() == 0.0)
    assert_true(near(s0.sample_t, 0.0))

    var s1 = player.step(0.4, False, True)
    assert_true(s1.changed and s1.advancing)
    assert_true(near(s1.sample_t, 0.4))

    # Pause preserves position without waking.
    player.set_playback(AnimPlayback.paused())
    var sp = player.step(0.6, False, True)
    assert_true(not sp.advancing and not Bool(sp.next_wake_at))
    assert_true(near(sp.sample_t, 0.6))
    var sp2 = player.step(1.2, False, True)
    assert_true(not sp2.changed and not sp2.advancing)
    assert_true(near(sp2.sample_t, 0.6))

    # Reverse from 0.6 at 2x speed.
    player.set_playback(AnimPlayback.play().once().speed(-2.0))
    var sr = player.step(1.2, False, True)
    assert_true(sr.advancing and near(sr.velocity, -2.0))
    var sr2 = player.step(1.4, False, True)
    assert_true(sr2.changed and sr2.advancing)
    assert_true(near(sr2.sample_t, 0.2))
    var sr3 = player.step(1.6, False, True)
    assert_true(not sr3.advancing and not Bool(sr3.next_wake_at))
    assert_true(near(sr3.sample_t, 0.0))

    # Restart token jumps back to start without recreating the player.
    player.set_playback(AnimPlayback.play().once().restart(1))
    var s_end = player.step(3.0, False, True)
    assert_true(near(s_end.sample_t, 0.0))
    var s_done = player.step(4.5, False, True)
    assert_true(not s_done.advancing and s_done.hold_end and near(s_done.sample_t, 1.0))


def test_player_sampling_rate_pacing_and_playback_override() raises:
    var player = VectorPlayer(fade_scene(True)).with_playback(AnimPlayback.play().looping()).with_fps(10.0)

    var a = player.step(0.0, False, True)
    assert_true(a.changed and a.advancing)
    assert_true(near(a.next_wake_at.value(), 0.1))

    # Mid-interval poll does not emit a new frame.
    var b = player.step(0.04, False, True)
    assert_true(not b.changed and b.advancing)
    assert_true(near(b.sample_t, 0.0))
    assert_true(near(b.next_wake_at.value(), 0.1))

    # Explicit seek bypasses the rate cap immediately.
    player.set_playback(AnimPlayback.progress(0.75))
    var c = player.step(0.05, False, True)
    assert_true(c.changed and not c.advancing and not Bool(c.next_wake_at))
    assert_true(near(c.sample_t, 0.75))

    # Resuming at 10 Hz advances once 0.1s elapses.
    player.set_playback(AnimPlayback.play().looping())
    var resumed = player.step(0.05, False, True)
    assert_true(resumed.advancing)
    var d = player.step(0.16, False, True)
    assert_true(d.changed and d.advancing)
    assert_true(near(d.sample_t, 0.86))


def test_player_flat_hold_sleep_trailing_hold_and_loop_wrap() raises:
    var player = VectorPlayer(hold_scene()).with_playback(AnimPlayback.play().once().speed(2.0)).with_rate(
        AnimRate.DISPLAY_RATE()
    )

    var s0 = player.step(0.0, False, True)
    assert_true(near(s0.next_wake_at.value(), 0.0))

    # Wall 0.15 -> clip 0.30, inside the flat hold [0.2, 1.5] at 2x: wake at wall 0.75.
    var sh = player.step(0.15, False, True)
    assert_true(sh.advancing)
    assert_true(near(sh.sample_t, 0.3))
    assert_true(near(sh.next_wake_at.value(), 0.75))

    # Wall 1.05 -> clip 2.10, in the trailing static hold under Once: sleeps.
    var st = player.step(1.05, False, True)
    assert_true(not st.advancing and not Bool(st.next_wake_at))

    # Under Loop, the same trailing hold wakes at the wrap boundary (clip 2.5 -> +0.2s wall).
    var looper = VectorPlayer(hold_scene()).with_playback(AnimPlayback.play().looping().speed(2.0))
    var l0 = looper.step(0.0, False, True)
    assert_true(l0.advancing)
    var sl = looper.step(1.05, False, True)
    assert_true(sl.advancing)
    assert_true(near(sl.next_wake_at.value(), 1.25))


def test_player_reduced_motion_visibility_live_progress_and_live_shape_sync() raises:
    var player = VectorPlayer(fade_scene(True)).with_playback(AnimPlayback.play().once())

    # Decorative reduced motion holds resting t = 0.0 and sleeps.
    var rm0 = player.step(0.5, True, True)
    assert_true(not rm0.advancing and not Bool(rm0.next_wake_at) and near(rm0.sample_t, 0.0))

    # State-change reduced motion snaps to end (holding final keyframe even on indefinite scene).
    player.set_playback(AnimPlayback.play().once().snap_on_reduced_motion(True))
    var rm1 = player.step(0.5, True, True)
    assert_true(not rm1.advancing and rm1.hold_end and near(rm1.sample_t, 1.0))
    var snapped = player.sample_shape()
    assert_true(snapped.ops[0].kind == OP_RECT)
    assert_true(abs(snapped.ops[0].color.a - 1.0) < 1e-4)

    # Live<f32> progress scrubbing works even under reduced motion without clobbering playback.
    var store = LiveStore()
    var progress = Live.new_f32(store, 0.5)
    var scrub = player.step_with_progress(store, progress, 0.6, True, True)
    assert_true(scrub.changed and not scrub.advancing and near(scrub.sample_t, 0.5))
    assert_true(player.get_playback().snaps_on_reduced_motion())

    # Hidden elements produce zero wakes and zero changes.
    var hidden = player.step(1.0, False, False)
    assert_true(not hidden.changed and not hidden.advancing and not Bool(hidden.next_wake_at))

    # LiveShape sync deduplicates equal frames cleanly.
    var live = LiveShape(Shape())
    assert_true(player.sync_live_shape(live))
    assert_true(not player.sync_live_shape(live), "identical shape must not re-wake")
    var rev_before = live.rev

    var sync_player = VectorPlayer(fade_scene(False)).with_playback(AnimPlayback.play().once())
    var first = sync_player.step_and_sync(0.0, False, True, live)
    assert_true(first.changed)
    assert_true(live.rev > rev_before)
    var rev_after = live.rev
    var repeat = sync_player.step_and_sync(0.0, False, True, live)
    assert_true(not repeat.changed)
    assert_true(live.rev == rev_after)

    # Static scene yields one initial change then sleeps forever.
    var static_scene = VectorScene(20.0, 20.0).shape(
        VectorShape.rect(SIMD[DType.float32, 4](0.0, 0.0, 10.0, 10.0)).fill_color(Track[Color].constant(Color.WHITE()))
    )
    var sp = VectorPlayer(static_scene^)
    assert_true(sp.step(0.0, False, True).changed)
    var sp2 = sp.step(10.0, False, True)
    assert_true(not sp2.changed and not sp2.advancing and not Bool(sp2.next_wake_at))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
