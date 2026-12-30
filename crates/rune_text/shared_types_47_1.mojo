# Shared declarations ported from Rune's rune-text layout and paragraph modules.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Mojo adaptations: `Rc`/`Arc` handles use `Pointer` stand-ins where ownership
# belongs to later cache parts; `Vec`/`Box<[T]>`/`SmallVec` use `List[T]`; Rust
# `usize` uses `UInt`; fixed small arrays use tuples. Non-zero and `Cell` fields
# retain wrappers because their invariants affect callers.
from std.collections import Dict, List, Optional
from std.math import isfinite
from std.memory import Pointer
from std.sys import size_of

from rune_core.tok import OpticalSize, TextStyle
from rune_core.text import Affinity
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.shaped.mod import ShapedParagraph
from rune_text.engine.views.mod import LineView, get
from rune_text_types.tt_block import CodeBlockLayout
from rune_text_types.tt_direction import Flow
from rune_text_types.tt_edit_hint_records import (
    DisplaySplice,
    EditHintRecord,
    EditSplice,
)
from rune_text_types.tt_span import Span, TextDecoration
from rune_text_types.tt_span_proof import SpanProof
from rune_text_types.tt_spec import HangingIndent, LineLayout
from rune_text_types.tt_boxes import SpanBoxRun
from rune_text_types.engine_types import Alignment, BreakReason
from rune_text_types.tt_pill import PillChip


@fieldwise_init
struct NonZeroU8(Copyable, Equatable, ImplicitlyCopyable):
    var value: UInt8

    @staticmethod
    def new(value: UInt8) -> Optional[NonZeroU8]:
        if value == 0:
            return None
        return Optional[NonZeroU8](NonZeroU8(value))

    def get(self) -> UInt8:
        return self.value


@fieldwise_init
struct NonZeroU64(Copyable, Equatable, ImplicitlyCopyable):
    var value: UInt64

    @staticmethod
    def new(value: UInt64) -> Optional[NonZeroU64]:
        if value == 0:
            return None
        return Optional[NonZeroU64](NonZeroU64(value))

    def get(self) -> UInt64:
        return self.value


@fieldwise_init
struct Cell[T: ImplicitlyCopyable & Deinitable](Movable):
    var value: Self.T

    def get(self) -> Self.T:
        return self.value

    def set(mut self, value: Self.T):
        self.value = value


enum Keep(Copyable, Equatable, ImplicitlyCopyable):
    case Cached
    case Owned
    case Secret


union RetiredEntryMode(Copyable, ImplicitlyCopyable):
    case ActivePerParagraph(UInt32)
    case WholeLease(UInt32)


union RetireTrackerMode(Copyable, ImplicitlyCopyable):
    case ActivePerParagraph(UInt)
    case WholeLease(UInt, UInt, UInt, UInt, Bool)


enum LineEnd(Copyable, Equatable, ImplicitlyCopyable):
    case SoftWrap
    case HardBreak
    case EndOfText


enum CaretSide(Copyable, Equatable, ImplicitlyCopyable):
    case Upstream
    case Downstream


comptime RETIRE_SYNC_SHAPED_CAP: Int = 256
comptime ISOLATE: Int = 3


def inside[P: Copyable & Deinitable](p: PillChip[P], a: Int, b: Int) -> Bool:
    return a <= Int(p.start) and Int(p.end) <= b and p.start < p.end


def layout_heap_bytes(layout: BrokenParagraph) -> Int:
    var total = layout.heap_bytes() + 2 * size_of[UInt]()
    if (
        len(layout.lines) > 0
        or len(layout.shaped.span_metrics) > 0
        or layout.shaped.text_len > 0
    ):
        total += layout.shaped.heap_bytes() + 2 * size_of[UInt]()
    return total


def _valid_utf8_boundary(content: String, at: Int) -> Bool:
    var bytes = content.as_bytes()
    if at < 0 or at > len(bytes):
        return False
    if at == 0 or at == len(bytes):
        return True
    return (bytes[at] & UInt8(0xC0)) != UInt8(0x80)


def _check_single_splice(
    prev_len: Int,
    next_len: Int,
    edit: EditSplice,
) -> Optional[Tuple[Int, Int, Int, Int]]:
    var at = Int(edit.at)
    var removed = Int(edit.removed)
    var inserted = Int(edit.inserted)
    var after_removed = at + removed
    var after_inserted = at + inserted
    if (
        after_removed > prev_len
        or after_inserted > next_len
        or prev_len - removed + inserted != next_len
    ):
        return None
    return (at, removed, inserted, prev_len - after_removed)


def verified_edit_bounds(
    prev_rev: UInt64,
    prev_hash: UInt64,
    prev_base_len: Int,
    hint: EditHintRecord,
    curr_base_len: Int,
    content: String,
) -> Optional[Tuple[Int, Int]]:
    if hint.last_edit:
        var edit = hint.last_edit.value()
        if (
            edit.prev_rev == prev_rev
            and edit.new_rev == hint.rev
            and edit.prev_hash == prev_hash
            and edit.new_hash == hint.text_hash
        ):
            var checked = _check_single_splice(
                prev_base_len, curr_base_len, edit
            )
            if not checked:
                return None
            var bounds = checked.value()
            var at = bounds[0]
            var inserted = bounds[2]
            var suffix = bounds[3]
            if not hint.preedit:
                if not _valid_utf8_boundary(
                    content, at
                ) or not _valid_utf8_boundary(content, at + inserted):
                    return None
            return (at, suffix)
    if not hint.prev_edit or not hint.last_edit:
        return None
    var first = hint.prev_edit.value()
    var edit = hint.last_edit.value()
    if (
        first.prev_rev != prev_rev
        or first.new_rev != edit.prev_rev
        or edit.new_rev != hint.rev
        or first.prev_hash != prev_hash
        or first.new_hash != edit.prev_hash
        or edit.new_hash != hint.text_hash
    ):
        return None
    var first_at = Int(first.at)
    var first_removed = Int(first.removed)
    var first_inserted = Int(first.inserted)
    if first_at + first_removed > prev_base_len:
        return None
    var intermediate_len = prev_base_len - first_removed + first_inserted
    var first_suffix = prev_base_len - (first_at + first_removed)
    var second = _check_single_splice(intermediate_len, curr_base_len, edit)
    if not second:
        return None
    var second_bounds = second.value()
    var prefix = min(first_at, second_bounds[0])
    var suffix = min(first_suffix, second_bounds[3])
    if not hint.preedit:
        if not _valid_utf8_boundary(
            content, prefix
        ) or not _valid_utf8_boundary(content, curr_base_len - suffix):
            return None
    return (prefix, suffix)


def _line_matches_cursor(
    index: Int,
    count: Int,
    view: LineView,
    at: Int,
    affinity: Affinity,
) -> Bool:
    var byte_range = view.text_range()
    if at < byte_range[1]:
        return True
    if at == byte_range[1]:
        return index + 1 == count or (
            view.break_reason() != BreakReason.Explicit
            and affinity == Affinity.Upstream
        )
    return False


def line_for_cursor(
    mut layout: BrokenParagraph,
    at: Int,
    affinity: Affinity,
) -> Optional[Tuple[Int, LineView]]:
    var count = len(layout.lines)
    if count == 0:
        return None
    var lo = 0
    var hi = count
    var found = -1
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        var maybe_line = get(layout, mid)
        if not maybe_line:
            return None
        var view = maybe_line.value()
        var byte_range = view.text_range()
        if byte_range[0] <= byte_range[1]:
            if _line_matches_cursor(mid, count, view, at, affinity):
                found = mid
                hi = mid
            else:
                lo = mid + 1
        else:
            var probe = mid + 1
            var right_index = -1
            var right_matches = False
            while probe < hi:
                var right_line = get(layout, probe)
                if not right_line:
                    return None
                var right_view = right_line.value()
                var right_range = right_view.text_range()
                if right_range[0] <= right_range[1]:
                    right_index = probe
                    right_matches = _line_matches_cursor(
                        probe, count, right_view, at, affinity
                    )
                    break
                probe += 1
            if right_index >= 0 and right_matches:
                found = right_index
                hi = mid
            elif right_index >= 0:
                lo = right_index + 1
            else:
                hi = mid
    if found >= 0:
        var maybe_line = get(layout, found)
        if not maybe_line:
            return None
        var view = maybe_line.value()
        var byte_range = view.text_range()
        if (
            at < byte_range[1]
            and at == byte_range[0]
            and found > 0
            and affinity == Affinity.Upstream
        ):
            var previous = get(layout, found - 1)
            if (
                previous
                and previous.value().break_reason() != BreakReason.Explicit
            ):
                return (found - 1, previous.value())
        return (found, view)
    var last = count - 1
    var final_line = get(layout, last)
    if not final_line:
        return None
    return (last, final_line.value())


def shaped(isolates: List[Tuple[UInt32, UInt32]], local: Int) -> Int:
    var extra = 0
    for i in range(len(isolates)):
        var isolate = isolates[i]
        extra += ISOLATE * (
            Int(isolate[0] < UInt32(local)) + Int(isolate[1] <= UInt32(local))
        )
    return local + extra


def no_wrap_ranges_in(
    ranges: List[Tuple[UInt32, UInt32]],
    a: Int,
    b: Int,
    isolates: List[Tuple[UInt32, UInt32]],
) -> List[Tuple[UInt32, UInt32]]:
    var out = List[Tuple[UInt32, UInt32]]()
    for i in range(len(ranges)):
        var pair = ranges[i]
        var start = Int(pair[0])
        var end = Int(pair[1])
        if start < b and a < end and start < end:
            var clipped_start = max(start, a) - a
            var clipped_end = min(end, b) - a
            out.append(
                (
                    UInt32(shaped(isolates, clipped_start)),
                    UInt32(shaped(isolates, clipped_end)),
                )
            )
    return out^


def spans_in(
    spans: List[Span],
    a: Int,
    b: Int,
    isolates: List[Tuple[UInt32, UInt32]],
    disjoint: Bool,
) -> List[Span]:
    # `disjoint` selects an upstream binary-search optimization only; a full scan is equivalent.
    var out = List[Span]()
    for i in range(len(spans)):
        var span = spans[i].copy()
        var start = Int(span.start)
        var end = Int(span.end)
        if start < b and a < end:
            span.start = UInt32(shaped(isolates, max(start, a) - a))
            span.end = UInt32(shaped(isolates, min(end, b) - a))
            out.append(span^)
    return out^


def pills_in[
    P: Copyable & Deinitable
](
    pills: List[PillChip[P]],
    a: Int,
    b: Int,
    isolates: List[Tuple[UInt32, UInt32]],
) -> List[PillChip[P]]:
    var out = List[PillChip[P]]()
    for i in range(len(pills)):
        var pill = pills[i].copy()
        if inside(pill, a, b):
            pill.start = UInt32(shaped(isolates, Int(pill.start) - a) + ISOLATE)
            pill.end = UInt32(shaped(isolates, Int(pill.end) - a) - ISOLATE)
            out.append(pill^)
    return out^


def span_boxes_in(
    span_boxes: List[SpanBoxRun],
    a: Int,
    b: Int,
    isolates: List[Tuple[UInt32, UInt32]],
) -> List[SpanBoxRun]:
    var out = List[SpanBoxRun]()
    for i in range(len(span_boxes)):
        var span_box = span_boxes[i]
        var start = Int(span_box.start)
        var end = Int(span_box.end)
        if start < b and a < end and start < end:
            var clipped_start = start < a
            var clipped_end = end > b
            span_box.start = UInt32(shaped(isolates, max(start, a) - a))
            span_box.end = UInt32(shaped(isolates, min(end, b) - a))
            if clipped_start or clipped_end:
                var pad_left = (
                    0.0 if clipped_start else span_box.style.pad_left()
                )
                var pad_right = (
                    0.0 if clipped_end else span_box.style.pad_right()
                )
                span_box.style = span_box.style.pad_x(
                    pad_left, pad_right
                ).with_open_edges(clipped_start, clipped_end)
            out.append(span_box)
    return out^


@fieldwise_init
struct Top2Width(Copyable, Equatable, ImplicitlyCopyable):
    var max: Float32
    var second: Float32
    var max_count: UInt32

    @staticmethod
    def default() -> Top2Width:
        return Top2Width(0.0, 0.0, 0)

    def push(mut self, width: Float32):
        if width > self.max:
            self.second = self.max
            self.max = width
            self.max_count = 1
        elif width == self.max:
            if self.max_count < UInt32(0xFFFF_FFFF):
                self.max_count += UInt32(1)
        elif width > self.second:
            self.second = width


@fieldwise_init
struct ByteRange(Copyable, Equatable, ImplicitlyCopyable):
    var start: Int
    var end: Int


@fieldwise_init
struct FloatRange(Copyable, Equatable, ImplicitlyCopyable):
    var start: Float32
    var end: Float32


@fieldwise_init
struct VisualCluster(Copyable, ImplicitlyCopyable):
    var bytes: ByteRange
    var x: FloatRange


@fieldwise_init
struct CaretStop(Copyable, ImplicitlyCopyable):
    var byte: Int
    var side: CaretSide
    var x: Float32


@fieldwise_init
struct MeasuredLine(Movable):
    var bytes: ByteRange
    var end: LineEnd
    var top: Float32
    var height: Float32
    var baseline: Float32
    var advance: Float32
    var full_advance: Float32
    var clusters: List[VisualCluster]
    var carets: List[CaretStop]


struct MeasuredText(Movable):
    var lines: List[MeasuredLine]

    def __init__(out self):
        self.lines = List[MeasuredLine]()

    def is_empty(self) -> Bool:
        return len(self.lines) == 0

    def width(self) -> Float32:
        var out = Float32(0.0)
        for i in range(len(self.lines)):
            ref line = self.lines[i]
            if isfinite(line.advance):
                out = max(out, max(line.advance, 0.0))
        return out

    def full_width(self) -> Float32:
        var out = Float32(0.0)
        for i in range(len(self.lines)):
            ref line = self.lines[i]
            if isfinite(line.full_advance):
                out = max(out, max(line.full_advance, 0.0))
            if isfinite(line.advance):
                out = max(out, max(line.advance, 0.0))
        return out

    def height(self) -> Float32:
        var out = Float32(0.0)
        for i in range(len(self.lines)):
            ref line = self.lines[i]
            var top = line.top if isfinite(line.top) else Float32(0.0)
            var height = line.height if isfinite(line.height) else Float32(0.0)
            out = max(out, max(top + max(height, 0.0), 0.0))
        return out


@fieldwise_init
struct CustomTextLayout(Movable):
    var measured: MeasuredText
    var scale: Float32
    var width: Float32
    var full_width: Float32
    var height: Float32
    var lease: Pointer[UInt8, MutUntrackedOrigin]


@fieldwise_init
struct PlainHitL0(Movable):
    var text_buf: List[UInt8]
    var text_len: UInt8
    var style: TextStyle
    var scale_bits: UInt32
    var max_width_bits: Optional[UInt32]
    var family_features_hash: UInt64
    var raw_sk: UInt64
    var shape_key: UInt64
    var layout_key: UInt64

    @staticmethod
    def from_keys(
        text: String,
        style: TextStyle,
        scale: Float32,
        max_width: Optional[Float32],
        family_features_hash: UInt64,
        raw_sk: UInt64,
        shape_key: UInt64,
        layout_key: UInt64,
    ) -> PlainHitL0:
        var bytes = text.as_bytes()
        var text_buf = List[UInt8](length=64, fill=UInt8(0))
        for i in range(len(bytes)):
            text_buf[i] = bytes[i]
        return PlainHitL0(
            text_buf^,
            UInt8(len(bytes)),
            style.copy(),
            UInt32(scale.to_bits()),
            _optional_float_bits(max_width),
            family_features_hash,
            raw_sk,
            shape_key,
            layout_key,
        )

    def update(
        mut self,
        text: String,
        style: TextStyle,
        scale: Float32,
        max_width: Optional[Float32],
        family_features_hash: UInt64,
        raw_sk: UInt64,
        shape_key: UInt64,
        layout_key: UInt64,
    ):
        var bytes = text.as_bytes()
        for i in range(len(bytes)):
            self.text_buf[i] = bytes[i]
        self.text_len = UInt8(len(bytes))
        self.style = style.copy()
        self.scale_bits = UInt32(scale.to_bits())
        self.max_width_bits = _optional_float_bits(max_width)
        self.family_features_hash = family_features_hash
        self.raw_sk = raw_sk
        self.shape_key = shape_key
        self.layout_key = layout_key

    def matches(
        self,
        text: String,
        style: TextStyle,
        scale: Float32,
        max_width: Optional[Float32],
        family_features_hash: UInt64,
    ) -> Bool:
        var bytes = text.as_bytes()
        if (
            Int(self.text_len) != len(bytes)
            or self.scale_bits != UInt32(scale.to_bits())
            or self.max_width_bits != _optional_float_bits(max_width)
            or self.family_features_hash != family_features_hash
            or not _style_bits_eq(self.style, style)
        ):
            return False
        for i in range(len(bytes)):
            if self.text_buf[i] != bytes[i]:
                return False
        return True


def _optional_float_bits(value: Optional[Float32]) -> Optional[UInt32]:
    if value:
        return Optional[UInt32](UInt32(value.value().to_bits()))
    return Optional[UInt32]()


def _style_bits_eq(a: TextStyle, b: TextStyle) -> Bool:
    return (
        a.size.to_bits() == b.size.to_bits()
        and a.weight.to_bits() == b.weight.to_bits()
        and a.line_height.to_bits() == b.line_height.to_bits()
        and a.tracking.to_bits() == b.tracking.to_bits()
        and a.italic == b.italic
        and a.family == b.family
        and a.variations == b.variations
        and a.features == b.features
        and _optical_size_bits_eq(a.optical_size, b.optical_size)
    )


def _optical_size_bits_eq(a: OpticalSize, b: OpticalSize) -> Bool:
    match a:
        case OpticalSize.Auto():
            match b:
                case OpticalSize.Auto():
                    return True
                case _:
                    return False
        case OpticalSize.FontDefault():
            match b:
                case OpticalSize.FontDefault():
                    return True
                case _:
                    return False
        case OpticalSize.Fixed(x):
            match b:
                case OpticalSize.Fixed(y):
                    return x.to_bits() == y.to_bits()
                case _:
                    return False


@fieldwise_init
struct BrokenParagraphPool(Movable):
    var slots: List[Tuple[Pointer[BrokenParagraph, MutUntrackedOrigin], UInt]]
    var shaped_slots: List[
        Tuple[Pointer[ShapedParagraph, MutUntrackedOrigin], UInt]
    ]
    var bytes: UInt
    var gauge: Pointer[UInt8, MutUntrackedOrigin]
    var owned_caps: Dict[UInt, UInt]


@fieldwise_init
struct EvictScratch(Movable):
    var shared_evicted: List[
        Tuple[Pointer[ShapedParagraph, MutUntrackedOrigin], UInt32, UInt64]
    ]
    var evicted: List[Pointer[ParagraphLayout, MutUntrackedOrigin]]
    var to_retire: List[
        Tuple[Pointer[ParagraphLayout, MutUntrackedOrigin], RetiredEntryMode]
    ]
    var lease: Pointer[UInt8, MutUntrackedOrigin]


@fieldwise_init
struct RetiredBatch(Movable):
    var paragraphs: List[Paragraph]
    var mode: RetireTrackerMode


@fieldwise_init
struct ParagraphRetireQueue(Movable):
    var batches: List[RetiredBatch]
    var queued_records: UInt
    var lease: Pointer[UInt8, MutUntrackedOrigin]
    var tracker_handle: Pointer[UInt8, MutUntrackedOrigin]
    var stepped_in_frame: Bool
    var frame_slices: UInt32
    var fallback_slices: UInt32


@fieldwise_init
struct CachedBoxLine(Movable):
    var clusters: List[Tuple[UInt, Float64, Float64]]
    var replaced_images: List[
        Tuple[UInt, UInt, UInt, Float64, Float64, Float64, Float64]
    ]
    var newline: Optional[Tuple[UInt, Float64, Float64]]
    var start: Float64
    var end: Float64
    var line_min: Float64
    var line_max: Float64


# `FxHashMap` / `SmallVec` are represented by `Dict` / `List`; the nested optional
# map retains the distinction between an unbuilt pill lookup and a built empty lookup.
@fieldwise_init
struct RangeBoxCache(Movable):
    var lines: Dict[Tuple[UInt, UInt], CachedBoxLine]
    var pill_lookups: Dict[
        UInt, Optional[Dict[UInt64, Tuple[UInt, Bool]]]
    ]
    var intervals: List[Tuple[Float64, Float64, Float64, Float64]]


@fieldwise_init
struct PlacedLineWidget(Copyable, ImplicitlyCopyable):
    var child: UInt32
    var y: Float32
    var height: Float32


@fieldwise_init
struct ParagraphLayoutId(Copyable, Equatable, ImplicitlyCopyable):
    var value: NonZeroU64

    @staticmethod
    def new(value: UInt64) -> Optional[ParagraphLayoutId]:
        var nonzero = NonZeroU64.new(value)
        if not nonzero:
            return None
        return Optional[ParagraphLayoutId](ParagraphLayoutId(nonzero.value()))

    def get(self) -> NonZeroU64:
        return self.value


# Mojo has no module-global mutable state. A single caller-owned source carries
# the process-wide monotonically increasing sequence used by Rust's `next()`.
@fieldwise_init
struct ParagraphLayoutIdSource(Movable):
    var next_value: UInt64

    @staticmethod
    def new() -> ParagraphLayoutIdSource:
        return ParagraphLayoutIdSource(1)

    def next(mut self) -> ParagraphLayoutId:
        var raw = self.next_value
        if raw == UInt64.max:
            self.next_value = 0
        else:
            self.next_value = raw + UInt64(1)
        if raw == 0:
            raw = self.next_value
            if raw == UInt64.max:
                self.next_value = 0
            else:
                self.next_value = raw + UInt64(1)
            if raw == 0:
                raw = 1
                self.next_value = 2
        var nonzero = NonZeroU64.new(raw)
        return ParagraphLayoutId(nonzero.value())


@fieldwise_init
struct ParagraphExtra(Movable):
    var isolates: List[Tuple[UInt32, UInt32]]
    var pad: Tuple[Float32, Float32]


@fieldwise_init
struct Paragraph(Movable):
    var key: UInt64
    var layout: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var extra: Optional[ParagraphExtra]
    var raw_start: UInt32
    var raw_end: UInt32
    var raw_y: Float32
    var y_frac: Float32
    var height: Float32
    var widths: Tuple[Float32, Float32]
    var lines: UInt32
    var raw_line_offset: UInt32
    var flags: UInt8
    var visual_lines_cap: UInt16

    def is_blank(self) -> Bool:
        return self.raw_start == self.raw_end

    def byte_len(self) -> UInt:
        if self.raw_end < self.raw_start:
            return 0
        return UInt(self.raw_end - self.raw_start)

    def flow(self) -> Flow:
        return Flow.Rtl if (self.flags & UInt8(1)) != 0 else Flow.Ltr

    def is_shaped(self) -> Bool:
        return (self.flags & UInt8(2)) != 0

    def is_run(self) -> Bool:
        return (self.flags & UInt8(4)) != 0


@fieldwise_init
struct ParagraphLayout(Movable):
    var id: ParagraphLayoutId
    var paragraphs: List[Paragraph]
    var line_widgets: List[PlacedLineWidget]
    var width: Float32
    var full_width: Float32
    var height: Float32
    var max_width: Optional[Float32]
    var align: Alignment
    var text_indent: Float32
    var text_indent_px: Float32
    var hanging_indent: HangingIndent
    var line_layouts: List[LineLayout]
    var scale: Float32
    var code_block: CodeBlockLayout
    var whole: UInt64
    var shaped_epoch: UInt64
    var newline: Float32
    var blank_box: Tuple[Float32, Float32, Float32]
    var disjoint_spans: Bool
    var span_proof: SpanProof
    var keyed: Optional[Keyed]
    var lazy: Optional[Pointer[UInt8, MutUntrackedOrigin]]

    def len(self) -> UInt:
        return UInt(len(self.paragraphs))


@fieldwise_init
struct ShiftDelta(Copyable, Equatable, ImplicitlyCopyable):
    var d_byte: Int32
    var d_y: Int32
    var d_line: Int32

    @staticmethod
    def zero() -> ShiftDelta:
        return ShiftDelta(0, 0, 0)

    def is_zero(self) -> Bool:
        return self.d_byte == 0 and self.d_y == 0 and self.d_line == 0

    def checked_add(self, rhs: ShiftDelta) -> Optional[ShiftDelta]:
        var d_byte = Int64(self.d_byte) + Int64(rhs.d_byte)
        var d_y = Int64(self.d_y) + Int64(rhs.d_y)
        var d_line = Int64(self.d_line) + Int64(rhs.d_line)
        if (
            d_byte < Int64(-2147483648)
            or d_byte > Int64(2147483647)
            or d_y < Int64(-2147483648)
            or d_y > Int64(2147483647)
            or d_line < Int64(-2147483648)
            or d_line > Int64(2147483647)
        ):
            return None
        return Optional[ShiftDelta](
            ShiftDelta(Int32(d_byte), Int32(d_y), Int32(d_line))
        )


@fieldwise_init
struct ShiftSpan(Copyable, Equatable, ImplicitlyCopyable):
    # Rust names this field `from`; `from_index` avoids a Mojo keyword collision.
    var from_index: UInt32
    var d_byte: Int32
    var d_y: Int32
    var d_line: Int32

    @staticmethod
    def new(from_index: UInt32, delta: ShiftDelta) -> ShiftSpan:
        return ShiftSpan(from_index, delta.d_byte, delta.d_y, delta.d_line)

    def delta(self) -> ShiftDelta:
        return ShiftDelta(self.d_byte, self.d_y, self.d_line)


union ShiftTable(Movable):
    # `Many` is an owned list standing in for Rust's immutable `Rc<[ShiftSpan]>`.
    case Empty()
    case One(ShiftSpan)
    case Many(List[ShiftSpan])

    @staticmethod
    def empty() -> ShiftTable:
        return ShiftTable.Empty()

    @staticmethod
    def one(span: ShiftSpan) -> ShiftTable:
        return ShiftTable.One(span)

    @staticmethod
    def many(var spans: List[ShiftSpan]) -> ShiftTable:
        return ShiftTable.Many(spans^)

    def is_empty(self) -> Bool:
        match self:
            case ShiftTable.Empty():
                return True
            case _:
                return False

    def delta_at(self, index: UInt) -> ShiftDelta:
        match self:
            case ShiftTable.Empty():
                return ShiftDelta.zero()
            case ShiftTable.One(span):
                if index >= UInt(span.from_index):
                    return span.delta()
                return ShiftDelta.zero()
            case ShiftTable.Many(spans):
                var lo = 0
                var hi = len(spans)
                while lo < hi:
                    var mid = lo + (hi - lo) // 2
                    if UInt(spans[mid].from_index) <= index:
                        lo = mid + 1
                    else:
                        hi = mid
                if lo == 0:
                    return ShiftDelta.zero()
                return spans[lo - 1].delta()


@fieldwise_init
struct LazyMeta(Movable):
    var style: TextStyle
    var forced: Optional[Flow]
    # Rust's `([u8; 4], u16)` represented as a fixed tuple.
    var element_features: List[
        Tuple[UInt8, UInt8, UInt8, UInt8, UInt16]
    ]
    var mono_tab_columns: NonZeroU8
    var wrap_anywhere: Bool
    var byte_order: Bool
    var by_line: Bool
    var allow_fixed_wrap: Bool
    var redacted: Bool


@fieldwise_init
struct Keyed(Movable):
    var content: Optional[String]
    var model_id: Optional[UInt64]
    var rev: Cell[Optional[UInt64]]
    var text_hash: UInt64
    var preedit: Optional[DisplaySplice]
    var doc_len: UInt
    var spans: Optional[List[Span]]
    var disjoint_spans: Bool
    var style_key: UInt64
    var start_flow: Flow
    var forced: Optional[Flow]
    var width_top2: Top2Width
    var full_width_top2: Top2Width
    var exact_int_y: Bool
    var shifts: ShiftTable
    # Opaque stand-in for `Option<PrimaryFace>` until the fallback-retain type
    # is available across this import cycle.
    var primary_face: Optional[Pointer[UInt8, MutUntrackedOrigin]]
    var unclean_shaped: UInt32
    var cost_units: Cell[UInt32]
    var cost_shaped: Cell[Optional[Tuple[UInt, UInt]]]
    var tracked_bytes: Cell[UInt32]
    var cache_key: UInt64
    var lazy_meta: Optional[LazyMeta]
    var evict_state: Cell[Optional[
        Tuple[
            Tuple[UInt64, UInt32, UInt32, UInt64, UInt32],
            UInt,
            UInt32,
            UInt16,
        ]
    ]]
    var recent_narrow_width: Cell[Optional[Float32]]


@fieldwise_init
struct Piece(Movable):
    var layout: Pointer[BrokenParagraph, MutUntrackedOrigin]
    var shared: Optional[Pointer[BrokenParagraph, MutUntrackedOrigin]]
    var start: UInt
    var end: UInt
    var x: Float32
    var y: Float32
    var height: Float32
    var flow: Flow
    var index: UInt
    var shaped: Bool
    var pad: Tuple[Float32, Float32]
    var isolates: List[Tuple[UInt32, UInt32]]
    var disjoint_spans: Bool
    var whole: Bool
    var line_start: UInt
    var line_end: UInt


union TextLayout(Copyable, ImplicitlyCopyable):
    case Single(Pointer[BrokenParagraph, MutUntrackedOrigin])
    case Columns(Pointer[UInt8, MutUntrackedOrigin])
    case Paragraphs(Pointer[ParagraphLayout, MutUntrackedOrigin])
    case Custom(Pointer[CustomTextLayout, MutUntrackedOrigin])

    def single(self) -> Optional[Pointer[BrokenParagraph, MutUntrackedOrigin]]:
        match self:
            case TextLayout.Single(layout):
                return Optional[Pointer[BrokenParagraph, MutUntrackedOrigin]](
                    layout
                )
            case _:
                return Optional[Pointer[BrokenParagraph, MutUntrackedOrigin]]()

    def columns(self) -> Optional[Pointer[UInt8, MutUntrackedOrigin]]:
        match self:
            case TextLayout.Columns(layout):
                return Optional[Pointer[UInt8, MutUntrackedOrigin]](layout)
            case _:
                return Optional[Pointer[UInt8, MutUntrackedOrigin]]()

    def view(self) -> TextFlow:
        match self:
            case TextLayout.Single(layout):
                return TextFlow.Single(layout)
            case TextLayout.Columns(layout):
                return TextFlow.Columns(layout)
            case TextLayout.Paragraphs(layout):
                return TextFlow.Paragraphs(layout)
            case TextLayout.Custom(layout):
                return TextFlow.Custom(layout)

    def content_key(self) -> Optional[UInt64]:
        match self:
            case TextLayout.Paragraphs(layout):
                return Optional[UInt64](layout[].whole)
            case _:
                return Optional[UInt64]()

    def span_proof(self) -> Optional[SpanProof]:
        match self:
            case TextLayout.Paragraphs(layout):
                return Optional[SpanProof](layout[].span_proof)
            case _:
                return Optional[SpanProof]()


union TextFlow(Copyable, ImplicitlyCopyable):
    case Single(Pointer[BrokenParagraph, MutUntrackedOrigin])
    case Columns(Pointer[UInt8, MutUntrackedOrigin])
    case Paragraphs(Pointer[ParagraphLayout, MutUntrackedOrigin])
    case Custom(Pointer[CustomTextLayout, MutUntrackedOrigin])
