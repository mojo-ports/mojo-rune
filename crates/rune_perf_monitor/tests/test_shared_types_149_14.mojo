# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/export/spikes.rs,
# src/stats_window.rs, src/json_fmt/fast.rs (shared types, step 149.14)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Smoke checks for the shared types (no upstream tests exist for these items).

DEFERRED: the Rust-printer golden diff (step 149.14 "shared types" rule) needs the rune, rune-present
and procwatch crates, which a standalone rustc build of these files cannot link.
"""
from std.testing import assert_equal, assert_true, TestSuite
from rune_perf_monitor.export_ring.frame import ExportFrame, ExportFrameParts
from rune_perf_monitor.shared_types_149_14 import (
    Ring,
    StatsWindow,
    aggregate_top_host_spans,
    aggregate_top_systems,
    write_fast_paths,
)
from rune_perf_monitor.fast_paths import FastPathsReport
from rune_perf_monitor.spans.mod import HostSpanEntry
from rune_perf_monitor.stages import StageTimes
from rune_present.encoded_types import FrameCacheCounts
from rune_present.stage import FrameStage


def _frame(seq: Int, us: Int, breach: Bool) -> ExportFrame:
    var p = ExportFrameParts()
    p.seq = seq
    p.flags = 2
    if breach:
        p.flags = p.flags | 4
    p.host_span_len = 2
    p.host_spans[0] = HostSpanEntry(9, 1, us)
    p.host_spans[1] = HostSpanEntry(3, 0, us // 2)
    p.top_system_idx = 1
    p.top_system_us = us
    return ExportFrame.from_parts(p)


def test_aggregate_top_host_spans() raises:
    var frames = List[ExportFrame]()
    frames.append(_frame(1, 100, True))
    frames.append(_frame(2, 50, False))
    var tops = aggregate_top_host_spans(frames)
    assert_equal(len(tops), 2)
    assert_equal(tops[0].stage_idx, 9)
    assert_equal(tops[0].span_id, 1)
    assert_equal(tops[0].total_us, 150)
    assert_equal(tops[0].max_us, 100)
    assert_equal(tops[0].breach_total_us, 100)
    assert_equal(tops[0].count, 2)
    assert_equal(tops[1].total_us, 75)
    assert_equal(tops[1].breach_total_us, 50)


def test_aggregate_top_systems() raises:
    var frames = List[ExportFrame]()
    frames.append(_frame(1, 100, True))
    frames.append(_frame(2, 50, False))
    var names = List[String]()
    names.append("sysA")
    var systems = aggregate_top_systems(frames, names)
    assert_equal(len(systems), 1)
    assert_equal(systems[0].name, "sysA")
    assert_equal(systems[0].total_us, 150)
    assert_equal(systems[0].max_us, 100)
    assert_equal(systems[0].count, 2)


def test_stats_window_rolling_means() raises:
    var w = StatsWindow()
    var st = StageTimes()
    st.add_stage(FrameStage.Paint, 2_000_000)
    _ = w.push(Optional[StageTimes](st.copy()), Optional[FrameCacheCounts](FrameCacheCounts()), Optional[Int](3_000_000), Optional[Int](64), True)
    _ = w.push(None, None, None, None, False)
    w.add_latest_stage(FrameStage.Text, 1_000_000, Optional[Int](128), False)
    assert_equal(w.len(), 2)
    assert_equal(w.eligible_count, 2)
    var means = w.mean_stages().value().copy()
    assert_equal(means.get(FrameStage.Paint), 1_000_000)
    assert_equal(means.get(FrameStage.Text), 500_000)
    assert_equal(w.input_to_frame_p95().value(), 3_000_000)
    assert_equal(w.mean_alloc_bytes().value(), 96.0)
    assert_true(w.dominant_breach_stage().value() == FrameStage.Paint)


def test_ring_overwrites_oldest() raises:
    var r = Ring[Int](3)
    for i in range(5):
        _ = r.push(i)
    assert_equal(r.last().value(), 4)
    var items = r.items_chronological()
    assert_equal(len(items), 3)
    assert_equal(items[0], 2)
    assert_equal(items[2], 4)


def test_write_fast_paths_empty_remount() raises:
    var fp = FastPathsReport()
    var s = String()
    write_fast_paths(s, fp)
    assert_true(s.startswith('{\n    "remount": {\n      "observedSamples": 0'))
    assert_true(s.endswith("\n  }"))


def main() raises:
    print("DEFERRED shared_types golden diff: needs rune, rune-present and procwatch crates (not standalone)")
    TestSuite.discover_tests[__functions_in_module()]().run()
