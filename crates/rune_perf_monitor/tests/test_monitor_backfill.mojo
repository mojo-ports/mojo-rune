# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/monitor/backfill.rs tests
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for monitor/backfill.mojo and monitor/snapshot.mojo (step 149.19, partial)."""
from std.collections import Optional
from std.testing import assert_equal, assert_false, assert_true, TestSuite

from procwatch.alloc.mod import ThreadTraffic
from rune_perf_monitor.export_ring.mod import AttemptRecord, CacheCounts, ExportRing
from rune_perf_monitor.monitor.backfill import (
    apply_a11y_to_sample,
    frame_work_ns,
    merge_traffic,
)
from rune_perf_monitor.monitor.backfill import EncodedInput
from rune_perf_monitor.monitor.mod import CAPTURE_ARMED_TRIGGER, CAPTURE_FROZEN, FrameSample
from rune_perf_monitor.monitor.snapshot import (
    WindowSnapshot,
    held_peak_is_live,
    readiness_for,
    worst_sample_of,
)
from rune_perf_monitor.spans.mod import HostAttribution, HostSpanInvalidReason
from rune_present.encoded_types import FrameCacheCounts, FrameOutcome, FrameSkip
from rune_present.stage import FrameStage


def test_frame_work_ns_sums_parts() raises:
    var w = frame_work_ns(Optional[Float64](2.0), Optional[Float64](3.0))
    assert_true(Bool(w))
    assert_equal(w.value(), 5_000_000)


def test_frame_work_ns_rejects_missing_negative_nonfinite() raises:
    assert_false(Bool(frame_work_ns(None, Optional[Float64](1.0))))
    assert_false(Bool(frame_work_ns(Optional[Float64](-1.0), Optional[Float64](1.0))))
    assert_false(Bool(frame_work_ns(Optional[Float64](1.0), Optional[Float64](-0.5))))


def test_merge_traffic_keeps_only_nonzero_extra() raises:
    var zero = ThreadTraffic(0, 0, 0)
    assert_false(Bool(merge_traffic(None, zero)))
    var extra = ThreadTraffic(10, 4_096, 1_024)
    var first = merge_traffic(None, extra)
    assert_true(Bool(first))
    assert_equal(first.value().bytes, 4_096)
    var second = merge_traffic(first, ThreadTraffic(45, 131_072, 31_072))
    assert_equal(second.value().bytes, 4_096 + 131_072)
    assert_equal(second.value().requests, 55)


def test_a11y_sample_breach_transition() raises:
    var sample = FrameSample(7, 0)
    sample.work_ns = Optional[Int](2_000_000)
    var out = apply_a11y_to_sample(sample, 12_000_000, None, 10_000_000)
    assert_true(out.newly_breached)
    assert_true(out.now_breached)
    assert_equal(out.new_work.value(), 14_000_000)
    assert_equal(sample.work_ns.value(), 14_000_000)
    assert_equal(sample.stages.value().get(FrameStage.A11y), 12_000_000)


def test_a11y_sample_without_work_only_adds_stage() raises:
    var sample = FrameSample(8, 0)
    var out = apply_a11y_to_sample(sample, 3_000_000, Optional[ThreadTraffic](ThreadTraffic(1, 64, 0)), 10_000_000)
    assert_false(out.newly_breached)
    assert_false(out.now_breached)
    assert_false(Bool(out.new_work))
    assert_equal(sample.stages.value().get(FrameStage.A11y), 3_000_000)
    assert_equal(sample.ui_alloc.value().bytes, 64)


def test_readiness_warming_then_ready() raises:
    var warming = readiness_for(5, 10)
    assert_true(warming.warming)
    assert_equal(warming.seen, 5)
    assert_equal(warming.needed, 10)
    var ready = readiness_for(10, 10)
    assert_false(ready.warming)


def test_readiness_seen_saturates_at_u16_max() raises:
    var r = readiness_for(70_000, 10)
    assert_false(r.warming)
    var capped = readiness_for(70_000, 100_000)
    assert_equal(capped.seen, 65_535)


def test_held_peak_live_until_expiry() raises:
    assert_true(held_peak_is_live(5, 10))
    assert_false(held_peak_is_live(10, 10))


def test_export_ring_backfill_stage_accumulates_alloc() raises:
    var ring = ExportRing.try_new(8).value().copy()
    var rec = AttemptRecord(7, 0, 0, FrameOutcome.Drawn)
    rec.work = Optional[Int](2_000_000)
    rec.host_attr = HostAttribution(HostSpanInvalidReason.NoAttempt)
    rec.ui_alloc = Optional[ThreadTraffic](ThreadTraffic(10, 4_096, 1_024))
    _ = ring.record_attempt(rec)
    var delta = ThreadTraffic(45, 131_072, 31_072)
    var held = ring.backfill_stage(
        Optional[Int](7),
        FrameStage.A11y,
        12_000_000,
        Optional[Int](14_000_000),
        Optional[ThreadTraffic](delta),
        True,
        False,
    )
    assert_true(Bool(held))
    var frame = held.value().frame.copy()
    assert_true(frame.has_alloc())
    assert_equal(frame.ui_alloc_bytes(), 4_096 + 131_072)
    assert_equal(frame.ui_alloc_count, 10 + 45)
    assert_equal(frame.ui_net_alloc_bytes(), 3_072 + 100_000)
    assert_false(frame.is_saturated())


def test_worst_sample_of_picks_largest_work_first_on_ties() raises:
    var a = FrameSample(1, 0)
    a.work_ns = Optional[Int](4_000_000)
    var b = FrameSample(2, 0)
    b.work_ns = Optional[Int](9_000_000)
    var c = FrameSample(3, 0)
    c.work_ns = Optional[Int](9_000_000)
    var none_work = FrameSample(4, 0)
    var frames = List[FrameSample]()
    frames.append(none_work^)
    frames.append(a^)
    frames.append(b^)
    frames.append(c^)
    var worst = worst_sample_of(frames)
    assert_true(Bool(worst))
    assert_equal(worst.value().seq, 2)
    assert_false(Bool(worst_sample_of(List[FrameSample]())))


def test_encoded_input_carrier_defaults() raises:
    var input = EncodedInput(5_000, 9, FrameOutcome.Skipped)
    assert_equal(input.at_ns, 5_000)
    assert_equal(input.seq, 9)
    assert_false(input.retired_input)
    assert_false(Bool(input.skipped))
    input.skipped = Optional[FrameSkip](FrameSkip.Timeout)
    input.cache = Optional[FrameCacheCounts](FrameCacheCounts())
    assert_true(input.skipped.value() == FrameSkip.Timeout)


def test_window_snapshot_readiness_and_capture() raises:
    var snap = WindowSnapshot(CAPTURE_FROZEN, 100, 10, 4)
    assert_true(snap.readiness().warming)
    assert_equal(snap.readiness().seen, 4)
    assert_equal(snap.capture_mode(), CAPTURE_FROZEN)
    var armed = WindowSnapshot(CAPTURE_ARMED_TRIGGER, 100, 10, 12)
    assert_false(armed.readiness().warming)
    assert_equal(armed.capture_mode(), CAPTURE_ARMED_TRIGGER)


def test_window_snapshot_held_peak_expiry() raises:
    var snap = WindowSnapshot(0, 50, 1, 1)
    snap.held_peak = Optional[FrameSample](FrameSample(11, 40))
    snap.held_peak_expires_at_ns = 60
    assert_true(Bool(snap.held_peak_sample()))
    assert_equal(snap.held_peak_sample().value().seq, 11)
    snap.eval_at_ns = 60
    assert_false(Bool(snap.held_peak_sample()))


def test_window_snapshot_worst_and_app_cache() raises:
    var snap = WindowSnapshot(0, 0, 1, 1)
    var s = FrameSample(21, 0)
    s.work_ns = Optional[Int](3_000_000)
    snap.frames.append(s^)
    assert_equal(snap.worst().value().seq, 21)
    snap.app_caches[2] = CacheCounts(7, 3)
    assert_equal(snap.app_cache(2).hits, 7)
    assert_equal(snap.app_cache(2).misses, 3)
    assert_equal(snap.app_cache(99).hits, 0)
    assert_equal(snap.app_cache(-1).misses, 0)


# DEFERRED monitor/backfill.rs test tail: the StatsWindow::mean_alloc_bytes assertion now lives in
# tests/test_stats_window.mojo (test_backfill_alloc_tail_updates_mean).
# DEFERRED WindowMonitor-backed backfill and snapshot tests: need the WindowMonitor impl (149.15 remainder).


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
