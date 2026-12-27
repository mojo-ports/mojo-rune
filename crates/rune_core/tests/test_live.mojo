# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/live/tests.rs (single-threaded tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Build: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_core/tests/test_live.mojo
# The two thread-race tests (concurrent_producers..., concurrent_velocity_and_pulse...) are in
# test_live_threads.mojo as deterministic equivalents.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from std.math import isnan
from std.memory import bitcast
from rune_core.live_store import (
    LiveStore,
    KIND_SET,
    KIND_SNAP,
    MODE_LIVE,
    MODE_DECL,
    MODE_AUTO_CLOSED,
    MODE_AUTO_OPEN,
)
from rune_core.live import *
from rune_motion.spring import Spring
from rune_motion.curve import Anim


def f32_nan() -> Float32:
    return bitcast[DType.float32](UInt32(0x7FC00000))


def f32_inf() -> Float32:
    return bitcast[DType.float32](UInt32(0x7F800000))


def f32_neg_inf() -> Float32:
    return bitcast[DType.float32](UInt32(0xFF800000))


def f32_neg_zero() -> Float32:
    return bitcast[DType.float32](UInt32(0x80000000))


def test_non_finite_values_never_panic() raises:
    var s = LiveStore()
    var v = Live.new_f32(s, 0.5)
    assert_false(v.set_f32(s, f32_nan()))
    assert_equal(v.get_f32(s), 0.5)
    assert_true(v.set_f32(s, f32_inf()))
    assert_equal(v.get_f32(s), Float32(3.4028234663852886e38))
    assert_true(v.set_f32(s, f32_neg_inf()))
    assert_equal(v.get_f32(s), -Float32(3.4028234663852886e38))
    assert_true(v.set_f32(s, 0.0))
    assert_false(v.set_f32(s, f32_neg_zero()))
    assert_equal(bitcast[DType.uint32](v.get_f32(s)), UInt32(0))
    assert_equal(bitcast[DType.uint32](Live.new_f32(s, f32_nan()).get_f32(s)), UInt32(0))

    var p = Live.new_lanes(s, SIMD[DType.float32, 4](1.0, 2.0, 0.0, 0.0), 2)
    assert_false(p.set_lanes(s, SIMD[DType.float32, 4](f32_nan(), 3.0, 0.0, 0.0), 2))
    var pv = p.get_lanes(s)
    assert_equal(pv[0], 1.0)
    assert_equal(pv[1], 2.0)

    var r = Live.new_lanes(s, SIMD[DType.float32, 4](0.0, 0.0, 0.0, 0.0), 4)
    assert_true(r.set_lanes(s, SIMD[DType.float32, 4](0.0, 0.0, f32_inf(), 1.0), 4))
    var rv = r.get_lanes(s)
    assert_equal(rv[2], Float32(3.4028234663852886e38))
    assert_equal(rv[3], 1.0)

    var c = Live.new_lanes(s, SIMD[DType.float32, 4](1.0, 0.0, 0.0, 1.0), 4)
    assert_false(c.set_lanes(s, SIMD[DType.float32, 4](f32_nan(), 0.0, 0.0, 1.0), 4))
    assert_equal(c.get_lanes(s)[0], 1.0)


def test_linear_tween_ignores_non_finite_timestamps_and_invalid_durations() raises:
    var s = LiveStore()
    var tween = Tween.linear_f32(s, 10.0, 30.0, 2.0)
    var bound = Bound.new(tween.binding(), P_OPACITY)
    var clock: UInt64 = 7

    bound.attach(s, clock, f64_nan())
    bound.attach(s, clock, f64_inf())
    bound.attach(s, clock, f64_neg_inf())
    assert_equal(bound.peek_f32_at(s, clock, f64_nan()), 10.0)
    assert_equal(bound.peek_f32_at(s, clock, f64_inf()), 10.0)
    var pk = bound.peek_read(s, clock, f64_nan())
    assert_true(pk[0])
    assert_equal(lane_value(pk[0].value().a), 10.0)
    assert_false(pk[1])

    # A non-finite read must not poison the start timestamp for later finite reads.
    var r0 = bound.read(s, clock, f64_nan())
    assert_equal(lane_value(r0[0].value().a), 10.0)
    assert_false(r0[1])

    var r1 = bound.read(s, clock, 100.0)
    assert_false(r1[0])
    assert_true(r1[1])
    assert_equal(bound.peek_f32_at(s, clock, 100.5), 15.0)

    var rm = bound.read(s, clock, 101.0)
    assert_equal(lane_value(rm[0].value().a), 20.0)
    assert_true(rm[1])

    var ri = bound.read(s, clock, f64_inf())
    assert_equal(lane_value(ri[0].value().a), 10.0)
    assert_false(ri[1])

    var re = bound.read(s, clock, 102.0)
    assert_equal(lane_value(re[0].value().a), 30.0)
    assert_false(re[1])

    var from_bits = encode_f32(10.0).value()
    var to_bits = encode_f32(30.0).value()
    for k in range(5):
        var bad: Float64 = 0.0
        if k == 1:
            bad = -1.0
        elif k == 2:
            bad = f64_nan()
        elif k == 3:
            bad = f64_inf()
        elif k == 4:
            bad = f64_neg_inf()
        var none_elapsed = Optional[Float64]()
        var r = linear_sample(from_bits, bad, to_bits, none_elapsed)
        assert_equal(r[0], to_bits)
        assert_false(r[1])
        var nan_elapsed = Optional[Float64](f64_nan())
        var r2 = linear_sample(from_bits, bad, to_bits, nan_elapsed)
        assert_equal(r2[0], to_bits)
        assert_false(r2[1])
        var half = Optional[Float64](0.5)
        var r3 = linear_sample(from_bits, bad, to_bits, half)
        assert_equal(r3[0], to_bits)
        assert_false(r3[1])
    for k in range(4):
        var bad_elapsed = Optional[Float64]()
        if k == 1:
            bad_elapsed = Optional[Float64](f64_nan())
        elif k == 2:
            bad_elapsed = Optional[Float64](f64_inf())
        elif k == 3:
            bad_elapsed = Optional[Float64](f64_neg_inf())
        var r = linear_sample(from_bits, 2.0, to_bits, bad_elapsed)
        assert_equal(r[0], from_bits)
        assert_false(r[1])


def f64_nan() -> Float64:
    return bitcast[DType.float64](UInt64(0x7FF8000000000000))


def f64_inf() -> Float64:
    return bitcast[DType.float64](UInt64(0x7FF0000000000000))


def f64_neg_inf() -> Float64:
    return bitcast[DType.float64](UInt64(0xFFF0000000000000))


def test_declarative_bound_sanitizes_and_matches_by_value() raises:
    var s = LiveStore()
    var anim = Anim.from_spring(Spring(0.2, 0.0))
    var neg = Bound.declarative_f32(s, -12.0, anim.copy(), P_WIDTH)
    var neg_zero = Bound.declarative_f32(s, f32_neg_zero(), anim.copy(), P_WIDTH)
    var zero = Bound.declarative_f32(s, 0.0, anim.copy(), P_WIDTH)
    assert_true(neg.matches_for_diff(s, zero))
    assert_true(neg_zero.matches_for_diff(s, zero))
    assert_equal(bitcast[DType.uint32](zero.peek_f32(s).value()), UInt32(0))

    var nan_b = Bound.declarative_f32(s, f32_nan(), anim.copy(), P_WIDTH)
    var inf_b = Bound.declarative_f32(s, f32_inf(), anim.copy(), P_WIDTH)
    assert_true(isnan(nan_b.peek_f32(s).value()))
    assert_true(nan_b.matches_for_diff(s, inf_b))

    var huge = Bound.declarative_f32(s, 1e30, anim.copy(), P_WIDTH)
    assert_equal(huge.peek_f32(s).value(), MAX_LIVE_SIZE)

    var closed = Bound.declarative_auto(s, False, anim.copy(), P_HEIGHT)
    var open_b = Bound.declarative_auto(s, True, anim.copy(), P_HEIGHT)
    assert_true(closed.same_identity(s, open_b))
    assert_false(closed.matches_for_diff(s, open_b))
    var zero_h = Bound.declarative_f32(s, 0.0, anim.copy(), P_HEIGHT)
    assert_false(closed.same_identity(s, zero_h))

    var live = Live.new_f32(s, 0.0)
    var ext = Bound.new(live.binding(), P_WIDTH)
    assert_false(ext.same_identity(s, zero))
    assert_false(ext.matches_for_diff(s, zero))

    assert_equal(closed.mode(s), MODE_AUTO_CLOSED)
    assert_false(closed.is_declarative(s) and closed.mode(s) == MODE_LIVE)

    # Replacing a declarative target keeps the mode stored on the source.
    var open_mut = Bound.declarative_auto(s, True, anim.copy(), P_HEIGHT)
    open_mut.replace_target_f32(s, 120.0)
    assert_equal(open_mut.mode(s), MODE_AUTO_OPEN)
    assert_true(open_mut.is_auto_open(s))
    assert_equal(zero.mode(s), MODE_DECL)


def test_publish_set_advances_op_seq_on_every_value_change() raises:
    var s = LiveStore()
    var clock: UInt64 = 1
    var live = Live.new_f32(s, 0.0)
    var bound = Bound.new(live.binding(), P_WIDTH)

    var first = bound.read(s, clock, 0.0)
    assert_equal(first[0].value().kind, LATCH_SNAP)
    assert_equal(lane_value(first[0].value().a), 0.0)
    assert_false(first[1])

    var seq0 = s.snapshot(live.source).op_seq
    assert_true(live.set_f32(s, 10.0))
    var snap_a = s.snapshot(live.source)
    assert_equal(snap_a.kind(), KIND_SET)
    assert_true(snap_a.op_seq != seq0)
    var r1 = bound.read(s, clock, 1.0)
    assert_equal(lane_value(r1[0].value().a), 10.0)
    assert_equal(r1[0].value().kind, LATCH_SET)

    # Redundant set(A) while KIND_SET at A: false, op_seq unchanged, nothing to read.
    assert_false(live.set_f32(s, 10.0))
    assert_equal(s.snapshot(live.source).op_seq, snap_a.op_seq)
    assert_false(bound.read(s, clock, 2.0)[0])

    # Redundant set(A) while KIND_SNAP at A: also false.
    assert_true(live.snap_f32(s, 10.0))
    var snap_snapped = s.snapshot(live.source)
    assert_equal(snap_snapped.kind(), KIND_SNAP)
    var r3 = bound.read(s, clock, 3.0)
    assert_equal(r3[0].value().kind, LATCH_SNAP)
    assert_false(live.set_f32(s, 10.0))
    assert_equal(s.snapshot(live.source).op_seq, snap_snapped.op_seq)
    assert_false(bound.read(s, clock, 4.0)[0])

    # A -> B -> A before reading still advances op_seq on every publish.
    assert_true(live.set_f32(s, 20.0))
    var snap_b0 = s.snapshot(live.source)
    assert_equal(snap_b0.kind(), KIND_SET)
    var r5 = bound.read(s, clock, 5.0)
    assert_equal(lane_value(r5[0].value().a), 20.0)

    assert_true(live.set_f32(s, 10.0))
    var snap_mid = s.snapshot(live.source)
    assert_equal(snap_mid.kind(), KIND_SET)
    assert_true(snap_mid.op_seq != snap_b0.op_seq)
    assert_true(live.set_f32(s, 20.0))
    var snap_b1 = s.snapshot(live.source)
    assert_equal(snap_b1.kind(), KIND_SET)
    assert_true(snap_b1.op_seq != snap_mid.op_seq)
    assert_true(snap_b1.op_seq != snap_b0.op_seq)

    var pk = bound.peek_read(s, clock, 6.0)
    assert_equal(lane_value(pk[0].value().a), 20.0)
    assert_false(pk[1])
    var r6 = bound.read(s, clock, 6.0)
    assert_equal(lane_value(r6[0].value().a), 20.0)
    assert_false(bound.read(s, clock, 7.0)[0])


def test_subscriptions_coalesce_and_respect_visibility_and_lifetime() raises:
    var s = LiveStore()
    var live = Live.new_f32(s, 0.0)
    var w = s.new_wake()
    var sub = s.subscribe(live.source, w)
    assert_equal(sub, s.subscribe(live.source, w))
    assert_false(live.set_f32(s, 0.0))
    for n in range(1, 100):
        _ = live.set_f32(s, Float32(n))
    assert_equal(s.wake_fires[Int(w)], 1)
    _ = s.wake_take_visible(w)
    s.wake_visible(w, False)
    _ = live.set_f32(s, 100.0)
    assert_equal(s.wake_fires[Int(w)], 1)
    s.wake_visible(w, True)
    assert_equal(s.wake_fires[Int(w)], 2)
    _ = s.wake_take_visible(w)
    s.set_subscription_active(sub, False)
    _ = live.set_f32(s, 101.0)
    assert_false(s.wake_visible_pending(w))
    s.set_subscription_active(sub, True)
    s.release_wake(w)
    _ = live.set_f32(s, 102.0)
    assert_equal(s.wake_fires[Int(w)], 2)
    assert_equal(s.wake_fires_hidden[Int(w)], 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
