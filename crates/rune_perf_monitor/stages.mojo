# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/stages.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Exclusive stage timing accumulator and in-place per-attempt LIFO unwind state machine.

Deviations: `Duration` and `Instant` are `Int` nanoseconds (`rune_time.clock.Instant`); durations
that Rust sums as u128 are `Int` (24 stages of u32 ns cannot overflow 64 bits). The Rust
`[Option<StackFrame>; 64]` is a `List` of `Optional` slots; `AttemptPhase` is one struct with a
`tag` (Rust enum with payloads). `FrameStage` and `StageBoundary` come from `rune_present.stage`.
`procwatch::alloc::thread_traffic()` is `None` in Mojo, so the traffic columns stay zero.
Types with `List` fields are `Copyable` only (use `.copy()`), not implicitly copyable.
"""
from std.collections import Optional
from procwatch.alloc.mod import ThreadTraffic, thread_traffic
from rune_present.stage import FrameStage, FrameStageEvent, StageBoundary
from rune_time.clock import Instant

comptime KNOWN_STAGES: Int = 24
comptime EXPORT_STAGE_COUNT: Int = KNOWN_STAGES + 1
comptime MAX_STACK_DEPTH: Int = 64
comptime U32_MAX: Int = 4_294_967_295
comptime U64_MAX: UInt64 = 0xFFFF_FFFF_FFFF_FFFF
comptime I64_MAX: Int64 = 0x7FFF_FFFF_FFFF_FFFF
comptime I64_MIN: Int64 = -0x7FFF_FFFF_FFFF_FFFF - 1


def stage_names() -> List[String]:
    """`STAGE_NAMES`: wire names for indices 0..24 plus `other` at 24."""
    var names = List[String]()
    names.append("redraw")
    names.append("display_link")
    names.append("acquire")
    names.append("runtime")
    names.append("view")
    names.append("commit")
    names.append("layout")
    names.append("text")
    names.append("glyph_atlas")
    names.append("paint")
    names.append("apply")
    names.append("upload")
    names.append("encode")
    names.append("submit")
    names.append("present")
    names.append("text_warm")
    names.append("system_font_fallback")
    names.append("input")
    names.append("motion")
    names.append("a11y")
    names.append("poll")
    names.append("damage")
    names.append("occlude")
    names.append("layers")
    names.append("other")
    return names^


def all_stages() -> List[FrameStage]:
    """`ALL_STAGES`: the canonical table of the 24 known stages."""
    var stages = List[FrameStage]()
    stages.append(FrameStage.Redraw)
    stages.append(FrameStage.DisplayLink)
    stages.append(FrameStage.Acquire)
    stages.append(FrameStage.Runtime)
    stages.append(FrameStage.View)
    stages.append(FrameStage.Commit)
    stages.append(FrameStage.Layout)
    stages.append(FrameStage.Text)
    stages.append(FrameStage.GlyphAtlas)
    stages.append(FrameStage.Paint)
    stages.append(FrameStage.Apply)
    stages.append(FrameStage.Upload)
    stages.append(FrameStage.Encode)
    stages.append(FrameStage.Submit)
    stages.append(FrameStage.Present)
    stages.append(FrameStage.TextWarm)
    stages.append(FrameStage.SystemFontFallback)
    stages.append(FrameStage.Input)
    stages.append(FrameStage.Motion)
    stages.append(FrameStage.A11y)
    stages.append(FrameStage.Poll)
    stages.append(FrameStage.Damage)
    stages.append(FrameStage.Occlude)
    stages.append(FrameStage.Layers)
    return stages^


def stage_index(stage: FrameStage) -> Optional[Int]:
    """Index of a known stage in `ALL_STAGES` (`stage_index`)."""
    var table = all_stages()
    for i in range(KNOWN_STAGES):
        if table[i] == stage:
            return Optional[Int](i)
    return None


def stage_name_by_index(idx: Int) -> String:
    var names = stage_names()
    if idx >= 0 and idx < len(names):
        return names[idx]
    return "other"


def stage_name(stage: FrameStage) -> String:
    var idx = stage_index(stage)
    if idx:
        return stage_name_by_index(idx.value())
    return "other"


enum StageGroup(Copyable, ImplicitlyCopyable, Equatable):
    """Optional default UI presentation grouping over raw exclusive stage durations."""

    case Host
    case View
    case Layout
    case Text
    case Paint
    case EncodeSubmit
    case Pacing
    case Other


def default_stage_group(stage: FrameStage) -> StageGroup:
    """Default grouping for a `FrameStage`. Unknown future stages map to `Other`."""
    if (
        stage == FrameStage.Redraw
        or stage == FrameStage.Runtime
        or stage == FrameStage.Input
        or stage == FrameStage.Motion
        or stage == FrameStage.A11y
        or stage == FrameStage.Poll
    ):
        return StageGroup.Host
    if stage == FrameStage.View or stage == FrameStage.Commit:
        return StageGroup.View
    if stage == FrameStage.Layout or stage == FrameStage.Apply:
        return StageGroup.Layout
    if (
        stage == FrameStage.Text
        or stage == FrameStage.GlyphAtlas
        or stage == FrameStage.TextWarm
        or stage == FrameStage.SystemFontFallback
    ):
        return StageGroup.Text
    if stage == FrameStage.Paint or stage == FrameStage.Occlude or stage == FrameStage.Layers:
        return StageGroup.Paint
    if (
        stage == FrameStage.Upload
        or stage == FrameStage.Encode
        or stage == FrameStage.Submit
        or stage == FrameStage.Damage
    ):
        return StageGroup.EncodeSubmit
    if (
        stage == FrameStage.DisplayLink
        or stage == FrameStage.Acquire
        or stage == FrameStage.Present
    ):
        return StageGroup.Pacing
    return StageGroup.Other


def _sat_u32(a: Int, b: Int) -> Int:
    return min(a + b, U32_MAX)


def _dur_to_ns_u32(ns: Int) -> Int:
    """`dur_to_ns_u32`: saturating clamp of a nanosecond count to u32."""
    if ns < 0:
        return 0
    return min(ns, U32_MAX)


struct StageTimes(Copyable):
    """Exclusive CPU wall-clock durations per `FrameStage`, saturating u32 nanoseconds."""

    var known_ns: List[Int]
    var other_ns: Int

    def __init__(out self):
        self.known_ns = List[Int]()
        for _ in range(KNOWN_STAGES):
            self.known_ns.append(0)
        self.other_ns = 0

    def get(self, stage: FrameStage) -> Int:
        var idx = stage_index(stage)
        if idx:
            return self.known_ns[idx.value()]
        return 0

    def other(self) -> Int:
        return self.other_ns

    def nonzero(self) -> List[Tuple[FrameStage, Int]]:
        """`iter`: stages with non-zero time, in `ALL_STAGES` order."""
        var table = all_stages()
        var out = List[Tuple[FrameStage, Int]]()
        for i in range(KNOWN_STAGES):
            if self.known_ns[i] != 0:
                out.append((table[i], self.known_ns[i]))
        return out^

    def pacing_calls(self) -> Int:
        return (
            self.get(FrameStage.DisplayLink)
            + self.get(FrameStage.Acquire)
            + self.get(FrameStage.Present)
        )

    def largest_non_pacing_stage(self) -> Optional[FrameStage]:
        var table = all_stages()
        var best_ns = 0
        var best = Optional[FrameStage]()
        for i in range(KNOWN_STAGES):
            var stage = table[i]
            if (
                stage == FrameStage.Redraw
                or stage == FrameStage.DisplayLink
                or stage == FrameStage.Acquire
                or stage == FrameStage.Present
            ):
                continue
            var ns = self.known_ns[i]
            if ns == 0:
                continue
            if not best or ns > best_ns:
                best_ns = ns
                best = Optional[FrameStage](stage)
        return best

    def group(self, group: StageGroup) -> Int:
        if group == StageGroup.Other:
            return self.other()
        var table = all_stages()
        var sum_ns = 0
        for i in range(KNOWN_STAGES):
            if default_stage_group(table[i]) == group:
                sum_ns += self.known_ns[i]
        return sum_ns

    def largest_in(self, group: StageGroup) -> Optional[FrameStage]:
        var table = all_stages()
        var best_ns = 0
        var best = Optional[FrameStage]()
        for i in range(KNOWN_STAGES):
            if default_stage_group(table[i]) != group:
                continue
            var ns = self.known_ns[i]
            if ns == 0:
                continue
            if not best or ns > best_ns:
                best_ns = ns
                best = Optional[FrameStage](table[i])
        return best

    def add_stage(mut self, stage: FrameStage, duration_ns: Int):
        var add = _dur_to_ns_u32(duration_ns)
        var idx = stage_index(stage)
        if idx:
            var i = idx.value()
            self.known_ns[i] = _sat_u32(self.known_ns[i], add)
        else:
            self.other_ns = _sat_u32(self.other_ns, add)

    def total_exclusive_nanos(self) -> Int:
        var sum = self.other_ns
        for i in range(KNOWN_STAGES):
            sum += self.known_ns[i]
        return sum

    def work_exclusive_nanos(self) -> Int:
        """Exclusive duration across non-pacing stages (`total - pacing_calls`)."""
        return max(self.total_exclusive_nanos() - self.pacing_calls(), 0)

    @staticmethod
    def from_mean_nanos(known_ns: List[Int], other_ns: Int, count: Int) -> StageTimes:
        """`from_mean_nanos`: per-stage sums divided by `count`, clamped to u32."""
        var out = StageTimes()
        var denom = count
        for i in range(KNOWN_STAGES):
            out.known_ns[i] = min(known_ns[i] // denom, U32_MAX)
        out.other_ns = min(other_ns // denom, U32_MAX)
        return out^


def _sat_add_u64(a: UInt64, b: UInt64) -> UInt64:
    if a > U64_MAX - b:
        return U64_MAX
    return a + b


def _sat_add_i64(a: Int64, b: Int64) -> Int64:
    if b > 0 and a > I64_MAX - b:
        return I64_MAX
    if b < 0 and a < I64_MIN - b:
        return I64_MIN
    return a + b


struct StageAlloc(Copyable):
    """Exclusive UI-thread allocation traffic (`gross` bytes and signed `net` bytes) per stage."""

    var known_gross: List[UInt64]
    var other_gross: UInt64
    var known_net: List[Int64]
    var other_net: Int64

    def __init__(out self):
        self.known_gross = List[UInt64]()
        self.known_net = List[Int64]()
        for _ in range(KNOWN_STAGES):
            self.known_gross.append(0)
            self.known_net.append(0)
        self.other_gross = 0
        self.other_net = 0

    def add_stage(mut self, stage: FrameStage, gross_bytes: UInt64, net_bytes: Int64):
        if gross_bytes == 0 and net_bytes == 0:
            return
        var idx = stage_index(stage)
        if idx:
            var i = idx.value()
            self.known_gross[i] = _sat_add_u64(self.known_gross[i], gross_bytes)
            self.known_net[i] = _sat_add_i64(self.known_net[i], net_bytes)
        else:
            self.other_gross = _sat_add_u64(self.other_gross, gross_bytes)
            self.other_net = _sat_add_i64(self.other_net, net_bytes)

    def add_stage_traffic(mut self, stage: FrameStage, traffic: ThreadTraffic):
        self.add_stage(stage, traffic.bytes, traffic.net_bytes())

    def merge(mut self, other: StageAlloc):
        for i in range(KNOWN_STAGES):
            self.known_gross[i] = _sat_add_u64(self.known_gross[i], other.known_gross[i])
            self.known_net[i] = _sat_add_i64(self.known_net[i], other.known_net[i])
        self.other_gross = _sat_add_u64(self.other_gross, other.other_gross)
        self.other_net = _sat_add_i64(self.other_net, other.other_net)

    def slot(self, idx: Int) -> Tuple[UInt64, Int64]:
        if idx < KNOWN_STAGES:
            return (self.known_gross[idx], self.known_net[idx])
        if idx == KNOWN_STAGES:
            return (self.other_gross, self.other_net)
        return (UInt64(0), Int64(0))

    def get(self, stage: FrameStage) -> Tuple[UInt64, Int64]:
        var idx = stage_index(stage)
        if idx:
            return (self.known_gross[idx.value()], self.known_net[idx.value()])
        return (self.other_gross, self.other_net)


struct StackFrame(Copyable):
    var stage: FrameStage
    var start: Int  # Instant nanos
    var child_elapsed: Int
    var start_traffic: Optional[ThreadTraffic]
    var child_gross: UInt64
    var child_dealloc: UInt64

    def __init__(
        out self,
        stage: FrameStage,
        start: Int,
        child_elapsed: Int,
        start_traffic: Optional[ThreadTraffic],
        child_gross: UInt64,
        child_dealloc: UInt64,
    ):
        self.stage = stage
        self.start = start
        self.child_elapsed = child_elapsed
        self.start_traffic = start_traffic
        self.child_gross = child_gross
        self.child_dealloc = child_dealloc

    def __init__(out self):
        self.stage = FrameStage.Redraw
        self.start = 0
        self.child_elapsed = 0
        self.start_traffic = None
        self.child_gross = 0
        self.child_dealloc = 0


comptime PHASE_IDLE: Int = 0
comptime PHASE_COLLECTING: Int = 1
comptime PHASE_CLOSED: Int = 2
comptime PHASE_INVALID: Int = 3


struct AttemptPhase(Copyable):
    """Rust `AttemptPhase`: the fields used by each variant live in one struct, selected by `tag`."""

    var tag: Int
    var seq: UInt64
    var depth: Int
    var times: StageTimes
    var stage_alloc: StageAlloc
    var alloc_start: Optional[ThreadTraffic]
    var ui_alloc: Optional[ThreadTraffic]

    def __init__(out self):
        self.tag = PHASE_IDLE
        self.seq = 0
        self.depth = 0
        self.times = StageTimes()
        self.stage_alloc = StageAlloc()
        self.alloc_start = None
        self.ui_alloc = None


@fieldwise_init
struct PostFrameA11y(Copyable, ImplicitlyCopyable):
    """Completed post-frame `A11y` timing captured at the exact Begin..End boundaries."""

    var seq: Optional[UInt64]
    var dur: Int
    var ui_alloc: Optional[ThreadTraffic]


@fieldwise_init
struct PostA11yStart(Copyable, ImplicitlyCopyable):
    var at: Int
    var seq: Optional[UInt64]
    var alloc: Optional[ThreadTraffic]


def _same_seq(a: Optional[UInt64], b: Optional[UInt64]) -> Bool:
    """`Option<u64> == Option<u64>`."""
    if not a and not b:
        return True
    if a and b:
        return a.value() == b.value()
    return False


def _seq_is_none_or_eq(seq: Optional[UInt64], closed: UInt64) -> Bool:
    """`seq.is_none_or(|s| s == closed)`."""
    if not seq:
        return True
    return seq.value() == closed


def _delta_zip(
    start: Optional[ThreadTraffic], end: Optional[ThreadTraffic]
) -> Optional[ThreadTraffic]:
    if start and end:
        return Optional[ThreadTraffic](end.value().delta_since(start.value()))
    return None


struct AttemptReducer(Copyable):
    """Explicit per-attempt stage-unwinding state machine (the Rust reducer, no unsafe reuse)."""

    var phase: AttemptPhase
    var stack: List[StackFrame]
    var post_a11y_start: Optional[PostA11yStart]

    def __init__(out self):
        self.phase = AttemptPhase()
        self.stack = List[StackFrame]()
        for _ in range(MAX_STACK_DEPTH):
            self.stack.append(StackFrame())
        self.post_a11y_start = None

    def reset(mut self):
        self.phase = AttemptPhase()
        self.post_a11y_start = None

    def on_interrupted(mut self):
        self.post_a11y_start = None
        if self.phase.tag == PHASE_COLLECTING or self.phase.tag == PHASE_CLOSED:
            self.phase.tag = PHASE_INVALID

    def on_stage(mut self, event: FrameStageEvent) -> Optional[PostFrameA11y]:
        var raw_seq = event.seq()
        var seq = Optional[UInt64]()
        if raw_seq:
            seq = Optional[UInt64](UInt64(raw_seq.value()))
        return self.on_stage_parts(Instant(event.at()), event.stage(), event.boundary(), seq)

    def _invalidate(mut self):
        self.phase.tag = PHASE_INVALID

    def on_stage_parts(
        mut self,
        at_inst: Instant,
        stage: FrameStage,
        boundary: StageBoundary,
        seq: Optional[UInt64],
    ) -> Optional[PostFrameA11y]:
        var at = at_inst.nanos
        if stage == FrameStage.A11y and self.phase.tag != PHASE_COLLECTING:
            if boundary == StageBoundary.Begin:
                self.post_a11y_start = Optional[PostA11yStart](
                    PostA11yStart(at, seq, thread_traffic())
                )
                return None
            # End
            if not self.post_a11y_start:
                return None
            var start = self.post_a11y_start.value()
            self.post_a11y_start = None
            if not _same_seq(start.seq, seq) or at < start.at:
                return None
            var dur = at - start.at
            var alloc_end = thread_traffic()
            var delta_alloc = _delta_zip(start.alloc, alloc_end)
            if self.phase.tag == PHASE_CLOSED and _seq_is_none_or_eq(seq, self.phase.seq):
                self.phase.times.add_stage(FrameStage.A11y, dur)
                if delta_alloc:
                    var extra = delta_alloc.value()
                    self.phase.stage_alloc.add_stage_traffic(FrameStage.A11y, extra)
                    if self.phase.ui_alloc:
                        self.phase.ui_alloc = Optional[ThreadTraffic](
                            self.phase.ui_alloc.value().saturating_add(extra)
                        )
                    elif extra.bytes > 0 or extra.dealloc_bytes > 0 or extra.requests > 0:
                        self.phase.ui_alloc = Optional[ThreadTraffic](extra)
                return None
            return Optional[PostFrameA11y](PostFrameA11y(seq, dur, delta_alloc))

        if not seq:
            return None
        var s = seq.value()

        if stage == FrameStage.Redraw and boundary == StageBoundary.Begin:
            self.post_a11y_start = None
            var start_traffic = thread_traffic()
            self.stack[0] = StackFrame(FrameStage.Redraw, at, 0, start_traffic, 0, 0)
            var fresh = AttemptPhase()
            fresh.tag = PHASE_COLLECTING
            fresh.seq = s
            fresh.depth = 1
            fresh.alloc_start = start_traffic
            self.phase = fresh^
            return None

        if self.phase.tag != PHASE_COLLECTING:
            return None
        if self.phase.seq != s:
            self._invalidate()
            return None

        if boundary == StageBoundary.Begin:
            var depth = self.phase.depth
            if depth >= MAX_STACK_DEPTH:
                self._invalidate()
                return None
            if depth > 0 and at < self.stack[depth - 1].start:
                self._invalidate()
                return None
            self.stack[depth] = StackFrame(stage, at, 0, thread_traffic(), 0, 0)
            self.phase.depth = depth + 1
            return None

        # End
        var depth = self.phase.depth
        if depth == 0:
            self._invalidate()
            return None
        var top = self.stack[depth - 1].copy()
        depth -= 1
        self.phase.depth = depth
        if top.stage != stage or at < top.start:
            self._invalidate()
            return None
        var total = at - top.start
        if top.child_elapsed > total:
            self._invalidate()
            return None
        var exclusive = total - top.child_elapsed
        self.phase.times.add_stage(top.stage, exclusive)
        var end_traffic = thread_traffic()
        if top.start_traffic and end_traffic:
            var total_delta = end_traffic.value().delta_since(top.start_traffic.value())
            var excl_gross = (
                total_delta.bytes - top.child_gross if total_delta.bytes >= top.child_gross else 0
            )
            var excl_dealloc = (
                total_delta.dealloc_bytes - top.child_dealloc
                if total_delta.dealloc_bytes >= top.child_dealloc
                else 0
            )
            var excl_net = ThreadTraffic(0, excl_gross, excl_dealloc).net_bytes()
            self.phase.stage_alloc.add_stage(top.stage, excl_gross, excl_net)
            if depth > 0:
                self.stack[depth - 1].child_gross = _sat_add_u64(
                    self.stack[depth - 1].child_gross, total_delta.bytes
                )
                self.stack[depth - 1].child_dealloc = _sat_add_u64(
                    self.stack[depth - 1].child_dealloc, total_delta.dealloc_bytes
                )
        if depth > 0:
            self.stack[depth - 1].child_elapsed += total
        if depth == 0:
            var ui_alloc = _delta_zip(self.phase.alloc_start, end_traffic)
            self.phase.tag = PHASE_CLOSED
            self.phase.ui_alloc = ui_alloc
        return None

    def take_for_encoded(
        mut self, seq: UInt64
    ) -> Tuple[Optional[StageTimes], Optional[StageAlloc], Optional[ThreadTraffic]]:
        """`take_for_encoded`: consume the attempt for report `seq`; a mismatched seq is left intact."""
        if self.phase.tag == PHASE_CLOSED and self.phase.seq == seq:
            var times = self.phase.times.copy()
            var ui_alloc = self.phase.ui_alloc
            var stage_alloc = self.phase.stage_alloc.copy()
            self.phase = AttemptPhase()
            if ui_alloc:
                return (
                    Optional[StageTimes](times^),
                    Optional[StageAlloc](stage_alloc^),
                    ui_alloc,
                )
            return (Optional[StageTimes](times^), None, None)
        if self.phase.tag == PHASE_COLLECTING and self.phase.seq == seq:
            self.phase = AttemptPhase()
            return (None, None, None)
        if self.phase.tag == PHASE_INVALID and self.phase.seq == seq:
            self.phase = AttemptPhase()
            return (None, None, None)
        return (None, None, None)
