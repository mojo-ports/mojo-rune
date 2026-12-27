# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/touch_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_present.encoded_types import FrameOutcome, FrameSkip
from rune_present.touch import *

comptime T0: Int = 7_000_000_000_000_000
comptime MS: Int = 1_000_000


def O(x: Int) -> Optional[Int]:
    return Optional[Int](x)


def N() -> Optional[Int]:
    return Optional[Int]()


def oe(a: Optional[Int], b: Optional[Int]) raises:
    assert_equal(Bool(a), Bool(b))
    if a:
        assert_equal(a.value(), b.value())


def test_idle_and_gate_epoch_reset_drop_stale_touch() raises:
    var tr = TouchLatencyTracker()
    var mono0 = 1_000_000_000_000
    assert_true(tr.is_idle())
    assert_false(tr.would_emit_drawn(0))
    tr.on_touch(0, mono0 - 2_000_000, T0, mono0)
    assert_false(tr.is_idle())
    assert_true(tr.would_emit_drawn(0))
    assert_false(tr.would_emit_drawn(1))
    tr.on_runtime_latch(1)
    assert_false(Bool(tr.on_drawn(1, 0, T0 + 5 * MS, T0 + 5 * MS, mono0 + 5_000_000)))
    assert_true(tr.is_idle())
    tr.on_touch(1, mono0 - 1_000_000, T0, mono0)
    tr.on_runtime_latch(1)
    assert_false(Bool(tr.on_drawn(2, 1, T0 + 5 * MS, T0 + 5 * MS, mono0 + 5_000_000)))
    assert_true(tr.is_idle())
    tr.on_touch(2, mono0 - 1_000_000, T0, mono0)
    tr.clear()
    assert_true(tr.is_idle())
    assert_false(Bool(tr.on_unchanged(2, 2)))


def test_batching_multitouch_history_out_of_order_and_exact_nanosecond_identity() raises:
    var tr = TouchLatencyTracker()
    var bm = 5_000_000_000_000
    var ev1 = bm + 1_234_567
    tr.on_touch(0, ev1, T0 + 3_000_000, bm + 3_000_000)
    var ev2 = bm + 900_111
    var disp2 = bm + 3_500_000
    tr.on_touch(0, ev2, T0 + 3_500_000, disp2)
    var ev3 = bm + 4_100_222
    tr.on_touch(0, ev3, T0 + 5_000_000, bm + 5_000_000)
    var disp4 = bm + 5_120_000
    tr.on_touch(0, ev3, T0 + 5_120_000, disp4)
    tr.on_runtime_latch(0)
    var enc = T0 + 9_250_000
    var settle = T0 + 10_000_000
    var d = tr.on_drawn(0, 7, enc, settle, bm + 10_000_000).value()
    assert_equal(d.encoded.seq, 7)
    assert_true(d.encoded.outcome == FrameOutcome.Drawn)
    assert_false(Bool(d.encoded.skipped))
    assert_equal(d.encoded.sample_count, 4)
    oe(d.encoded.earliest.event_to_dispatch, O(disp2 - ev2))
    oe(d.encoded.earliest.dispatch_to_encode, O(9_250_000 - 3_500_000))
    oe(d.encoded.latest.event_to_dispatch, O(disp4 - ev3))
    oe(d.encoded.latest.dispatch_to_encode, O(9_250_000 - 5_120_000))
    var actual = bm + 17_777_888
    var p = d.pending.into_presented(actual)
    assert_equal(p.seq, 7)
    assert_true(p.status == TouchPresentStatus.Presented)
    assert_equal(p.sample_count, 4)
    var e2p = p.encode_to_present.value()
    assert_equal(e2p, actual - (bm + 9_250_000))
    assert_equal(d.encoded.earliest.event_to_dispatch.value() + d.encoded.earliest.dispatch_to_encode.value() + e2p, p.earliest_event_to_present.value())
    assert_equal(d.encoded.latest.event_to_dispatch.value() + d.encoded.latest.dispatch_to_encode.value() + e2p, p.latest_event_to_present.value())
    var early = d.pending.into_presented(bm + 9_000_000)
    assert_true(early.status == TouchPresentStatus.Presented)
    assert_false(Bool(early.encode_to_present))
    oe(early.earliest_event_to_present, O(9_000_000 - 900_111))


def test_invalid_future_and_skewed_timestamps_become_none_but_still_count_samples() raises:
    var tr = TouchLatencyTracker()
    var disp = 100_000_000_000
    tr.on_touch(0, -1, T0, disp)
    tr.on_touch(0, 0, T0 + MS, disp + 1_000_000)
    tr.on_touch(0, disp + 2_000_001, T0 + 2 * MS, disp + 2_000_000)
    tr.on_touch(0, disp + 3_000_000 - MAX_EVENT_DISPATCH_SKEW_NS - 1, T0 + 3 * MS, disp + 3_000_000)
    tr.on_runtime_latch(0)
    var d = tr.on_drawn(0, 1, T0 + 8 * MS, T0 + 8 * MS, disp + 8_000_000).value()
    assert_equal(d.encoded.sample_count, 4)
    assert_false(Bool(d.encoded.earliest.event_to_dispatch))
    oe(d.encoded.earliest.dispatch_to_encode, O(8 * MS))
    assert_false(Bool(d.encoded.latest.event_to_dispatch))
    oe(d.encoded.latest.dispatch_to_encode, O(5 * MS))
    var pt = d.pending.into_presented(disp + 16_000_000)
    oe(pt.encode_to_present, O(8 * MS))
    assert_false(Bool(pt.earliest_event_to_present))
    assert_false(Bool(pt.latest_event_to_present))
    tr.on_touch(0, disp - MAX_EVENT_DISPATCH_SKEW_NS, T0, disp)
    tr.on_touch(0, disp, T0 + MS, disp)
    tr.on_runtime_latch(0)
    var b = tr.on_drawn(0, 2, T0 + 2 * MS, T0 + 2 * MS, disp + 2_000_000).value()
    oe(b.encoded.earliest.event_to_dispatch, O(60_000_000_000))
    oe(b.encoded.latest.event_to_dispatch, O(0))


def test_encode_mono_conversion_fallback_when_encode_after_now_or_underflow() raises:
    oe(past_instant_to_mono_ns(T0 + MS, T0, 10_000_000), N())
    oe(past_instant_to_mono_ns(T0, T0 + 10 * MS, 5_000_000), N())
    oe(past_instant_to_mono_ns(T0, T0 + 2 * MS, 10_000_000), O(8_000_000))
    var tr = TouchLatencyTracker()
    var disp = 10_000_000
    tr.on_touch(0, disp - 1_000_000, T0, disp)
    tr.on_runtime_latch(0)
    var d = tr.on_drawn(0, 9, T0 + 4 * MS, T0 + 2 * MS, disp + 2_000_000).value()
    assert_false(Bool(d.pending.encode_mono_ns))
    oe(d.encoded.earliest.event_to_dispatch, O(MS))
    oe(d.encoded.earliest.dispatch_to_encode, O(4 * MS))
    var pt = d.pending.into_presented(disp + 15_000_000)
    assert_false(Bool(pt.encode_to_present))
    oe(pt.earliest_event_to_present, O(16 * MS))
    assert_true(TouchPresentTiming.discarded(9, 1) == TouchPresentTiming(9, TouchPresentStatus.Discarded, 1, N(), N(), N()))
    assert_true(TouchPresentTiming.unavailable(9, 1) == TouchPresentTiming(9, TouchPresentStatus.Unavailable, 1, N(), N(), N()))
    var t = TouchEncodedTiming(9, FrameOutcome.Unchanged, Optional[FrameSkip](), 1, TouchEncodeSample(O(MS), N()), TouchEncodeSample())
    assert_equal(t.sample_count, 1)


def test_post_latch_rollover_unchanged_skipped_and_clear_unlatched() raises:
    var tr = TouchLatencyTracker()
    var m0 = 2_000_000_000
    tr.on_runtime_latch(0)
    tr.on_touch(0, m0 + 1_000, T0, m0 + 2_000)
    assert_false(Bool(tr.on_drawn(0, 0, T0 + MS, T0 + MS, m0 + 1_000_000)))
    tr.on_runtime_latch(0)
    var f1 = tr.on_drawn(0, 1, T0 + 2 * MS, T0 + 2 * MS, m0 + 2_000_000).value()
    assert_equal(f1.encoded.sample_count, 1)
    tr.on_touch(0, m0 + 10_000, T0, m0 + 11_000)
    tr.on_runtime_latch(0)
    tr.on_touch(0, m0 + 20_000, T0, m0 + 22_000)
    tr.on_touch(0, m0 + 30_000, T0, m0 + 33_000)
    var f2 = tr.on_unchanged(0, 2).value()
    assert_true(f2.outcome == FrameOutcome.Unchanged)
    assert_false(Bool(f2.skipped))
    assert_equal(f2.sample_count, 1)
    oe(f2.earliest.event_to_dispatch, O(1_000))
    assert_false(Bool(f2.earliest.dispatch_to_encode))
    tr.on_runtime_latch(0)
    tr.on_touch(0, m0 + 40_000, T0, m0 + 44_000)
    tr.on_runtime_latch(0)
    tr.on_touch(0, m0 + 50_000, T0, m0 + 55_000)
    tr.clear_unlatched()
    var f3 = tr.on_unchanged(0, 3).value()
    assert_equal(f3.sample_count, 3)
    assert_true(tr.is_idle())
    tr.on_touch(0, m0 + 100_000, T0, m0 + 101_000)
    tr.on_runtime_latch(0)
    tr.on_touch(0, m0 + 200_000, T0, m0 + 205_000)
    var skip = tr.on_skipped(0, 4, FrameSkip.Surface).value()
    assert_true(skip.outcome == FrameOutcome.Skipped)
    assert_true(skip.skipped.value() == FrameSkip.Surface)
    assert_equal(skip.sample_count, 2)
    oe(skip.earliest.event_to_dispatch, O(1_000))
    oe(skip.latest.event_to_dispatch, O(5_000))
    assert_false(Bool(skip.earliest.dispatch_to_encode))
    assert_true(tr.is_idle())
    assert_false(Bool(tr.on_skipped(0, 5, FrameSkip.Covered)))
    tr.on_touch(0, m0 + 300_000, T0, m0 + 301_000)
    tr.clear_unlatched()
    assert_true(tr.is_idle())


def test_mixed_valid_and_invalid_timestamps_preserve_valid_extrema_and_merge() raises:
    var tr = TouchLatencyTracker()
    var base = 10_000_000_000
    var enc = T0 + 20 * MS
    var enc_ns = base + 20_000_000
    var ev100 = base + 100_000
    var ev90 = base + 90_000
    tr.on_touch(0, ev100, T0 + MS, base + 1_000_000)
    tr.on_touch(0, -1, T0 + 2 * MS, base + 2_000_000)
    tr.on_touch(0, ev90, T0 + 3 * MS, base + 3_000_000)
    tr.on_runtime_latch(0)
    var d1 = tr.on_drawn(0, 1, enc, enc, enc_ns).value()
    assert_equal(d1.encoded.sample_count, 3)
    oe(d1.pending.earliest_event_mono_ns, O(ev90))
    oe(d1.pending.latest_event_mono_ns, O(ev100))
    oe(d1.encoded.earliest.event_to_dispatch, O((base + 3_000_000) - ev90))
    oe(d1.encoded.latest.event_to_dispatch, O((base + 1_000_000) - ev100))
    tr.on_touch(0, 0, T0 + MS, base + 1_000_000)
    tr.on_touch(0, ev100, T0 + 2 * MS, base + 2_000_000)
    tr.on_touch(0, base + 5_000_000, T0 + 3 * MS, base + 3_000_000)
    tr.on_runtime_latch(0)
    var d2 = tr.on_drawn(0, 2, enc, enc, enc_ns).value()
    assert_equal(d2.encoded.sample_count, 3)
    oe(d2.pending.earliest_event_mono_ns, O(ev100))
    oe(d2.pending.latest_event_mono_ns, O(ev100))
    oe(d2.encoded.earliest.dispatch_to_encode, O(18 * MS))
    oe(d2.encoded.latest.dispatch_to_encode, O(18 * MS))
    tr.on_touch(0, -1, T0 + MS, base + 1_000_000)
    tr.on_touch(0, -2, T0 + 4 * MS, base + 4_000_000)
    tr.on_runtime_latch(0)
    var d3 = tr.on_drawn(0, 3, enc, enc, enc_ns).value()
    assert_equal(d3.encoded.sample_count, 2)
    assert_false(Bool(d3.pending.earliest_event_mono_ns))
    assert_false(Bool(d3.pending.latest_event_mono_ns))
    oe(d3.encoded.earliest.dispatch_to_encode, O(19 * MS))
    oe(d3.encoded.latest.dispatch_to_encode, O(16 * MS))
    tr.on_touch(0, ev100, T0 + MS, base + 1_000_000)
    tr.on_touch(0, ev100, T0 + 5 * MS, base + 5_000_000)
    tr.on_runtime_latch(0)
    var d4 = tr.on_drawn(0, 4, enc, enc, enc_ns).value()
    oe(d4.encoded.earliest.dispatch_to_encode, O(19 * MS))
    oe(d4.encoded.latest.dispatch_to_encode, O(15 * MS))
    tr.on_touch(0, ev100, T0 + MS, base + 1_000_000)
    tr.on_touch(0, -1, T0 + 2 * MS, base + 2_000_000)
    tr.on_runtime_latch(0)
    tr.on_touch(0, 0, T0 + 3 * MS, base + 3_000_000)
    tr.on_touch(0, ev90, T0 + 4 * MS, base + 4_000_000)
    tr.on_runtime_latch(0)
    var d5 = tr.on_drawn(0, 5, enc, enc, enc_ns).value()
    assert_equal(d5.encoded.sample_count, 4)
    oe(d5.pending.earliest_event_mono_ns, O(ev90))
    oe(d5.pending.latest_event_mono_ns, O(ev100))
    tr.on_touch(0, -1, T0 + MS, base + 1_000_000)
    tr.on_runtime_latch(0)
    tr.on_touch(0, -2, T0 + 2 * MS, base + 2_000_000)
    tr.on_touch(0, ev100, T0 + 3 * MS, base + 3_000_000)
    var skip = tr.on_skipped(0, 6, FrameSkip.Surface).value()
    assert_equal(skip.sample_count, 3)
    oe(skip.earliest.event_to_dispatch, O((base + 3_000_000) - ev100))
    oe(skip.latest.event_to_dispatch, skip.earliest.event_to_dispatch)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
