# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/chrome_trace/mod.rs
# (with the payload types from src/chrome_trace/build_events.rs: PipelineBuildTrace, LayerTargetAllocTrace,
# PresentWaitKind, PresentWaitTrace)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Chrome Trace recorder: payload types, `TraceEvent`, `ChromeTraceRecorder` (record_* and observe)
and `ChromeTraceExport` (step 149.16, partial).

Plan cycle resolution (2026-12-28, scratchpad plan copy only): `TraceEventKind` holds the payloads
and `build_events` (149.18) imports the recorder, so the payload structs live here.

Deferred in this part (one marker each in the code):
- `WindowMonitor` impl block (`set_trace_recording`, `capture_chrome_trace`, trace accessors): lands
  with `WindowMonitor` in 149.15 (Mojo cannot split an impl across modules).
- `retained_bytes` (Rust `size_of` and `Vec::capacity`): returns 0.
- JSON writer (`write_chrome_trace_json`, `write_event`) lives in `json.mojo`, which imports this module.
"""
from std.collections import Optional
from std.time import perf_counter_ns

from rune_perf_monitor.export_ring.mod import outcome_index
from rune_perf_monitor.spans.mod import nanos_to_us_round_u64
from rune_perf_monitor.stages import EXPORT_STAGE_COUNT, MAX_STACK_DEPTH, stage_index
from rune_present.build import (
    FrameAcquireTiming,
    LayerTargetAllocEvent,
    ObservationSpan,
    PipelineBuildEvent,
    PresentWorkerTiming,
)
from rune_present.encoded_types import FrameCacheCounts, FrameOutcome, FrameSkip
from rune_present.gpu import FrameGpuStats, GpuMeta
from rune_present.scope_state import FrameObservation
from rune_present.stage import FrameStage, StageBoundary


comptime PRESENT_WAIT_ACQUIRE_WORKER: Int = 0
comptime PRESENT_WAIT_ACQUIRE_IMAGE: Int = 1
comptime PRESENT_WAIT_WORKER_SUBMIT: Int = 2
comptime PRESENT_WAIT_WORKER_PRESENT: Int = 3


@fieldwise_init
struct PipelineBuildTrace(Copyable, ImplicitlyCopyable, Equatable):
    """Recorded pipeline compilation span (`PipelineBuildTrace`, inline, no heap in Rust)."""

    var key: String
    var dur_ns: Int
    var warm_thread: Bool
    var precompiled: Bool
    var seq: Optional[Int]

    def __eq__(self, o: PipelineBuildTrace) -> Bool:
        return (
            self.key == o.key and self.dur_ns == o.dur_ns and self.warm_thread == o.warm_thread
            and self.precompiled == o.precompiled and self.seq == o.seq
        )


@fieldwise_init
struct LayerTargetAllocTrace(Copyable, ImplicitlyCopyable, Equatable):
    """Offscreen layer-target allocation or pool-reuse marker (`LayerTargetAllocTrace`)."""

    var width: Int
    var height: Int
    var format: String
    var bytes: Int
    var reused_pool: Bool
    var seq: Optional[Int]

    def __eq__(self, o: LayerTargetAllocTrace) -> Bool:
        return (
            self.width == o.width and self.height == o.height and self.format == o.format
            and self.bytes == o.bytes and self.reused_pool == o.reused_pool and self.seq == o.seq
        )


@fieldwise_init
struct PresentWaitTrace(Copyable, ImplicitlyCopyable, Equatable):
    """Acquire-wait or `PresentWorker` span (`PresentWaitTrace`). `kind` is a `PRESENT_WAIT_*` code."""

    var kind: Int
    var seq: Int
    var waited_on_seq: Optional[Int]
    var dur_ns: Int

    def is_worker_track(self) -> Bool:
        """`PresentWaitKind::is_worker_track`: WorkerSubmit or WorkerPresent."""
        return self.kind == PRESENT_WAIT_WORKER_SUBMIT or self.kind == PRESENT_WAIT_WORKER_PRESENT

    def __eq__(self, o: PresentWaitTrace) -> Bool:
        return (
            self.kind == o.kind and self.seq == o.seq and self.waited_on_seq == o.waited_on_seq
            and self.dur_ns == o.dur_ns
        )


# ---------------------------------------------------------------------------------------------
# Trace events (`TraceEventKind` is a tag plus one optional payload per variant: Mojo 1.3 unions
# hold no Optional-of-struct payload cleanly for this use, and the payloads are small).
# ---------------------------------------------------------------------------------------------

comptime KIND_STAGE: Int = 0
comptime KIND_ENCODED: Int = 1
comptime KIND_GPU_FRAME: Int = 2
comptime KIND_PIPELINE_BUILD: Int = 3
comptime KIND_LAYER_TARGET_ALLOC: Int = 4
comptime KIND_PRESENT_WAIT: Int = 5
comptime KIND_INTERRUPTED: Int = 6

comptime SKIP_TIMEOUT: Int = 0
comptime SKIP_COVERED: Int = 1
comptime SKIP_SURFACE: Int = 2

comptime DEFAULT_TRACE_CAPACITY: Int = 16_384
comptime RECENT_ENCODED_CAP: Int = 64


@fieldwise_init
struct StageSpanTrace(Copyable, ImplicitlyCopyable):
    """Complete CPU stage span (`TraceEventKind::Stage`)."""

    var stage_idx: Int
    var seq: Optional[Int]
    var dur_ns: Int


@fieldwise_init
struct EncodedMarkerTrace(Copyable, ImplicitlyCopyable):
    """Frame encoded summary marker (`TraceEventKind::Encoded`)."""

    var seq: Int
    var outcome: Int
    var skip_reason: Optional[Int]
    var update_ms: Optional[Float64]
    var encode_ms: Optional[Float64]
    var refresh_hz: Optional[Float64]
    var input_to_frame_us: Optional[Int]
    var cache: Optional[FrameCacheCounts]
    var gpu_stats: Optional[FrameGpuStats]


@fieldwise_init
struct GpuFrameSpanTrace(Copyable, ImplicitlyCopyable):
    """GPU render execution span (`TraceEventKind::GpuFrame`)."""

    var seq: Int
    var gpu_us: Int
    var draw_calls: Optional[Int]
    var render_passes: Optional[Int]
    var damage_pct: Optional[Int]


struct TraceEventKind(Copyable, ImplicitlyCopyable):
    """Tagged `TraceEventKind`: `tag` selects which optional payload is set."""

    var tag: Int
    var stage: Optional[StageSpanTrace]
    var encoded: Optional[EncodedMarkerTrace]
    var gpu: Optional[GpuFrameSpanTrace]
    var pipeline: Optional[PipelineBuildTrace]
    var layer: Optional[LayerTargetAllocTrace]
    var present: Optional[PresentWaitTrace]

    def __init__(out self, tag: Int):
        self.tag = tag
        self.stage = None
        self.encoded = None
        self.gpu = None
        self.pipeline = None
        self.layer = None
        self.present = None


@fieldwise_init
struct TraceEvent(Copyable, ImplicitlyCopyable):
    var order: Int
    var ts_ns: Int
    var kind: TraceEventKind

    def sort_phase(self) -> Int:
        """Phase rank in `TraceEvent::sort_key`: duration-bearing spans sort before markers."""
        if self.kind.tag == KIND_ENCODED or self.kind.tag == KIND_LAYER_TARGET_ALLOC or self.kind.tag == KIND_INTERRUPTED:
            return 1
        return 0

    def sort_dur(self) -> Int:
        if self.kind.tag == KIND_STAGE:
            return self.kind.stage.value().dur_ns
        if self.kind.tag == KIND_PIPELINE_BUILD:
            return self.kind.pipeline.value().dur_ns
        if self.kind.tag == KIND_PRESENT_WAIT:
            return self.kind.present.value().dur_ns
        if self.kind.tag == KIND_GPU_FRAME:
            return self.kind.gpu.value().gpu_us * 1_000
        return 0


def _event_before(a: TraceEvent, b: TraceEvent) -> Bool:
    """`(ts_ns, phase_rank, Reverse(dur_ns), order)` ordering of `TraceEvent::sort_key`."""
    if a.ts_ns != b.ts_ns:
        return a.ts_ns < b.ts_ns
    if a.sort_phase() != b.sort_phase():
        return a.sort_phase() < b.sort_phase()
    if a.sort_dur() != b.sort_dur():
        return a.sort_dur() > b.sort_dur()
    return a.order < b.order


def _sort_events(events: List[TraceEvent]) -> List[TraceEvent]:
    """Stable bottom-up merge sort by `_event_before` (keys are unique via `order`)."""
    var n = len(events)
    var src = events.copy()
    var width = 1
    while width < n:
        var dst = List[TraceEvent]()
        var lo = 0
        while lo < n:
            var mid = min(lo + width, n)
            var hi = min(lo + 2 * width, n)
            var i = lo
            var j = mid
            while i < mid and j < hi:
                if _event_before(src[j], src[i]):
                    dst.append(src[j])
                    j += 1
                else:
                    dst.append(src[i])
                    i += 1
            while i < mid:
                dst.append(src[i])
                i += 1
            while j < hi:
                dst.append(src[j])
                j += 1
            lo = hi
        src = dst^
        width *= 2
    return src^


@fieldwise_init
struct OpenStage(Copyable, ImplicitlyCopyable):
    var stage_idx: Int
    var seq: Optional[Int]
    var start_ns: Int
    var open_order: Int


@fieldwise_init
struct RecentEncoded(Copyable, ImplicitlyCopyable):
    var seq: Int
    var ts_ns: Int
    var gpu_stats: Optional[FrameGpuStats]


def _opt_int_eq(a: Optional[Int], b: Optional[Int]) -> Bool:
    if a and b:
        return a.value() == b.value()
    return (not a) and (not b)


def _skip_code(skip: FrameSkip) -> Int:
    if skip == FrameSkip.Timeout:
        return SKIP_TIMEOUT
    if skip == FrameSkip.Covered:
        return SKIP_COVERED
    return SKIP_SURFACE


def _stage_slot(stage: FrameStage) -> Int:
    var idx = stage_index(stage)
    if idx:
        return idx.value()
    return EXPORT_STAGE_COUNT - 1


def _outcome_code(outcome: FrameOutcome) -> Int:
    return outcome_index(outcome)


@fieldwise_init
struct ChromeTraceExport(Copyable):
    """Owned Chrome Trace snapshot (`ChromeTraceExport`). Serialize with `json.chrome_trace_to_json`.

    Fields are `_`-prefixed because the accessor methods share the Rust names.
    """

    var _process_name: String
    var _thread_name: String
    var _capacity: Int
    var _dropped_events: Int
    var _unmatched_gpu_times: Int
    var _gpu_meta: Optional[GpuMeta]
    var _events: List[TraceEvent]

    def with_process_name(self, name: String) -> ChromeTraceExport:
        var out = self.copy()
        out._process_name = name
        return out^

    def with_thread_name(self, name: String) -> ChromeTraceExport:
        var out = self.copy()
        out._thread_name = name
        return out^

    def event_count(self) -> Int:
        return len(self._events)

    def dropped_events(self) -> Int:
        return self._dropped_events

    def unmatched_gpu_times(self) -> Int:
        return self._unmatched_gpu_times

    def capacity(self) -> Int:
        return self._capacity

    def process_name(self) -> String:
        return self._process_name

    def thread_name(self) -> String:
        return self._thread_name

    def has_gpu_meta(self) -> Bool:
        return Bool(self._gpu_meta)

    def gpu_meta(self) -> Optional[GpuMeta]:
        return self._gpu_meta.copy()

    def events(self) -> List[TraceEvent]:
        return self._events.copy()


@fieldwise_init
struct ChromeTraceRecorder(Copyable):
    """Opt-in bounded frame timeline recorder (`ChromeTraceRecorder`).

    Deviations (Mojo 1.3, single-threaded):
    - `Instant` is `Int` nanoseconds (the `rune_present` convention); every `at` parameter is `Int`.
    - `rune::time::now()` (the `LayerTargetAllocated` arm) is `perf_counter_ns()`.
    - The `Box<ChromeTraceRecorder>` slot and `WindowMonitor` impl (`set_trace_recording`,
      `capture_chrome_trace`) are not here: Mojo cannot split an impl across modules, so they
      land with `WindowMonitor` (149.15).
    - The ring is a `List` that grows to `cap` and then wraps; Rust's `try_reserve` clamp is not
      reproduced (Mojo lists cannot fail to grow here).
    - `retained_bytes` (Rust `size_of` and `Vec::capacity`) is DEFERRED: returns 0.
    """

    var recording: Bool
    var cap: Int
    var allocated: Bool
    var items: List[TraceEvent]
    var head: Int
    var ring_dropped: Int
    var epoch: Optional[Int]
    var last_ts_ns: Int
    var next_order: Int
    var open: List[OpenStage]
    var recent: List[Optional[RecentEncoded]]
    var recent_next: Int
    var gpu_meta: Optional[GpuMeta]
    var dropped_unallocated: Int
    var unmatched_count: Int

    @staticmethod
    def new(capacity: Int) -> ChromeTraceRecorder:
        var recent = List[Optional[RecentEncoded]]()
        for _ in range(RECENT_ENCODED_CAP):
            recent.append(Optional[RecentEncoded]())
        return ChromeTraceRecorder(
            False, capacity, False, List[TraceEvent](), 0, 0, None, 0, 0,
            List[OpenStage](), recent^, 0, None, 0, 0,
        )

    @staticmethod
    def with_default_capacity() -> ChromeTraceRecorder:
        return ChromeTraceRecorder.new(DEFAULT_TRACE_CAPACITY)

    def set_recording(mut self, active: Bool):
        """Enables or pauses recording. Enabling lazily allocates the ring (`capacity > 0`)."""
        var enable = active and self.cap > 0
        self.recording = enable
        if enable:
            self.allocated = True
        else:
            self.open = List[OpenStage]()

    def is_recording(self) -> Bool:
        return self.recording

    def is_allocated(self) -> Bool:
        return self.allocated

    def capacity(self) -> Int:
        return self.cap

    def len(self) -> Int:
        return len(self.items)

    def is_empty(self) -> Bool:
        return len(self.items) == 0

    def dropped_events(self) -> Int:
        return self.dropped_unallocated + self.ring_dropped

    def unmatched_gpu_times(self) -> Int:
        return self.unmatched_count

    def retained_bytes(self) -> Int:
        """DEFERRED: Rust `size_of` and `Vec::capacity` have no Mojo equivalent. Returns 0."""
        return 0

    def clear(mut self):
        """Clears events and the timeline origin; keeps the ring allocation."""
        self.items = List[TraceEvent]()
        self.head = 0
        self.ring_dropped = 0
        self.epoch = None
        self.last_ts_ns = 0
        self.next_order = 0
        self.open = List[OpenStage]()
        for i in range(RECENT_ENCODED_CAP):
            self.recent[i] = Optional[RecentEncoded]()
        self.recent_next = 0
        self.dropped_unallocated = 0
        self.unmatched_count = 0

    def release(mut self):
        """Stops recording and drops the ring and cached GPU meta."""
        self.recording = False
        self.allocated = False
        self.gpu_meta = None
        self.clear()

    def observe(mut self, event: FrameObservation):
        """Records one `FrameObservation` when recording is enabled."""
        if not self.recording:
            return
        match event:
            case FrameObservation.Stage(ev):
                self.record_stage_parts(ev.at(), ev.stage(), ev.boundary(), ev.seq())
            case FrameObservation.Encoded(enc):
                self.record_encoded_parts(
                    enc.at, enc.seq, enc.outcome, enc.skipped, enc.update_ms, enc.encode_ms,
                    enc.refresh_hz, enc.input_to_frame, enc.cache_counts, enc.gpu_stats,
                )
            case FrameObservation.GpuTime(gt):
                var taken = self.take_encoded(gt.seq)
                if not taken:
                    self.unmatched_count += 1
                    return
                var entry = taken.value()
                var draw: Optional[Int] = None
                var passes: Optional[Int] = None
                var damage: Optional[Int] = None
                if entry.gpu_stats:
                    var s = entry.gpu_stats.value()
                    draw = Optional[Int](s.draw_calls)
                    passes = Optional[Int](s.render_passes)
                    damage = Optional[Int](s.damage_pct)
                self.push_event(
                    entry.ts_ns,
                    _gpu_kind(GpuFrameSpanTrace(gt.seq, gt.gpu_us, draw, passes, damage)),
                )
            case FrameObservation.GpuMeta(meta):
                self.gpu_meta = Optional[GpuMeta](meta.copy())
            case FrameObservation.PipelineBuilt(ev):
                self.record_pipeline_build(ev)
            case FrameObservation.LayerTargetAllocated(ev):
                self.record_layer_target_alloc_at(perf_counter_ns_int(), ev)
            case FrameObservation.Acquire(ev):
                self.record_frame_acquire(ev)
            case FrameObservation.PresentWorker(ev):
                self.record_present_worker(ev)
            case FrameObservation.Interrupted():
                self.open = List[OpenStage]()
                self.push_event(self.last_ts_ns, _interrupted_kind())
            case _:
                pass

    def snapshot(self) -> ChromeTraceExport:
        return self.snapshot_with_gpu_meta(self.gpu_meta.copy())

    def snapshot_with_gpu_meta(self, fallback_gpu_meta: Optional[GpuMeta]) -> ChromeTraceExport:
        """`snapshot_with_gpu_meta`: the recorder's own meta wins over the fallback."""
        var ordered = List[TraceEvent]()
        var n = len(self.items)
        if n > 0:
            if n < self.cap:
                ordered = self.items.copy()
            else:
                for k in range(n):
                    ordered.append(self.items[(self.head + k) % n])
        var meta = self.gpu_meta.copy()
        if not meta:
            meta = fallback_gpu_meta.copy()
        return ChromeTraceExport(
            "Rune", "UI", self.cap, self.dropped_events(), self.unmatched_count, meta^,
            _sort_events(ordered),
        )

    def rel_ns(mut self, at: Int) -> Int:
        if not self.epoch:
            self.epoch = Optional[Int](at)
        var base = self.epoch.value()
        var ns = max(0, at - base)
        if ns > self.last_ts_ns:
            self.last_ts_ns = ns
        return ns

    def alloc_order(mut self) -> Int:
        var order = self.next_order
        self.next_order += 1
        return order

    def push_event_ordered(mut self, order: Int, ts_ns: Int, kind: TraceEventKind):
        if not self.allocated:
            self.dropped_unallocated += 1
            return
        var ev = TraceEvent(order, ts_ns, kind)
        if len(self.items) < self.cap:
            self.items.append(ev)
        else:
            self.items[self.head] = ev
            self.head = (self.head + 1) % self.cap
            self.ring_dropped += 1

    def push_event(mut self, ts_ns: Int, kind: TraceEventKind):
        var order = self.alloc_order()
        self.push_event_ordered(order, ts_ns, kind)

    def record_encoded_ts(mut self, seq: Int, ts_ns: Int, gpu_stats: Optional[FrameGpuStats]):
        self.recent[self.recent_next] = Optional[RecentEncoded](RecentEncoded(seq, ts_ns, gpu_stats))
        self.recent_next = (self.recent_next + 1) % RECENT_ENCODED_CAP

    def take_encoded(mut self, seq: Int) -> Optional[RecentEncoded]:
        """Removes every slot with `seq`; the newest match is returned (Rust `take_encoded`)."""
        var found = Optional[RecentEncoded]()
        for k in range(RECENT_ENCODED_CAP):
            var idx = (self.recent_next + RECENT_ENCODED_CAP - 1 - k) % RECENT_ENCODED_CAP
            var slot = self.recent[idx]
            if slot and slot.value().seq == seq:
                self.recent[idx] = Optional[RecentEncoded]()
                if not found:
                    found = slot
        return found

    def anchor_epoch(mut self, start: Int):
        """Shifts recorded timestamps forward when a span starts before the current epoch."""
        if not self.epoch:
            self.epoch = Optional[Int](start)
            return
        var prev = self.epoch.value()
        if start >= prev:
            return
        var shift = prev - start
        for i in range(len(self.items)):
            self.items[i].ts_ns += shift
        for i in range(len(self.open)):
            self.open[i].start_ns += shift
        for i in range(RECENT_ENCODED_CAP):
            var slot = self.recent[i]
            if slot:
                var e = slot.value()
                e.ts_ns += shift
                self.recent[i] = Optional[RecentEncoded](e)
        self.last_ts_ns += shift
        self.epoch = Optional[Int](start)

    def record_stage_parts(mut self, at: Int, stage: FrameStage, boundary: StageBoundary, seq: Optional[Int]):
        if not self.recording:
            return
        var ts_ns = self.rel_ns(at)
        var stage_idx = _stage_slot(stage)
        if boundary == StageBoundary.Begin:
            if len(self.open) < MAX_STACK_DEPTH:
                var open_order = self.alloc_order()
                self.open.append(OpenStage(stage_idx, seq, ts_ns, open_order))
            else:
                self.dropped_unallocated += 1
            return
        var found = -1
        var i = len(self.open) - 1
        while i >= 0:
            if self.open[i].stage_idx == stage_idx and _opt_int_eq(self.open[i].seq, seq):
                found = i
                break
            i -= 1
        if found < 0:
            return
        var orphaned = len(self.open) - found - 1
        if orphaned > 0:
            self.dropped_unallocated += orphaned
        var o = self.open[found]
        while len(self.open) > found:
            _ = self.open.pop()
        var dur_ns = max(0, ts_ns - o.start_ns)
        self.push_event_ordered(
            o.open_order, o.start_ns, _stage_kind(StageSpanTrace(stage_idx, o.seq, dur_ns))
        )

    def record_encoded_parts(
        mut self,
        at: Int,
        seq: Int,
        outcome: FrameOutcome,
        skipped: Optional[FrameSkip],
        update_ms: Optional[Float64],
        encode_ms: Optional[Float64],
        refresh_hz: Optional[Float64],
        input_to_frame: Optional[Int],
        cache: Optional[FrameCacheCounts],
        gpu_stats: Optional[FrameGpuStats],
    ):
        if not self.recording:
            return
        var ts_ns = self.rel_ns(at)
        var inline_gpu = False
        if gpu_stats:
            inline_gpu = Bool(gpu_stats.value().gpu_us)
        if outcome == FrameOutcome.Drawn and not inline_gpu:
            self.record_encoded_ts(seq, ts_ns, gpu_stats)
        var input_us: Optional[Int] = None
        if input_to_frame:
            input_us = Optional[Int](nanos_to_us_round_u64(input_to_frame.value()))
        var skip_code: Optional[Int] = None
        if skipped:
            skip_code = Optional[Int](_skip_code(skipped.value()))
        self.push_event(
            ts_ns,
            _encoded_kind(
                EncodedMarkerTrace(
                    seq, _outcome_code(outcome), skip_code, update_ms, encode_ms, refresh_hz,
                    input_us, cache, gpu_stats,
                )
            ),
        )
        if gpu_stats:
            var gs = gpu_stats.value()
            if gs.gpu_us:
                self.push_event(
                    ts_ns,
                    _gpu_kind(
                        GpuFrameSpanTrace(
                            seq, gs.gpu_us.value(), Optional[Int](gs.draw_calls),
                            Optional[Int](gs.render_passes), Optional[Int](gs.damage_pct),
                        )
                    ),
                )

    def record_pipeline_build(mut self, ev: PipelineBuildEvent):
        if not self.recording:
            return
        self.record_pipeline_build_at(ev.completed_at, ev)

    def record_pipeline_build_at(mut self, at: Int, ev: PipelineBuildEvent):
        if not self.recording:
            return
        var end_ns = self.rel_ns(at)
        var dur_ns = max(0, ev.duration)
        var start_ns = max(0, end_ns - dur_ns)
        self.push_event(
            start_ns,
            _pipeline_kind(PipelineBuildTrace(ev.key, dur_ns, ev.warm_thread, ev.precompiled, ev.seq)),
        )

    def record_layer_target_alloc(mut self, ev: LayerTargetAllocEvent):
        if not self.recording:
            return
        self.record_layer_target_alloc_at(perf_counter_ns_int(), ev)

    def record_layer_target_alloc_at(mut self, at: Int, ev: LayerTargetAllocEvent):
        if not self.recording:
            return
        var ts_ns = self.rel_ns(at)
        self.push_event(
            ts_ns,
            _layer_kind(
                LayerTargetAllocTrace(ev.width, ev.height, ev.format, ev.bytes, ev.reused_pool, ev.seq)
            ),
        )

    def record_present_span(
        mut self, kind: Int, seq: Int, waited_on_seq: Optional[Int], span: ObservationSpan
    ):
        var dur_ns = max(0, span.duration)
        var start_ns: Int
        var start = span.completed_at - dur_ns
        if start >= 0:
            self.anchor_epoch(start)
            start_ns = self.rel_ns(start)
            _ = self.rel_ns(span.completed_at)
        else:
            start_ns = max(0, self.rel_ns(span.completed_at) - dur_ns)
        self.push_event(
            start_ns,
            _present_kind(PresentWaitTrace(kind, seq, waited_on_seq, dur_ns)),
        )

    def record_frame_acquire(mut self, ev: FrameAcquireTiming):
        if not self.recording:
            return
        if ev.prev_worker_wait:
            self.record_present_span(
                PRESENT_WAIT_ACQUIRE_WORKER, ev.seq, ev.waited_on_seq, ev.prev_worker_wait.value()
            )
        if ev.image_wait:
            self.record_present_span(
                PRESENT_WAIT_ACQUIRE_IMAGE, ev.seq, None, ev.image_wait.value()
            )

    def record_present_worker(mut self, ev: PresentWorkerTiming):
        if not self.recording:
            return
        if ev.submit:
            self.record_present_span(PRESENT_WAIT_WORKER_SUBMIT, ev.seq, None, ev.submit.value())
        if ev.present:
            self.record_present_span(PRESENT_WAIT_WORKER_PRESENT, ev.seq, None, ev.present.value())


def perf_counter_ns_int() -> Int:
    return Int(perf_counter_ns())


def _stage_kind(p: StageSpanTrace) -> TraceEventKind:
    var k = TraceEventKind(KIND_STAGE)
    k.stage = Optional[StageSpanTrace](p)
    return k^


def _encoded_kind(p: EncodedMarkerTrace) -> TraceEventKind:
    var k = TraceEventKind(KIND_ENCODED)
    k.encoded = Optional[EncodedMarkerTrace](p)
    return k^


def _gpu_kind(p: GpuFrameSpanTrace) -> TraceEventKind:
    var k = TraceEventKind(KIND_GPU_FRAME)
    k.gpu = Optional[GpuFrameSpanTrace](p)
    return k^


def _pipeline_kind(p: PipelineBuildTrace) -> TraceEventKind:
    var k = TraceEventKind(KIND_PIPELINE_BUILD)
    k.pipeline = Optional[PipelineBuildTrace](p)
    return k^


def _layer_kind(p: LayerTargetAllocTrace) -> TraceEventKind:
    var k = TraceEventKind(KIND_LAYER_TARGET_ALLOC)
    k.layer = Optional[LayerTargetAllocTrace](p)
    return k^


def _present_kind(p: PresentWaitTrace) -> TraceEventKind:
    var k = TraceEventKind(KIND_PRESENT_WAIT)
    k.present = Optional[PresentWaitTrace](p)
    return k^


def _interrupted_kind() -> TraceEventKind:
    return TraceEventKind(KIND_INTERRUPTED)
