# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/live/rest_within_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Build: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_core/tests/test_live_rest_within.mojo
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from std.memory import bitcast
from rune_core.live_store import LiveStore
from rune_core.live import *
from rune_motion.spring import Spring
from rune_motion.curve import Anim


def expect_threshold(a: Optional[Anim], want: Optional[Float32]) raises:
    """`a.unwrap().rest_within == want`, with None checked as None."""
    assert_true(a.__bool__())
    var got = a.value().rest_within
    assert_equal(got.__bool__(), want.__bool__())
    if want:
        assert_equal(got.value(), want.value())


def test_defaults_leave_rest_within_unset() raises:
    var s = LiveStore()
    var live = Live.new_lanes(s, SIMD[DType.float32, 4](0.0, 0.0, 0.0, 0.0), 2)
    var sp = Spring(0.3, 0.0)
    var b = Bound.new(live.smooth_with(Anim.from_spring(sp)), P_OFFSET)
    expect_threshold(b.enter, Optional[Float32]())
    assert_false(b.leave.__bool__())

    var b2 = Bound.new(live.smooth_with(Anim.from_spring(sp)).rest_with(Anim.from_spring(Spring.snappy())), P_OFFSET)
    expect_threshold(b2.enter, Optional[Float32]())
    expect_threshold(b2.leave, Optional[Float32]())

    var unsmoothed = Bound.new(live.binding(), P_OFFSET)
    assert_false(unsmoothed.enter.__bool__())
    assert_false(unsmoothed.leave.__bool__())


def test_rest_within_applies_to_enter_and_leave_in_either_order() raises:
    var s = LiveStore()
    var live = Live.new_f32(s, 0.0)
    var enter = Anim.from_spring(Spring(0.3, 0.0))
    var leave = Anim.from_spring(Spring(0.2, 0.0))

    var single = Bound.new(live.smooth_with(enter.copy()).rest_within(0.25), P_OPACITY)
    expect_threshold(single.enter, Optional[Float32](0.25))
    assert_false(single.leave.__bool__())

    var after_rest = Bound.new(live.smooth_with(enter.copy()).rest_with(leave.copy()).rest_within(0.25), P_OPACITY)
    expect_threshold(after_rest.enter, Optional[Float32](0.25))
    expect_threshold(after_rest.leave, Optional[Float32](0.25))

    var before_rest = Bound.new(live.smooth_with(enter.copy()).rest_within(0.25).rest_with(leave.copy()), P_OPACITY)
    expect_threshold(before_rest.enter, Optional[Float32](0.25))
    expect_threshold(before_rest.leave, Optional[Float32](0.25))


def test_explicit_per_direction_thresholds_are_preserved() raises:
    var s = LiveStore()
    var live = Live.new_f32(s, 0.0)
    var enter = Anim.from_spring(Spring(0.3, 0.0))
    var leave = Anim.from_spring(Spring(0.2, 0.0))

    var override_leave = Bound.new(
        live.smooth_with(enter.copy()).rest_within(0.25).rest_with(leave.with_rest_within(0.05)),
        P_OPACITY,
    )
    expect_threshold(override_leave.enter, Optional[Float32](0.25))
    expect_threshold(override_leave.leave, Optional[Float32](0.05))

    var enter_only = Bound.new(live.smooth_with(enter.with_rest_within(0.25)).rest_with(leave.copy()), P_OPACITY)
    expect_threshold(enter_only.enter, Optional[Float32](0.25))
    expect_threshold(enter_only.leave, Optional[Float32]())

    var last_wins = Bound.new(
        live.smooth_with(enter.copy()).rest_with(leave.with_rest_within(0.05)).rest_within(0.5),
        P_OPACITY,
    )
    expect_threshold(last_wins.enter, Optional[Float32](0.5))
    expect_threshold(last_wins.leave, Optional[Float32](0.5))


def test_invalid_thresholds_clear_to_default() raises:
    var s = LiveStore()
    var live = Live.new_f32(s, 0.0)
    var sp = Anim.from_spring(Spring(0.3, 0.0))
    var bads = List[Float32]()
    bads.append(0.0)
    bads.append(-0.0)
    bads.append(-0.25)
    bads.append(bitcast_nan())
    bads.append(bitcast_inf())
    bads.append(bitcast_neg_inf())
    for k in range(len(bads)):
        var b = Bound.new(live.smooth_with(sp.copy()).rest(sp.copy()).rest_within(0.25).rest_within(bads[k]), P_OPACITY)
        assert_false(b.enter.value().rest_within.__bool__())
        assert_false(b.leave.value().rest_within.__bool__())


def test_unsmoothed_and_tween_bindings_ignore_rest_within() raises:
    var s = LiveStore()
    var live = Live.new_f32(s, 1.0)
    var b = Bound.new(live.binding().rest_within(0.25), P_OPACITY)
    assert_false(b.enter.__bool__())
    assert_false(b.leave.__bool__())

    var tween = Tween.linear_f32(s, 0.0, 1.0, 0.2)
    var bt = Bound.new(tween.binding().rest_within(0.25), P_OPACITY)
    assert_false(bt.enter.__bool__())
    assert_false(bt.leave.__bool__())


def bitcast_nan() -> Float32:
    return bitcast[DType.float32](UInt32(0x7FC00000))


def bitcast_inf() -> Float32:
    return bitcast[DType.float32](UInt32(0x7F800000))


def bitcast_neg_inf() -> Float32:
    return bitcast[DType.float32](UInt32(0xFF800000))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
