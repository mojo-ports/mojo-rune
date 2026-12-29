# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/monitor.rs (value types)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-window live monitor: the value types of monitor.rs (step 149.15, partial port).

PARTIAL PORT. Ported here: Capture and Control codes, Readiness, RetiredInputSkipCounts,
FrameSample and the buffer constants. Deferred (see the tests file for markers):
- WindowMonitor itself (monitor.rs 300-803): it needs chrome_trace::ChromeTraceRecorder (step
  149.16, after this part), monitor/backfill and monitor/snapshot (step 149.19, after this part),
  procwatch::Lease/Gauge, rune::GpuMeta, FrameGate and HostSpanHandle (rune_present gate / spans
  handle wiring), and export::build_export (export.rs, still open here).
- retained_bytes: uses Rust size_of and Vec capacity, which the Mojo layout rule does not expose.

Deviations (Mojo 1.3, single-threaded):
- Instant is Int nanoseconds since the monitor epoch (rune::time::Instant is not in the Mojo tree).
- Duration is Int nanoseconds; Option is Optional.
- Enums are comptime Int codes (the export_ring convention).
- Capture state and frozen-gauge boxes are not ported with WindowMonitor.
"""
from std.collections import Optional

from procwatch.alloc.mod import ThreadTraffic
from rune_perf.live import BinRange
from rune_perf_monitor.stages import StageTimes
from rune_present.encoded_types import FrameCacheCounts, FrameSkip

comptime PLOT_CAPACITY: Int = 180
comptime BREACH_CAPACITY: Int = 16

# Number of fixed app-defined cache slots (`APP_CACHE_SLOTS`).
comptime APP_CACHE_SLOTS: Int = 8

# Capture modes (`Capture`).
comptime CAPTURE_LIVE: Int = 0
comptime CAPTURE_ARMED_TRIGGER: Int = 1
comptime CAPTURE_FROZEN: Int = 2

# Explicit capture control commands (`Control`).
comptime CONTROL_ARM: Int = 0
comptime CONTROL_FREEZE: Int = 1
comptime CONTROL_RESUME: Int = 2
comptime CONTROL_CLEAR: Int = 3


struct Readiness(Copyable, ImplicitlyCopyable):
    """Sample-count readiness for budget evaluation (`Readiness`).

    `warming` True means `Warming { seen, needed }`; False means `Ready`.
    """

    var warming: Bool
    var seen: Int
    var needed: Int

    def __init__(out self, warming: Bool, seen: Int, needed: Int):
        self.warming = warming
        self.seen = seen
        self.needed = needed

    @staticmethod
    def ready() -> Readiness:
        return Readiness(False, 0, 0)


struct RetiredInputSkipCounts(Copyable, ImplicitlyCopyable):
    """Skipped attempts that retired pending or latched input, by `FrameSkip` reason."""

    var total: Int
    var timeout: Int
    var covered: Int
    var surface: Int
    var other: Int

    def __init__(out self):
        self.total = 0
        self.timeout = 0
        self.covered = 0
        self.surface = 0
        self.other = 0

    def record(mut self, reason: Optional[FrameSkip]):
        """`RetiredInputSkipCounts::record`: every call counts `total`; `reason` picks the bucket."""
        self.total += 1
        if not reason:
            self.other += 1
            return
        var r = reason.value()
        if r == FrameSkip.Timeout:
            self.timeout += 1
        elif r == FrameSkip.Covered:
            self.covered += 1
        elif r == FrameSkip.Surface:
            self.surface += 1
        else:
            self.other += 1


struct FrameSample(Copyable):
    """One recorded `Drawn` frame sample kept in plot, breach and peak storage (`FrameSample`).

    Times are Int nanoseconds; `at_ns` is relative to the monitor epoch.
    """

    var seq: Int
    var at_ns: Int
    var work_ns: Optional[Int]
    var stages: Optional[StageTimes]
    var input_to_frame_ns: Optional[Int]
    var ui_alloc: Optional[ThreadTraffic]
    var cache: Optional[FrameCacheCounts]
    var rolling_p995: Optional[BinRange]

    def __init__(out self, seq: Int, at_ns: Int):
        self.seq = seq
        self.at_ns = at_ns
        self.work_ns = None
        self.stages = None
        self.input_to_frame_ns = None
        self.ui_alloc = None
        self.cache = None
        self.rolling_p995 = None
