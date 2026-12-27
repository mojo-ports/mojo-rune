# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/fast_paths.rs and fast_paths/diagnostics.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fast-path counter snapshots (remount, upload, damage, paint-keep, pose, pacing, spatial).

Generated mechanically from the Rust field lists, then checked by tests and the golden diff.
Deviations: u64/u32/i32 fields are `Int` (u64 adds saturate at Int.max; subtraction is only done after the
monotonic check, as in Rust); fixed arrays are `List[Int]`; `Option<&T>` accessors return copies;
`Option<(u64, RemountBlockerCounts)>` is `Optional[RemountDelta]`.
"""
from rune_core.pacing_time import saturating_add
from rune_present.gpu import DamageFastPathSnapshot
from rune_present.pose_telemetry import PoseTelemetry


def _sat(a: Int, b: Int) -> Int:
    return saturating_add(a, b)


def _zeros(n: Int) -> List[Int]:
    var v = List[Int]()
    for _ in range(n):
        v.append(0)
    return v^


@fieldwise_init
struct CrossBoundaryCounts(Copyable, ImplicitlyCopyable, Equatable):
    var layout_read: Int
    var scrollport_state: Int
    var exterior_hazard: Int
    var interior_hazard: Int
    var ancestor_hazard: Int
    var overlay_portal: Int
    var shadow_check: Int

    def __init__(out self):
        self.layout_read = 0
        self.scrollport_state = 0
        self.exterior_hazard = 0
        self.interior_hazard = 0
        self.ancestor_hazard = 0
        self.overlay_portal = 0
        self.shadow_check = 0

    def __eq__(self, o: CrossBoundaryCounts) -> Bool:
        return (self.layout_read == o.layout_read and self.scrollport_state == o.scrollport_state and self.exterior_hazard == o.exterior_hazard and self.interior_hazard == o.interior_hazard and self.ancestor_hazard == o.ancestor_hazard and self.overlay_portal == o.overlay_portal and self.shadow_check == o.shadow_check)

    def is_monotonic_from(self, prev: CrossBoundaryCounts) -> Bool:
        return (self.layout_read >= prev.layout_read
            and self.scrollport_state >= prev.scrollport_state
            and self.exterior_hazard >= prev.exterior_hazard
            and self.interior_hazard >= prev.interior_hazard
            and self.ancestor_hazard >= prev.ancestor_hazard
            and self.overlay_portal >= prev.overlay_portal
            and self.shadow_check >= prev.shadow_check)

    def delta_from(self, b: CrossBoundaryCounts) -> CrossBoundaryCounts:
        var d = CrossBoundaryCounts()
        d.layout_read = self.layout_read - b.layout_read
        d.scrollport_state = self.scrollport_state - b.scrollport_state
        d.exterior_hazard = self.exterior_hazard - b.exterior_hazard
        d.interior_hazard = self.interior_hazard - b.interior_hazard
        d.ancestor_hazard = self.ancestor_hazard - b.ancestor_hazard
        d.overlay_portal = self.overlay_portal - b.overlay_portal
        d.shadow_check = self.shadow_check - b.shadow_check
        return d

@fieldwise_init
struct RemountBlockerCounts(Copyable, ImplicitlyCopyable, Equatable):
    var multi_or_items: Int
    var sizing_or_epoch: Int
    var scrollport: Int
    var boundary_style: Int
    var interior_hazard: Int
    var cross_boundary: Int
    var post_check: Int
    var cross_boundary_reasons: CrossBoundaryCounts

    def __init__(out self):
        self.multi_or_items = 0
        self.sizing_or_epoch = 0
        self.scrollport = 0
        self.boundary_style = 0
        self.interior_hazard = 0
        self.cross_boundary = 0
        self.post_check = 0
        self.cross_boundary_reasons = CrossBoundaryCounts()

    def __eq__(self, o: RemountBlockerCounts) -> Bool:
        return (self.multi_or_items == o.multi_or_items and self.sizing_or_epoch == o.sizing_or_epoch and self.scrollport == o.scrollport and self.boundary_style == o.boundary_style and self.interior_hazard == o.interior_hazard and self.cross_boundary == o.cross_boundary and self.post_check == o.post_check and self.cross_boundary_reasons == o.cross_boundary_reasons)

    def total(self) -> Int:
        var t = 0
        t = _sat(t, self.multi_or_items)
        t = _sat(t, self.sizing_or_epoch)
        t = _sat(t, self.scrollport)
        t = _sat(t, self.boundary_style)
        t = _sat(t, self.interior_hazard)
        t = _sat(t, self.cross_boundary)
        t = _sat(t, self.post_check)
        return t

    def is_monotonic_from(self, prev: RemountBlockerCounts) -> Bool:
        return (self.multi_or_items >= prev.multi_or_items
            and self.sizing_or_epoch >= prev.sizing_or_epoch
            and self.scrollport >= prev.scrollport
            and self.boundary_style >= prev.boundary_style
            and self.interior_hazard >= prev.interior_hazard
            and self.cross_boundary >= prev.cross_boundary
            and self.post_check >= prev.post_check
            and self.cross_boundary_reasons.is_monotonic_from(prev.cross_boundary_reasons))

    def checked_delta_since(self, b: RemountBlockerCounts) -> Optional[RemountBlockerCounts]:
        if not self.is_monotonic_from(b):
            return Optional[RemountBlockerCounts]()
        var d = RemountBlockerCounts()
        d.multi_or_items = self.multi_or_items - b.multi_or_items
        d.sizing_or_epoch = self.sizing_or_epoch - b.sizing_or_epoch
        d.scrollport = self.scrollport - b.scrollport
        d.boundary_style = self.boundary_style - b.boundary_style
        d.interior_hazard = self.interior_hazard - b.interior_hazard
        d.cross_boundary = self.cross_boundary - b.cross_boundary
        d.post_check = self.post_check - b.post_check
        d.cross_boundary_reasons = self.cross_boundary_reasons.delta_from(b.cross_boundary_reasons)
        return Optional[RemountBlockerCounts](d)

@fieldwise_init
struct RemountDelta(Copyable, ImplicitlyCopyable):
    var bounded: Int
    var blockers: RemountBlockerCounts

@fieldwise_init
struct RemountFastPathSnapshot(Copyable, ImplicitlyCopyable, Equatable):
    var producer_id: Int
    var bounded: Int
    var blockers: RemountBlockerCounts

    def __init__(out self):
        self.producer_id = 0
        self.bounded = 0
        self.blockers = RemountBlockerCounts()

    def __eq__(self, o: RemountFastPathSnapshot) -> Bool:
        return (self.producer_id == o.producer_id and self.bounded == o.bounded and self.blockers == o.blockers)

    def blocked_total(self) -> Int:
        return self.blockers.total()

    def classified_total(self) -> Int:
        return _sat(self.bounded, self.blockers.total())

    def is_monotonic_from(self, prev: RemountFastPathSnapshot) -> Bool:
        return (
            self.producer_id == prev.producer_id and self.bounded >= prev.bounded
            and self.blockers.is_monotonic_from(prev.blockers)
        )

    def checked_delta_since(self, b: RemountFastPathSnapshot) -> Optional[RemountDelta]:
        if self.producer_id != b.producer_id or self.bounded < b.bounded:
            return Optional[RemountDelta]()
        var bl = self.blockers.checked_delta_since(b.blockers)
        if not bl:
            return Optional[RemountDelta]()
        return Optional[RemountDelta](RemountDelta(self.bounded - b.bounded, bl.value()))

@fieldwise_init
struct UploadRejectCounts(Copyable, ImplicitlyCopyable, Equatable):
    var no_shadow_baseline: Int
    var stream_or_paint_mismatch: Int
    var device_or_buffer_changed: Int
    var atlas_epoch_changed: Int
    var image_epoch_changed: Int
    var surface_or_env_changed: Int
    var layer_or_effect_active: Int
    var guard_mismatch: Int

    def __init__(out self):
        self.no_shadow_baseline = 0
        self.stream_or_paint_mismatch = 0
        self.device_or_buffer_changed = 0
        self.atlas_epoch_changed = 0
        self.image_epoch_changed = 0
        self.surface_or_env_changed = 0
        self.layer_or_effect_active = 0
        self.guard_mismatch = 0

    def __eq__(self, o: UploadRejectCounts) -> Bool:
        return (self.no_shadow_baseline == o.no_shadow_baseline and self.stream_or_paint_mismatch == o.stream_or_paint_mismatch and self.device_or_buffer_changed == o.device_or_buffer_changed and self.atlas_epoch_changed == o.atlas_epoch_changed and self.image_epoch_changed == o.image_epoch_changed and self.surface_or_env_changed == o.surface_or_env_changed and self.layer_or_effect_active == o.layer_or_effect_active and self.guard_mismatch == o.guard_mismatch)

    def total(self) -> Int:
        var t = 0
        t = _sat(t, self.no_shadow_baseline)
        t = _sat(t, self.stream_or_paint_mismatch)
        t = _sat(t, self.device_or_buffer_changed)
        t = _sat(t, self.atlas_epoch_changed)
        t = _sat(t, self.image_epoch_changed)
        t = _sat(t, self.surface_or_env_changed)
        t = _sat(t, self.layer_or_effect_active)
        t = _sat(t, self.guard_mismatch)
        return t

    def is_monotonic_from(self, prev: UploadRejectCounts) -> Bool:
        return (self.no_shadow_baseline >= prev.no_shadow_baseline
            and self.stream_or_paint_mismatch >= prev.stream_or_paint_mismatch
            and self.device_or_buffer_changed >= prev.device_or_buffer_changed
            and self.atlas_epoch_changed >= prev.atlas_epoch_changed
            and self.image_epoch_changed >= prev.image_epoch_changed
            and self.surface_or_env_changed >= prev.surface_or_env_changed
            and self.layer_or_effect_active >= prev.layer_or_effect_active
            and self.guard_mismatch >= prev.guard_mismatch)

    def checked_delta_since(self, b: UploadRejectCounts) -> Optional[UploadRejectCounts]:
        if not self.is_monotonic_from(b):
            return Optional[UploadRejectCounts]()
        var d = UploadRejectCounts()
        d.no_shadow_baseline = self.no_shadow_baseline - b.no_shadow_baseline
        d.stream_or_paint_mismatch = self.stream_or_paint_mismatch - b.stream_or_paint_mismatch
        d.device_or_buffer_changed = self.device_or_buffer_changed - b.device_or_buffer_changed
        d.atlas_epoch_changed = self.atlas_epoch_changed - b.atlas_epoch_changed
        d.image_epoch_changed = self.image_epoch_changed - b.image_epoch_changed
        d.surface_or_env_changed = self.surface_or_env_changed - b.surface_or_env_changed
        d.layer_or_effect_active = self.layer_or_effect_active - b.layer_or_effect_active
        d.guard_mismatch = self.guard_mismatch - b.guard_mismatch
        return Optional[UploadRejectCounts](d)

@fieldwise_init
struct UploadFastPathSnapshot(Copyable, ImplicitlyCopyable, Equatable):
    var device_epoch: Int
    var stats_epoch: Int
    var write_calls: Int
    var patched_calls: Int
    var prefix_hits: Int
    var prefix_fallbacks: Int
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
        self.device_epoch = 0
        self.stats_epoch = 0
        self.write_calls = 0
        self.patched_calls = 0
        self.prefix_hits = 0
        self.prefix_fallbacks = 0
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

    def __eq__(self, o: UploadFastPathSnapshot) -> Bool:
        return (self.device_epoch == o.device_epoch and self.stats_epoch == o.stats_epoch and self.write_calls == o.write_calls and self.patched_calls == o.patched_calls and self.prefix_hits == o.prefix_hits and self.prefix_fallbacks == o.prefix_fallbacks and self.skipped_prefix_instances == o.skipped_prefix_instances and self.skipped_prefix_bytes == o.skipped_prefix_bytes and self.scanned_instances == o.scanned_instances and self.scanned_bytes == o.scanned_bytes and self.compared_instances == o.compared_instances and self.proof_compared_instances == o.proof_compared_instances and self.uploaded_spans == o.uploaded_spans and self.uploaded_instances == o.uploaded_instances and self.uploaded_bytes == o.uploaded_bytes and self.reject_reasons == o.reject_reasons)

    def with_producer(self, device_epoch: Int, stats_epoch: Int) -> UploadFastPathSnapshot:
        var s = self
        s.device_epoch = device_epoch
        s.stats_epoch = stats_epoch
        return s

    def producer_key(self) -> Tuple[Int, Int]:
        return (self.device_epoch, self.stats_epoch)

    def no_candidate_calls(self) -> Int:
        var used = _sat(_sat(self.patched_calls, self.prefix_hits), self.prefix_fallbacks)
        return self.write_calls - used if self.write_calls > used else 0

    def is_monotonic_from(self, prev: UploadFastPathSnapshot) -> Bool:
        return (self.device_epoch == prev.device_epoch
            and self.stats_epoch == prev.stats_epoch
            and self.write_calls >= prev.write_calls
            and self.patched_calls >= prev.patched_calls
            and self.prefix_hits >= prev.prefix_hits
            and self.prefix_fallbacks >= prev.prefix_fallbacks
            and self.no_candidate_calls() >= prev.no_candidate_calls()
            and self.skipped_prefix_instances >= prev.skipped_prefix_instances
            and self.skipped_prefix_bytes >= prev.skipped_prefix_bytes
            and self.scanned_instances >= prev.scanned_instances
            and self.scanned_bytes >= prev.scanned_bytes
            and self.compared_instances >= prev.compared_instances
            and self.proof_compared_instances >= prev.proof_compared_instances
            and self.uploaded_spans >= prev.uploaded_spans
            and self.uploaded_instances >= prev.uploaded_instances
            and self.uploaded_bytes >= prev.uploaded_bytes
            and self.reject_reasons.is_monotonic_from(prev.reject_reasons))

    def checked_delta_since(self, b: UploadFastPathSnapshot) -> Optional[UploadFastPathSnapshot]:
        if not self.is_monotonic_from(b):
            return Optional[UploadFastPathSnapshot]()
        var rr = self.reject_reasons.checked_delta_since(b.reject_reasons)
        if not rr:
            return Optional[UploadFastPathSnapshot]()
        var d = UploadFastPathSnapshot()
        d.write_calls = self.write_calls - b.write_calls
        d.patched_calls = self.patched_calls - b.patched_calls
        d.prefix_hits = self.prefix_hits - b.prefix_hits
        d.prefix_fallbacks = self.prefix_fallbacks - b.prefix_fallbacks
        d.skipped_prefix_instances = self.skipped_prefix_instances - b.skipped_prefix_instances
        d.skipped_prefix_bytes = self.skipped_prefix_bytes - b.skipped_prefix_bytes
        d.scanned_instances = self.scanned_instances - b.scanned_instances
        d.scanned_bytes = self.scanned_bytes - b.scanned_bytes
        d.compared_instances = self.compared_instances - b.compared_instances
        d.proof_compared_instances = self.proof_compared_instances - b.proof_compared_instances
        d.uploaded_spans = self.uploaded_spans - b.uploaded_spans
        d.uploaded_instances = self.uploaded_instances - b.uploaded_instances
        d.uploaded_bytes = self.uploaded_bytes - b.uploaded_bytes
        d.reject_reasons = rr.value()
        return Optional[UploadFastPathSnapshot](d)

comptime PAINT_KEEP_MISS_REASON_COUNT: Int = 19


def paint_keep_miss_reason_str(idx: Int) -> String:
    var n: List[String] = ["first_paint", "tree_changed", "style_changed", "layout_changed", "clip_changed", "opacity_or_transform", "text_or_selection", "image_or_media", "effect_or_layer", "scroll_shift_blocked", "subpixel_shift", "parent_dirty", "motion_active", "cache_evicted", "other", "live_binding", "lifted_ancestor", "no_prev_key", "keep_disabled"]
    return n[idx]


struct PaintKeepFastPathSnapshot(Copyable, Equatable):
    var producer_id: Int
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
        self.producer_id = 0
        self.frames_built = 0
        self.double_build_frames = 0
        self.retained_retry_frames = 0
        self.idle_skipped_frames = 0
        self.shape_spliced_frames = 0
        self.hits = 0
        self.unshifted_hits = 0
        self.shifted_hits = 0
        self.misses = 0
        self.miss_reasons = _zeros(PAINT_KEEP_MISS_REASON_COUNT)

    def __eq__(self, o: PaintKeepFastPathSnapshot) -> Bool:
        return (self.producer_id == o.producer_id and self.frames_built == o.frames_built and self.double_build_frames == o.double_build_frames and self.retained_retry_frames == o.retained_retry_frames and self.idle_skipped_frames == o.idle_skipped_frames and self.shape_spliced_frames == o.shape_spliced_frames and self.hits == o.hits and self.unshifted_hits == o.unshifted_hits and self.shifted_hits == o.shifted_hits and self.misses == o.misses and self.miss_reasons == o.miss_reasons)

    def with_producer(self, producer_id: Int) -> PaintKeepFastPathSnapshot:
        var s = self.copy()
        s.producer_id = producer_id
        return s^

    def record_miss(mut self, reason_idx: Int):
        """`reason_idx` is the `PaintKeepMissReason` discriminant (0..COUNT)."""
        self.misses = _sat(self.misses, 1)
        self.miss_reasons[reason_idx] = _sat(self.miss_reasons[reason_idx], 1)

    def is_monotonic_from(self, prev: PaintKeepFastPathSnapshot) -> Bool:
        if self.producer_id != prev.producer_id:
            return False
        if self.frames_built < prev.frames_built:
            return False
        if self.double_build_frames < prev.double_build_frames:
            return False
        if self.retained_retry_frames < prev.retained_retry_frames:
            return False
        if self.idle_skipped_frames < prev.idle_skipped_frames:
            return False
        if self.shape_spliced_frames < prev.shape_spliced_frames:
            return False
        if self.hits < prev.hits:
            return False
        if self.unshifted_hits < prev.unshifted_hits:
            return False
        if self.shifted_hits < prev.shifted_hits:
            return False
        if self.misses < prev.misses:
            return False
        for i in range(PAINT_KEEP_MISS_REASON_COUNT):
            if self.miss_reasons[i] < prev.miss_reasons[i]:
                return False
        return True

    def checked_delta_since(self, b: PaintKeepFastPathSnapshot) -> Optional[PaintKeepFastPathSnapshot]:
        if not self.is_monotonic_from(b):
            return Optional[PaintKeepFastPathSnapshot]()
        var d = PaintKeepFastPathSnapshot()
        d.frames_built = self.frames_built - b.frames_built
        d.double_build_frames = self.double_build_frames - b.double_build_frames
        d.retained_retry_frames = self.retained_retry_frames - b.retained_retry_frames
        d.idle_skipped_frames = self.idle_skipped_frames - b.idle_skipped_frames
        d.shape_spliced_frames = self.shape_spliced_frames - b.shape_spliced_frames
        d.hits = self.hits - b.hits
        d.unshifted_hits = self.unshifted_hits - b.unshifted_hits
        d.shifted_hits = self.shifted_hits - b.shifted_hits
        d.misses = self.misses - b.misses
        for i in range(PAINT_KEEP_MISS_REASON_COUNT):
            d.miss_reasons[i] = self.miss_reasons[i] - b.miss_reasons[i]
        return Optional[PaintKeepFastPathSnapshot](d^)


struct PoseFastPathSnapshot(Copyable):
    var producer_id: Int
    var telemetry: PoseTelemetry

    def __init__(out self):
        self.producer_id = 0
        self.telemetry = PoseTelemetry()

    def __init__(out self, producer_id: Int, var telemetry: PoseTelemetry):
        self.producer_id = producer_id
        self.telemetry = telemetry^

    def with_producer(self, producer_id: Int) -> PoseFastPathSnapshot:
        var s = self.copy()
        s.producer_id = producer_id
        return s^

    def is_monotonic_from(self, prev: PoseFastPathSnapshot) -> Bool:
        return self.producer_id == prev.producer_id and self.telemetry.is_monotonic_from(prev.telemetry)

    def checked_delta_since(self, b: PoseFastPathSnapshot) -> Optional[PoseFastPathSnapshot]:
        if self.producer_id != b.producer_id:
            return Optional[PoseFastPathSnapshot]()
        var t = self.telemetry.checked_delta_since(b.telemetry)
        if not t:
            return Optional[PoseFastPathSnapshot]()
        return Optional[PoseFastPathSnapshot](PoseFastPathSnapshot(0, t.take()))

@fieldwise_init
struct PacingFastPathSnapshot(Copyable, ImplicitlyCopyable, Equatable):
    var producer_id: Int
    var hw_period_us: Int
    var effective_period_us: Int
    var last_tick_age_us: Int
    var last_raw_lead_us: Int
    var last_tick_interval_us: Int
    var drain_floor_us: Int
    var drain_plateau_us: Int
    var drain_last_pre_skip_lag_us: Int
    var drain_last_post_skip_lag_us: Int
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
    var drain_probes_improved: Int
    var drain_probes_unchanged: Int
    var drain_probes_inconclusive: Int
    var drain_floor_latches: Int

    def __init__(out self):
        self.producer_id = 0
        self.hw_period_us = 0
        self.effective_period_us = 0
        self.last_tick_age_us = 0
        self.last_raw_lead_us = 0
        self.last_tick_interval_us = 0
        self.drain_floor_us = 0
        self.drain_plateau_us = 0
        self.drain_last_pre_skip_lag_us = 0
        self.drain_last_post_skip_lag_us = 0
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
        self.drain_probes_improved = 0
        self.drain_probes_unchanged = 0
        self.drain_probes_inconclusive = 0
        self.drain_floor_latches = 0

    def __eq__(self, o: PacingFastPathSnapshot) -> Bool:
        return (self.producer_id == o.producer_id and self.hw_period_us == o.hw_period_us and self.effective_period_us == o.effective_period_us and self.last_tick_age_us == o.last_tick_age_us and self.last_raw_lead_us == o.last_raw_lead_us and self.last_tick_interval_us == o.last_tick_interval_us and self.drain_floor_us == o.drain_floor_us and self.drain_plateau_us == o.drain_plateau_us and self.drain_last_pre_skip_lag_us == o.drain_last_pre_skip_lag_us and self.drain_last_post_skip_lag_us == o.drain_last_post_skip_lag_us and self.admitted_tick == o.admitted_tick and self.admitted_rested == o.admitted_rested and self.admitted_urgent == o.admitted_urgent and self.admitted_slot_retry == o.admitted_slot_retry and self.quiet_unclaimed == o.quiet_unclaimed and self.display_link_skips_stale == o.display_link_skips_stale and self.display_link_skips_submit_gap == o.display_link_skips_submit_gap and self.display_link_skips_target_gap == o.display_link_skips_target_gap and self.display_link_skips_drain == o.display_link_skips_drain and self.acquire_misses_timeout == o.acquire_misses_timeout and self.acquire_misses_slot_busy == o.acquire_misses_slot_busy and self.acquire_misses_drawable_nil == o.acquire_misses_drawable_nil and self.acquire_misses_surface == o.acquire_misses_surface and self.scanout_on_time == o.scanout_on_time and self.scanout_late == o.scanout_late and self.scanout_dropped == o.scanout_dropped and self.timer_oversleeps_minor == o.timer_oversleeps_minor and self.timer_oversleeps_major == o.timer_oversleeps_major and self.transactional_presents == o.transactional_presents and self.watchdog_rebuilds == o.watchdog_rebuilds and self.ca_target_phase_shifts == o.ca_target_phase_shifts and self.drain_probes_improved == o.drain_probes_improved and self.drain_probes_unchanged == o.drain_probes_unchanged and self.drain_probes_inconclusive == o.drain_probes_inconclusive and self.drain_floor_latches == o.drain_floor_latches)

    def with_producer(self, producer_id: Int) -> PacingFastPathSnapshot:
        var s = self
        s.producer_id = producer_id
        return s

    def is_monotonic_from(self, prev: PacingFastPathSnapshot) -> Bool:
        return (self.producer_id == prev.producer_id
            and self.admitted_tick >= prev.admitted_tick
            and self.admitted_rested >= prev.admitted_rested
            and self.admitted_urgent >= prev.admitted_urgent
            and self.admitted_slot_retry >= prev.admitted_slot_retry
            and self.quiet_unclaimed >= prev.quiet_unclaimed
            and self.display_link_skips_stale >= prev.display_link_skips_stale
            and self.display_link_skips_submit_gap >= prev.display_link_skips_submit_gap
            and self.display_link_skips_target_gap >= prev.display_link_skips_target_gap
            and self.display_link_skips_drain >= prev.display_link_skips_drain
            and self.acquire_misses_timeout >= prev.acquire_misses_timeout
            and self.acquire_misses_slot_busy >= prev.acquire_misses_slot_busy
            and self.acquire_misses_drawable_nil >= prev.acquire_misses_drawable_nil
            and self.acquire_misses_surface >= prev.acquire_misses_surface
            and self.scanout_on_time >= prev.scanout_on_time
            and self.scanout_late >= prev.scanout_late
            and self.scanout_dropped >= prev.scanout_dropped
            and self.timer_oversleeps_minor >= prev.timer_oversleeps_minor
            and self.timer_oversleeps_major >= prev.timer_oversleeps_major
            and self.transactional_presents >= prev.transactional_presents
            and self.watchdog_rebuilds >= prev.watchdog_rebuilds
            and self.ca_target_phase_shifts >= prev.ca_target_phase_shifts
            and self.drain_probes_improved >= prev.drain_probes_improved
            and self.drain_probes_unchanged >= prev.drain_probes_unchanged
            and self.drain_probes_inconclusive >= prev.drain_probes_inconclusive
            and self.drain_floor_latches >= prev.drain_floor_latches)

    def checked_delta_since(self, b: PacingFastPathSnapshot) -> Optional[PacingFastPathSnapshot]:
        if not self.is_monotonic_from(b):
            return Optional[PacingFastPathSnapshot]()
        var d = PacingFastPathSnapshot()
        d.hw_period_us = self.hw_period_us
        d.effective_period_us = self.effective_period_us
        d.last_tick_age_us = self.last_tick_age_us
        d.last_raw_lead_us = self.last_raw_lead_us
        d.last_tick_interval_us = self.last_tick_interval_us
        d.drain_floor_us = self.drain_floor_us
        d.drain_plateau_us = self.drain_plateau_us
        d.drain_last_pre_skip_lag_us = self.drain_last_pre_skip_lag_us
        d.drain_last_post_skip_lag_us = self.drain_last_post_skip_lag_us
        d.admitted_tick = self.admitted_tick - b.admitted_tick
        d.admitted_rested = self.admitted_rested - b.admitted_rested
        d.admitted_urgent = self.admitted_urgent - b.admitted_urgent
        d.admitted_slot_retry = self.admitted_slot_retry - b.admitted_slot_retry
        d.quiet_unclaimed = self.quiet_unclaimed - b.quiet_unclaimed
        d.display_link_skips_stale = self.display_link_skips_stale - b.display_link_skips_stale
        d.display_link_skips_submit_gap = self.display_link_skips_submit_gap - b.display_link_skips_submit_gap
        d.display_link_skips_target_gap = self.display_link_skips_target_gap - b.display_link_skips_target_gap
        d.display_link_skips_drain = self.display_link_skips_drain - b.display_link_skips_drain
        d.acquire_misses_timeout = self.acquire_misses_timeout - b.acquire_misses_timeout
        d.acquire_misses_slot_busy = self.acquire_misses_slot_busy - b.acquire_misses_slot_busy
        d.acquire_misses_drawable_nil = self.acquire_misses_drawable_nil - b.acquire_misses_drawable_nil
        d.acquire_misses_surface = self.acquire_misses_surface - b.acquire_misses_surface
        d.scanout_on_time = self.scanout_on_time - b.scanout_on_time
        d.scanout_late = self.scanout_late - b.scanout_late
        d.scanout_dropped = self.scanout_dropped - b.scanout_dropped
        d.timer_oversleeps_minor = self.timer_oversleeps_minor - b.timer_oversleeps_minor
        d.timer_oversleeps_major = self.timer_oversleeps_major - b.timer_oversleeps_major
        d.transactional_presents = self.transactional_presents - b.transactional_presents
        d.watchdog_rebuilds = self.watchdog_rebuilds - b.watchdog_rebuilds
        d.ca_target_phase_shifts = self.ca_target_phase_shifts - b.ca_target_phase_shifts
        d.drain_probes_improved = self.drain_probes_improved - b.drain_probes_improved
        d.drain_probes_unchanged = self.drain_probes_unchanged - b.drain_probes_unchanged
        d.drain_probes_inconclusive = self.drain_probes_inconclusive - b.drain_probes_inconclusive
        d.drain_floor_latches = self.drain_floor_latches - b.drain_floor_latches
        return Optional[PacingFastPathSnapshot](d)

@fieldwise_init
struct SpatialFastPathSnapshot(Copyable, ImplicitlyCopyable, Equatable):
    var producer_id: Int
    var spatial_nodes_active: Int
    var spatial_upload_bytes: Int
    var chunk_hits: Int
    var chunk_misses: Int

    def __init__(out self):
        self.producer_id = 0
        self.spatial_nodes_active = 0
        self.spatial_upload_bytes = 0
        self.chunk_hits = 0
        self.chunk_misses = 0

    def __eq__(self, o: SpatialFastPathSnapshot) -> Bool:
        return (self.producer_id == o.producer_id and self.spatial_nodes_active == o.spatial_nodes_active and self.spatial_upload_bytes == o.spatial_upload_bytes and self.chunk_hits == o.chunk_hits and self.chunk_misses == o.chunk_misses)

    def with_producer(self, producer_id: Int) -> SpatialFastPathSnapshot:
        var s = self
        s.producer_id = producer_id
        return s

    def is_monotonic_from(self, prev: SpatialFastPathSnapshot) -> Bool:
        return (self.producer_id == prev.producer_id
            and self.spatial_upload_bytes >= prev.spatial_upload_bytes
            and self.chunk_hits >= prev.chunk_hits
            and self.chunk_misses >= prev.chunk_misses)

    def checked_delta_since(self, b: SpatialFastPathSnapshot) -> Optional[SpatialFastPathSnapshot]:
        if not self.is_monotonic_from(b):
            return Optional[SpatialFastPathSnapshot]()
        var d = SpatialFastPathSnapshot()
        d.spatial_nodes_active = self.spatial_nodes_active
        d.spatial_upload_bytes = self.spatial_upload_bytes - b.spatial_upload_bytes
        d.chunk_hits = self.chunk_hits - b.chunk_hits
        d.chunk_misses = self.chunk_misses - b.chunk_misses
        return Optional[SpatialFastPathSnapshot](d)


struct FrameFastPaths(Copyable):
    """Per-frame snapshot bundle; the `with_*` builders take `Optional` and return a copy."""
    var gate_epoch: Int
    var seq: Int
    var remount: RemountFastPathSnapshot
    var upload: Optional[UploadFastPathSnapshot]
    var damage: Optional[DamageFastPathSnapshot]
    var paint_keep: Optional[PaintKeepFastPathSnapshot]
    var pose: Optional[PoseFastPathSnapshot]
    var pacing: Optional[PacingFastPathSnapshot]
    var spatial: Optional[SpatialFastPathSnapshot]

    def __init__(out self, gate_epoch: Int, seq: Int, remount: RemountFastPathSnapshot, upload: Optional[UploadFastPathSnapshot]):
        self.gate_epoch = gate_epoch
        self.seq = seq
        self.remount = remount
        self.upload = upload
        self.damage = Optional[DamageFastPathSnapshot]()
        self.paint_keep = Optional[PaintKeepFastPathSnapshot]()
        self.pose = Optional[PoseFastPathSnapshot]()
        self.pacing = Optional[PacingFastPathSnapshot]()
        self.spatial = Optional[SpatialFastPathSnapshot]()

    def with_damage(self, v: Optional[DamageFastPathSnapshot]) -> FrameFastPaths:
        var s = self.copy()
        s.damage = v
        return s^

    def with_paint_keep(self, var v: Optional[PaintKeepFastPathSnapshot]) -> FrameFastPaths:
        var s = self.copy()
        s.paint_keep = v^
        return s^

    def with_pose(self, var v: Optional[PoseFastPathSnapshot]) -> FrameFastPaths:
        var s = self.copy()
        s.pose = v^
        return s^

    def with_pacing(self, v: Optional[PacingFastPathSnapshot]) -> FrameFastPaths:
        var s = self.copy()
        s.pacing = v
        return s^

    def with_spatial(self, v: Optional[SpatialFastPathSnapshot]) -> FrameFastPaths:
        var s = self.copy()
        s.spatial = v
        return s^
