# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/monitor/backfill.rs
# (test tail, step 149.19) and crates/rune-perf-monitor/src/stats_window.rs (behaviour checks).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for stats_window.mojo (step 149.17, StatsWindow part).

Upstream stats_window.rs has no tests of its own; the cases here are the StatsWindow assertion
tail of monitor/backfill.rs (the part 149.19 deferred) plus rolling-window checks.
"""
from std.collections import Optional
from std.testing import assert_equal, assert_false, assert_true, TestSuite

from rune_perf_monitor.stages import StageTimes, stage_index
from rune_perf_monitor.stats_window import StatsWindow
from rune_present.encoded_types import FrameCacheCounts
from rune_present.stage import FrameStage


def test_backfill_alloc_tail_updates_mean() raises:
    # monitor/backfill.rs: StatsWindow accumulates backfilled allocation bytes in its rolling mean.
    var sw = StatsWindow()
    _ = sw.push(None, None, None, Optional[Int](4_096), False)
    var m0 = sw.mean_alloc_bytes()
    assert_true(Bool(m0))
    assert_equal(m0.value(), 4_096.0)
    sw.add_latest_stage(FrameStage.A11y, 12_000_000, Optional[Int](131_072), True)
    var m1 = sw.mean_alloc_bytes()
    assert_true(Bool(m1))
    assert_equal(m1.value(), Float64(4_096 + 131_072))


def test_window_evicts_oldest_and_keeps_cache_totals() raises:
    # Frames past LATENCY_WINDOW (1,000) evict the oldest; cache totals stay the sum of what is kept.
    var sw = StatsWindow()
    for _ in range(1_001):
        _ = sw.push(None, Optional[FrameCacheCounts](FrameCacheCounts(1, 0, 2, 1)), None, None, False)
    assert_equal(sw.len(), 1_000)
    assert_equal(sw.cache_summary.memo.hits, 1_000)
    assert_equal(sw.cache_summary.memo.misses, 0)
    assert_equal(sw.cache_summary.paint.hits, 2_000)
    assert_equal(sw.cache_summary.paint.misses, 1_000)


def test_mean_stages_divides_by_eligible_frames() raises:
    var sw = StatsWindow()
    var st = StageTimes()
    st.add_stage(FrameStage.Layout, 4_000_000)
    _ = sw.push(Optional[StageTimes](st.copy()), None, None, None, False)
    _ = sw.push(Optional[StageTimes](st.copy()), None, None, None, False)
    _ = sw.push(None, None, None, None, False)
    var mean = sw.mean_stages()
    assert_true(Bool(mean))
    assert_equal(mean.value().known_ns[stage_index(FrameStage.Layout).value()], 4_000_000)


def test_dominant_breach_stage_picks_largest_breached() raises:
    var sw = StatsWindow()
    var st = StageTimes()
    st.add_stage(FrameStage.Layout, 5_000_000)
    st.add_stage(FrameStage.Paint, 9_000_000)
    _ = sw.push(Optional[StageTimes](st.copy()), None, None, None, True)
    var dom = sw.dominant_breach_stage()
    assert_true(Bool(dom))
    assert_true(dom.value() == FrameStage.Paint)
    var none_sw = StatsWindow()
    assert_false(Bool(none_sw.dominant_breach_stage()))


def test_input_to_frame_p95_nearest_rank() raises:
    # 20 values 1..20 ms: nearest-rank P95 is rank 19 (ceil(0.95 * 20)).
    var sw = StatsWindow()
    for i in range(1, 21):
        _ = sw.push(None, None, Optional[Int](i * 1_000_000), None, False)
    var p95 = sw.input_to_frame_p95()
    assert_true(Bool(p95))
    assert_equal(p95.value(), 19_000_000)
    assert_false(Bool(StatsWindow().input_to_frame_p95()))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
