# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/back_gesture.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports the two inline tests of back_gesture.rs.
from std.math import inf as std_inf, nan as std_nan
from std.testing import assert_true, assert_equal, assert_false, TestSuite
from rune_core.back_gesture import (
    BackGestureEvent, BackSwipeEdge, sanitized, progress, touch_y, edge, is_commit,
)


def _same_progressed(ev: Optional[BackGestureEvent], p: Float32, t: Float32, e: BackSwipeEdge) raises:
    assert_true(Bool(ev))
    var v = ev.value()
    assert_equal(progress(v).value(), p)
    assert_equal(touch_y(v).value(), t)
    assert_true(edge(v).value() == e)


def test_sanitized_clamps_progress_ignores_nan_and_normalizes_touch_y() raises:
    var nan = std_nan[DType.float32]()
    var inf = std_inf[DType.float32]()
    var neg_inf = -inf
    assert_false(Bool(sanitized(BackGestureEvent.Progressed(nan, 120.0, BackSwipeEdge.Left))))
    _same_progressed(sanitized(BackGestureEvent.Progressed(-0.5, 120.0, BackSwipeEdge.Left)), 0.0, 120.0, BackSwipeEdge.Left)
    _same_progressed(sanitized(BackGestureEvent.Progressed(1.75, inf, BackSwipeEdge.Right)), 1.0, 0.0, BackSwipeEdge.Right)
    _same_progressed(sanitized(BackGestureEvent.Progressed(neg_inf, nan, BackSwipeEdge.Left)), 0.0, 0.0, BackSwipeEdge.Left)
    var neg_zero = -Float32(0.0)
    var nz = sanitized(BackGestureEvent.Progressed(neg_zero, neg_zero, BackSwipeEdge.Left)).value().copy()
    assert_equal(progress(nz).value().to_bits[DType.uint32](), Float32(0.0).to_bits[DType.uint32]())
    assert_equal(touch_y(nz).value().to_bits[DType.uint32](), Float32(0.0).to_bits[DType.uint32]())
    assert_true(edge(nz).value() == BackSwipeEdge.Left)
    assert_false(is_commit(nz))

    var started = sanitized(BackGestureEvent.Started(nan, BackSwipeEdge.Right)).value()
    assert_equal(touch_y(started).value(), 0.0)
    assert_true(edge(started).value() == BackSwipeEdge.Right)
    assert_true(Bool(sanitized(BackGestureEvent.Cancelled())))
    assert_true(Bool(sanitized(BackGestureEvent.Committed())))
    assert_true(is_commit(BackGestureEvent.Committed()))
    assert_false(Bool(progress(BackGestureEvent.Cancelled())))
    assert_false(Bool(edge(BackGestureEvent.Cancelled())))
    assert_false(Bool(touch_y(BackGestureEvent.Cancelled())))


def test_android_edge_constants_decode_cleanly() raises:
    assert_true(BackSwipeEdge.from_android_edge(0) == BackSwipeEdge.Left)
    assert_true(BackSwipeEdge.from_android_edge(1) == BackSwipeEdge.Right)
    assert_true(BackSwipeEdge.from_android_edge(2) == BackSwipeEdge.Left)
    assert_true(BackSwipeEdge.from_android_edge(-1) == BackSwipeEdge.Left)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
