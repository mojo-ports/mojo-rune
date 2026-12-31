# Shared declarations ported from Rune's rune-text layout and paragraph modules.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Mojo adaptations: non-owning `Rc`/`Arc` views use `Pointer`; the cache recycle
# pool retains `ArcPointer` owners to keep recycled layouts alive. `Vec`/`Box<[T]>`/`SmallVec` use `List[T]`; Rust
# `usize` uses `UInt`; fixed small arrays use tuples. Non-zero and `Cell` fields
# retain wrappers because their invariants affect callers.
from std.collections import Dict, List, Optional
from std.math import isfinite
from std.memory import ArcPointer, Pointer
from std.sys import size_of

from rune_core.tok import OpticalSize, TextStyle
from rune_core.text import Affinity
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.shaped.mod import ShapedParagraph
from rune_text.engine.views.mod import (
    ClusterView,
    InlineBoxView,
    LineView,
    PositionedItem,
    cluster_at_byte,
    get,
)
from rune_text_types.tt_block import CodeBlockLayout
from rune_text_types.tt_direction import Flow
from rune_text_types.tt_edit_hint_records import (
    DisplaySplice,
    EditHintRecord,
    EditSplice,
)
from rune_text_types.tt_span import (
    PILL_BOX,
    Span,
    TextDecoration,
    is_hidden_size,
)
from rune_text_types.tt_span_proof import SpanProof
from rune_text_types.tt_spec import HangingIndent, LineLayout
from rune_text_types.tt_boxes import INLINE_BOX, SpanBoxRun
from rune_text_types.engine_types import Alignment, BoundingBox, BreakReason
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


# The Rust iterator accepts a closure; the Mojo port returns those callback
# records through caller-owned storage so 48.6 can consume the same data.
def for_each_pill_box(
    mut layout: BrokenParagraph,
    line: Int,
    replaced_only: Bool,
    mut out: List[Tuple[InlineBoxView, Int, Optional[Int]]],
):
    var lookup = PillBoxLookup()
    var initialized = False
    for_each_pill_box_with_lookup(
        layout, line, replaced_only, lookup, initialized, out
    )


def for_each_pill_box_with_lookup(
    mut layout: BrokenParagraph,
    line: Int,
    replaced_only: Bool,
    mut lookup: PillBoxLookup,
    mut initialized: Bool,
    mut out: List[Tuple[InlineBoxView, Int, Optional[Int]]],
):
    out.clear()
    if not initialized:
        lookup.clear()
        for i in range(len(layout.shaped.inline_boxes)):
            var metadata = layout.shaped.inline_boxes[i].inline_box
            if metadata.id & PILL_BOX != 0:
                lookup[metadata.id] = (
                    UInt(metadata.index), Bool(metadata.baseline)
                )
        initialized = True
    var line_view = get(layout, line)
    if not line_view:
        return
    var items = line_view.value().items()
    while True:
        var next_item = items.next()
        if not next_item:
            break
        match next_item.value():
            case PositionedItem.InlineBox(var box):
                if (
                    box.id & PILL_BOX == 0
                    or box.width <= 0.0
                ):
                    continue
                if box.id not in lookup:
                    continue
                var metadata = lookup.get(box.id, (UInt(0), False))
                var index = Int(metadata[0])
                var replaced = metadata[1]
                if replaced_only and (not replaced or box.id & UInt64(1) != 0):
                    continue
                var replaced_end: Optional[Int] = None
                if replaced and box.id & UInt64(1) == 0:
                    var trailing_id = box.id | UInt64(1)
                    replaced_end = Optional[Int](index + 1)
                    if trailing_id in lookup:
                        var trailing = lookup.get(
                            trailing_id, (UInt(0), False)
                        )
                        replaced_end = Optional[Int](Int(trailing[0]))
                out.append((box, index, replaced_end))
            case _:
                pass


def _replaced_inline_cluster(
    mut layout: BrokenParagraph, index: Int
) -> Optional[ClusterView]:
    var cluster = cluster_at_byte(layout, index)
    if not cluster:
        return None
    var value = cluster.value()
    var text_range = value.text_range()
    if (
        value.advance() == 0.0
        and text_range[0] == index
        and text_range[1] > index
    ):
        return cluster
    return None


def _push_range_interval(
    mut intervals: List[Tuple[Float64, Float64, Float64, Float64]],
    x0: Float32,
    x1: Float32,
    y0: Float32,
    y1: Float32,
):
    intervals.append((Float64(x0), Float64(x1), Float64(y0), Float64(y1)))


def _push_range_interval_f64(
    mut intervals: List[Tuple[Float64, Float64, Float64, Float64]],
    x0: Float64,
    x1: Float64,
    y0: Float64,
    y1: Float64,
):
    intervals.append((x0, x1, y0, y1))


def _finish_line_intervals(
    mut intervals: List[Tuple[Float64, Float64, Float64, Float64]],
    line_index: Int,
    mut rects: List[Tuple[BoundingBox, UInt]],
):
    # A line can have disjoint bidi runs. Sort and merge only touching intervals.
    for i in range(1, len(intervals)):
        var current = intervals[i]
        var j = i
        while j > 0 and intervals[j - 1][0] > current[0]:
            intervals[j] = intervals[j - 1]
            j -= 1
        intervals[j] = current
    if len(intervals) == 0:
        return
    var x0 = intervals[0][0]
    var x1 = intervals[0][1]
    var y0 = intervals[0][2]
    var y1 = intervals[0][3]
    for i in range(1, len(intervals)):
        var next = intervals[i]
        if next[0] <= x1 + 0.5:
            x1 = max(x1, next[1])
            y0 = min(y0, next[2])
            y1 = max(y1, next[3])
        else:
            if x1 > x0:
                rects.append((
                    BoundingBox.new(Float32(x0), Float32(y0), Float32(x1), Float32(y1)),
                    UInt(line_index),
                ))
            x0 = next[0]
            x1 = next[1]
            y0 = next[2]
            y1 = next[3]
    if x1 > x0:
        rects.append((
            BoundingBox.new(Float32(x0), Float32(y0), Float32(x1), Float32(y1)),
            UInt(line_index),
        ))


def range_boxes_into(
    mut layout: BrokenParagraph,
    a: Int,
    b: Int,
    pill_boxes: Bool,
    mut rects: List[Tuple[BoundingBox, UInt]],
    mut intervals: List[Tuple[Float64, Float64, Float64, Float64]],
):
    rects.clear()
    intervals.clear()
    if a >= b or len(layout.lines) == 0:
        return
    var plain = len(layout.shaped.inline_boxes) == 0
    var justified = layout.alignment == Alignment.Justify
    var pill_lookup = PillBoxLookup()
    var pill_lookup_initialized = False
    var inline_lookup = Dict[UInt64, UInt]()
    var inline_lookup_initialized = False
    var group_starts = List[Int]()
    var group_ends = List[Int]()
    var group_seams = List[Float64]()
    for line_index in range(len(layout.lines)):
        var line_view = get(layout, line_index)
        if not line_view:
            continue
        var line = line_view.value()
        var line_range = line.text_range()
        if line_range[0] > line_range[1]:
            continue
        if line_range[0] >= b:
            break
        if line_range[1] <= a:
            continue
        var metrics = line.metrics()
        var y0 = min(metrics.block_min_coord, metrics.content_block_min_coord)
        var y1 = max(metrics.block_max_coord, metrics.content_block_max_coord)
        var start = Float64(metrics.inline_min_coord + metrics.offset)
        var end = start + Float64(metrics.advance)
        if justified and plain:
            end = start
            var full_runs = line.runs()
            while True:
                var next_run = full_runs.next()
                if not next_run:
                    break
                end += Float64(next_run.value().advance())
        intervals.clear()
        if plain and a <= line_range[0] and line_range[1] <= b:
            _push_range_interval_f64(
                intervals, start, end, Float64(y0), Float64(y1)
            )
        else:
            var runs = line.runs()
            while True:
                var next_run = runs.next()
                if not next_run:
                    break
                var run = next_run.value()
                if is_hidden_size(run.font_size()):
                    continue
                var run_range = run.text_range()
                if (
                    (run_range[0] < run_range[1] and run_range[1] <= a)
                    or b <= run_range[0]
                ):
                    continue
                var x = Float64(run.offset())
                var clusters = run.visual_clusters()
                while True:
                    var next_cluster = clusters.next()
                    if not next_cluster:
                        break
                    var cluster = next_cluster.value()
                    var cluster_range = cluster.text_range()
                    var advance = Float64(cluster.advance())
                    if (
                        a <= cluster_range[0]
                        and cluster_range[0] < b
                        and advance > 0.0
                    ):
                        _push_range_interval_f64(
                            intervals, x, x + advance, Float64(y0), Float64(y1)
                        )
                    x += advance

            var pill_items = List[
                Tuple[InlineBoxView, Int, Optional[Int]]
            ]()
            for_each_pill_box_with_lookup(
                layout,
                line_index,
                not pill_boxes,
                pill_lookup,
                pill_lookup_initialized,
                pill_items,
            )
            for pill_item_index in range(len(pill_items)):
                var pill_item = pill_items[pill_item_index]
                var box = pill_item[0]
                var index = pill_item[1]
                if pill_item[2]:
                    var replaced_end = pill_item[2].value()
                    if index < b and a < replaced_end:
                        var image_y0 = box.y
                        var image_y1 = box.y + box.height
                        if pill_boxes:
                            image_y0 = min(y0, image_y0)
                            image_y1 = max(y1, image_y1)
                        _push_range_interval(
                            intervals,
                            box.x,
                            box.x + box.width,
                            image_y0,
                            image_y1,
                        )
                elif pill_boxes:
                    var contains_pill_edge = False
                    if box.id & UInt64(1) == 0:
                        contains_pill_edge = a <= index and index < b
                    elif index > 0:
                        contains_pill_edge = a <= index - 1 and index - 1 < b
                    if contains_pill_edge:
                        _push_range_interval(
                            intervals, box.x, box.x + box.width, y0, y1
                        )

            if pill_boxes:
                var items = line.items()
                while True:
                    var next_item = items.next()
                    if not next_item:
                        break
                    match next_item.value():
                        case PositionedItem.InlineBox(var box):
                            if box.id & INLINE_BOX == 0 or box.width <= 0.0:
                                continue
                            if not inline_lookup_initialized:
                                inline_lookup.clear()
                                for i in range(len(layout.shaped.inline_boxes)):
                                    var metadata = layout.shaped.inline_boxes[i].inline_box
                                    if metadata.id & INLINE_BOX != 0:
                                        inline_lookup[metadata.id] = UInt(metadata.index)
                                inline_lookup_initialized = True
                            if box.id not in inline_lookup:
                                continue
                            var index = Int(inline_lookup.get(box.id, UInt(0)))
                            var replaced_cluster = _replaced_inline_cluster(
                                layout, index
                            )
                            if not replaced_cluster:
                                continue
                            var cluster_range = replaced_cluster.value().text_range()
                            if index < b and a < cluster_range[1]:
                                _push_range_interval(
                                    intervals,
                                    box.x,
                                    box.x + box.width,
                                    min(y0, box.y),
                                    max(y1, box.y + box.height),
                                )
                        case _:
                            pass

        if (
            line.break_reason() == BreakReason.Explicit
            and line_range[1] > line_range[0]
            and a <= line_range[1] - 1
            and line_range[1] - 1 < b
        ):
            var newline_cluster = cluster_at_byte(layout, line_range[1] - 1)
            if newline_cluster:
                var newline = newline_cluster.value()
                var metrics_for_newline = newline.run().metrics()
                var newline_width = (
                    Float64(metrics_for_newline.ascent)
                    + Float64(metrics_for_newline.descent)
                ) * 0.25
                if newline_width > 0.0:
                    if newline.is_rtl():
                        _push_range_interval_f64(
                            intervals,
                            start - newline_width,
                            start,
                            Float64(y0),
                            Float64(y1),
                        )
                    else:
                        _push_range_interval_f64(
                            intervals,
                            end,
                            end + newline_width,
                            Float64(y0),
                            Float64(y1),
                        )

        var group_start = len(rects)
        _finish_line_intervals(intervals, line_index, rects)
        if len(rects) > group_start:
            group_starts.append(group_start)
            group_ends.append(len(rects))
            group_seams.append(Float64(metrics.block_min_coord))
        intervals.clear()

    for i in range(1, len(group_starts)):
        var prev_start = group_starts[i - 1]
        var prev_end = group_ends[i - 1]
        var next_start = group_starts[i]
        var next_end = group_ends[i]
        var prev_min_y0 = Float64(rects[prev_start][0].y0)
        var prev_max_y1 = Float64(rects[prev_start][0].y1)
        var curr_min_y0 = Float64(rects[next_start][0].y0)
        var curr_max_y1 = Float64(rects[next_start][0].y1)
        for j in range(prev_start + 1, prev_end):
            prev_min_y0 = min(prev_min_y0, Float64(rects[j][0].y0))
            prev_max_y1 = max(prev_max_y1, Float64(rects[j][0].y1))
        for j in range(next_start + 1, next_end):
            curr_min_y0 = min(curr_min_y0, Float64(rects[j][0].y0))
            curr_max_y1 = max(curr_max_y1, Float64(rects[j][0].y1))
        if prev_max_y1 <= curr_min_y0:
            continue
        var seam = group_seams[i]
        if not isfinite(seam) or seam <= prev_min_y0 or seam >= curr_max_y1:
            seam = (prev_max_y1 + curr_min_y0) * 0.5
        var split = Float32(seam)
        for j in range(prev_start, prev_end):
            var rect = rects[j][0]
            rect.y1 = max(rect.y0, min(rect.y1, split))
            rects[j] = (rect, rects[j][1])
        for j in range(next_start, next_end):
            var rect = rects[j][0]
            rect.y0 = min(rect.y1, max(rect.y0, split))
            rects[j] = (rect, rects[j][1])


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
    # Pool slots own their backing values. `Pointer` remains in paragraph records as a non-owning
    # view, but a recycled value must retain an ArcPointer owner until it is taken or dropped.
    var slots: List[Tuple[ArcPointer[BrokenParagraph], UInt]]
    var shaped_slots: List[
        Tuple[ArcPointer[ShapedParagraph], UInt]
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
struct CachedBoxLine(Copyable):
    var clusters: List[Tuple[UInt, Float64, Float64]]
    var replaced_images: List[
        Tuple[UInt, UInt, UInt, Float64, Float64, Float64, Float64]
    ]
    var newline: Optional[Tuple[UInt, Float64, Float64]]
    var start: Float64
    var end: Float64
    var line_min: Float64
    var line_max: Float64

    def __copyinit__(out self, other: Self):
        self.clusters = other.clusters.copy()
        self.replaced_images = other.replaced_images.copy()
        self.newline = other.newline
        self.start = other.start
        self.end = other.end
        self.line_min = other.line_min
        self.line_max = other.line_max


# `FxHashMap` / `SmallVec` are represented by `Dict` / `List`; the nested optional
# map retains the distinction between an unbuilt pill lookup and a built empty lookup.
comptime PillBoxLookup = Dict[UInt64, Tuple[UInt, Bool]]

@fieldwise_init
struct RangeBoxCache(Movable):
    var lines: Dict[Tuple[UInt, UInt], CachedBoxLine]
    var pill_lookups: Dict[UInt, Optional[PillBoxLookup]]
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
