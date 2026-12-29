# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/player/sample.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Checks for the pure helpers in `sample.mojo` (no upstream tests exist for them)."""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.playback import AnimLoop
from rune_vector.sample import sample_progress, sample_changed, hold_wake
from rune_vector.track import TrackActivity


def test_sample_progress_clamps_and_handles_empty_window() raises:
    assert_equal(sample_progress(5.0, 0.0, 10.0), Float32(0.5))
    assert_equal(sample_progress(-1.0, 0.0, 10.0), Float32(0.0))
    assert_equal(sample_progress(12.0, 0.0, 10.0), Float32(1.0))
    assert_equal(sample_progress(3.0, 2.0, 2.0), Float32(0.0))


def test_sample_changed_rules() raises:
    assert_true(sample_changed(False, 0.0, False, 0.0, False))
    assert_true(not sample_changed(True, 1.0, False, 1.0 + 1e-10, False))
    assert_true(sample_changed(True, 1.0, False, 1.5, False))
    assert_true(sample_changed(True, 1.0, False, 1.0, True))


def test_hold_wake_changing_wakes_now() raises:
    var w = hold_wake(TrackActivity.changing(), AnimLoop.Loop, 1.0, 1.0, 0.0, 4.0, 7.0)
    assert_true(w.__bool__())
    assert_equal(w.value(), 7.0)


def test_hold_wake_static_once_wakes_at_window_end() raises:
    var w = hold_wake(TrackActivity.static_activity(), AnimLoop.Once, 1.0, 2.0, 0.0, 4.0, 10.0)
    assert_true(w.__bool__())
    assert_equal(w.value(), 11.5)  # now + (4 - 1) / 2


def test_hold_wake_none_when_stopped_or_at_boundary() raises:
    assert_true(not hold_wake(TrackActivity.changing(), AnimLoop.Loop, 1.0, 0.0, 0.0, 4.0, 7.0).__bool__())
    assert_true(not hold_wake(TrackActivity.static_activity(), AnimLoop.Once, 4.0, 1.0, 0.0, 4.0, 7.0).__bool__())
    assert_true(not hold_wake(TrackActivity.static_activity(), AnimLoop.Loop, 1.0, 1.0, 2.0, 2.0, 7.0).__bool__())


def test_hold_wake_hold_until_is_clamped_to_window() raises:
    var w = hold_wake(TrackActivity.hold_until(9.0), AnimLoop.Once, 1.0, 1.0, 0.0, 4.0, 0.0)
    assert_equal(w.value(), 3.0)  # clamped to 4.0, delta 3.0 at speed 1.0


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
