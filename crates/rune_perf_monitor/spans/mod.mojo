# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/spans/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zero-allocation fixed-slot host sub-span accumulator: shared types and summary accessors.

Deviations (Mojo 1.3, single-threaded, no closures):
- Module layout: Mojo has no cyclic imports, and `merge` and `machine` need these types, so the
  shared value types (ids, table, reasons, entries, summary, token, attribution) live here and do
  NOT import `machine` or `merge`. `HostSpanHandle` (the Rust `Arc<Mutex<..>>` handle) and its
  scratch state therefore live in `machine.mojo`; callers import it from there.
- `&'static str` names are `String`; `Option` is `Optional`; `Result` (HostSpanTable::new) is a
  `(Optional[HostSpanError], HostSpanTable)` pair; `u8/u16/u32` counters are `Int` with the
  Rust saturating bounds kept by the callers.
- `HostSpanSummary` is Copyable (not ImplicitlyCopyable) because its entry and stage lists are `List`s.
"""
from std.collections import Optional
from rune_perf_monitor.stages import KNOWN_STAGES, stage_index
from rune_present.stage import FrameStage

comptime MAX_HOST_SPANS: Int = 16
comptime MAX_SPAN_DEPTH: Int = 16
comptime EXPORT_TOP_SPANS: Int = 8
comptime U32_MAX: Int = 4_294_967_295


def nanos_to_us_round(ns: Int) -> Int:
    """Rounds nanoseconds to microseconds, saturating at u32::MAX."""
    return min((max(ns, 0) + 500) // 1_000, U32_MAX)


def nanos_to_us_round_u64(ns: Int) -> Int:
    """Rounds nanoseconds to microseconds (no u32 clamp)."""
    return (max(ns, 0) + 500) // 1_000


struct HostSpanId(Copyable, ImplicitlyCopyable, Equatable):
    """Compact identifier for a host sub-span slot (`0..MAX_HOST_SPANS`)."""

    var raw: Int

    def __init__(out self, raw: Int):
        self.raw = raw

    @staticmethod
    def new(index: Int) -> Optional[HostSpanId]:
        if index >= 0 and index < MAX_HOST_SPANS:
            return Optional[HostSpanId](HostSpanId(index))
        return None

    def index(self) -> Int:
        return self.raw


enum HostSpanErrorKind(Copyable, ImplicitlyCopyable, Equatable):
    case EmptyTable
    case TooManySpans
    case EmptyName
    case DuplicateName


struct HostSpanError(Copyable, ImplicitlyCopyable):
    """Validation error for `HostSpanTable.new` (Rust `HostSpanError`)."""

    var kind: HostSpanErrorKind
    var count: Int
    var max: Int
    var index: Int
    var first: Int
    var duplicate: Int

    def __init__(out self, kind: HostSpanErrorKind, count: Int, max: Int, index: Int, first: Int, duplicate: Int):
        self.kind = kind
        self.count = count
        self.max = max
        self.index = index
        self.first = first
        self.duplicate = duplicate

    def message(self) -> String:
        """Same text as the Rust `Display` impl."""
        if self.kind == HostSpanErrorKind.EmptyTable:
            return "host span table must contain at least one name"
        if self.kind == HostSpanErrorKind.TooManySpans:
            return (
                "host span table has "
                + String(self.count)
                + " entries, exceeding max "
                + String(self.max)
            )
        if self.kind == HostSpanErrorKind.EmptyName:
            return "host span name at index " + String(self.index) + " is empty"
        return (
            "duplicate host span name at indices "
            + String(self.first)
            + " and "
            + String(self.duplicate)
        )


struct HostSpanTable(Copyable):
    """Immutable descriptor table of trusted, caller-supplied static host sub-span names."""

    var names: List[String]

    def __init__(out self):
        self.names = List[String]()

    @staticmethod
    def new(names: List[String]) -> Tuple[Optional[HostSpanError], HostSpanTable]:
        """`HostSpanTable::new`: returns (error, table); the table is valid only when error is None."""
        if len(names) == 0:
            return (Optional[HostSpanError](HostSpanError(HostSpanErrorKind.EmptyTable, 0, 0, 0, 0, 0)), HostSpanTable())
        if len(names) > MAX_HOST_SPANS:
            return (
                Optional[HostSpanError](
                    HostSpanError(HostSpanErrorKind.TooManySpans, len(names), MAX_HOST_SPANS, 0, 0, 0)
                ),
                HostSpanTable(),
            )
        for i in range(len(names)):
            if names[i].byte_length() == 0:
                return (
                    Optional[HostSpanError](HostSpanError(HostSpanErrorKind.EmptyName, 0, 0, i, 0, 0)),
                    HostSpanTable(),
                )
            for j in range(i):
                if names[j] == names[i]:
                    return (
                        Optional[HostSpanError](
                            HostSpanError(HostSpanErrorKind.DuplicateName, 0, 0, 0, j, i)
                        ),
                        HostSpanTable(),
                    )
        var table = HostSpanTable()
        table.names = names.copy()
        return (None, table^)

    def len(self) -> Int:
        return len(self.names)

    def is_empty(self) -> Bool:
        return len(self.names) == 0

    def name(self, id: HostSpanId) -> Optional[String]:
        return self.name_by_index(id.index())

    def name_by_index(self, idx: Int) -> Optional[String]:
        if idx >= 0 and idx < len(self.names):
            return Optional[String](self.names[idx])
        return None

    def contains(self, id: HostSpanId) -> Bool:
        return id.index() < len(self.names)

    def equals(self, other: HostSpanTable) -> Bool:
        if len(self.names) != len(other.names):
            return False
        for i in range(len(self.names)):
            if self.names[i] != other.names[i]:
                return False
        return True


enum HostSpanInvalidReason(Copyable, ImplicitlyCopyable, Equatable):
    """Reason host sub-span attribution could not be produced for a frame attempt."""

    case NoAttempt
    case Interrupted
    case SequenceMismatch
    case NonMonotonicTimestamp
    case SpanDepthOverflow
    case StageDepthOverflow
    case UnknownSpan
    case UnbalancedSpan
    case UnbalancedStage


struct HostSpanEntry(Copyable, ImplicitlyCopyable):
    """One finalized non-zero exclusive `(stage, host_span)` duration rounded to microseconds."""

    var stage_idx: Int
    var span_id: Int
    var us: Int

    def __init__(out self):
        self.stage_idx = 0
        self.span_id = 0
        self.us = 0

    def __init__(out self, stage_idx: Int, span_id: Int, us: Int):
        self.stage_idx = stage_idx
        self.span_id = span_id
        self.us = us


struct HostSpanSummary(Copyable):
    """Compact finalized host sub-span summary for one completed frame attempt."""

    var entries: List[HostSpanEntry]  # always EXPORT_TOP_SPANS slots
    var len: Int
    var omitted_us: Int
    var stage_attributed_us: List[Int]  # KNOWN_STAGES slots
    var runtime_attributed_ns: Int
    var non_pacing_attributed_ns: Int
    var poll_count: Int
    var top_system: Optional[String]
    var top_system_us: Int

    def __init__(out self):
        self.entries = List[HostSpanEntry]()
        for _ in range(EXPORT_TOP_SPANS):
            self.entries.append(HostSpanEntry())
        self.len = 0
        self.omitted_us = 0
        self.stage_attributed_us = List[Int]()
        for _ in range(KNOWN_STAGES):
            self.stage_attributed_us.append(0)
        self.runtime_attributed_ns = 0
        self.non_pacing_attributed_ns = 0
        self.poll_count = 0
        self.top_system = None
        self.top_system_us = 0

    def entries_view(self) -> List[HostSpanEntry]:
        """`entries()`: the first `min(len, EXPORT_TOP_SPANS)` entries."""
        var out = List[HostSpanEntry]()
        var n = min(self.len, EXPORT_TOP_SPANS)
        for i in range(n):
            out.append(self.entries[i])
        return out^

    def runtime_attributed_us(self) -> Int:
        var idx = stage_index(FrameStage.Runtime)
        if idx:
            return self.stage_attributed_us[idx.value()]
        return 0

    def total_measured_us(self) -> Int:
        var sum = self.omitted_us
        for entry in self.entries_view():
            sum += entry.us
        return sum

    def non_pacing_measured_us(self) -> Int:
        return nanos_to_us_round_u64(self.non_pacing_attributed_ns)


struct HostSpanToken(Copyable, ImplicitlyCopyable, Equatable):
    """Opaque token identifying one open host sub-span entry on a specific window monitor."""

    var monitor_id: Int
    var generation: Int
    var seq: Int
    var entry_id: Int
    var depth: Int

    def __init__(out self, monitor_id: Int, generation: Int, seq: Int, entry_id: Int, depth: Int):
        self.monitor_id = monitor_id
        self.generation = generation
        self.seq = seq
        self.entry_id = entry_id
        self.depth = depth


struct HostAttribution(Copyable):
    """Drained attribution: `available` picks `summary`, otherwise `reason`."""

    var available: Bool
    var summary: HostSpanSummary
    var reason: HostSpanInvalidReason

    def __init__(out self, summary: HostSpanSummary):
        self.available = True
        self.summary = summary.copy()
        self.reason = HostSpanInvalidReason.NoAttempt

    def __init__(out self, reason: HostSpanInvalidReason):
        self.available = False
        self.summary = HostSpanSummary()
        self.reason = reason
