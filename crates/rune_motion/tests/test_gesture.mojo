# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/gesture.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from std.math import inf, nan
from rune_motion.gesture import *
from rune_motion.value import F32, Vec2, Arr


def test_projection_matches_uikit() raises:
    assert_true(abs(project(0.0, 1000.0, DECELERATION_NORMAL) - 499.0) < 0.01)


def test_rubber_band_is_sublinear_and_odd() raises:
    var d = Float32(800.0)
    assert_true(rubber_band(100.0, d) < 55.0 + 1e-3)
    assert_true(rubber_band(100.0, d) > 0.0)
    assert_equal(rubber_band(-100.0, d), -rubber_band(100.0, d))
    assert_true(abs(rubber_band(1.0, d) - 0.55) < 1e-3)
    assert_equal(rubber_band_clamp(50.0, 0.0, 100.0, d), 50.0)


def test_tracker_recovers_constant_velocity() raises:
    var tr = VelocityTracker[F32]()
    for i in range(30):
        var t = Float64(i) / 120.0
        tr.add(t, F32(300.0 * Float32(t)))
    assert_true(abs(tr.velocity().v - 300.0) < 0.5)
    tr.add(30.0 / 120.0 + 0.2, F32(75.0))
    assert_equal(tr.velocity().v, 0.0)


def test_fling_commits_handles_flicks_veto_fraction_and_non_finite() raises:
    var rule = FlingRule.new(24.0, 500.0, 0.5)
    assert_true(not fling_commits(10.0, 800.0, 300.0, rule))
    assert_true(fling_commits(24.0, 500.0, 300.0, rule))
    assert_true(not fling_commits(24.0, 499.0, 300.0, rule))
    assert_true(not fling_commits(150.0, 0.0, 300.0, rule))
    assert_true(fling_commits(151.0, 0.0, 300.0, rule))
    assert_true(fling_commits(200.0, -200.0, 300.0, rule))
    assert_true(not fling_commits(250.0, -500.0, 300.0, rule))
    assert_true(not fling_commits(250.0, -900.0, 300.0, rule))
    var travel_only = FlingRule.new(24.0, 0.0, 0.5)
    assert_true(not fling_commits(30.0, 1000.0, 300.0, travel_only))
    assert_true(fling_commits(200.0, 0.0, 300.0, travel_only))
    assert_true(not fling_commits(10.0, 0.0, 0.0, rule))
    assert_true(fling_commits(30.0, 600.0, 0.0, rule))
    var nanf = nan[DType.float32]()
    var inff = inf[DType.float32]()
    assert_true(not fling_commits(nanf, 800.0, 300.0, rule))
    assert_true(not fling_commits(200.0, inff, 300.0, rule))
    assert_true(not fling_commits(200.0, 0.0, nanf, rule))
    assert_true(not fling_commits(200.0, 0.0, 300.0, FlingRule.new(nanf, 500.0, 0.5)))
    assert_true(not fling_commits(200.0, 0.0, 300.0, FlingRule.new(24.0, inff, 0.5)))
    assert_true(not fling_commits(200.0, 0.0, 300.0, FlingRule.new(24.0, 500.0, nanf)))


def test_tracker_ignores_non_finite_and_handles_reset_and_2d() raises:
    var tr = VelocityTracker[Vec2]()
    assert_true(tr.velocity() == Vec2(0.0, 0.0))
    tr.add(0.0, Vec2(0.0, 0.0))
    assert_true(tr.velocity() == Vec2(0.0, 0.0))
    tr.add(nan[DType.float64](), Vec2(999.0, 999.0))
    tr.add(0.01, Vec2(inf[DType.float32](), 0.0))
    tr.add(0.02, Vec2(20.0, -10.0))
    var v = tr.velocity()
    assert_true(abs(v.x - 1000.0) < 1.0 and abs(v.y + 500.0) < 1.0)
    tr.add(0.01, Vec2(0.0, 0.0))
    assert_true(tr.velocity() == Vec2(0.0, 0.0))
    tr.reset()
    assert_true(tr.velocity() == Vec2(0.0, 0.0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
