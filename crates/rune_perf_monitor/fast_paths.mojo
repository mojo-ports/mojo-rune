# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/fast_paths.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-window interval aggregation and freeze pinning for the fast-path counters.

Deviations: u64/u32 fields are `Int`; Rust `Option` is `Optional`; the generic `Interval<T>` is
seven concrete structs (`RemountInterval`, ...) because Mojo 1.3 has no trait bound for
`is_monotonic_from`; `track`'s `continues` closure is the `is_monotonic_from` call written
inline; `unwrap_or_default()` is a default-constructed snapshot; the observer is a `Live` flag
plus `LiveState` and `frozen` (the Rust `ObserverState` enum). `Box<FastPathObserver>` is a
plain field (no heap indirection is needed in Mojo).
"""
from rune_core.pacing_time import saturating_add
from rune_present.fast_paths import (
    FrameFastPaths,
    PAINT_KEEP_MISS_REASON_COUNT,
    PacingFastPathSnapshot,
    PaintKeepFastPathSnapshot,
    PoseFastPathSnapshot,
    RemountBlockerCounts,
    RemountDelta,
    RemountFastPathSnapshot,
    SpatialFastPathSnapshot,
    UploadFastPathSnapshot,
    UploadRejectCounts,
)
from rune_present.gpu import DamageFastPathSnapshot, DamageWholeReasons
from rune_present.pose_telemetry import PoseTelemetry


struct RemountFastPathsReport(Copyable):
    """Observed interval aggregate for `LayoutBoundary` remount admission and seven blocker categories."""

    var observed_samples: Int
    var interval_resets: Int
    var bounded: Int
    var blockers: RemountBlockerCounts

    def __init__(out self):
        self.observed_samples = 0
        self.interval_resets = 0
        self.bounded = 0
        self.blockers = RemountBlockerCounts()


    def blocked(self) -> Int:
        return self.blockers.total()

    def classified(self) -> Int:
        return saturating_add(self.bounded, self.blockers.total())

    def bounded_rate(self) -> Optional[Float64]:
        var denom = self.classified()
        if denom > 0:
            return Optional[Float64](Float64(self.bounded) / Float64(denom))
        return Optional[Float64]()


struct UploadFastPathsReport(Copyable):
    """Observed interval aggregate for GPU instance-buffer diffing and verified prefix skipping."""

    var observed_samples: Int
    var interval_resets: Int
    var write_calls: Int
    var prefix_hits: Int
    var prefix_fallbacks: Int
    var no_candidate_calls: Int
    var patched_calls: Int
    var skipped_prefix_instances: Int
    var skipped_prefix_bytes: Int
    var scanned_instances: Int
    var scanned_bytes: Int
    var compared_instances: Int
    var proof_compared_instances: Int
    var uploaded_spans: Int
    var uploaded_instances: Int
    var uploaded_bytes: Int
    var reject_reasons: UploadRejectCounts

    def __init__(out self):
        self.observed_samples = 0
        self.interval_resets = 0
        self.write_calls = 0
        self.prefix_hits = 0
        self.prefix_fallbacks = 0
        self.no_candidate_calls = 0
        self.patched_calls = 0
        self.skipped_prefix_instances = 0
        self.skipped_prefix_bytes = 0
        self.scanned_instances = 0
        self.scanned_bytes = 0
        self.compared_instances = 0
        self.proof_compared_instances = 0
        self.uploaded_spans = 0
        self.uploaded_instances = 0
        self.uploaded_bytes = 0
        self.reject_reasons = UploadRejectCounts()


    def candidate_calls(self) -> Int:
        return saturating_add(self.prefix_hits, self.prefix_fallbacks)

    def other_calls(self) -> Int:
        return saturating_add(self.no_candidate_calls, self.patched_calls)

    def candidate_hit_rate(self) -> Optional[Float64]:
        var denom = self.candidate_calls()
        if denom > 0:
            return Optional[Float64](Float64(self.prefix_hits) / Float64(denom))
        return Optional[Float64]()

    def write_call_hit_rate(self) -> Optional[Float64]:
        if self.write_calls > 0:
            return Optional[Float64](Float64(self.prefix_hits) / Float64(self.write_calls))
        return Optional[Float64]()


struct DamageFastPathsReport(Copyable):
    """Observed interval aggregate for GPU partial-damage vs whole-frame fallback counters."""

    var observed_samples: Int
    var interval_resets: Int
    var partial_frames: Int
    var whole_frames: Int
    var damage_pct_sum: Int
    var whole_reasons: DamageWholeReasons

    def __init__(out self):
        self.observed_samples = 0
        self.interval_resets = 0
        self.partial_frames = 0
        self.whole_frames = 0
        self.damage_pct_sum = 0
        self.whole_reasons = DamageWholeReasons()


    def total_frames(self) -> Int:
        return saturating_add(self.partial_frames, self.whole_frames)

    def partial_rate(self) -> Optional[Float64]:
        var denom = self.total_frames()
        if denom > 0:
            return Optional[Float64](Float64(self.partial_frames) / Float64(denom))
        return Optional[Float64]()

    def mean_damage_pct(self) -> Optional[Float64]:
        var denom = self.total_frames()
        if denom > 0:
            return Optional[Float64](Float64(self.damage_pct_sum) / Float64(denom))
        return Optional[Float64]()


struct PaintKeepFastPathsReport(Copyable):
    """Observed interval aggregate for paint-keep reuse, build paths, and per-reason miss counters."""

    var observed_samples: Int
    var interval_resets: Int
    var frames_built: Int
    var double_build_frames: Int
    var retained_retry_frames: Int
    var idle_skipped_frames: Int
    var shape_spliced_frames: Int
    var hits: Int
    var unshifted_hits: Int
    var shifted_hits: Int
    var misses: Int
    var miss_reasons: List[Int]

    def __init__(out self):
        self.observed_samples = 0
        self.interval_resets = 0
        self.frames_built = 0
        self.double_build_frames = 0
        self.retained_retry_frames = 0
        self.idle_skipped_frames = 0
        self.shape_spliced_frames = 0
        self.hits = 0
        self.unshifted_hits = 0
        self.shifted_hits = 0
        self.misses = 0
        self.miss_reasons = _zeros_list(PAINT_KEEP_MISS_REASON_COUNT)


    def hit_rate(self) -> Optional[Float64]:
        var denom = saturating_add(self.hits, self.misses)
        if denom > 0:
            return Optional[Float64](Float64(self.hits) / Float64(denom))
        return Optional[Float64]()


struct PoseFastPathsReport(Copyable):
    """Observed interval aggregate for GPU pose-only retained scroll admission and rejection counters."""

    var observed_samples: Int
    var interval_resets: Int
    var telemetry: PoseTelemetry

    def __init__(out self):
        self.observed_samples = 0
        self.interval_resets = 0
        self.telemetry = PoseTelemetry()


    def admission_rate(self) -> Optional[Float64]:
        var denom = saturating_add(self.telemetry.pose_only_frames, self.telemetry.rejected_total)
        if denom > 0:
            return Optional[Float64](Float64(self.telemetry.pose_only_frames) / Float64(denom))
        return Optional[Float64]()


struct PacingFastPathsReport(Copyable):
    """Observed interval aggregate for display-link pacing, acquire misses, scanout, and oversleeps."""

    var observed_samples: Int
    var interval_resets: Int
    var hw_period_us: Int
    var effective_period_us: Int
    var admitted_tick: Int
    var admitted_rested: Int
    var admitted_urgent: Int
    var admitted_slot_retry: Int
    var quiet_unclaimed: Int
    var display_link_skips_stale: Int
    var display_link_skips_submit_gap: Int
    var display_link_skips_target_gap: Int
    var display_link_skips_drain: Int
    var acquire_misses_timeout: Int
    var acquire_misses_slot_busy: Int
    var acquire_misses_drawable_nil: Int
    var acquire_misses_surface: Int
    var scanout_on_time: Int
    var scanout_late: Int
    var scanout_dropped: Int
    var timer_oversleeps_minor: Int
    var timer_oversleeps_major: Int
    var transactional_presents: Int
    var watchdog_rebuilds: Int
    var ca_target_phase_shifts: Int
    var last_tick_age_us: Int
    var last_raw_lead_us: Int
    var last_tick_interval_us: Int
    var drain_floor_us: Int
    var drain_plateau_us: Int
    var drain_last_pre_skip_lag_us: Int
    var drain_last_post_skip_lag_us: Int
    var drain_probes_improved: Int
    var drain_probes_unchanged: Int
    var drain_probes_inconclusive: Int
    var drain_floor_latches: Int

    def __init__(out self):
        self.observed_samples = 0
        self.interval_resets = 0
        self.hw_period_us = 0
        self.effective_period_us = 0
        self.admitted_tick = 0
        self.admitted_rested = 0
        self.admitted_urgent = 0
        self.admitted_slot_retry = 0
        self.quiet_unclaimed = 0
        self.display_link_skips_stale = 0
        self.display_link_skips_submit_gap = 0
        self.display_link_skips_target_gap = 0
        self.display_link_skips_drain = 0
        self.acquire_misses_timeout = 0
        self.acquire_misses_slot_busy = 0
        self.acquire_misses_drawable_nil = 0
        self.acquire_misses_surface = 0
        self.scanout_on_time = 0
        self.scanout_late = 0
        self.scanout_dropped = 0
        self.timer_oversleeps_minor = 0
        self.timer_oversleeps_major = 0
        self.transactional_presents = 0
        self.watchdog_rebuilds = 0
        self.ca_target_phase_shifts = 0
        self.last_tick_age_us = 0
        self.last_raw_lead_us = 0
        self.last_tick_interval_us = 0
        self.drain_floor_us = 0
        self.drain_plateau_us = 0
        self.drain_last_pre_skip_lag_us = 0
        self.drain_last_post_skip_lag_us = 0
        self.drain_probes_improved = 0
        self.drain_probes_unchanged = 0
        self.drain_probes_inconclusive = 0
        self.drain_floor_latches = 0


struct SpatialFastPathsReport(Copyable):
    """Observed interval aggregate for GPU spatial-node uploads and persistent chunk-arena hits/misses."""

    var observed_samples: Int
    var interval_resets: Int
    var spatial_nodes_active: Int
    var spatial_upload_bytes: Int
    var chunk_hits: Int
    var chunk_misses: Int

    def __init__(out self):
        self.observed_samples = 0
        self.interval_resets = 0
        self.spatial_nodes_active = 0
        self.spatial_upload_bytes = 0
        self.chunk_hits = 0
        self.chunk_misses = 0


struct FastPathsReport(Copyable):
    """Optional per-window cumulative fast-path and blocker interval aggregate (`"fastPaths"`)."""

    var remount: RemountFastPathsReport
    var upload: Optional[UploadFastPathsReport]
    var damage: Optional[DamageFastPathsReport]
    var paint_keep: Optional[PaintKeepFastPathsReport]
    var pose_scroll: Optional[PoseFastPathsReport]
    var pacing: Optional[PacingFastPathsReport]
    var spatial: Optional[SpatialFastPathsReport]

    def __init__(out self):
        self.remount = RemountFastPathsReport()
        self.upload = Optional[UploadFastPathsReport]()
        self.damage = Optional[DamageFastPathsReport]()
        self.paint_keep = Optional[PaintKeepFastPathsReport]()
        self.pose_scroll = Optional[PoseFastPathsReport]()
        self.pacing = Optional[PacingFastPathsReport]()
        self.spatial = Optional[SpatialFastPathsReport]()


def _zeros_list(n: Int) -> List[Int]:
    var v = List[Int]()
    for _ in range(n):
        v.append(0)
    return v^


struct RemountInterval(Copyable):
    """Baseline and latest cumulative snapshots of one unbroken counter interval."""

    var baseline: RemountFastPathSnapshot
    var latest: RemountFastPathSnapshot
    var samples: Int

    def __init__(out self, snap: RemountFastPathSnapshot):
        self.baseline = snap.copy()
        self.latest = snap.copy()
        self.samples = 1


struct UploadInterval(Copyable):
    """Baseline and latest cumulative snapshots of one unbroken counter interval."""

    var baseline: UploadFastPathSnapshot
    var latest: UploadFastPathSnapshot
    var samples: Int

    def __init__(out self, snap: UploadFastPathSnapshot):
        self.baseline = snap.copy()
        self.latest = snap.copy()
        self.samples = 1


struct DamageInterval(Copyable):
    """Baseline and latest cumulative snapshots of one unbroken counter interval."""

    var baseline: DamageFastPathSnapshot
    var latest: DamageFastPathSnapshot
    var samples: Int

    def __init__(out self, snap: DamageFastPathSnapshot):
        self.baseline = snap.copy()
        self.latest = snap.copy()
        self.samples = 1


struct PaintKeepInterval(Copyable):
    """Baseline and latest cumulative snapshots of one unbroken counter interval."""

    var baseline: PaintKeepFastPathSnapshot
    var latest: PaintKeepFastPathSnapshot
    var samples: Int

    def __init__(out self, snap: PaintKeepFastPathSnapshot):
        self.baseline = snap.copy()
        self.latest = snap.copy()
        self.samples = 1


struct PoseInterval(Copyable):
    """Baseline and latest cumulative snapshots of one unbroken counter interval."""

    var baseline: PoseFastPathSnapshot
    var latest: PoseFastPathSnapshot
    var samples: Int

    def __init__(out self, snap: PoseFastPathSnapshot):
        self.baseline = snap.copy()
        self.latest = snap.copy()
        self.samples = 1


struct PacingInterval(Copyable):
    """Baseline and latest cumulative snapshots of one unbroken counter interval."""

    var baseline: PacingFastPathSnapshot
    var latest: PacingFastPathSnapshot
    var samples: Int

    def __init__(out self, snap: PacingFastPathSnapshot):
        self.baseline = snap.copy()
        self.latest = snap.copy()
        self.samples = 1


struct SpatialInterval(Copyable):
    """Baseline and latest cumulative snapshots of one unbroken counter interval."""

    var baseline: SpatialFastPathSnapshot
    var latest: SpatialFastPathSnapshot
    var samples: Int

    def __init__(out self, snap: SpatialFastPathSnapshot):
        self.baseline = snap.copy()
        self.latest = snap.copy()
        self.samples = 1


def _delta_or_default_remount(latest: RemountFastPathSnapshot, baseline: RemountFastPathSnapshot) -> RemountDelta:
    var dopt = latest.checked_delta_since(baseline)
    if dopt:
        return dopt.value().copy()
    return RemountDelta(0, RemountBlockerCounts())


def _project_remount(iv: RemountInterval, interval_resets: Int) -> RemountFastPathsReport:
    var r = RemountFastPathsReport()
    var d = _delta_or_default_remount(iv.latest, iv.baseline)
    r.observed_samples = iv.samples
    r.interval_resets = interval_resets
    r.bounded = d.bounded
    r.blockers = d.blockers
    return r^


def _project_upload(iv: UploadInterval, interval_resets: Int) -> UploadFastPathsReport:
    var r = UploadFastPathsReport()
    var d = UploadFastPathSnapshot()
    var dopt = iv.latest.checked_delta_since(iv.baseline)
    if dopt:
        d = dopt.value().copy()
    r.observed_samples = iv.samples
    r.interval_resets = interval_resets
    r.write_calls = d.write_calls
    r.prefix_hits = d.prefix_hits
    r.prefix_fallbacks = d.prefix_fallbacks
    r.no_candidate_calls = d.no_candidate_calls()
    r.patched_calls = d.patched_calls
    r.skipped_prefix_instances = d.skipped_prefix_instances
    r.skipped_prefix_bytes = d.skipped_prefix_bytes
    r.scanned_instances = d.scanned_instances
    r.scanned_bytes = d.scanned_bytes
    r.compared_instances = d.compared_instances
    r.proof_compared_instances = d.proof_compared_instances
    r.uploaded_spans = d.uploaded_spans
    r.uploaded_instances = d.uploaded_instances
    r.uploaded_bytes = d.uploaded_bytes
    r.reject_reasons = d.reject_reasons
    return r^


def _project_damage(iv: DamageInterval, interval_resets: Int) -> DamageFastPathsReport:
    var r = DamageFastPathsReport()
    var d = DamageFastPathSnapshot()
    var dopt = iv.latest.checked_delta_since(iv.baseline)
    if dopt:
        d = dopt.value().copy()
    r.observed_samples = iv.samples
    r.interval_resets = interval_resets
    r.partial_frames = d.partial_frames
    r.whole_frames = d.whole_frames
    r.damage_pct_sum = d.damage_pct_sum
    r.whole_reasons = d.whole_reasons
    return r^


def _project_paintkeep(iv: PaintKeepInterval, interval_resets: Int) -> PaintKeepFastPathsReport:
    var r = PaintKeepFastPathsReport()
    var d = PaintKeepFastPathSnapshot()
    var dopt = iv.latest.checked_delta_since(iv.baseline)
    if dopt:
        d = dopt.value().copy()
    r.observed_samples = iv.samples
    r.interval_resets = interval_resets
    r.frames_built = d.frames_built
    r.double_build_frames = d.double_build_frames
    r.retained_retry_frames = d.retained_retry_frames
    r.idle_skipped_frames = d.idle_skipped_frames
    r.shape_spliced_frames = d.shape_spliced_frames
    r.hits = d.hits
    r.unshifted_hits = d.unshifted_hits
    r.shifted_hits = d.shifted_hits
    r.misses = d.misses
    r.miss_reasons = d.miss_reasons.copy()
    return r^


def _project_pose(iv: PoseInterval, interval_resets: Int) -> PoseFastPathsReport:
    var r = PoseFastPathsReport()
    var d = PoseFastPathSnapshot()
    var dopt = iv.latest.checked_delta_since(iv.baseline)
    if dopt:
        d = dopt.value().copy()
    r.observed_samples = iv.samples
    r.interval_resets = interval_resets
    r.telemetry = d.telemetry.copy()
    return r^


def _project_pacing(iv: PacingInterval, interval_resets: Int) -> PacingFastPathsReport:
    var r = PacingFastPathsReport()
    var d = PacingFastPathSnapshot()
    var dopt = iv.latest.checked_delta_since(iv.baseline)
    if dopt:
        d = dopt.value().copy()
    r.observed_samples = iv.samples
    r.interval_resets = interval_resets
    r.hw_period_us = d.hw_period_us
    r.effective_period_us = d.effective_period_us
    r.admitted_tick = d.admitted_tick
    r.admitted_rested = d.admitted_rested
    r.admitted_urgent = d.admitted_urgent
    r.admitted_slot_retry = d.admitted_slot_retry
    r.quiet_unclaimed = d.quiet_unclaimed
    r.display_link_skips_stale = d.display_link_skips_stale
    r.display_link_skips_submit_gap = d.display_link_skips_submit_gap
    r.display_link_skips_target_gap = d.display_link_skips_target_gap
    r.display_link_skips_drain = d.display_link_skips_drain
    r.acquire_misses_timeout = d.acquire_misses_timeout
    r.acquire_misses_slot_busy = d.acquire_misses_slot_busy
    r.acquire_misses_drawable_nil = d.acquire_misses_drawable_nil
    r.acquire_misses_surface = d.acquire_misses_surface
    r.scanout_on_time = d.scanout_on_time
    r.scanout_late = d.scanout_late
    r.scanout_dropped = d.scanout_dropped
    r.timer_oversleeps_minor = d.timer_oversleeps_minor
    r.timer_oversleeps_major = d.timer_oversleeps_major
    r.transactional_presents = d.transactional_presents
    r.watchdog_rebuilds = d.watchdog_rebuilds
    r.ca_target_phase_shifts = d.ca_target_phase_shifts
    r.last_tick_age_us = d.last_tick_age_us
    r.last_raw_lead_us = d.last_raw_lead_us
    r.last_tick_interval_us = d.last_tick_interval_us
    r.drain_floor_us = d.drain_floor_us
    r.drain_plateau_us = d.drain_plateau_us
    r.drain_last_pre_skip_lag_us = d.drain_last_pre_skip_lag_us
    r.drain_last_post_skip_lag_us = d.drain_last_post_skip_lag_us
    r.drain_probes_improved = d.drain_probes_improved
    r.drain_probes_unchanged = d.drain_probes_unchanged
    r.drain_probes_inconclusive = d.drain_probes_inconclusive
    r.drain_floor_latches = d.drain_floor_latches
    return r^


def _project_spatial(iv: SpatialInterval, interval_resets: Int) -> SpatialFastPathsReport:
    var r = SpatialFastPathsReport()
    var d = SpatialFastPathSnapshot()
    var dopt = iv.latest.checked_delta_since(iv.baseline)
    if dopt:
        d = dopt.value().copy()
    r.observed_samples = iv.samples
    r.interval_resets = interval_resets
    r.spatial_nodes_active = d.spatial_nodes_active
    r.spatial_upload_bytes = d.spatial_upload_bytes
    r.chunk_hits = d.chunk_hits
    r.chunk_misses = d.chunk_misses
    return r^


def _track_remount(
    slot: Optional[RemountInterval], snap: Optional[RemountFastPathSnapshot], restart: Bool, resets: Int
) -> Tuple[Optional[RemountInterval], Int]:
    """`Interval::track`: returns the new slot and the new reset count."""
    if not snap:
        if restart:
            var r = resets
            if slot:
                r += 1
            return (Optional[RemountInterval](), r)
        return (slot.copy(), resets)
    var s = snap.value()
    if not restart and slot:
        var cur = slot.value().copy()
        if s.is_monotonic_from(cur.latest):
            cur.latest = s.copy()
            cur.samples = saturating_add(cur.samples, 1)
            return (Optional[RemountInterval](cur), resets)
    var r = resets
    if slot:
        r += 1
    return (Optional[RemountInterval](RemountInterval(s)), r)


def _track_upload(
    slot: Optional[UploadInterval], snap: Optional[UploadFastPathSnapshot], restart: Bool, resets: Int
) -> Tuple[Optional[UploadInterval], Int]:
    """`Interval::track`: returns the new slot and the new reset count."""
    if not snap:
        if restart:
            var r = resets
            if slot:
                r += 1
            return (Optional[UploadInterval](), r)
        return (slot.copy(), resets)
    var s = snap.value()
    if not restart and slot:
        var cur = slot.value().copy()
        if s.is_monotonic_from(cur.latest):
            cur.latest = s.copy()
            cur.samples = saturating_add(cur.samples, 1)
            return (Optional[UploadInterval](cur), resets)
    var r = resets
    if slot:
        r += 1
    return (Optional[UploadInterval](UploadInterval(s)), r)


def _track_damage(
    slot: Optional[DamageInterval], snap: Optional[DamageFastPathSnapshot], restart: Bool, resets: Int
) -> Tuple[Optional[DamageInterval], Int]:
    """`Interval::track`: returns the new slot and the new reset count."""
    if not snap:
        if restart:
            var r = resets
            if slot:
                r += 1
            return (Optional[DamageInterval](), r)
        return (slot.copy(), resets)
    var s = snap.value()
    if not restart and slot:
        var cur = slot.value().copy()
        if s.is_monotonic_from(cur.latest):
            cur.latest = s.copy()
            cur.samples = saturating_add(cur.samples, 1)
            return (Optional[DamageInterval](cur), resets)
    var r = resets
    if slot:
        r += 1
    return (Optional[DamageInterval](DamageInterval(s)), r)


def _track_paintkeep(
    slot: Optional[PaintKeepInterval], snap: Optional[PaintKeepFastPathSnapshot], restart: Bool, resets: Int
) -> Tuple[Optional[PaintKeepInterval], Int]:
    """`Interval::track`: returns the new slot and the new reset count."""
    if not snap:
        if restart:
            var r = resets
            if slot:
                r += 1
            return (Optional[PaintKeepInterval](), r)
        return (slot.copy(), resets)
    var s = snap.value()
    if not restart and slot:
        var cur = slot.value().copy()
        if s.is_monotonic_from(cur.latest):
            cur.latest = s.copy()
            cur.samples = saturating_add(cur.samples, 1)
            return (Optional[PaintKeepInterval](cur), resets)
    var r = resets
    if slot:
        r += 1
    return (Optional[PaintKeepInterval](PaintKeepInterval(s)), r)


def _track_pose(
    slot: Optional[PoseInterval], snap: Optional[PoseFastPathSnapshot], restart: Bool, resets: Int
) -> Tuple[Optional[PoseInterval], Int]:
    """`Interval::track`: returns the new slot and the new reset count."""
    if not snap:
        if restart:
            var r = resets
            if slot:
                r += 1
            return (Optional[PoseInterval](), r)
        return (slot.copy(), resets)
    var s = snap.value()
    if not restart and slot:
        var cur = slot.value().copy()
        if s.is_monotonic_from(cur.latest):
            cur.latest = s.copy()
            cur.samples = saturating_add(cur.samples, 1)
            return (Optional[PoseInterval](cur), resets)
    var r = resets
    if slot:
        r += 1
    return (Optional[PoseInterval](PoseInterval(s)), r)


def _track_pacing(
    slot: Optional[PacingInterval], snap: Optional[PacingFastPathSnapshot], restart: Bool, resets: Int
) -> Tuple[Optional[PacingInterval], Int]:
    """`Interval::track`: returns the new slot and the new reset count."""
    if not snap:
        if restart:
            var r = resets
            if slot:
                r += 1
            return (Optional[PacingInterval](), r)
        return (slot.copy(), resets)
    var s = snap.value()
    if not restart and slot:
        var cur = slot.value().copy()
        if s.is_monotonic_from(cur.latest):
            cur.latest = s.copy()
            cur.samples = saturating_add(cur.samples, 1)
            return (Optional[PacingInterval](cur), resets)
    var r = resets
    if slot:
        r += 1
    return (Optional[PacingInterval](PacingInterval(s)), r)


def _track_spatial(
    slot: Optional[SpatialInterval], snap: Optional[SpatialFastPathSnapshot], restart: Bool, resets: Int
) -> Tuple[Optional[SpatialInterval], Int]:
    """`Interval::track`: returns the new slot and the new reset count."""
    if not snap:
        if restart:
            var r = resets
            if slot:
                r += 1
            return (Optional[SpatialInterval](), r)
        return (slot.copy(), resets)
    var s = snap.value()
    if not restart and slot:
        var cur = slot.value().copy()
        if s.is_monotonic_from(cur.latest):
            cur.latest = s.copy()
            cur.samples = saturating_add(cur.samples, 1)
            return (Optional[SpatialInterval](cur), resets)
    var r = resets
    if slot:
        r += 1
    return (Optional[SpatialInterval](SpatialInterval(s)), r)


struct LiveState(Copyable):
    """Live intervals plus the restart counts that survive each interval reset."""

    var gate_epoch: Optional[Int]
    var remount: Optional[RemountInterval]
    var upload: Optional[UploadInterval]
    var damage: Optional[DamageInterval]
    var paint_keep: Optional[PaintKeepInterval]
    var pose_scroll: Optional[PoseInterval]
    var pacing: Optional[PacingInterval]
    var spatial: Optional[SpatialInterval]
    var remount_resets: Int
    var upload_resets: Int
    var damage_resets: Int
    var paint_keep_resets: Int
    var pose_scroll_resets: Int
    var pacing_resets: Int
    var spatial_resets: Int

    def __init__(out self):
        self.gate_epoch = Optional[Int]()
        self.remount = Optional[RemountInterval]()
        self.upload = Optional[UploadInterval]()
        self.damage = Optional[DamageInterval]()
        self.paint_keep = Optional[PaintKeepInterval]()
        self.pose_scroll = Optional[PoseInterval]()
        self.pacing = Optional[PacingInterval]()
        self.spatial = Optional[SpatialInterval]()
        self.remount_resets = 0
        self.upload_resets = 0
        self.damage_resets = 0
        self.paint_keep_resets = 0
        self.pose_scroll_resets = 0
        self.pacing_resets = 0
        self.spatial_resets = 0


struct FastPathObserver(Copyable):
    """Per-window observer: `is_live` selects `ObserverState::Live` (with `live`) or `Frozen`
    (with `frozen`, which may be empty)."""

    var is_live: Bool
    var live: LiveState
    var frozen: Optional[FastPathsReport]

    def __init__(out self):
        self.is_live = True
        self.live = LiveState()
        self.frozen = Optional[FastPathsReport]()

    def observe(mut self, sample: FrameFastPaths):
        if not self.is_live:
            return
        var prev_epoch = self.live.gate_epoch
        self.live.gate_epoch = Optional[Int](sample.gate_epoch)
        var gate_gap = False
        if prev_epoch:
            gate_gap = prev_epoch.value() != sample.gate_epoch
        var producer = sample.remount.producer_id
        var restart = gate_gap
        if self.live.remount:
            if self.live.remount.value().latest.producer_id != producer:
                restart = True

        var rem = _track_remount(self.live.remount.copy(), Optional[RemountFastPathSnapshot](sample.remount.copy()), restart, self.live.remount_resets)
        self.live.remount = rem[0]
        self.live.remount_resets = rem[1]
        var up = _track_upload(self.live.upload.copy(), sample.upload.copy(), restart, self.live.upload_resets)
        self.live.upload = up[0]
        self.live.upload_resets = up[1]
        var dm = _track_damage(self.live.damage.copy(), sample.damage.copy(), restart, self.live.damage_resets)
        self.live.damage = dm[0]
        self.live.damage_resets = dm[1]
        var pk = _track_paintkeep(self.live.paint_keep.copy(), sample.paint_keep.copy(), restart, self.live.paint_keep_resets)
        self.live.paint_keep = pk[0]
        self.live.paint_keep_resets = pk[1]
        var pose = _track_pose(self.live.pose_scroll.copy(), sample.pose.copy(), restart, self.live.pose_scroll_resets)
        self.live.pose_scroll = pose[0]
        self.live.pose_scroll_resets = pose[1]
        var pc = _track_pacing(self.live.pacing.copy(), sample.pacing.copy(), restart, self.live.pacing_resets)
        self.live.pacing = pc[0]
        self.live.pacing_resets = pc[1]
        var sp = _track_spatial(self.live.spatial.copy(), sample.spatial.copy(), restart, self.live.spatial_resets)
        self.live.spatial = sp[0]
        self.live.spatial_resets = sp[1]

    def freeze(mut self):
        if self.is_live:
            self.frozen = self.live_report()
            self.is_live = False

    def reset_live(mut self):
        self.is_live = True
        self.live = LiveState()
        self.frozen = Optional[FastPathsReport]()

    def live_report(self) -> Optional[FastPathsReport]:
        if not self.is_live or not self.live.remount:
            return Optional[FastPathsReport]()
        var rep = FastPathsReport()
        rep.remount = _project_remount(self.live.remount.value(), self.live.remount_resets)
        if self.live.upload:
            rep.upload = Optional[UploadFastPathsReport](_project_upload(self.live.upload.value(), self.live.upload_resets))
        if self.live.damage:
            rep.damage = Optional[DamageFastPathsReport](_project_damage(self.live.damage.value(), self.live.damage_resets))
        if self.live.paint_keep:
            rep.paint_keep = Optional[PaintKeepFastPathsReport](_project_paintkeep(self.live.paint_keep.value(), self.live.paint_keep_resets))
        if self.live.pose_scroll:
            rep.pose_scroll = Optional[PoseFastPathsReport](_project_pose(self.live.pose_scroll.value(), self.live.pose_scroll_resets))
        if self.live.pacing:
            rep.pacing = Optional[PacingFastPathsReport](_project_pacing(self.live.pacing.value(), self.live.pacing_resets))
        if self.live.spatial:
            rep.spatial = Optional[SpatialFastPathsReport](_project_spatial(self.live.spatial.value(), self.live.spatial_resets))
        return Optional[FastPathsReport](rep^)

    def frozen_report(self) -> Optional[FastPathsReport]:
        if not self.is_live:
            return self.frozen.copy()
        return Optional[FastPathsReport]()
