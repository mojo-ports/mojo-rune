# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/export/spikes.rs (TopHostSpan, TopSystem,
# aggregate_top_host_spans, aggregate_top_systems), src/stats_window.rs (Ring, StatsWindow) and
# src/monitor.rs (FrameCacheSummary)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared types for the rune-perf-monitor import cycle (step 149.14, "shared types" rule).

Ported here: the value types and the methods that need nothing from later parts. Parts that
own the upstream files import these names from here and do not define them again.

Deviations and plan notes (2026-12-28):
- `FrameCacheSummary` (monitor.rs) is ported here, not in 149.15: `StatsWindow.cache_summary`
  needs it, and a plain two-field struct has no other dependencies.
- `ChromeTraceRecorder` (chrome_trace/mod.rs) is NOT ported here: its `TraceEventKind` holds
  `build_events` payloads (`PipelineBuildTrace`, `LayerTargetAllocTrace`, `PresentWaitTrace`), and
  `build_events` is step 149.18, which comes after 149.16, which comes after this part. Plan cycle
  resolved in the scratchpad copy: the recorder moves to 149.16 (chrome_trace/mod.mojo).
- `collect_spikes` (needs `FrameSample` from monitor.rs), `write_capture_json` (needs
  `CaptureExport` from export.rs) and `write_memory` (needs the render residency types, not in the
  Mojo tree) stay in their own parts; see the plan note for the cycle resolution.
- `Ring<T>` is `Ring[T]`; `last_mut` becomes `set_last`; `iter()` becomes `items_chronological()`.
- `Vec` capacity signals (`grew`, `reserve_full`, `retained_bytes`) are not ported: Mojo lists
  expose no capacity (layout rule). `push` returns `False` for `grew`.
- `u128` sums are `Int` (24 stages of u32 ns cannot overflow 64 bits within a 1,000-frame window).
- Durations are `Int` nanoseconds; `Option` is `Optional`.
- `write_fast_paths` (json_fmt/fast.rs) is ported here (plan item); the 149.17 owner imports it.
"""
from std.collections import Optional
from rune_perf.live import LATENCY_WINDOW, Quantile
from rune_perf_monitor.fast_paths import FastPathsReport, PacingFastPathsReport, PaintKeepFastPathsReport, PoseFastPathsReport, SpatialFastPathsReport
from rune_perf_monitor.json_fmt.prim import write_f64, write_json_str, write_u64
from rune_perf_monitor.export_ring.frame import ExportFrame
from rune_perf_monitor.export_ring.mod import CacheCounts
from rune_perf_monitor.spans.mod import EXPORT_TOP_SPANS, HostSpanEntry
from rune_perf_monitor.stages import KNOWN_STAGES, StageTimes, all_stages, stage_index
from rune_present.encoded_types import FrameCacheCounts
from rune_present.pose_telemetry import PoseDirtySubreason, PoseNoArmedReason, PoseRejectReason
from rune_present.stage import FrameStage

comptime TOP_SYSTEMS_LIMIT: Int = 8
comptime NONE_NS: Int = 4_294_967_295
comptime SLOT_BREACHED: Int = 1 << 0
comptime SLOT_HAS_STAGES: Int = 1 << 1
comptime SLOT_HAS_CACHE: Int = 1 << 2
comptime SLOT_HAS_ALLOC: Int = 1 << 3


def _cc_add(a: CacheCounts, b: CacheCounts) -> CacheCounts:
    return CacheCounts(a.hits + b.hits, a.misses + b.misses)


def _cc_sub(a: CacheCounts, b: CacheCounts) -> CacheCounts:
    """`CacheCounts::saturating_sub`."""
    return CacheCounts(max(a.hits - b.hits, 0), max(a.misses - b.misses, 0))


struct FrameCacheSummary(Copyable, ImplicitlyCopyable):
    """Rolling render cache hit/miss totals across the 1,000-frame stats window."""

    var memo: CacheCounts
    var paint: CacheCounts

    def __init__(out self):
        self.memo = CacheCounts()
        self.paint = CacheCounts()


struct TopHostSpan(Copyable, ImplicitlyCopyable):
    """Aggregated host span across a set of export frames (`TopHostSpan`)."""

    var stage_idx: Int
    var span_id: Int
    var total_us: Int
    var max_us: Int
    var breach_total_us: Int
    var count: Int

    def __init__(out self, stage_idx: Int, span_id: Int, total_us: Int, max_us: Int, breach_total_us: Int, count: Int):
        self.stage_idx = stage_idx
        self.span_id = span_id
        self.total_us = total_us
        self.max_us = max_us
        self.breach_total_us = breach_total_us
        self.count = count


struct TopSystem(Copyable):
    """Aggregated host system timing across a set of export frames (`TopSystem`)."""

    var name: String
    var total_us: Int
    var max_us: Int
    var count: Int

    def __init__(out self, name: String, total_us: Int, max_us: Int, count: Int):
        self.name = name
        self.total_us = total_us
        self.max_us = max_us
        self.count = count


def _host_span_ranks_first(a: TopHostSpan, b: TopHostSpan) -> Bool:
    """Best-first order: total desc, max desc, breach total desc, then (stage, span) asc."""
    if a.total_us != b.total_us:
        return a.total_us > b.total_us
    if a.max_us != b.max_us:
        return a.max_us > b.max_us
    if a.breach_total_us != b.breach_total_us:
        return a.breach_total_us > b.breach_total_us
    if a.stage_idx != b.stage_idx:
        return a.stage_idx < b.stage_idx
    return a.span_id < b.span_id


def _system_ranks_first(a: TopSystem, b: TopSystem) -> Bool:
    """Best-first order: max desc, total desc, then name asc."""
    if a.max_us != b.max_us:
        return a.max_us > b.max_us
    if a.total_us != b.total_us:
        return a.total_us > b.total_us
    return a.name < b.name


def _sort_truncate_host(mut acc: List[TopHostSpan], k: Int) -> List[TopHostSpan]:
    """Stable insertion sort best-first, then keep `k` (keys are unique, so this equals Rust `top_k`)."""
    for i in range(1, len(acc)):
        var cur = acc[i]
        var j = i
        while j > 0 and _host_span_ranks_first(cur, acc[j - 1]):
            acc[j] = acc[j - 1]
            j -= 1
        acc[j] = cur
    var out = List[TopHostSpan]()
    for i in range(min(k, len(acc))):
        out.append(acc[i])
    return out^


def _sort_truncate_system(mut acc: List[TopSystem], k: Int) -> List[TopSystem]:
    for i in range(1, len(acc)):
        var cur = acc[i].copy()
        var j = i
        while j > 0 and _system_ranks_first(cur, acc[j - 1]):
            acc[j] = acc[j - 1].copy()
            j -= 1
        acc[j] = cur.copy()
    var out = List[TopSystem]()
    for i in range(min(k, len(acc))):
        out.append(acc[i].copy())
    return out^


def aggregate_top_host_spans(frames: List[ExportFrame]) -> List[TopHostSpan]:
    """Top-8 host spans by total us over the host-valid frames (`aggregate_top_host_spans`)."""
    var acc = List[TopHostSpan]()
    for f in frames:
        if not f.host_valid():
            continue
        for entry in f.host_spans_iter():
            var us = entry.us
            var breach_us = us if f.is_breach() else 0
            var found = -1
            for k in range(len(acc)):
                if acc[k].stage_idx == entry.stage_idx and acc[k].span_id == entry.span_id:
                    found = k
                    break
            if found >= 0:
                acc[found].total_us += us
                acc[found].max_us = max(acc[found].max_us, entry.us)
                acc[found].breach_total_us += breach_us
                acc[found].count += 1
            else:
                acc.append(TopHostSpan(entry.stage_idx, entry.span_id, us, entry.us, breach_us, 1))
    return _sort_truncate_host(acc, EXPORT_TOP_SPANS)


def aggregate_top_systems(frames: List[ExportFrame], top_system_names: List[String]) -> List[TopSystem]:
    """Top-8 host systems by max us over the host-valid frames (`aggregate_top_systems`)."""
    var acc = List[TopSystem]()
    for f in frames:
        var name_opt = f.top_system_from(top_system_names)
        if not name_opt or not f.host_valid():
            continue
        var name = name_opt.value()
        var top_us = f.top_system_us()
        var found = -1
        for k in range(len(acc)):
            if acc[k].name == name:
                found = k
                break
        if found >= 0:
            acc[found].total_us += top_us
            acc[found].max_us = max(acc[found].max_us, top_us)
            acc[found].count += 1
        else:
            acc.append(TopSystem(name, top_us, top_us, 1))
    return _sort_truncate_system(acc, TOP_SYSTEMS_LIMIT)


struct Ring[T: Copyable & Deinitable](Movable):
    """Fixed-capacity circular buffer; `push` overwrites the oldest value once full."""

    var items: List[Self.T]
    var cap: Int
    var head: Int

    def __init__(out self, capacity: Int):
        self.items = List[Self.T]()
        self.cap = capacity
        self.head = 0

    def push(mut self, value: Self.T) -> Bool:
        """Returns `grew` in Rust; always False here (no capacity signal)."""
        if self.cap == 0:
            return False
        if len(self.items) < self.cap:
            self.items.append(value.copy())
        else:
            self.items[self.head] = value.copy()
            self.head = (self.head + 1) % self.cap
        return False

    def clear(mut self):
        self.items = List[Self.T]()
        self.head = 0

    def last(self) -> Optional[Self.T]:
        var n = len(self.items)
        if n == 0:
            return None
        var idx = (self.head + n - 1) % n
        return Optional[Self.T](self.items[idx].copy())

    def set_last(mut self, value: Self.T) -> Bool:
        """`last_mut` written as a setter: replaces the newest element, if any."""
        var n = len(self.items)
        if n == 0:
            return False
        var idx = (self.head + n - 1) % n
        self.items[idx] = value.copy()
        return True

    def items_chronological(self) -> List[Self.T]:
        """`iter()`: retained values, oldest first."""
        var out = List[Self.T]()
        var n = len(self.items)
        for offset in range(n):
            out.append(self.items[(self.head + offset) % n].copy())
        return out^


struct StatsWindowSlot(Copyable):
    """One observed frame's stats-window record (Rust `StatsWindowSlot`)."""

    var stages: StageTimes
    var cache: FrameCacheCounts
    var input_to_frame_ns: Int
    var ui_alloc_bytes: Int
    var flags: Int

    def __init__(out self):
        self.stages = StageTimes()
        self.cache = FrameCacheCounts()
        self.input_to_frame_ns = NONE_NS
        self.ui_alloc_bytes = 0
        self.flags = 0

    def breached(self) -> Bool:
        return (self.flags & SLOT_BREACHED) != 0

    def has_stages(self) -> Bool:
        return (self.flags & SLOT_HAS_STAGES) != 0

    def stages_opt(self) -> Optional[StageTimes]:
        if self.has_stages():
            return Optional[StageTimes](self.stages.copy())
        return None

    def cache_opt(self) -> Optional[FrameCacheCounts]:
        if (self.flags & SLOT_HAS_CACHE) != 0:
            return Optional[FrameCacheCounts](self.cache)
        return None

    def ui_alloc_bytes_opt(self) -> Optional[Int]:
        if (self.flags & SLOT_HAS_ALLOC) != 0:
            return Optional[Int](self.ui_alloc_bytes)
        return None


def _encode_opt_ns(ns: Optional[Int]) -> Int:
    if ns:
        return min(max(ns.value(), 0), NONE_NS - 1)
    return NONE_NS


struct StatsWindow(Copyable):
    """Rolling 1,000-frame stage-attribution and cache-count window."""

    var slots: List[StatsWindowSlot]
    var head: Int
    var eligible_count: Int
    var sum_known_ns: List[Int]  # KNOWN_STAGES slots
    var sum_other_ns: Int
    var breach_known_ns: List[Int]  # KNOWN_STAGES slots
    var cache_summary: FrameCacheSummary
    var alloc_sum_bytes: Int
    var alloc_count: Int

    def __init__(out self):
        self.slots = List[StatsWindowSlot]()
        self.head = 0
        self.eligible_count = 0
        self.sum_known_ns = List[Int]()
        self.breach_known_ns = List[Int]()
        for _ in range(KNOWN_STAGES):
            self.sum_known_ns.append(0)
            self.breach_known_ns.append(0)
        self.sum_other_ns = 0
        self.cache_summary = FrameCacheSummary()
        self.alloc_sum_bytes = 0
        self.alloc_count = 0

    def len(self) -> Int:
        return len(self.slots)

    def push(
        mut self,
        stages: Optional[StageTimes],
        cache: Optional[FrameCacheCounts],
        input_to_frame_ns: Optional[Int],
        ui_alloc_bytes: Optional[Int],
        breached: Bool,
    ) -> Bool:
        """Records one frame. Returns `grew` in Rust; always False here."""
        var next = StatsWindowSlot()
        var flags = 0
        if breached:
            flags = flags | SLOT_BREACHED
        if stages:
            flags = flags | SLOT_HAS_STAGES
            next.stages = stages.value().copy()
        if cache:
            flags = flags | SLOT_HAS_CACHE
            next.cache = cache.value()
        if ui_alloc_bytes:
            flags = flags | SLOT_HAS_ALLOC
            next.ui_alloc_bytes = min(ui_alloc_bytes.value(), 4_294_967_295)
        next.input_to_frame_ns = _encode_opt_ns(input_to_frame_ns)
        next.flags = flags
        if len(self.slots) < LATENCY_WINDOW:
            self.slots.append(next.copy())
        else:
            var old = self.slots[self.head].copy()
            self._sub_slot(old)
            self.slots[self.head] = next.copy()
            self.head = (self.head + 1) % LATENCY_WINDOW
        self._add_slot(next)
        return False

    def reserve_full(mut self):
        """No-op: Mojo lists expose no capacity to reserve (layout rule)."""
        pass

    def _add_slot(mut self, slot: StatsWindowSlot):
        var c = slot.cache_opt()
        if c:
            var cv = c.value()
            self.cache_summary.memo = _cc_add(self.cache_summary.memo, CacheCounts(cv.memo_hits, cv.memo_misses))
            self.cache_summary.paint = _cc_add(self.cache_summary.paint, CacheCounts(cv.paint_hits, cv.paint_misses))
        var bytes = slot.ui_alloc_bytes_opt()
        if bytes:
            self.alloc_sum_bytes += bytes.value()
            self.alloc_count += 1
        var times_opt = slot.stages_opt()
        if not times_opt:
            return
        var times = times_opt.value().copy()
        self.eligible_count += 1
        for i in range(KNOWN_STAGES):
            var ns = times.known_ns[i]
            self.sum_known_ns[i] += ns
            if slot.breached():
                self.breach_known_ns[i] += ns
        self.sum_other_ns += times.other_ns

    def _sub_slot(mut self, slot: StatsWindowSlot):
        var c = slot.cache_opt()
        if c:
            var cv = c.value()
            self.cache_summary.memo = _cc_sub(self.cache_summary.memo, CacheCounts(cv.memo_hits, cv.memo_misses))
            self.cache_summary.paint = _cc_sub(self.cache_summary.paint, CacheCounts(cv.paint_hits, cv.paint_misses))
        var bytes = slot.ui_alloc_bytes_opt()
        if bytes:
            self.alloc_sum_bytes = max(self.alloc_sum_bytes - bytes.value(), 0)
            self.alloc_count = max(self.alloc_count - 1, 0)
        var times_opt = slot.stages_opt()
        if not times_opt:
            return
        var times = times_opt.value().copy()
        self.eligible_count = max(self.eligible_count - 1, 0)
        for i in range(KNOWN_STAGES):
            var ns = times.known_ns[i]
            self.sum_known_ns[i] = max(self.sum_known_ns[i] - ns, 0)
            if slot.breached():
                self.breach_known_ns[i] = max(self.breach_known_ns[i] - ns, 0)
        self.sum_other_ns = max(self.sum_other_ns - times.other_ns, 0)

    def mean_alloc_bytes(self) -> Optional[Float64]:
        if self.alloc_count > 0:
            return Optional[Float64](Float64(self.alloc_sum_bytes) / Float64(self.alloc_count))
        return None

    def input_to_frame_p95(self) -> Optional[Int]:
        """p95 of the retained input-to-frame values, in nanoseconds."""
        var vals = List[Int]()
        for slot in self.slots:
            if slot.input_to_frame_ns != NONE_NS and len(vals) < LATENCY_WINDOW:
                vals.append(slot.input_to_frame_ns)
        var n = len(vals)
        if n == 0:
            return None
        var idx = max(min(Quantile(1).rank(n) - 1, n - 1), 0)
        # insertion sort (ascending), then take the nearest-rank element
        for i in range(1, n):
            var cur = vals[i]
            var j = i
            while j > 0 and cur < vals[j - 1]:
                vals[j] = vals[j - 1]
                j -= 1
            vals[j] = cur
        return Optional[Int](vals[idx])

    def mean_stages(self) -> Optional[StageTimes]:
        if self.eligible_count == 0:
            return None
        return Optional[StageTimes](
            StageTimes.from_mean_nanos(self.sum_known_ns, self.sum_other_ns, self.eligible_count)
        )

    def dominant_breach_stage(self) -> Optional[FrameStage]:
        var table = all_stages()
        var best_ns = 0
        var best = Optional[FrameStage]()
        for idx in range(KNOWN_STAGES):
            var stage = table[idx]
            if (
                stage == FrameStage.Redraw
                or stage == FrameStage.DisplayLink
                or stage == FrameStage.Acquire
                or stage == FrameStage.Present
            ):
                continue
            var ns = self.breach_known_ns[idx]
            if ns == 0:
                continue
            if not best or ns > best_ns:
                best_ns = ns
                best = Optional[FrameStage](stage)
        return best

    def add_latest_stage(
        mut self,
        stage: FrameStage,
        dur_ns: Int,
        extra_alloc_bytes: Optional[Int],
        now_breached: Bool,
    ):
        """Adds a stage duration (and optional allocation bytes) to the newest slot."""
        var idx_opt = stage_index(stage)
        if not idx_opt:
            return
        var idx = idx_opt.value()
        var n = len(self.slots)
        if n == 0:
            return
        var slot_idx = (self.head + n - 1) % n
        var slot = self.slots[slot_idx].copy()
        var was_breached = slot.breached()
        var had_stages = slot.has_stages()
        var old_ns = 0
        if had_stages:
            old_ns = slot.stages.known_ns[idx]
        else:
            slot.flags = slot.flags | SLOT_HAS_STAGES
            self.eligible_count += 1
        slot.stages.add_stage(stage, dur_ns)
        var new_ns = slot.stages.known_ns[idx]
        var delta = max(new_ns - old_ns, 0)
        self.sum_known_ns[idx] += delta
        if extra_alloc_bytes:
            var extra = extra_alloc_bytes.value()
            var had_alloc = (slot.flags & SLOT_HAS_ALLOC) != 0
            if had_alloc or extra > 0:
                var old_bytes = 0
                if had_alloc:
                    old_bytes = slot.ui_alloc_bytes
                else:
                    slot.flags = slot.flags | SLOT_HAS_ALLOC
                    self.alloc_count += 1
                var new_bytes = min(old_bytes + extra, 4_294_967_295)
                slot.ui_alloc_bytes = new_bytes
                self.alloc_sum_bytes += max(new_bytes - old_bytes, 0)
        if not was_breached and now_breached:
            slot.flags = slot.flags | SLOT_BREACHED
            for i in range(KNOWN_STAGES):
                self.breach_known_ns[i] += slot.stages.known_ns[i]
        elif was_breached:
            self.breach_known_ns[idx] += delta
        self.slots[slot_idx] = slot.copy()

    def clear(mut self):
        self.slots = List[StatsWindowSlot]()
        self.head = 0
        self.eligible_count = 0
        self.sum_known_ns = List[Int]()
        self.breach_known_ns = List[Int]()
        for _ in range(KNOWN_STAGES):
            self.sum_known_ns.append(0)
            self.breach_known_ns.append(0)
        self.sum_other_ns = 0
        self.cache_summary = FrameCacheSummary()
        self.alloc_sum_bytes = 0
        self.alloc_count = 0


# --- fastPaths.* JSON writer (json_fmt/fast.rs) -------------------------------------------------
# Moved here by the plan (listed in 149.14). Output text matches the Rust format strings.
# DEVIATION: `write_nonzero_kv_u64` takes parallel name and value lists (no iterator).

comptime PAINT_KEEP_MISS_COUNT: Int = 19


def _paint_keep_miss_names() -> List[String]:
    """`PaintKeepMissReason::as_str` for each discriminant 0..19 (rune-present diagnostics.rs)."""
    var n = List[String]()
    n.append("first_paint")
    n.append("tree_changed")
    n.append("style_changed")
    n.append("layout_changed")
    n.append("clip_changed")
    n.append("opacity_or_transform")
    n.append("text_or_selection")
    n.append("image_or_media")
    n.append("effect_or_layer")
    n.append("scroll_shift_blocked")
    n.append("subpixel_shift")
    n.append("parent_dirty")
    n.append("motion_active")
    n.append("cache_evicted")
    n.append("other")
    n.append("live_binding")
    n.append("lifted_ancestor")
    n.append("no_prev_key")
    n.append("keep_disabled")
    return n^


def _write_nonzero_kv(mut out: String, names: List[String], values: List[Int]):
    out += "{"
    var first = True
    for i in range(len(names)):
        if values[i] == 0:
            continue
        out += " " if first else ", "
        first = False
        write_json_str(out, names[i])
        out += ": "
        write_u64(out, UInt64(values[i]))
    out += "}" if first else " }"


def _opt_f64(mut out: String, v: Optional[Float64]):
    if v:
        write_f64(out, v.value())
    else:
        out += "null"


def _opt_u64(mut out: String, v: Optional[Int]):
    if v:
        write_u64(out, UInt64(v.value()))
    else:
        out += "null"


def _n(v: Int) -> String:
    return String(v)


def write_fast_paths(mut out: String, fp: FastPathsReport):
    """`write_fast_paths`: the `fastPaths` object body (remount, then optional families)."""
    var r = fp.remount.copy()
    var b = r.blockers.copy()
    out += '{\n    "remount": {\n      "observedSamples": ' + _n(r.observed_samples)
    out += ',\n      "intervalResets": ' + _n(r.interval_resets)
    out += ',\n      "bounded": ' + _n(r.bounded)
    out += ',\n      "blocked": ' + _n(r.blocked())
    out += ',\n      "classified": ' + _n(r.classified())
    out += ',\n      "boundedRate": '
    _opt_f64(out, r.bounded_rate())
    out += ',\n      "blockers": { "multiOrItems": ' + _n(b.multi_or_items)
    out += ', "sizingOrEpoch": ' + _n(b.sizing_or_epoch)
    out += ', "scrollport": ' + _n(b.scrollport)
    out += ', "boundaryStyle": ' + _n(b.boundary_style)
    out += ', "interiorHazard": ' + _n(b.interior_hazard)
    out += ', "crossBoundary": ' + _n(b.cross_boundary)
    out += ', "postCheck": ' + _n(b.post_check) + " }"
    var reasons = b.cross_boundary_reasons.copy()
    out += ',\n      "crossBoundaryReasons": { "layoutRead": ' + _n(reasons.layout_read)
    out += ', "scrollportState": ' + _n(reasons.scrollport_state)
    out += ', "exteriorHazard": ' + _n(reasons.exterior_hazard)
    out += ', "interiorHazard": ' + _n(reasons.interior_hazard)
    out += ', "ancestorHazard": ' + _n(reasons.ancestor_hazard)
    out += ', "overlayPortal": ' + _n(reasons.overlay_portal)
    out += ', "shadowCheck": ' + _n(reasons.shadow_check) + " }\n    }"

    if fp.upload:
        var u = fp.upload.value().copy()
        var rr = u.reject_reasons.copy()
        out += ',\n    "upload": {\n      "observedSamples": ' + _n(u.observed_samples)
        out += ',\n      "intervalResets": ' + _n(u.interval_resets)
        out += ',\n      "writeCalls": ' + _n(u.write_calls)
        out += ',\n      "prefixHits": ' + _n(u.prefix_hits)
        out += ',\n      "prefixFallbacks": ' + _n(u.prefix_fallbacks)
        out += ',\n      "candidateCalls": ' + _n(u.candidate_calls())
        out += ',\n      "noCandidateCalls": ' + _n(u.no_candidate_calls)
        out += ',\n      "patchedCalls": ' + _n(u.patched_calls)
        out += ',\n      "candidateHitRate": '
        _opt_f64(out, u.candidate_hit_rate())
        out += ',\n      "writeCallHitRate": '
        _opt_f64(out, u.write_call_hit_rate())
        out += ',\n      "skippedPrefixInstances": ' + _n(u.skipped_prefix_instances)
        out += ',\n      "skippedPrefixBytes": ' + _n(u.skipped_prefix_bytes)
        out += ',\n      "scannedInstances": ' + _n(u.scanned_instances)
        out += ',\n      "scannedBytes": ' + _n(u.scanned_bytes)
        out += ',\n      "comparedInstances": ' + _n(u.compared_instances)
        out += ',\n      "proofComparedInstances": ' + _n(u.proof_compared_instances)
        out += ',\n      "uploadedSpans": ' + _n(u.uploaded_spans)
        out += ',\n      "uploadedInstances": ' + _n(u.uploaded_instances)
        out += ',\n      "uploadedBytes": ' + _n(u.uploaded_bytes)
        out += ',\n      "rejectReasons": { "noShadowBaseline": ' + _n(rr.no_shadow_baseline)
        out += ', "streamOrPaintMismatch": ' + _n(rr.stream_or_paint_mismatch)
        out += ', "deviceOrBufferChanged": ' + _n(rr.device_or_buffer_changed)
        out += ', "atlasEpochChanged": ' + _n(rr.atlas_epoch_changed)
        out += ', "imageEpochChanged": ' + _n(rr.image_epoch_changed)
        out += ', "surfaceOrEnvChanged": ' + _n(rr.surface_or_env_changed)
        out += ', "layerOrEffectActive": ' + _n(rr.layer_or_effect_active)
        out += ', "guardMismatch": ' + _n(rr.guard_mismatch) + " }\n    }"

    if fp.damage:
        var d = fp.damage.value().copy()
        var wr = d.whole_reasons.copy()
        out += ',\n    "damage": {\n      "observedSamples": ' + _n(d.observed_samples)
        out += ',\n      "intervalResets": ' + _n(d.interval_resets)
        out += ',\n      "partialFrames": ' + _n(d.partial_frames)
        out += ',\n      "wholeFrames": ' + _n(d.whole_frames)
        out += ',\n      "totalFrames": ' + _n(d.total_frames())
        out += ',\n      "partialRate": '
        _opt_f64(out, d.partial_rate())
        out += ',\n      "meanDamagePct": '
        _opt_f64(out, d.mean_damage_pct())
        out += ',\n      "wholeReasons": { "mostChanged": ' + _n(wr.most_changed)
        out += ', "manyChanged": ' + _n(wr.many_changed)
        out += ', "reordered": ' + _n(wr.reordered)
        out += ', "layerOrEffect": ' + _n(wr.layer_or_effect)
        out += ', "surfaceForcesWhole": ' + _n(wr.surface_forces_whole)
        out += ', "keptBehindOrInit": ' + _n(wr.kept_behind_or_init)
        out += ', "glyphAtlas": ' + _n(wr.glyph_atlas)
        out += ', "image": ' + _n(wr.image)
        out += ', "retainedPose": ' + _n(wr.retained_pose)
        out += ', "unfocusedGate": ' + _n(wr.unfocused_gate)
        out += ', "damageGate": ' + _n(wr.damage_gate)
        out += ', "tbdrArea": ' + _n(wr.tbdr_area)
        out += ', "tbdrSize": ' + _n(wr.tbdr_size)
        out += ', "scrollFallback": ' + _n(wr.scroll_fallback)
        out += ', "dragResize": ' + _n(wr.drag_resize)
        out += ', "other": ' + _n(wr.other) + " }\n    }"

    if fp.paint_keep:
        _write_paint_keep(out, fp.paint_keep.value().copy())
    if fp.pose_scroll:
        _write_pose_scroll(out, fp.pose_scroll.value().copy())
    if fp.pacing:
        _write_pacing(out, fp.pacing.value().copy())
    if fp.spatial:
        _write_spatial(out, fp.spatial.value().copy())
    out += "\n  }"


def _write_paint_keep(mut out: String, pk: PaintKeepFastPathsReport):
    out += ',\n    "paintKeep": {\n      "observedSamples": ' + _n(pk.observed_samples)
    out += ',\n      "intervalResets": ' + _n(pk.interval_resets)
    out += ',\n      "framesBuilt": ' + _n(pk.frames_built)
    out += ',\n      "doubleBuildFrames": ' + _n(pk.double_build_frames)
    out += ',\n      "retainedRetryFrames": ' + _n(pk.retained_retry_frames)
    out += ',\n      "idleSkippedFrames": ' + _n(pk.idle_skipped_frames)
    out += ',\n      "shapeSplicedFrames": ' + _n(pk.shape_spliced_frames)
    out += ',\n      "hits": ' + _n(pk.hits)
    out += ',\n      "unshiftedHits": ' + _n(pk.unshifted_hits)
    out += ',\n      "shiftedHits": ' + _n(pk.shifted_hits)
    out += ',\n      "misses": ' + _n(pk.misses)
    out += ',\n      "hitRate": '
    _opt_f64(out, pk.hit_rate())
    out += ',\n      "missReasons": '
    _write_nonzero_kv(out, _paint_keep_miss_names(), pk.miss_reasons)
    out += "\n    }"


def _write_pose_scroll(mut out: String, ps: PoseFastPathsReport):
    var t = ps.telemetry.copy()
    out += ',\n    "poseScroll": {\n      "observedSamples": ' + _n(ps.observed_samples)
    out += ',\n      "intervalResets": ' + _n(ps.interval_resets)
    out += ',\n      "wheelFramesTotal": ' + _n(t.wheel_frames_total)
    out += ',\n      "poseOnlyFrames": ' + _n(t.pose_only_frames)
    out += ',\n      "poseOnly16bWrites": ' + _n(t.pose_only_16b_writes)
    out += ',\n      "poseOnlyBytesWritten": ' + _n(t.pose_only_bytes_written)
    out += ',\n      "poseChromeFrames": ' + _n(t.pose_chrome_frames)
    out += ',\n      "poseChromeQuadWrites": ' + _n(t.pose_chrome_quad_writes)
    out += ',\n      "poseChromeBytesWritten": ' + _n(t.pose_chrome_bytes_written)
    out += ',\n      "totalPosePayloadBytes": ' + _n(t.total_pose_payload_bytes())
    out += ',\n      "rejectedTotal": ' + _n(t.rejected_total)
    out += ',\n      "admissionRate": '
    _opt_f64(out, ps.admission_rate())
    out += ',\n      "armsCommitted": ' + _n(t.arms_committed)
    out += ',\n      "zeroYieldSuppressions": ' + _n(t.zero_yield_suppressions)
    out += ',\n      "blockingAnimSourcesMask": ' + _n(t.blocking_anim_sources_mask)
    out += ',\n      "rejections": '
    var rej_names = List[String]()
    var rej_vals = List[Int]()
    for r in PoseRejectReason.all():
        rej_names.append(r.as_str())
        rej_vals.append(t.rejections[r.idx()])
    _write_nonzero_kv(out, rej_names, rej_vals)
    out += ',\n      "noArmedSubreasons": '
    var na_names = List[String]()
    var na_vals = List[Int]()
    for r in PoseNoArmedReason.all():
        na_names.append(r.as_str())
        na_vals.append(t.no_armed_subreasons[r.idx()])
    _write_nonzero_kv(out, na_names, na_vals)
    out += ',\n      "dirtySubreasons": '
    var ds_names = List[String]()
    var ds_vals = List[Int]()
    for r in PoseDirtySubreason.all():
        ds_names.append(r.as_str())
        ds_vals.append(t.dirty_subreasons[r.idx()])
    _write_nonzero_kv(out, ds_names, ds_vals)
    out += "\n    }"


def _write_pacing(mut out: String, pc: PacingFastPathsReport):
    out += ',\n    "pacing": {\n      "observedSamples": ' + _n(pc.observed_samples)
    out += ',\n      "intervalResets": ' + _n(pc.interval_resets)
    out += ',\n      "hwPeriodUs": '
    if pc.hw_period_us != 0:
        _opt_u64(out, Optional[Int](pc.hw_period_us))
    else:
        out += "null"
    out += ',\n      "effectivePeriodUs": '
    if pc.effective_period_us != 0:
        _opt_u64(out, Optional[Int](pc.effective_period_us))
    else:
        out += "null"
    out += ',\n      "admitted": { "tick": ' + _n(pc.admitted_tick)
    out += ', "rested": ' + _n(pc.admitted_rested)
    out += ', "urgent": ' + _n(pc.admitted_urgent)
    out += ', "slotRetry": ' + _n(pc.admitted_slot_retry) + " }"
    out += ',\n      "quietUnclaimed": ' + _n(pc.quiet_unclaimed)
    out += ',\n      "displayLinkSkips": '
    var dl_names = List[String]()
    dl_names.append("stale")
    dl_names.append("submitGap")
    dl_names.append("targetGap")
    dl_names.append("drain")
    var dl_vals = List[Int]()
    dl_vals.append(pc.display_link_skips_stale)
    dl_vals.append(pc.display_link_skips_submit_gap)
    dl_vals.append(pc.display_link_skips_target_gap)
    dl_vals.append(pc.display_link_skips_drain)
    _write_nonzero_kv(out, dl_names, dl_vals)
    out += ',\n      "acquireMisses": '
    var am_names = List[String]()
    am_names.append("timeout")
    am_names.append("slotBusy")
    am_names.append("drawableNil")
    am_names.append("surface")
    var am_vals = List[Int]()
    am_vals.append(pc.acquire_misses_timeout)
    am_vals.append(pc.acquire_misses_slot_busy)
    am_vals.append(pc.acquire_misses_drawable_nil)
    am_vals.append(pc.acquire_misses_surface)
    _write_nonzero_kv(out, am_names, am_vals)
    out += ',\n      "scanout": { "onTime": ' + _n(pc.scanout_on_time)
    out += ', "late": ' + _n(pc.scanout_late)
    out += ', "dropped": ' + _n(pc.scanout_dropped) + " }"
    out += ',\n      "timerOversleeps": { "minor": ' + _n(pc.timer_oversleeps_minor)
    out += ', "major": ' + _n(pc.timer_oversleeps_major) + " }"
    out += ',\n      "transactionalPresents": ' + _n(pc.transactional_presents)
    out += ',\n      "watchdogRebuilds": ' + _n(pc.watchdog_rebuilds)
    out += ',\n      "caTargetPhaseShifts": ' + _n(pc.ca_target_phase_shifts)
    out += ',\n      "lastTickAgeUs": ' + _n(pc.last_tick_age_us)
    out += ',\n      "lastRawLeadUs": ' + _n(pc.last_raw_lead_us)
    out += ',\n      "lastTickIntervalUs": ' + _n(pc.last_tick_interval_us)
    out += ',\n      "drain": { "floorUs": ' + _n(pc.drain_floor_us)
    out += ', "plateauUs": ' + _n(pc.drain_plateau_us)
    out += ', "lastPreSkipLagUs": ' + _n(pc.drain_last_pre_skip_lag_us)
    out += ', "lastPostSkipLagUs": ' + _n(pc.drain_last_post_skip_lag_us)
    out += ', "probesImproved": ' + _n(pc.drain_probes_improved)
    out += ', "probesUnchanged": ' + _n(pc.drain_probes_unchanged)
    out += ', "probesInconclusive": ' + _n(pc.drain_probes_inconclusive)
    out += ', "floorLatches": ' + _n(pc.drain_floor_latches) + " }\n    }"


def _write_spatial(mut out: String, sp: SpatialFastPathsReport):
    out += ',\n    "spatial": {\n      "observedSamples": ' + _n(sp.observed_samples)
    out += ',\n      "intervalResets": ' + _n(sp.interval_resets)
    out += ',\n      "spatialNodesActive": ' + _n(sp.spatial_nodes_active)
    out += ',\n      "spatialUploadBytes": ' + _n(sp.spatial_upload_bytes)
    out += ',\n      "chunkHits": ' + _n(sp.chunk_hits)
    out += ',\n      "chunkMisses": ' + _n(sp.chunk_misses) + "\n    }"
