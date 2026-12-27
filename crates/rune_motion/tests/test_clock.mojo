# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/clock.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, assert_raises, TestSuite
from std.math import inf
from rune_motion.clock import Clock, ManualClock


def near(a: Float64, b: Float64) -> Bool:
    return abs(a - b) < 1e-12


def test_scale_reanchors_without_a_jump() raises:
    var c = Clock.display()
    assert_equal(c.frame(100.0), 0.0)
    assert_true(near(c.frame(101.0), 1.0))
    c.set_scale(0.5, 101.0)
    assert_true(near(c.frame(101.0), 1.0))
    assert_true(near(c.frame(103.0), 2.0))
    c.pause(103.0)
    assert_true(near(c.frame(110.0), 2.0))
    c.resume(110.0)
    assert_true(near(c.frame(112.0), 3.0))


def test_seeks_and_pauses_hold_until_a_frame_anchors_them() raises:
    var c = Clock.display()
    c.pause(5.0)
    assert_equal(c.frame(7.0), 0.0)
    c.resume(9.0)
    assert_true(near(c.frame(10.0), 1.0))
    c.seek(4.0)
    assert_equal(c.time_at(50.0), 4.0)
    assert_equal(c.frame(50.0), 4.0)
    assert_true(near(c.frame(50.5), 4.5))
    c.pause(50.5)
    c.seek(2.0)
    assert_equal(c.frame(60.0), 2.0)
    c.resume(60.0)
    assert_true(near(c.frame(61.0), 3.0))


def test_a_manual_clock_never_reads_host_time() raises:
    var c = Clock.manual(60.0)
    assert_equal(c.frame(100.0), 0.0)
    assert_equal(c.frame(101.0), 0.0)
    c.set_scale(0.5, 102.0)
    c.pause(103.0)
    c.resume(200.0)
    assert_true(near(c.step(), 0.5 / 60.0))
    assert_equal(c.time_at(300.0), c.now())


def test_manual_steps_are_exact() raises:
    var c = Clock.manual(120.0)
    for _ in range(120):
        _ = c.step()
    assert_true(abs(c.now() - 1.0) < 1e-9)


def test_manual_rejects_infinite_rate() raises:
    with assert_raises():
        _ = Clock.manual(inf[DType.float64]())
    with assert_raises():
        _ = ManualClock.new(inf[DType.float64]())


def test_manual_clock_steps_pauses_scales_seeks_and_converts() raises:
    var c = ManualClock.new(120.0)
    assert_true(near(c.frame_interval(), 1.0 / 120.0))
    assert_equal(c.frame_count(), 0)
    assert_equal(c.now(), 0.0)
    for _ in range(60):
        _ = c.step()
    assert_equal(c.frame_count(), 60)
    assert_true(abs(c.now() - 0.5) < 1e-9)
    c.pause()
    assert_true(c.is_paused())
    assert_true(abs(c.step() - 0.5) < 1e-9)
    assert_equal(c.frame_count(), 61)
    c.resume()
    assert_true(not c.is_paused())
    c.set_scale(0.5)
    assert_equal(c.scale(), 0.5)
    assert_true(near(c.step(), 0.5 + 0.5 / 120.0))
    c.seek(2.25)
    assert_equal(c.now(), 2.25)
    var snap = c.to_clock()
    assert_equal(snap.now(), 2.25)
    assert_equal(snap.scale(), 0.5)
    assert_equal(snap.frame_count(), c.frame_count())
    assert_equal(snap.frame_interval().value(), c.frame_interval())


def test_display_clock_step_raises() raises:
    var c = Clock.display()
    with assert_raises(contains="Clock::frame(host)"):
        _ = c.step()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
