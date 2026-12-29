# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/spans/machine.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Explicit per-attempt host sub-span state machine, lazy scratch buffers, and the window handle.

Deviations (Mojo 1.3, single-threaded):
- The Rust `Arc<Mutex<HostSpanScratch>>` handle is a plain owned `HostSpanHandle` (no lock:
  `try_lock` never reports `WouldBlock` without threads, so every `try_lock` is `Some`).
- The gate is `rune_present.stage.GateRegistry` plus an `Int` gate handle; methods that check
  it take the registry (`gates`) explicitly.
- `NEXT_MONITOR_ID` (a static atomic) is `next_monitor_id(mut counter)`; the caller owns the counter.
- `ScratchState`, `ScratchEvent` and `StepResult` are tagged structs (Rust enums with payloads).
- `accum_ns` is a flat `List[Int]` (`slot * 16 + span`) with `accum_present` for `Option::Some`.
- Closure entry points (`record_host_span`, `record_host_span_at`, `record_host_span_with_clock`,
  `SpanGuard` Drop) need closures or destructors: DEFERRED. Use `enter_span_at` / `exit_span_at`.
- Seq and stage depth counters are `Int` (Rust `u64`/`u8`); the wrapping of `next_entry_id` and
  `generation` is not reproduced (overflow needs 2^32 / 2^64 events).
"""
from std.collections import Optional
from rune_perf_monitor.stages import EXPORT_STAGE_COUNT, KNOWN_STAGES, MAX_STACK_DEPTH, stage_index
from rune_perf_monitor.spans.mod import (
    HostAttribution,
    HostSpanId,
    HostSpanInvalidReason,
    HostSpanSummary,
    HostSpanTable,
    HostSpanToken,
    MAX_HOST_SPANS,
    MAX_SPAN_DEPTH,
)
from rune_perf_monitor.spans.merge import finalize_accum, merge_summaries
from rune_present.stage import FrameStage, GateRegistry, StageBoundary

comptime OTHER_STAGE_SLOT: Int = KNOWN_STAGES
comptime ACCUM_CELLS: Int = EXPORT_STAGE_COUNT * MAX_HOST_SPANS

comptime ORIGIN_FROM_CLOSED: Int = 0
comptime ORIGIN_FROM_IDLE: Int = 1

comptime STATE_IDLE: Int = 0
comptime STATE_COLLECTING: Int = 1
comptime STATE_CLOSED: Int = 2
comptime STATE_POST_A11Y: Int = 3
comptime STATE_INVALID: Int = 4
comptime STATE_DETACHED: Int = 5

comptime EV_RESET: Int = 0
comptime EV_SET_TABLE: Int = 1
comptime EV_RELEASE_SCRATCH: Int = 2
comptime EV_DETACH: Int = 3
comptime EV_STAGE: Int = 4
comptime EV_INTERRUPTED: Int = 5
comptime EV_SPAN_ENTER: Int = 6
comptime EV_SPAN_EXIT: Int = 7
comptime EV_NOTE_POLL: Int = 8
comptime EV_SYSTEM_SAMPLE: Int = 9
comptime EV_ENCODED: Int = 10

comptime RESULT_NONE: Int = 0
comptime RESULT_ENTERED: Int = 1
comptime RESULT_DRAINED: Int = 2
comptime RESULT_POST_A11Y_CLOSED: Int = 3


def next_monitor_id(mut counter: Int) -> Int:
    """`alloc_monitor_id`: returns the next non-zero id from a caller-owned counter."""
    counter += 1
    if counter == 0:
        counter = 1
    return counter


def _stage_slot(stage: FrameStage) -> Int:
    var idx = stage_index(stage)
    if idx:
        return idx.value()
    return OTHER_STAGE_SLOT


def _opt_int_eq(a: Optional[Int], b: Optional[Int]) -> Bool:
    if not a and not b:
        return True
    if a and b:
        return a.value() == b.value()
    return False


struct OpenSpan(Copyable, ImplicitlyCopyable):
    """An open host span: its slot, the stage depth where it opened, and its entry id."""

    var id: Int
    var stage_depth: Int
    var entry_id: Int

    def __init__(out self):
        self.id = 0
        self.stage_depth = 0
        self.entry_id = 0

    def __init__(out self, id: Int, stage_depth: Int, entry_id: Int):
        self.id = id
        self.stage_depth = stage_depth
        self.entry_id = entry_id


struct Collecting(Copyable):
    """One collecting attempt (Rust `Collecting`)."""

    var generation: Int
    var seq: Int
    var stage_depth: Int
    var last_ts: Int
    var span_depth: Int
    var next_entry_id: Int
    var dirty_stages: Int
    var poll_count: Int
    var top_system: Optional[String]
    var top_system_ns: Int

    def __init__(out self):
        self.generation = 0
        self.seq = 0
        self.stage_depth = 0
        self.last_ts = 0
        self.span_depth = 0
        self.next_entry_id = 0
        self.dirty_stages = 0
        self.poll_count = 0
        self.top_system = None
        self.top_system_ns = 0

    @staticmethod
    def fresh(generation: Int, seq: Int, stage_depth: Int, at: Int) -> Collecting:
        var c = Collecting()
        c.generation = generation
        c.seq = seq
        c.stage_depth = stage_depth
        c.last_ts = at
        c.next_entry_id = 1
        return c^


struct PostOrigin(Copyable):
    """`PostA11yOrigin`: FromClosed(summary) or FromIdle(target_seq)."""

    var tag: Int
    var summary: HostSpanSummary
    var target_seq: Optional[Int]

    def __init__(out self):
        self.tag = ORIGIN_FROM_IDLE
        self.summary = HostSpanSummary()
        self.target_seq = None


struct ScratchState(Copyable):
    """Rust `ScratchState`: one struct with a `tag`; the fields each variant uses are set."""

    var tag: Int
    var collecting: Collecting
    var seq: Int
    var summary: HostSpanSummary
    var origin: PostOrigin
    var reason: HostSpanInvalidReason

    def __init__(out self):
        self.tag = STATE_IDLE
        self.collecting = Collecting()
        self.seq = 0
        self.summary = HostSpanSummary()
        self.origin = PostOrigin()
        self.reason = HostSpanInvalidReason.NoAttempt


struct ScratchEvent(Copyable):
    """Rust `ScratchEvent`: a tag plus the payload fields used by that tag."""

    var tag: Int
    var table: HostSpanTable
    var at: Int
    var stage: FrameStage
    var boundary: StageBoundary
    var seq: Optional[Int]
    var id: Int
    var token: HostSpanToken
    var name: String
    var dur_ns: Int

    def __init__(out self, tag: Int):
        self.tag = tag
        self.table = HostSpanTable()
        self.at = 0
        self.stage = FrameStage.Redraw
        self.boundary = StageBoundary.Begin
        self.seq = None
        self.id = 0
        self.token = HostSpanToken(0, 0, 0, 0, 0)
        self.name = String()
        self.dur_ns = 0


struct StepResult(Copyable):
    var tag: Int
    var token: HostSpanToken
    var attr: HostAttribution
    var seq: Optional[Int]
    var summary: HostSpanSummary

    def __init__(out self):
        self.tag = RESULT_NONE
        self.token = HostSpanToken(0, 0, 0, 0, 0)
        self.attr = HostAttribution(HostSpanInvalidReason.NoAttempt)
        self.seq = None
        self.summary = HostSpanSummary()


@fieldwise_init
struct PostA11yClosed(Copyable):
    """Result of a post-frame A11y close: the target seq and the summary."""

    var seq: Optional[Int]
    var summary: HostSpanSummary


struct ScratchBuffers(Copyable):
    """Monitor id, generation counter, table, stacks and the lazily allocated ns accumulator."""

    var monitor_id: Int
    var next_generation: Int
    var table: HostSpanTable
    var stage_stack: List[FrameStage]
    var span_stack: List[OpenSpan]
    var accum: List[Int]
    var accum_present: Bool

    def __init__(out self, monitor_id: Int, table: HostSpanTable):
        self.monitor_id = monitor_id
        self.next_generation = 0
        self.table = table.copy()
        self.stage_stack = List[FrameStage]()
        for _ in range(MAX_STACK_DEPTH):
            self.stage_stack.append(FrameStage.Redraw)
        self.span_stack = List[OpenSpan]()
        for _ in range(MAX_SPAN_DEPTH):
            self.span_stack.append(OpenSpan())
        self.accum = List[Int]()
        self.accum_present = False

    def alloc_generation(mut self) -> Int:
        self.next_generation = max(self.next_generation + 1, 1)
        return self.next_generation

    def ensure_accum(mut self):
        if not self.accum_present:
            self.accum = List[Int]()
            for _ in range(ACCUM_CELLS):
                self.accum.append(0)
            self.accum_present = True

    def drop_accum(mut self):
        self.accum = List[Int]()
        self.accum_present = False

    def clear_dirty(mut self, dirty_stages: Int):
        if not self.accum_present:
            return
        for slot in range(EXPORT_STAGE_COUNT):
            if (dirty_stages >> slot) & 1 == 0:
                continue
            for span_idx in range(MAX_HOST_SPANS):
                self.accum[slot * MAX_HOST_SPANS + span_idx] = 0


def charge(mut c: Collecting, at: Int, mut bufs: ScratchBuffers):
    """`Collecting::charge`: credits the nanoseconds since the last timestamp to the top span."""
    if at <= c.last_ts:
        return
    var delta_ns = at - c.last_ts
    c.last_ts = at
    if delta_ns == 0 or c.span_depth == 0 or c.stage_depth == 0 or bufs.table.is_empty():
        return
    var top_span = bufs.span_stack[c.span_depth - 1]
    if top_span.stage_depth != c.stage_depth:
        return
    var stage_slot = _stage_slot(bufs.stage_stack[c.stage_depth - 1])
    var span_idx = top_span.id
    bufs.ensure_accum()
    var cell = stage_slot * MAX_HOST_SPANS + span_idx
    bufs.accum[cell] = bufs.accum[cell] + delta_ns
    c.dirty_stages = c.dirty_stages | (1 << stage_slot)


def _finalize(c: Collecting, mut bufs: ScratchBuffers) -> HostSpanSummary:
    return finalize_accum(
        c.dirty_stages,
        c.poll_count,
        c.top_system,
        c.top_system_ns,
        bufs.table.len(),
        bufs.accum,
        bufs.accum_present,
    )


def _invalidate_for_origin(
    mut state: ScratchState,
    mut bufs: ScratchBuffers,
    has_origin: Bool,
    c: Collecting,
    reason: HostSpanInvalidReason,
) -> StepResult:
    bufs.clear_dirty(c.dirty_stages)
    if has_origin and state.origin.tag == ORIGIN_FROM_IDLE:
        state.tag = STATE_IDLE
    else:
        state.tag = STATE_INVALID
        state.seq = c.seq
        state.reason = reason
    return StepResult()


def _with_origin(
    mut state: ScratchState, has_origin: Bool, c: Collecting
):
    """Writes the collecting state back, as PostA11y when an origin is present."""
    state.collecting = c.copy()
    if has_origin:
        state.tag = STATE_POST_A11Y
    else:
        state.tag = STATE_COLLECTING


def _post_collecting(state: ScratchState) -> Bool:
    return state.tag == STATE_COLLECTING or state.tag == STATE_POST_A11Y


def step(mut state: ScratchState, event: ScratchEvent, mut bufs: ScratchBuffers) -> StepResult:
    """Single explicit transition function for per-attempt host sub-span attribution."""
    if state.tag == STATE_DETACHED:
        if event.tag == EV_ENCODED:
            var r = StepResult()
            r.tag = RESULT_DRAINED
            r.attr = HostAttribution(HostSpanInvalidReason.NoAttempt)
            return r^
        return StepResult()

    if event.tag == EV_DETACH:
        bufs.drop_accum()
        _ = bufs.alloc_generation()
        state.tag = STATE_DETACHED
        return StepResult()

    if event.tag == EV_RELEASE_SCRATCH:
        if state.tag == STATE_IDLE:
            bufs.drop_accum()
        return StepResult()

    if event.tag == EV_RESET or event.tag == EV_SET_TABLE:
        if state.tag == STATE_COLLECTING or state.tag == STATE_POST_A11Y:
            bufs.clear_dirty(state.collecting.dirty_stages)
        if event.tag == EV_SET_TABLE:
            bufs.table = event.table.copy()
            if event.table.is_empty():
                bufs.drop_accum()
        _ = bufs.alloc_generation()
        state.tag = STATE_IDLE
        return StepResult()

    if event.tag == EV_STAGE:
        var at = event.at
        var stage = event.stage
        var boundary = event.boundary
        var seq = event.seq
        if stage == FrameStage.A11y and boundary == StageBoundary.Begin:
            if state.tag == STATE_CLOSED and (not seq or seq.value() == state.seq):
                bufs.stage_stack[0] = FrameStage.A11y
                var origin = PostOrigin()
                origin.tag = ORIGIN_FROM_CLOSED
                origin.summary = state.summary.copy()
                state.origin = origin^
                state.collecting = Collecting.fresh(bufs.alloc_generation(), state.seq, 1, at)
                state.tag = STATE_POST_A11Y
                return StepResult()
            if state.tag == STATE_IDLE:
                bufs.stage_stack[0] = FrameStage.A11y
                var origin = PostOrigin()
                origin.tag = ORIGIN_FROM_IDLE
                origin.target_seq = seq
                state.origin = origin^
                var s = seq.value() if seq else 0
                state.collecting = Collecting.fresh(bufs.alloc_generation(), s, 1, at)
                state.tag = STATE_POST_A11Y
                return StepResult()

        if stage == FrameStage.Redraw and boundary == StageBoundary.Begin:
            if not seq:
                return StepResult()
            if state.tag == STATE_COLLECTING or state.tag == STATE_POST_A11Y:
                bufs.clear_dirty(state.collecting.dirty_stages)
            bufs.stage_stack[0] = FrameStage.Redraw
            state.collecting = Collecting.fresh(bufs.alloc_generation(), seq.value(), 1, at)
            state.tag = STATE_COLLECTING
            return StepResult()

        var has_origin = False
        if not _post_collecting(state):
            return StepResult()
        var c = state.collecting.copy()
        if state.tag == STATE_COLLECTING:
            if not seq:
                return StepResult()
            if c.seq != seq.value():
                return _invalidate_for_origin(
                    state, bufs, False, c, HostSpanInvalidReason.SequenceMismatch
                )
        else:
            has_origin = True
            var mismatch: Bool
            if state.origin.tag == ORIGIN_FROM_CLOSED:
                mismatch = seq.__bool__() and seq.value() != c.seq
            else:
                mismatch = not _opt_int_eq(seq, state.origin.target_seq)
            if mismatch:
                return _invalidate_for_origin(
                    state, bufs, True, c, HostSpanInvalidReason.SequenceMismatch
                )

        if at < c.last_ts:
            return _invalidate_for_origin(
                state, bufs, has_origin, c, HostSpanInvalidReason.NonMonotonicTimestamp
            )
        charge(c, at, bufs)
        if boundary == StageBoundary.Begin:
            if c.stage_depth >= MAX_STACK_DEPTH:
                return _invalidate_for_origin(
                    state, bufs, has_origin, c, HostSpanInvalidReason.StageDepthOverflow
                )
            bufs.stage_stack[c.stage_depth] = stage
            c.stage_depth += 1
            _with_origin(state, has_origin, c)
            return StepResult()

        # End
        if c.stage_depth == 0 or bufs.stage_stack[c.stage_depth - 1] != stage:
            return _invalidate_for_origin(
                state, bufs, has_origin, c, HostSpanInvalidReason.UnbalancedStage
            )
        if c.span_depth > 0 and bufs.span_stack[c.span_depth - 1].stage_depth >= c.stage_depth:
            return _invalidate_for_origin(
                state, bufs, has_origin, c, HostSpanInvalidReason.UnbalancedSpan
            )
        c.stage_depth -= 1
        if c.stage_depth == 0:
            if c.span_depth != 0:
                return _invalidate_for_origin(
                    state, bufs, has_origin, c, HostSpanInvalidReason.UnbalancedSpan
                )
            var closed_seq = c.seq
            var part = _finalize(c, bufs)
            if has_origin and state.origin.tag == ORIGIN_FROM_CLOSED:
                var merged = merge_summaries(state.origin.summary, part)
                state.tag = STATE_CLOSED
                state.seq = closed_seq
                state.summary = merged^
                return StepResult()
            if has_origin:
                state.tag = STATE_IDLE
                var r = StepResult()
                r.tag = RESULT_POST_A11Y_CLOSED
                r.seq = state.origin.target_seq
                r.summary = part^
                return r^
            state.tag = STATE_CLOSED
            state.seq = closed_seq
            state.summary = part^
            return StepResult()
        _with_origin(state, has_origin, c)
        return StepResult()

    if event.tag == EV_INTERRUPTED:
        if state.tag == STATE_COLLECTING:
            bufs.clear_dirty(state.collecting.dirty_stages)
            state.tag = STATE_INVALID
            state.seq = state.collecting.seq
            state.reason = HostSpanInvalidReason.Interrupted
        elif state.tag == STATE_POST_A11Y and state.origin.tag == ORIGIN_FROM_CLOSED:
            bufs.clear_dirty(state.collecting.dirty_stages)
            state.tag = STATE_INVALID
            state.seq = state.collecting.seq
            state.reason = HostSpanInvalidReason.Interrupted
        elif state.tag == STATE_POST_A11Y:
            bufs.clear_dirty(state.collecting.dirty_stages)
            state.tag = STATE_IDLE
        elif state.tag == STATE_CLOSED:
            state.tag = STATE_INVALID
            state.reason = HostSpanInvalidReason.Interrupted
        return StepResult()

    if event.tag == EV_SPAN_ENTER:
        if not _post_collecting(state):
            return StepResult()
        var has_origin = state.tag == STATE_POST_A11Y
        var c = state.collecting.copy()
        var at = event.at
        var id = event.id
        if not bufs.table.contains(HostSpanId(id)):
            return _invalidate_for_origin(
                state, bufs, has_origin, c, HostSpanInvalidReason.UnknownSpan
            )
        if c.span_depth >= MAX_SPAN_DEPTH:
            return _invalidate_for_origin(
                state, bufs, has_origin, c, HostSpanInvalidReason.SpanDepthOverflow
            )
        if at < c.last_ts:
            return _invalidate_for_origin(
                state, bufs, has_origin, c, HostSpanInvalidReason.NonMonotonicTimestamp
            )
        charge(c, at, bufs)
        var entry_id = c.next_entry_id
        c.next_entry_id = max(c.next_entry_id + 1, 1)
        bufs.span_stack[c.span_depth] = OpenSpan(id, c.stage_depth, entry_id)
        var token = HostSpanToken(bufs.monitor_id, c.generation, c.seq, entry_id, c.span_depth)
        c.span_depth += 1
        _with_origin(state, has_origin, c)
        var r = StepResult()
        r.tag = RESULT_ENTERED
        r.token = token
        return r^

    if event.tag == EV_SPAN_EXIT:
        if not _post_collecting(state):
            return StepResult()
        var has_origin = state.tag == STATE_POST_A11Y
        var c = state.collecting.copy()
        var at = event.at
        var token = event.token
        if token.monitor_id != bufs.monitor_id or token.generation != c.generation or token.seq != c.seq:
            return StepResult()
        if c.span_depth == 0 or c.span_depth - 1 != token.depth:
            return _invalidate_for_origin(
                state, bufs, has_origin, c, HostSpanInvalidReason.UnbalancedSpan
            )
        var top = bufs.span_stack[c.span_depth - 1]
        if top.entry_id != token.entry_id or top.stage_depth != c.stage_depth:
            return _invalidate_for_origin(
                state, bufs, has_origin, c, HostSpanInvalidReason.UnbalancedSpan
            )
        if at < c.last_ts:
            return _invalidate_for_origin(
                state, bufs, has_origin, c, HostSpanInvalidReason.NonMonotonicTimestamp
            )
        charge(c, at, bufs)
        c.span_depth -= 1
        _with_origin(state, has_origin, c)
        return StepResult()

    if event.tag == EV_NOTE_POLL:
        if _post_collecting(state):
            state.collecting.poll_count = min(state.collecting.poll_count + 1, 65_535)
        return StepResult()

    if event.tag == EV_SYSTEM_SAMPLE:
        if event.name.byte_length() > 0 and _post_collecting(state):
            var ns = max(event.dur_ns, 0)
            if ns > state.collecting.top_system_ns:
                state.collecting.top_system = Optional[String](event.name)
                state.collecting.top_system_ns = ns
        return StepResult()

    # EV_ENCODED
    var seq_in = event.seq.value() if event.seq else 0
    var attr: HostAttribution
    if state.tag == STATE_CLOSED and state.seq == seq_in:
        state.tag = STATE_IDLE
        attr = HostAttribution(state.summary.copy())
    elif state.tag == STATE_INVALID and state.seq == seq_in:
        state.tag = STATE_IDLE
        attr = HostAttribution(state.reason)
    elif (
        state.tag == STATE_COLLECTING
        or (state.tag == STATE_POST_A11Y and state.origin.tag == ORIGIN_FROM_CLOSED)
    ) and state.collecting.seq == seq_in:
        bufs.clear_dirty(state.collecting.dirty_stages)
        state.tag = STATE_IDLE
        attr = HostAttribution(HostSpanInvalidReason.UnbalancedStage)
    elif state.tag == STATE_POST_A11Y and state.origin.tag == ORIGIN_FROM_IDLE:
        bufs.clear_dirty(state.collecting.dirty_stages)
        state.tag = STATE_IDLE
        attr = HostAttribution(HostSpanInvalidReason.NoAttempt)
    elif (
        state.tag == STATE_CLOSED
        or state.tag == STATE_INVALID
        or state.tag == STATE_COLLECTING
        or state.tag == STATE_POST_A11Y
    ):
        attr = HostAttribution(HostSpanInvalidReason.SequenceMismatch)
    else:
        attr = HostAttribution(HostSpanInvalidReason.NoAttempt)
    var r = StepResult()
    r.tag = RESULT_DRAINED
    r.attr = attr^
    return r^


struct HostSpanScratch(Copyable):
    """Shared-by-handle scratch: state plus buffers (Rust `HostSpanScratch`)."""

    var state: ScratchState
    var bufs: ScratchBuffers

    def __init__(out self, monitor_id: Int, table: HostSpanTable):
        self.state = ScratchState()
        self.bufs = ScratchBuffers(monitor_id, table)

    def run(mut self, event: ScratchEvent) -> StepResult:
        return step(self.state, event, self.bufs)

    def is_collecting(self) -> Bool:
        return self.state.tag == STATE_COLLECTING or self.state.tag == STATE_POST_A11Y

    def is_token_active(self, token: HostSpanToken) -> Bool:
        if self.bufs.monitor_id != token.monitor_id:
            return False
        if not self.is_collecting():
            return False
        return self.state.collecting.generation == token.generation and self.state.collecting.seq == token.seq


struct HostSpanHandle(Copyable):
    """Window-bound handle for recording host sub-spans inside a frame.

    The gate is checked through the `GateRegistry` passed to each method. Methods with a
    closure parameter in Rust are replaced by enter/exit pairs (see the module docstring).
    """

    var gate: Int
    var scratch: HostSpanScratch

    def __init__(out self, gate: Int, table: HostSpanTable, monitor_id: Int):
        self.gate = gate
        self.scratch = HostSpanScratch(monitor_id, table)

    def is_enabled(self, gates: GateRegistry) -> Bool:
        return gates.enabled(self.gate)

    def enter_span_at(mut self, gates: GateRegistry, id: HostSpanId, at: Int) -> Optional[HostSpanToken]:
        """Low-level span entry. Returns the token when accepted."""
        if not gates.enabled(self.gate):
            return None
        var ev = ScratchEvent(EV_SPAN_ENTER)
        ev.id = id.index()
        ev.at = at
        var r = self.scratch.run(ev)
        if r.tag == RESULT_ENTERED:
            return Optional[HostSpanToken](r.token)
        return None

    def exit_span_at(mut self, gates: GateRegistry, token: HostSpanToken, at: Int):
        if gates.enabled(self.gate):
            self.exit_span_unchecked(token, at)

    def exit_span_unchecked(mut self, token: HostSpanToken, at: Int):
        var ev = ScratchEvent(EV_SPAN_EXIT)
        ev.token = token
        ev.at = at
        _ = self.scratch.run(ev)

    def note_poll_pass(mut self, gates: GateRegistry):
        if gates.enabled(self.gate):
            _ = self.scratch.run(ScratchEvent(EV_NOTE_POLL))

    def record_system_sample(mut self, gates: GateRegistry, name: String, dur_ns: Int):
        if name.byte_length() > 0 and gates.enabled(self.gate):
            var ev = ScratchEvent(EV_SYSTEM_SAMPLE)
            ev.name = name
            ev.dur_ns = dur_ns
            _ = self.scratch.run(ev)

    def reset(mut self):
        _ = self.scratch.run(ScratchEvent(EV_RESET))

    def release_scratch(mut self):
        _ = self.scratch.run(ScratchEvent(EV_RELEASE_SCRATCH))

    def detach(mut self):
        _ = self.scratch.run(ScratchEvent(EV_DETACH))

    def table(self) -> HostSpanTable:
        return self.scratch.bufs.table.copy()

    def set_table(mut self, table: HostSpanTable) -> Bool:
        if self.scratch.bufs.table.equals(table):
            return False
        var ev = ScratchEvent(EV_SET_TABLE)
        ev.table = table.copy()
        _ = self.scratch.run(ev)
        return True

    def on_stage_parts(
        mut self, at: Int, stage: FrameStage, boundary: StageBoundary, seq: Optional[Int]
    ) -> Optional[PostA11yClosed]:
        var ev = ScratchEvent(EV_STAGE)
        ev.at = at
        ev.stage = stage
        ev.boundary = boundary
        ev.seq = seq
        var r = self.scratch.run(ev)
        if r.tag == RESULT_POST_A11Y_CLOSED:
            return Optional[PostA11yClosed](PostA11yClosed(r.seq, r.summary.copy()))
        return None

    def on_interrupted(mut self):
        _ = self.scratch.run(ScratchEvent(EV_INTERRUPTED))

    def take_for_encoded(mut self, seq: Int) -> HostAttribution:
        var ev = ScratchEvent(EV_ENCODED)
        ev.seq = Optional[Int](seq)
        var r = self.scratch.run(ev)
        if r.tag == RESULT_DRAINED:
            return r.attr.copy()
        return HostAttribution(HostSpanInvalidReason.NoAttempt)

    def is_accum_allocated(self) -> Bool:
        return self.scratch.bufs.accum_present
