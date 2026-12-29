# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/export_ring.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Lazily allocated compact rolling export ring with an explicit lifecycle state machine.

Deviations (Mojo 1.3, single-threaded):
- `Box<ExportRing>` is an inline `ExportRing` field in `ExportRingState` (state tags say whether it
  is live); an inactive ring is an empty value with capacity 0, so it holds no list storage.
- `try_reserve_exact` cannot fail here: `try_new` returns `Optional`, and the growth-failure
  fallback in `push` is not reproduced.
- `grew` (Vec capacity growth) is always `False`: Mojo lists expose no capacity.
- `retained_bytes` (uses `size_of`/`capacity`) is DEFERRED.
- `rune_perf::live::CacheCounts` is not in the Mojo `rune_perf.live` port; a local
  `CacheCounts` (hits, misses; saturating add) lives here.
- `rune::FrameCacheCounts` is `rune_present.encoded_types.FrameCacheCounts`; `rune::FrameGpuStats`
  is `rune_present.gpu.FrameGpuStats`; `Option<&'static str>` names are `String`.
- Closure-free: `ExportRingState::active_or_materialize_mut` returns the materialized flag and the
  ring is reached through `ring` (the Rust `Option<&mut ExportRing>` becomes `has_active()`).
"""
from std.collections import Optional
from procwatch.alloc.mod import ThreadTraffic
from rune_perf_monitor.export_ring.frame import (
    EXPORT_FLAG_BREACH,
    EXPORT_FLAG_HAS_ALLOC,
    EXPORT_FLAG_HAS_GPU_STATS,
    EXPORT_FLAG_HOST_VALID,
    EXPORT_FLAG_SATURATED,
    EXPORT_FLAG_STAGE_VALID,
    EXPORT_FLAG_TRIGGER_HIT,
    ExportFrame,
    ExportFrameParts,
    intern_top_system_into,
    opt_dur_to_us,
)
from rune_perf_monitor.spans.mod import (
    EXPORT_TOP_SPANS,
    HostAttribution,
    HostSpanEntry,
    HostSpanSummary,
    nanos_to_us_round,
    nanos_to_us_round_u64,
)
from rune_perf_monitor.stages import EXPORT_STAGE_COUNT, KNOWN_STAGES, StageAlloc, StageTimes, stage_index
from rune_present.encoded_types import FrameCacheCounts, FrameExecPath, FrameOutcome, FramePacingCode
from rune_present.gpu import FrameGpuStats
from rune_present.stage import FrameStage

comptime INITIAL_EXPORT_CAPACITY: Int = 64
comptime PACING_SKIP_STALE: Int = 8
comptime PACING_SKIP_SUBMIT_GAP: Int = 9
comptime PACING_SKIP_TARGET_GAP: Int = 10
comptime PACING_SKIP_DRAIN: Int = 11

comptime STATE_INACTIVE: Int = 0
comptime STATE_DORMANT: Int = 1
comptime STATE_ACTIVE: Int = 2
comptime STATE_PRESERVED: Int = 3

comptime EVENT_SET_RECORDING: Int = 0
comptime EVENT_HIDE_UNFROZEN: Int = 1
comptime EVENT_SHOW: Int = 2
comptime EVENT_RELEASE: Int = 3
comptime EVENT_UNFREEZE: Int = 4
comptime EVENT_CLEAR: Int = 5


def outcome_index(outcome: FrameOutcome) -> Int:
    """Stable index in `dictionaries.outcomes` (`drawn`, `unchanged`, `skipped`)."""
    if outcome == FrameOutcome.Drawn:
        return 0
    if outcome == FrameOutcome.Unchanged:
        return 1
    return 2


struct CacheCounts(Copyable, ImplicitlyCopyable):
    """Hit and miss counters (saturating)."""

    var hits: Int
    var misses: Int

    def __init__(out self):
        self.hits = 0
        self.misses = 0

    def __init__(out self, hits: Int, misses: Int):
        self.hits = hits
        self.misses = misses

    def saturating_add(self, other: CacheCounts) -> CacheCounts:
        return CacheCounts(self.hits + other.hits, self.misses + other.misses)


struct GateSkipCounts(Copyable, ImplicitlyCopyable):
    """Pacing gate skips observed over the active ring horizon, by reason."""

    var total: Int
    var stale: Int
    var submit_gap: Int
    var target_gap: Int
    var drain: Int
    var other: Int

    def __init__(out self):
        self.total = 0
        self.stale = 0
        self.submit_gap = 0
        self.target_gap = 0
        self.drain = 0
        self.other = 0

    def record(mut self, code: FramePacingCode):
        self.total += 1
        var v = code.as_u8()
        if v == PACING_SKIP_STALE:
            self.stale += 1
        elif v == PACING_SKIP_SUBMIT_GAP:
            self.submit_gap += 1
        elif v == PACING_SKIP_TARGET_GAP:
            self.target_gap += 1
        elif v == PACING_SKIP_DRAIN:
            self.drain += 1
        else:
            self.other += 1


struct HeldExportFrame(Copyable):
    """Export frame plus its resolved labels, pinned alongside a held peak."""

    var frame: ExportFrame
    var top_system: Optional[String]
    var whole_why: Optional[String]

    def __init__(out self, frame: ExportFrame, top_system: Optional[String], whole_why: Optional[String]):
        self.frame = frame.copy()
        self.top_system = top_system
        self.whole_why = whole_why


struct AttemptRecord(Copyable):
    """One finished attempt as the ring receives it. `Int` fields are nanoseconds or microseconds
    as named; optional durations are `Optional[Int]` nanoseconds."""

    var seq: Int
    var epoch: Int
    var at: Int
    var outcome: FrameOutcome
    var work: Optional[Int]
    var stages: Optional[StageTimes]
    var stage_alloc: Optional[StageAlloc]
    var host_attr: HostAttribution
    var input_to_frame: Optional[Int]
    var ui_alloc: Optional[ThreadTraffic]
    var cache: Optional[FrameCacheCounts]
    var gpu_stats: Optional[FrameGpuStats]
    var exec_path: FrameExecPath
    var pacing_code: FramePacingCode
    var paint_passes: Int
    var present_wait: Optional[Int]
    var breached: Bool
    var trigger_hit: Bool
    var quiet_threshold_us: Int

    def __init__(out self, seq: Int, epoch: Int, at: Int, outcome: FrameOutcome):
        self.seq = seq
        self.epoch = epoch
        self.at = at
        self.outcome = outcome
        self.work = None
        self.stages = None
        self.stage_alloc = None
        self.host_attr = HostAttribution(HostSpanSummary())
        self.input_to_frame = None
        self.ui_alloc = None
        self.cache = None
        self.gpu_stats = None
        self.exec_path = FrameExecPath()
        self.pacing_code = FramePacingCode()
        self.paint_passes = 0
        self.present_wait = None
        self.breached = False
        self.trigger_hit = False
        self.quiet_threshold_us = 0


struct RecordResult(Copyable):
    """Pair returned by `record_attempt` and `backfill_host_spans` (`(held, grew)` in Rust)."""

    var held: Optional[HeldExportFrame]
    var grew: Bool

    def __init__(out self, var held: Optional[HeldExportFrame], grew: Bool):
        self.held = held^
        self.grew = grew


struct ExportRing(Copyable):
    """Rolling ring of compact export frames (geometric growth up to `capacity`)."""

    var items: List[ExportFrame]
    var top_systems: List[String]
    var whole_reasons: List[String]
    var capacity: Int
    var head: Int
    var len: Int
    var outcome_counts: List[Int]  # 3 slots
    var omitted_quiet_attempts: Int
    var omitted_unchanged: Int
    var omitted_skipped: Int
    var gate_skips: GateSkipCounts
    var memo_cache: CacheCounts
    var paint_cache: CacheCounts
    var host_unavailable_count: Int
    var stage_alloc: StageAlloc

    def __init__(out self):
        """An empty, zero-capacity ring (no storage)."""
        self.items = List[ExportFrame]()
        self.top_systems = List[String]()
        self.whole_reasons = List[String]()
        self.capacity = 0
        self.head = 0
        self.len = 0
        self.outcome_counts = List[Int]()
        for _ in range(3):
            self.outcome_counts.append(0)
        self.omitted_quiet_attempts = 0
        self.omitted_unchanged = 0
        self.omitted_skipped = 0
        self.gate_skips = GateSkipCounts()
        self.memo_cache = CacheCounts()
        self.paint_cache = CacheCounts()
        self.host_unavailable_count = 0
        self.stage_alloc = StageAlloc()

    @staticmethod
    def try_new(capacity: Int) -> Optional[ExportRing]:
        """Returns a ring of `capacity` frames, or None for zero capacity."""
        if capacity == 0:
            return None
        var ring = ExportRing()
        ring.capacity = capacity
        ring.items.reserve(min(capacity, INITIAL_EXPORT_CAPACITY))
        return Optional[ExportRing](ring^)

    def record_attempt(mut self, rec: AttemptRecord) -> RecordResult:
        var idx = outcome_index(rec.outcome)
        self.outcome_counts[idx] += 1
        if rec.stage_alloc:
            self.stage_alloc.merge(rec.stage_alloc.value())
        if rec.cache:
            var c = rec.cache.value()
            self.memo_cache = self.memo_cache.saturating_add(CacheCounts(c.memo_hits, c.memo_misses))
            self.paint_cache = self.paint_cache.saturating_add(CacheCounts(c.paint_hits, c.paint_misses))

        var is_drawn = rec.outcome == FrameOutcome.Drawn
        var retain = True
        if not (is_drawn or rec.quiet_threshold_us == 0):
            var threshold = rec.quiet_threshold_us
            var stage_over = False
            if rec.stages:
                stage_over = nanos_to_us_round_u64(rec.stages.value().work_exclusive_nanos()) >= threshold
            var host_over = False
            if rec.host_attr.available:
                host_over = rec.host_attr.summary.non_pacing_measured_us() >= threshold
            retain = stage_over or host_over
        if not retain:
            self.omitted_quiet_attempts += 1
            if rec.outcome == FrameOutcome.Unchanged:
                self.omitted_unchanged += 1
            else:
                self.omitted_skipped += 1
            return RecordResult(None, False)

        var flags = 0
        var saturated = False
        if rec.breached:
            flags = flags | EXPORT_FLAG_BREACH
        if rec.trigger_hit:
            flags = flags | EXPORT_FLAG_TRIGGER_HIT
        var ui_alloc_bytes = 0
        var ui_alloc_count = 0
        var ui_net_alloc_bytes = 0
        if rec.ui_alloc:
            var a = rec.ui_alloc.value()
            flags = flags | EXPORT_FLAG_HAS_ALLOC
            if a.requests > 4_294_967_295:
                saturated = True
            ui_alloc_bytes = Int(a.bytes)
            ui_alloc_count = min(Int(a.requests), 4_294_967_295)
            ui_net_alloc_bytes = Int(a.net_bytes())

        var stages_us = List[Int]()
        for _ in range(EXPORT_STAGE_COUNT):
            stages_us.append(0)
        var pacing_us = 0
        if rec.stages:
            var st = rec.stages.value().copy()
            flags = flags | EXPORT_FLAG_STAGE_VALID
            if st.other_ns == 4_294_967_295:
                saturated = True
            for i in range(KNOWN_STAGES):
                if st.known_ns[i] == 4_294_967_295:
                    saturated = True
                stages_us[i] = nanos_to_us_round(st.known_ns[i])
            stages_us[KNOWN_STAGES] = nanos_to_us_round(st.other_ns)
            pacing_us = nanos_to_us_round(st.pacing_calls())

        var host_spans = List[HostSpanEntry]()
        for _ in range(EXPORT_TOP_SPANS):
            host_spans.append(HostSpanEntry())
        var host_span_len = 0
        var omitted_host_us = 0
        var poll_count = 0
        var top_system: Optional[String] = None
        var top_system_us = 0
        if rec.host_attr.available:
            var sum = rec.host_attr.summary.copy()
            flags = flags | EXPORT_FLAG_HOST_VALID
            host_spans = sum.entries.copy()
            host_span_len = sum.len
            omitted_host_us = sum.omitted_us
            poll_count = sum.poll_count
            top_system = sum.top_system
            top_system_us = sum.top_system_us
        else:
            self.host_unavailable_count += 1

        var top_system_idx = intern_top_system_into(self.top_systems, top_system, saturated)
        if top_system_idx == 0:
            top_system_us = 0
        var runtime_uninstrumented_us = 0
        if rec.stages and rec.host_attr.available:
            var rt_idx = stage_index(FrameStage.Runtime)
            var rt_ns = 0
            if rt_idx:
                rt_ns = rec.stages.value().known_ns[rt_idx.value()]
            runtime_uninstrumented_us = nanos_to_us_round(
                max(rt_ns - rec.host_attr.summary.runtime_attributed_ns, 0)
            )

        var work_us: Optional[Int] = None
        if is_drawn:
            work_us = opt_dur_to_us(rec.work, saturated)
        var input_to_frame_us = opt_dur_to_us(rec.input_to_frame, saturated)
        var present_wait_us = opt_dur_to_us(rec.present_wait, saturated)

        var gpu_us: Optional[Int] = None
        var draw_calls = 0
        var render_passes = 0
        var damage_pct: Optional[Int] = None
        var whole_why: Optional[String] = None
        if rec.gpu_stats:
            var g = rec.gpu_stats.value()
            flags = flags | EXPORT_FLAG_HAS_GPU_STATS
            gpu_us = g.gpu_us
            draw_calls = g.draw_calls
            render_passes = g.render_passes
            damage_pct = Optional[Int](g.damage_pct)
            whole_why = g.whole_why
        var whole_why_idx = intern_top_system_into(self.whole_reasons, whole_why, saturated)
        if saturated:
            flags = flags | EXPORT_FLAG_SATURATED

        var parts = ExportFrameParts()
        parts.seq = rec.seq
        parts.at_us = nanos_to_us_round_u64(max(rec.at - rec.epoch, 0))
        parts.outcome = rec.outcome
        parts.work_us = work_us
        parts.pacing_us = pacing_us
        parts.input_to_frame_us = input_to_frame_us
        parts.poll_count = poll_count
        parts.flags = flags
        parts.ui_alloc_bytes = ui_alloc_bytes
        parts.ui_alloc_count = ui_alloc_count
        parts.ui_net_alloc_bytes = ui_net_alloc_bytes
        parts.stages_us = stages_us^
        parts.host_spans = host_spans^
        parts.host_span_len = host_span_len
        parts.omitted_host_us = omitted_host_us
        parts.runtime_uninstrumented_us = runtime_uninstrumented_us
        parts.top_system_idx = top_system_idx
        parts.top_system_us = top_system_us
        parts.gpu_us = gpu_us
        parts.draw_calls = draw_calls
        parts.render_passes = render_passes
        parts.damage_pct = damage_pct
        parts.exec_path = rec.exec_path
        parts.whole_why_idx = whole_why_idx
        parts.paint_passes = rec.paint_passes
        parts.pacing_code = rec.pacing_code
        parts.present_wait_us = present_wait_us
        parts.present_dt_us = None
        parts.target_lag_us = None
        var frame = ExportFrame.from_parts(parts)
        self._push(frame.copy())
        return RecordResult(
            Optional[HeldExportFrame](HeldExportFrame(frame, top_system, whole_why)), False
        )

    def _push(mut self, frame: ExportFrame):
        if len(self.items) < self.capacity:
            self.items.append(frame.copy())
            self.len = len(self.items)
        else:
            self.items[self.head] = frame.copy()
            self.head = (self.head + 1) % self.capacity
            self.len = self.capacity

    def _find_seq(self, seq: Int) -> Optional[Int]:
        """Index of the newest retained frame with `seq` (scanning back from the newest slot)."""
        var count = len(self.items)
        if self.len == 0 or count == 0:
            return None
        for offset in range(self.len - 1, -1, -1):
            var idx = (self.head + offset) % count
            if self.items[idx].seq == seq:
                return Optional[Int](idx)
        return None

    def backfill_gpu_us(mut self, seq: Int, gpu_us: Int) -> Bool:
        var found = self._find_seq(seq)
        if found:
            self.items[found.value()].set_gpu_us(gpu_us)
            return True
        return False

    def backfill_presented_time(
        mut self, seq: Int, present_dt_us: Optional[Int], target_lag_us: Optional[Int]
    ) -> Bool:
        var found = self._find_seq(seq)
        if found:
            self.items[found.value()].set_presented_time(present_dt_us, target_lag_us)
            return True
        return False

    def record_gate_skip(mut self, code: FramePacingCode):
        self.gate_skips.record(code)

    def with_gate_skips(mut self, gate_skips: GateSkipCounts):
        self.gate_skips = gate_skips

    def backfill_host_spans(mut self, seq: Int, extra: HostSpanSummary) -> RecordResult:
        """Merges post-encoded host sub-spans into the retained frame with `seq`."""
        var found = self._find_seq(seq)
        if not found:
            return RecordResult(None, False)
        var idx = found.value()
        self.items[idx].merge_host_spans(extra, self.top_systems)
        var frame = self.items[idx].copy()
        var top_system = frame.top_system_from(self.top_systems)
        var whole_why = frame.whole_why_from(self.whole_reasons)
        return RecordResult(
            Optional[HeldExportFrame](HeldExportFrame(frame, top_system, whole_why)), False
        )

    def backfill_stage(
        mut self,
        seq: Optional[Int],
        stage: FrameStage,
        dur_ns: Int,
        new_work: Optional[Int],
        extra_alloc: Optional[ThreadTraffic],
        breached: Bool,
        trigger_hit: Bool,
    ) -> Optional[HeldExportFrame]:
        """Backfills a post-encoded stage duration, allocations and total work onto the retained
        frame with `seq` (or the newest frame when `seq` is None)."""
        var stage_idx_opt = stage_index(stage)
        if not stage_idx_opt:
            return None
        var stage_idx = stage_idx_opt.value()
        var count = len(self.items)
        if self.len == 0 or count == 0:
            return None
        var add_us = nanos_to_us_round(dur_ns)
        for offset in range(self.len - 1, -1, -1):
            var idx = (self.head + offset) % count
            var matches = True
            if seq:
                matches = self.items[idx].seq == seq.value()
            if matches:
                self.items[idx].add_stage_us(stage_idx, add_us)
                if new_work:
                    self.items[idx].set_work_and_breach(new_work.value(), breached, trigger_hit)
                if extra_alloc:
                    self.items[idx].add_ui_alloc(extra_alloc.value())
                    self.stage_alloc.add_stage_traffic(stage, extra_alloc.value())
                var frame = self.items[idx].copy()
                var top_system = frame.top_system_from(self.top_systems)
                var whole_why = frame.whole_why_from(self.whole_reasons)
                return Optional[HeldExportFrame](HeldExportFrame(frame, top_system, whole_why))
        return None

    def copy_to_vec(self) -> List[ExportFrame]:
        """Chronological copy of the retained frames (oldest first)."""
        var out = List[ExportFrame]()
        if self.len == 0:
            return out^
        var first_len = min(len(self.items) - self.head, self.len)
        for i in range(first_len):
            out.append(self.items[self.head + i].copy())
        var rem = self.len - first_len
        for i in range(rem):
            out.append(self.items[i].copy())
        return out^

    def clear(mut self):
        self.items = List[ExportFrame]()
        self.top_systems = List[String]()
        self.whole_reasons = List[String]()
        self.head = 0
        self.len = 0
        self.outcome_counts = List[Int]()
        for _ in range(3):
            self.outcome_counts.append(0)
        self.omitted_quiet_attempts = 0
        self.omitted_unchanged = 0
        self.omitted_skipped = 0
        self.gate_skips = GateSkipCounts()
        self.memo_cache = CacheCounts()
        self.paint_cache = CacheCounts()
        self.host_unavailable_count = 0
        self.stage_alloc = StageAlloc()

    def is_empty(self) -> Bool:
        return self.len == 0


@fieldwise_init
struct RingEvent(Copyable, ImplicitlyCopyable):
    """Lifecycle event. Fields are used per `tag` (see `ExportRingState.step`)."""

    var tag: Int
    var active: Bool
    var visible: Bool
    var frozen: Bool
    var capacity: Int


struct ExportRingState(Copyable):
    """Lifecycle state machine for the export ring (no heap when Inactive or Dormant)."""

    var tag: Int
    var capacity: Int
    var gate_skips: GateSkipCounts
    var ring: ExportRing

    def __init__(out self):
        self.tag = STATE_INACTIVE
        self.capacity = 0
        self.gate_skips = GateSkipCounts()
        self.ring = ExportRing()

    def _materialize(mut self, capacity: Int, gate_skips: GateSkipCounts) -> Bool:
        """Dormant/Inactive -> Active with a fresh ring of `capacity`; returns whether it is now Active."""
        var ring = ExportRing.try_new(capacity)
        if ring:
            var r = ring.value().copy()
            r.with_gate_skips(gate_skips)
            self.ring = r^
            self.tag = STATE_ACTIVE
            return True
        self.ring = ExportRing()
        self.tag = STATE_INACTIVE
        return False

    def step(mut self, event: RingEvent):
        if event.tag == EVENT_SET_RECORDING and event.active:
            if self.tag == STATE_INACTIVE:
                if event.capacity == 0:
                    self.tag = STATE_INACTIVE
                elif event.visible:
                    _ = self._materialize(event.capacity, GateSkipCounts())
                else:
                    self.tag = STATE_DORMANT
                    self.capacity = event.capacity
                    self.gate_skips = GateSkipCounts()
            elif self.tag == STATE_DORMANT:
                var gate_skips = self.gate_skips.copy()
                if event.capacity == 0:
                    self.tag = STATE_INACTIVE
                elif event.visible:
                    _ = self._materialize(event.capacity, gate_skips)
                else:
                    self.tag = STATE_DORMANT
                    self.capacity = event.capacity
                    self.gate_skips = gate_skips
            else:
                # Active or PreservedWhileFrozen keep their ring.
                self.tag = STATE_ACTIVE
            return

        if event.tag == EVENT_SET_RECORDING:
            if self.tag == STATE_INACTIVE or self.tag == STATE_DORMANT:
                self.tag = STATE_INACTIVE
            elif event.frozen:
                self.tag = STATE_PRESERVED
            else:
                self.tag = STATE_INACTIVE
                self.ring = ExportRing()
            return

        if event.tag == EVENT_HIDE_UNFROZEN:
            if self.tag == STATE_ACTIVE and self.ring.is_empty():
                self.capacity = self.ring.capacity
                self.gate_skips = self.ring.gate_skips.copy()
                self.tag = STATE_DORMANT
                self.ring = ExportRing()
            return

        if event.tag == EVENT_SHOW:
            if self.tag == STATE_DORMANT:
                var cap = self.capacity
                var gs = self.gate_skips.copy()
                _ = self._materialize(cap, gs)
            return

        if event.tag == EVENT_RELEASE:
            self.tag = STATE_INACTIVE
            self.ring = ExportRing()
            return

        if event.tag == EVENT_UNFREEZE:
            if self.tag == STATE_PRESERVED:
                self.tag = STATE_INACTIVE
                self.ring = ExportRing()
            elif self.tag == STATE_ACTIVE and not event.visible and self.ring.is_empty():
                self.capacity = self.ring.capacity
                self.gate_skips = self.ring.gate_skips.copy()
                self.tag = STATE_DORMANT
                self.ring = ExportRing()
            elif self.tag == STATE_DORMANT and event.visible:
                var cap = self.capacity
                var gs = self.gate_skips.copy()
                _ = self._materialize(cap, gs)
            return

        if event.tag == EVENT_CLEAR:
            if self.tag == STATE_INACTIVE:
                pass
            elif self.tag == STATE_DORMANT:
                self.gate_skips = GateSkipCounts()
            elif self.tag == STATE_ACTIVE:
                if event.visible:
                    self.ring.clear()
                else:
                    self.capacity = self.ring.capacity
                    self.gate_skips = GateSkipCounts()
                    self.tag = STATE_DORMANT
                    self.ring = ExportRing()
            else:
                self.tag = STATE_INACTIVE
                self.ring = ExportRing()
            return

    def record_gate_skip(mut self, code: FramePacingCode):
        if self.tag == STATE_ACTIVE:
            self.ring.record_gate_skip(code)
        elif self.tag == STATE_DORMANT:
            self.gate_skips.record(code)

    def gate_skips_value(self) -> GateSkipCounts:
        if self.tag == STATE_ACTIVE or self.tag == STATE_PRESERVED:
            return self.ring.gate_skips.copy()
        if self.tag == STATE_DORMANT:
            return self.gate_skips.copy()
        return GateSkipCounts()

    def materialize(mut self) -> Bool:
        """Dormant -> Active (fallible allocation); returns whether it materialized."""
        if self.tag == STATE_DORMANT:
            var cap = self.capacity
            var gs = self.gate_skips.copy()
            return self._materialize(cap, gs)
        return False

    def has_active(self) -> Bool:
        return self.tag == STATE_ACTIVE

    def is_allocated(self) -> Bool:
        return self.tag == STATE_ACTIVE or self.tag == STATE_PRESERVED

    def readable(self) -> Bool:
        """Whether `ring` may be read (Active or PreservedWhileFrozen)."""
        return self.is_allocated()

    def len_value(self) -> Int:
        if self.readable():
            return self.ring.len
        return 0
