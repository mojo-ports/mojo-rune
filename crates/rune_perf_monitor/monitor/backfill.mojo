# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/monitor/backfill.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Post-frame backfill helpers of monitor/backfill.rs (step 149.19, partial port).

PARTIAL PORT. Ported here: frame_work_ns (frame_work_parts), merge_traffic,
apply_a11y_to_sample (the per-sample half of record_post_frame_a11y) and the EncodedInput
carrier (a plain value; its ingestion method stays with WindowMonitor).

Deferred until WindowMonitor (monitor.rs 300-803, still open in 149.15) is ported:
- WindowMonitor impl methods: gpu_meta, observe_gpu_meta, observe_gpu_time,
  observe_presented_time, observe_gate_skip, observe_encoded_full (EncodedInput ingestion),
  record_post_frame_a11y (the frames/recent_breaches/held_peak/latency/stats_window wiring) and
  record_post_frame_a11y_spans. Each needs WindowMonitor fields and enter_frozen/sync_gauge.
- The rolling_p995 update: needs LatencyHistogram.replace_latest on the monitor's histogram;
  the caller applies it after apply_a11y_to_sample returns.
- stats_window.add_latest_stage: needs the monitor's StatsWindow in place (the type is ported
  in shared_types_149_14.mojo; the call site is WindowMonitor).

Deviations (Mojo 1.3, single-threaded):
- Durations and instants are Int nanoseconds; Option is Optional; work budget is Int nanoseconds.
"""
from std.collections import Optional
from std.math import isfinite

from procwatch.alloc.mod import ThreadTraffic
from rune_perf_monitor.monitor.mod import FrameSample
from rune_perf_monitor.stages import StageTimes
from rune_present.encoded_types import (
    FrameCacheCounts,
    FrameExecPath,
    FrameOutcome,
    FramePacingCode,
    FrameSkip,
)
from rune_present.gpu import FrameGpuStats
from rune_present.stage import FrameStage

comptime NANOS_PER_SEC: Float64 = 1_000_000_000.0
comptime NANOS_MAX: Float64 = 9.0e18


struct EncodedInput(Copyable, ImplicitlyCopyable):
    """One encoded-frame report as ingested by `WindowMonitor::observe_encoded_full`.

    Mirrors the Rust `EncodedInput` fields. `at_ns`, `present_returned_ns`, `presents_at_ns`
    and `input_to_frame_ns` are Int nanoseconds on the monitor epoch.
    """

    var at_ns: Int
    var present_returned_ns: Optional[Int]
    var presents_at_ns: Optional[Int]
    var seq: Int
    var outcome: FrameOutcome
    var skipped: Optional[FrameSkip]
    var update_ms: Optional[Float64]
    var encode_ms: Optional[Float64]
    var input_to_frame_ns: Optional[Int]
    var retired_input: Bool
    var cache: Optional[FrameCacheCounts]
    var gpu_stats: Optional[FrameGpuStats]
    var exec_path: FrameExecPath
    var pacing_code: FramePacingCode
    var paint_passes: Int

    def __init__(out self, at_ns: Int, seq: Int, outcome: FrameOutcome):
        self.at_ns = at_ns
        self.present_returned_ns = None
        self.presents_at_ns = None
        self.seq = seq
        self.outcome = outcome
        self.skipped = None
        self.update_ms = None
        self.encode_ms = None
        self.input_to_frame_ns = None
        self.retired_input = False
        self.cache = None
        self.gpu_stats = None
        self.exec_path = FrameExecPath()
        self.pacing_code = FramePacingCode()
        self.paint_passes = 0


struct A11yUpdate(Copyable, ImplicitlyCopyable):
    """Result of `apply_a11y_to_sample`: the new total work and the breach transitions."""

    var new_work: Optional[Int]
    var now_breached: Bool
    var newly_breached: Bool

    def __init__(out self):
        self.new_work = None
        self.now_breached = False
        self.newly_breached = False


def frame_work_ns(update_ms: Optional[Float64], encode_ms: Optional[Float64]) -> Optional[Int]:
    """`frame_work_parts`: update plus encode milliseconds as a nanosecond duration.

    None when either part is missing, negative or non-finite, or when the total overflows.
    """
    if not update_ms or not encode_ms:
        return None
    var u = update_ms.value()
    var e = encode_ms.value()
    var total_ms = u + e
    if not isfinite(u) or not isfinite(e) or u < 0.0 or e < 0.0 or not isfinite(total_ms):
        return None
    var ns = total_ms / 1000.0 * NANOS_PER_SEC
    if ns >= NANOS_MAX:
        return None
    return Optional[Int](Int(ns + 0.5))


def merge_traffic(prev: Optional[ThreadTraffic], extra: ThreadTraffic) -> Optional[ThreadTraffic]:
    """`merge_traffic`: saturating add onto an existing sample, or keep `extra` when non-zero."""
    if prev:
        return Optional[ThreadTraffic](prev.value().saturating_add(extra))
    if extra.bytes > 0 or extra.dealloc_bytes > 0 or extra.requests > 0:
        return Optional[ThreadTraffic](extra)
    return None


def apply_a11y_to_sample(
    mut sample: FrameSample,
    dur_ns: Int,
    extra_alloc: Optional[ThreadTraffic],
    work_budget_ns: Int,
) -> A11yUpdate:
    """Per-sample half of `record_post_frame_a11y` for a matched `Drawn` sample.

    Adds the A11y stage, merges allocations and, when the sample already has work, adds
    `dur_ns` to it and reports the breach transitions against `work_budget_ns`.
    """
    var out = A11yUpdate()
    var st = StageTimes()
    if sample.stages:
        st = sample.stages.value().copy()
    st.add_stage(FrameStage.A11y, dur_ns)
    sample.stages = Optional[StageTimes](st^)
    if extra_alloc:
        sample.ui_alloc = merge_traffic(sample.ui_alloc, extra_alloc.value())
    if sample.work_ns:
        var prev_work = sample.work_ns.value()
        var was_breached = prev_work >= work_budget_ns
        var total_work = prev_work + dur_ns
        out.now_breached = total_work >= work_budget_ns
        out.newly_breached = not was_breached and out.now_breached
        sample.work_ns = Optional[Int](total_work)
        out.new_work = Optional[Int](total_work)
    return out^
