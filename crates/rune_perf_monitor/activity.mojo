# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/activity.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-window frame activity classifier without per-event queues or idle timers.

Deviations: Rust `Duration` and `Instant` are `Int` nanoseconds (`rune_time.clock.Instant`);
`Option` is `Optional`; the u32 bucket counters saturate at 4294967295 as in Rust; `as_secs_f64`
is `Float64(ns) / 1e9`. `RestMode` and `Activity` are the Rust enums. `Activity` cases with a
payload are `Active(drawn_hz)` and `PhantomWake(unchanged_hz)`.
"""
from rune_time.clock import Instant
from rune_present.encoded_types import FrameOutcome
from rune_present.surface_stats import SurfaceCounts
from rune_perf_monitor.config import MonitorConfig

comptime BUCKETS: Int = 8
comptime BUCKET_NS: Int = 250_000_000
comptime WINDOW_NS: Int = 2_000_000_000
comptime MIN_COVERAGE_NS: Int = 500_000_000
comptime U32_MAX: Int = 4_294_967_295


union Activity(Copyable):
    """Observed per-window drawing activity."""

    case Unknown()
    case Rest()
    case Idle()
    case Active(Float64)  # drawn_hz
    case PhantomWake(Float64)  # unchanged_hz


enum RestMode(Copyable, ImplicitlyCopyable, Equatable):
    case Awake
    case Resting


struct RateBucket(Copyable, ImplicitlyCopyable):
    var drawn: Int
    var unchanged: Int

    def __init__(out self):
        self.drawn = 0
        self.unchanged = 0


struct SurfaceWindow(Copyable, ImplicitlyCopyable):
    var at: Instant
    var totals: SurfaceCounts
    var drawn_delta: Int
    var span_ns: Int

    def __init__(out self, at: Instant, totals: SurfaceCounts, drawn_delta: Int, span_ns: Int):
        self.at = at
        self.totals = totals
        self.drawn_delta = drawn_delta
        self.span_ns = span_ns


def _sat_u32(a: Int, b: Int) -> Int:
    return min(a + b, U32_MAX)


struct ActivityTracker(Copyable):
    """Fixed-memory per-window activity tracker using 8 x 250 ms rolling buckets."""

    var mode: RestMode
    var started_at: Optional[Instant]
    var head_bucket_start: Optional[Instant]
    var head_index: Int
    var buckets: List[RateBucket]
    var surface: Optional[SurfaceWindow]

    def __init__(out self):
        self.mode = RestMode.Awake
        self.started_at = Optional[Instant]()
        self.head_bucket_start = Optional[Instant]()
        self.head_index = 0
        self.buckets = List[RateBucket]()
        for _ in range(BUCKETS):
            self.buckets.append(RateBucket())
        self.surface = Optional[SurfaceWindow]()

    def reset(mut self):
        self = ActivityTracker()

    def on_rest(mut self, at: Instant):
        self.mode = RestMode.Resting
        self.buckets = List[RateBucket]()
        for _ in range(BUCKETS):
            self.buckets.append(RateBucket())
        self.head_bucket_start = Optional[Instant](at)
        if not self.started_at:
            self.started_at = Optional[Instant](at)
        if self.surface:
            var s = self.surface.value()
            s.drawn_delta = 0
            self.surface = Optional[SurfaceWindow](s)

    def on_outcome(mut self, at: Instant, outcome: FrameOutcome):
        if not self.started_at:
            self.started_at = Optional[Instant](at)
        if outcome == FrameOutcome.Drawn or outcome == FrameOutcome.Unchanged:
            self.mode = RestMode.Awake
        self.advance_to(at)
        var idx = self.head_index
        if outcome == FrameOutcome.Drawn:
            self.buckets[idx].drawn = _sat_u32(self.buckets[idx].drawn, 1)
        elif outcome == FrameOutcome.Unchanged:
            self.buckets[idx].unchanged = _sat_u32(self.buckets[idx].unchanged, 1)

    def on_surface(mut self, at: Instant, totals: SurfaceCounts):
        if not self.started_at:
            self.started_at = Optional[Instant](at)
        var drawn_delta = 0
        var span_ns = 0
        if self.surface:
            var prev = self.surface.value()
            if at.nanos > prev.at.nanos and totals.presents >= prev.totals.presents:
                drawn_delta = totals.presents - prev.totals.presents
                span_ns = at.duration_since(prev.at)
        if drawn_delta > 0:
            self.mode = RestMode.Awake
        self.surface = Optional[SurfaceWindow](SurfaceWindow(at, totals, drawn_delta, span_ns))

    def classify(self, now: Instant, cfg: MonitorConfig) -> Activity:
        if self.mode == RestMode.Resting:
            return Activity.Rest()
        if not self.started_at:
            return Activity.Unknown()
        var total_coverage = now.duration_since(self.started_at.value())
        if total_coverage < MIN_COVERAGE_NS:
            return Activity.Unknown()

        var sums = self.sum_active_buckets(now, total_coverage)
        var drawn_count = sums[0]
        var unchanged_count = sums[1]
        var covered_span = sums[2]
        var window_secs = max(Float64(covered_span) / 1e9, 1e-6)
        var drawn_hz = Float64(drawn_count) / window_secs
        var unchanged_hz = Float64(unchanged_count) / window_secs

        # Secondary surface evidence: only when own Encoded reports no draws in the window.
        if drawn_count == 0 and self.surface:
            var surf = self.surface.value()
            if surf.drawn_delta > 0 and surf.span_ns != 0 and now.duration_since(surf.at) < WINDOW_NS:
                drawn_hz = Float64(surf.drawn_delta) / (Float64(surf.span_ns) / 1e9)

        # Quietness is measured over the full covered window (min(total_coverage, 2 s)).
        var quiet_drawn_hz = drawn_hz
        if drawn_count > 0:
            var quiet_secs = max(Float64(min(total_coverage, WINDOW_NS)) / 1e9, 1e-6)
            quiet_drawn_hz = Float64(drawn_count) / quiet_secs

        if (
            cfg.unchanged_hz_threshold > 0.0
            and unchanged_count > 0
            and unchanged_hz >= cfg.unchanged_hz_threshold
            and quiet_drawn_hz <= cfg.quiet_drawn_hz
        ):
            return Activity.PhantomWake(unchanged_hz)
        elif drawn_hz > 0.0:
            return Activity.Active(drawn_hz)
        return Activity.Idle()

    def advance_to(mut self, at: Instant):
        if not self.head_bucket_start:
            self.head_bucket_start = Optional[Instant](at)
            self.head_index = 0
            return
        var head_start = self.head_bucket_start.value()
        if at.nanos < head_start.nanos:
            return
        var elapsed = at.duration_since(head_start)
        if elapsed < BUCKET_NS:
            return
        var steps = elapsed // BUCKET_NS
        if steps >= BUCKETS:
            self.buckets = List[RateBucket]()
            for _ in range(BUCKETS):
                self.buckets.append(RateBucket())
            self.head_index = 0
            self.head_bucket_start = Optional[Instant](at)
            return
        for _ in range(steps):
            self.head_index = (self.head_index + 1) % BUCKETS
            self.buckets[self.head_index] = RateBucket()
        self.head_bucket_start = Optional[Instant](Instant(head_start.nanos + BUCKET_NS * steps))

    def sum_active_buckets(self, now: Instant, total_coverage: Int) -> Tuple[Int, Int, Int]:
        """Returns (drawn, unchanged, covered_span_ns) over the kept buckets."""
        if not self.head_bucket_start:
            return (0, 0, min(total_coverage, WINDOW_NS))
        var head_start = self.head_bucket_start.value()
        if now.nanos < head_start.nanos:
            var r = self.sum_recent(BUCKETS)
            return (r[0], r[1], min(total_coverage, WINDOW_NS))
        var since_head = now.duration_since(head_start)
        var expired = since_head // BUCKET_NS
        if expired >= BUCKETS:
            return (0, 0, min(total_coverage, WINDOW_NS))
        var keep = BUCKETS - expired
        var r = self.sum_recent(keep)
        var full_older = BUCKET_NS * (keep - 1)
        var covered = min(min(full_older + since_head, total_coverage), WINDOW_NS)
        return (r[0], r[1], covered)

    def sum_recent(self, keep: Int) -> Tuple[Int, Int]:
        var drawn = 0
        var unchanged = 0
        for offset in range(keep):
            var idx = (self.head_index + BUCKETS - offset) % BUCKETS
            drawn = _sat_u32(drawn, self.buckets[idx].drawn)
            unchanged = _sat_u32(unchanged, self.buckets[idx].unchanged)
        return (drawn, unchanged)
