# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/export_tests.rs (partial)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Export and monitor value-type checks (step 149.15, partial).

DEFERRED (export_tests.rs, 15 tests): every test builds a CaptureExport through build_export or
write_capture_json, which are not ported yet (see export/mod.mojo header).
DEFERRED (gpu_export_tests.rs, 6 tests): needs rune::GpuMeta and GpuTimingSummary export.
DEFERRED (tests.rs, 17 tests): WindowMonitor lifecycle; needs monitor/mod.mojo's WindowMonitor
(needs step 149.16 chrome_trace and step 149.19 snapshot/backfill first).
"""
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_perf_monitor.export.mod import EXPORT_SCHEMA_VERSION, ExportMeta
from rune_perf_monitor.monitor.mod import (
    APP_CACHE_SLOTS,
    BREACH_CAPACITY,
    CAPTURE_ARMED_TRIGGER,
    CAPTURE_FROZEN,
    CAPTURE_LIVE,
    CONTROL_CLEAR,
    PLOT_CAPACITY,
    FrameSample,
    Readiness,
    RetiredInputSkipCounts,
)
from rune_present.encoded_types import FrameSkip


def test_schema_version() raises:
    assert_equal(EXPORT_SCHEMA_VERSION, "rune.perf.v1")


def test_export_meta_defaults() raises:
    var m = ExportMeta()
    assert_equal(m.app, "unknown")
    assert_equal(m.app_version, "0.0.0")
    assert_equal(m.scale_factor, 1.0)
    assert_equal(m.viewport_w, 0)
    assert_false(Bool(m.exported_at_ms))
    assert_false(Bool(m.renderer))


def test_export_meta_builders() raises:
    var m = ExportMeta().with_renderer("metal").with_pacing_cap(Optional[Int](120)).with_window_focused(Optional[Bool](True))
    assert_equal(m.renderer.value(), "metal")
    assert_equal(m.pacing_cap.value(), 120)
    assert_true(m.window_focused.value())
    assert_false(Bool(m.pacing_mode))


def test_capture_codes() raises:
    assert_equal(CAPTURE_LIVE, 0)
    assert_equal(CAPTURE_ARMED_TRIGGER, 1)
    assert_equal(CAPTURE_FROZEN, 2)
    assert_equal(CONTROL_CLEAR, 3)


def test_buffer_capacities() raises:
    assert_equal(PLOT_CAPACITY, 180)
    assert_equal(BREACH_CAPACITY, 16)
    assert_equal(APP_CACHE_SLOTS, 8)


def test_readiness_ready() raises:
    var r = Readiness.ready()
    assert_false(r.warming)


def test_retired_input_skip_counts() raises:
    var c = RetiredInputSkipCounts()
    c.record(Optional[FrameSkip](FrameSkip.Timeout))
    c.record(Optional[FrameSkip](FrameSkip.Covered))
    c.record(Optional[FrameSkip](FrameSkip.Surface))
    c.record(None)
    assert_equal(c.total, 4)
    assert_equal(c.timeout, 1)
    assert_equal(c.covered, 1)
    assert_equal(c.surface, 1)
    assert_equal(c.other, 1)


def test_frame_sample_defaults() raises:
    var s = FrameSample(7, 1234)
    assert_equal(s.seq, 7)
    assert_equal(s.at_ns, 1234)
    assert_false(Bool(s.work_ns))
    assert_false(Bool(s.cache))


def main() raises:
    print("DEFERRED export_tests.rs (15 tests): needs build_export and write_capture_json")
    print("DEFERRED gpu_export_tests.rs (6 tests): needs rune::GpuMeta and GpuTimingSummary export")
    print("DEFERRED tests.rs (17 tests): needs WindowMonitor (149.16 chrome_trace, 149.19 snapshot)")
    TestSuite.discover_tests[__functions_in_module()]().run()
