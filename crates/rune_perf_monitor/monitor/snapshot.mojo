# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/monitor/snapshot.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Read-only snapshot helpers of monitor/snapshot.rs (step 149.19, partial port).

PARTIAL PORT. Ported here: readiness_for (WindowSnapshot::readiness), held_peak_is_live (the
expiry filter of WindowSnapshot::held_peak), worst_sample_of (the fold of WindowMonitor::worst_sample
over a frame list) and the WindowSnapshot value type.

WindowSnapshot value type: Rust borrows the monitor (`&'a WindowMonitor`, zero clone). Mojo 1.3 has
no borrowed-struct lifetimes here, so the value type holds the copied fields the accessors read; the
WindowMonitor impl fills them when it lands. Accessors that need no monitor state are ported
(capture, readiness, held_peak, worst, eligible_stage_frames, cache_summary, retired_input_skips,
app_cache). Deferred, with reasons:
- verdict(): needs the monitor's LatencyHistogram (a Movable, not Copyable, field of WindowMonitor)
  and rune_perf.live verdict_at; the histogram belongs to the monitor, not this value.
- activity(): needs Activity.classify with the monitor's activity tracker and config (WindowMonitor).
- mean_stages, dominant_breach_stage, input_to_frame_p95: call StatsWindow methods on the monitor's
  stats window (type ported in shared_types_149_14.mojo; the borrowed window is WindowMonitor's).
- last_drawn_host_attribution, held_peak_host_spans, worst_host_spans: WindowMonitor span state.
- display_hz, fast_paths: WindowMonitor fields and fast_paths_report.
- latency(): returns the borrowed histogram; no copy is made here.

Deviations (Mojo 1.3, single-threaded):
- Instant is Int nanoseconds on the monitor epoch; Option is Optional.
"""
from std.collections import Optional

from rune_perf_monitor.export_ring.mod import CacheCounts
from rune_perf_monitor.monitor.mod import (
    APP_CACHE_SLOTS,
    CAPTURE_ARMED_TRIGGER,
    CAPTURE_FROZEN,
    CAPTURE_LIVE,
    FrameSample,
    Readiness,
    RetiredInputSkipCounts,
)
from rune_perf_monitor.shared_types_149_14 import FrameCacheSummary

comptime SNAPSHOT_SEEN_CAP: Int = 65535


def readiness_for(latency_len: Int, minimum_samples: Int) -> Readiness:
    """`WindowSnapshot::readiness`: `seen` saturates at u16::MAX; Ready once `seen >= needed`."""
    var seen = min(latency_len, SNAPSHOT_SEEN_CAP)
    if seen >= minimum_samples:
        return Readiness.ready()
    return Readiness(True, seen, minimum_samples)


def held_peak_is_live(eval_at_ns: Int, expires_at_ns: Int) -> Bool:
    """`held_peak`: a held peak is visible only while `eval_at < expires_at`."""
    return eval_at_ns < expires_at_ns


def worst_sample_of(frames: List[FrameSample]) -> Optional[FrameSample]:
    """`WindowMonitor::worst_sample` over a frame list: the sample with the largest `work_ns`.

    Ties keep the earlier sample; samples without `work_ns` never win.
    """
    var best_idx = -1
    for i in range(len(frames)):
        if not frames[i].work_ns:
            continue
        var w = frames[i].work_ns.value()
        if best_idx >= 0 and frames[best_idx].work_ns.value() >= w:
            continue
        best_idx = i
    if best_idx < 0:
        return None
    return Optional[FrameSample](frames[best_idx].copy())


struct WindowSnapshot(Copyable):
    """Read-only view of one monitor window, holding the fields its accessors read.

    Filled by the WindowMonitor impl (deferred). `capture` is a `CAPTURE_*` code from
    monitor/mod.mojo; `eval_at_ns` is the instant the snapshot is evaluated at.
    """

    var capture: Int
    var eval_at_ns: Int
    var minimum_samples: Int
    var latency_count: Int
    var frames: List[FrameSample]
    var recent_breaches: List[FrameSample]
    var held_peak: Optional[FrameSample]
    var held_peak_expires_at_ns: Int
    var eligible_stage_frames: Int
    var cache_summary: FrameCacheSummary
    var retired_input_skips: RetiredInputSkipCounts
    var app_caches: List[CacheCounts]

    def __init__(out self, capture: Int, eval_at_ns: Int, minimum_samples: Int, latency_count: Int):
        self.capture = capture
        self.eval_at_ns = eval_at_ns
        self.minimum_samples = minimum_samples
        self.latency_count = latency_count
        self.frames = List[FrameSample]()
        self.recent_breaches = List[FrameSample]()
        self.held_peak = None
        self.held_peak_expires_at_ns = 0
        self.eligible_stage_frames = 0
        self.cache_summary = FrameCacheSummary()
        self.retired_input_skips = RetiredInputSkipCounts()
        self.app_caches = List[CacheCounts]()
        for _ in range(APP_CACHE_SLOTS):
            self.app_caches.append(CacheCounts())

    def capture_mode(self) -> Int:
        """`WindowSnapshot::capture`: the public capture mode (Live, ArmedTrigger or Frozen)."""
        if self.capture == CAPTURE_FROZEN:
            return CAPTURE_FROZEN
        if self.capture == CAPTURE_ARMED_TRIGGER:
            return CAPTURE_ARMED_TRIGGER
        return CAPTURE_LIVE

    def readiness(self) -> Readiness:
        """`WindowSnapshot::readiness` over the copied latency sample count."""
        return readiness_for(self.latency_count, self.minimum_samples)

    def held_peak_sample(self) -> Optional[FrameSample]:
        """`WindowSnapshot::held_peak`: the held peak while it is still live at `eval_at`."""
        if not self.held_peak:
            return None
        if not held_peak_is_live(self.eval_at_ns, self.held_peak_expires_at_ns):
            return None
        return self.held_peak.copy()

    def worst(self) -> Optional[FrameSample]:
        """`WindowSnapshot::worst`: the largest-work sample in the plot window."""
        return worst_sample_of(self.frames)

    def app_cache(self, slot: Int) -> CacheCounts:
        """`WindowSnapshot::app_cache`: counts for `slot`, or zero counts when out of range."""
        if slot < 0 or slot >= len(self.app_caches):
            return CacheCounts()
        return self.app_caches[slot].copy()
