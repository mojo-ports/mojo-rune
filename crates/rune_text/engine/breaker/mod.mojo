# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/breaker/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Stage-2 line record types and reusable breaker state."""

from std.collections import List
from std.sys import size_of
from rune_text.bidi import reorder_visual
from rune_text.engine.breaker.align import (
    TotalFitConfig,
    TotalFitScratch,
    IsolateCursor,
    align_lines,
    apply_line_l1,
    compute_hanging_whitespace,
    slice_advance,
)
from rune_text.engine.breaker.glyph_masks import InlineGlyphStorage
from rune_text.engine.breaker.step import break_lines
from rune_text.engine.shaped.mod import LogicalItem, ShapedParagraph, _round_away
from rune_text.engine.spans import SPAN_FLAG_VA_BOTTOM, SPAN_FLAG_VA_TOP, SpanStyleMetrics
from rune_text_types.engine_types import (
    Alignment,
    AlignmentOptions,
    BidiLevel,
    BreakReason,
    InlineBoxKind,
)


comptime LF_REASON_MASK: UInt16 = 0b11
comptime LF_HAS_EXTRA: UInt16 = 1 << 2
comptime LF_EXTRA_SHIFT: UInt16 = 3
comptime LF_EXTRA_SENTINEL: UInt16 = 0x1FFF
comptime VI_INLINE_BOX_BIT: UInt32 = 1 << 31
comptime VI_LEVEL_SHIFT: UInt32 = 24
comptime VI_LEVEL_MASK: UInt32 = 0x7F
comptime VI_META_MASK: UInt32 = 0x00FF_FFFF
comptime BC_HAS_CONTENT: UInt32 = 1
comptime BC_TEXT_WRAP: UInt32 = 2
comptime BC_NO_BREAK_AFTER: UInt32 = 4


@fieldwise_init
struct LineRecord(Copyable, ImplicitlyCopyable):
    var item_start: UInt32
    var item_len: UInt16
    var flags: UInt16
    var top: Float32
    var baseline: Float32
    var bottom: Float32
    var advance: Float32
    var byte_start: UInt32
    var byte_end: UInt32

    @staticmethod
    def new(
        item_start: UInt32,
        item_len: UInt16,
        reason: BreakReason,
        top: Float32,
        baseline: Float32,
        bottom: Float32,
        advance: Float32,
    ) -> LineRecord:
        var reason_bits = UInt16(0)
        match reason:
            case BreakReason.Regular:
                reason_bits = 1
            case BreakReason.Explicit:
                reason_bits = 2
            case BreakReason.Emergency:
                reason_bits = 3
            case _:
                pass
        return LineRecord(
            item_start,
            item_len,
            reason_bits & LF_REASON_MASK,
            top,
            baseline,
            bottom,
            advance,
            0,
            0,
        )

    def with_byte_range(self, byte_start: UInt32, byte_end: UInt32) -> LineRecord:
        var result = self
        result.byte_start = byte_start
        result.byte_end = byte_end
        return result

    def break_reason(self) -> BreakReason:
        return BreakReason.from_bits(UInt8(self.flags & LF_REASON_MASK))

    def has_extra(self) -> Bool:
        return (self.flags & LF_HAS_EXTRA) != 0

    def set_extra_index(mut self, idx: Int):
        var hint = LF_EXTRA_SENTINEL
        if idx >= 0 and idx < Int(LF_EXTRA_SENTINEL):
            hint = UInt16(idx)
        self.flags = (self.flags & LF_REASON_MASK) | LF_HAS_EXTRA | (hint << LF_EXTRA_SHIFT)

    def extra_pos(self, line_index: UInt32, extras: List[LineExtra]) -> Optional[Int]:
        if not self.has_extra():
            return None
        var hint = self.flags >> LF_EXTRA_SHIFT
        if hint < LF_EXTRA_SENTINEL:
            return Optional[Int](Int(hint))
        for i in range(len(extras)):
            if extras[i].line_index == line_index:
                return Optional[Int](i)
        return None


@fieldwise_init
struct LineExtra(Copyable, ImplicitlyCopyable):
    var line_index: UInt32
    var offset: Float32
    var indent: Float32
    var hanging_advance: Float32
    var inline_min_coord: Float32
    var inline_max_coord: Float32
    var content_top: Float32
    var content_bottom: Float32
    var line_height: Float32
    var justify_per_gap: Float32
    var justify_end_cluster: UInt32
    var num_justify_gaps: UInt32


@fieldwise_init
struct VisualItem(Copyable, ImplicitlyCopyable):
    var x: Float32
    var advance: Float32
    var index: UInt32
    var kind_and_meta: UInt32

    @staticmethod
    def text_run(
        x: Float32,
        advance: Float32,
        slice_index: UInt32,
        style_index: UInt32,
        bidi_level: BidiLevel,
    ) -> VisualItem:
        return VisualItem(
            x,
            advance,
            slice_index,
            ((UInt32(bidi_level.to_u8()) & VI_LEVEL_MASK) << VI_LEVEL_SHIFT)
            | (style_index & VI_META_MASK),
        )

    @staticmethod
    def inline_box(
        x: Float32,
        advance: Float32,
        box_index: UInt32,
        span_id: UInt32,
        bidi_level: BidiLevel,
    ) -> VisualItem:
        return VisualItem(
            x,
            advance,
            box_index,
            VI_INLINE_BOX_BIT
            | ((UInt32(bidi_level.to_u8()) & VI_LEVEL_MASK) << VI_LEVEL_SHIFT)
            | (span_id & VI_META_MASK),
        )

    def is_inline_box(self) -> Bool:
        return (self.kind_and_meta & VI_INLINE_BOX_BIT) != 0

    def bidi_level(self) -> BidiLevel:
        return BidiLevel(UInt8((self.kind_and_meta >> VI_LEVEL_SHIFT) & VI_LEVEL_MASK))


@fieldwise_init
struct GlyphSliceRecord(Copyable, ImplicitlyCopyable, Equatable):
    var run_index: UInt32
    var cluster_start: UInt32
    var cluster_end: UInt32


struct BreakerCursor(Copyable, ImplicitlyCopyable):
    var item_idx: UInt32
    var cluster_idx: UInt32
    var x: Float32
    var max_over: Float32
    var max_under: Float32
    var content_over: Float32
    var content_under: Float32
    var top_height: Float32
    var bottom_height: Float32
    var num_word_separators: UInt32
    var last_style_idx: UInt32
    var flags: UInt32

    def __init__(out self):
        self.item_idx = 0
        self.cluster_idx = 0
        self.x = 0.0
        self.max_over = 0.0
        self.max_under = 0.0
        self.content_over = 0.0
        self.content_under = 0.0
        self.top_height = 0.0
        self.bottom_height = 0.0
        self.num_word_separators = 0
        self.last_style_idx = 0xFFFF_FFFF
        self.flags = 0

    def has_content(self) -> Bool:
        return (self.flags & BC_HAS_CONTENT) != 0

    def text_wrap(self) -> Bool:
        return (self.flags & BC_TEXT_WRAP) != 0

    def set_text_wrap(mut self, enabled: Bool):
        if enabled:
            self.flags |= BC_TEXT_WRAP
        else:
            self.flags &= ~BC_TEXT_WRAP

    def no_break_after(self) -> Bool:
        return (self.flags & BC_NO_BREAK_AFTER) != 0

    def set_no_break_after(mut self, enabled: Bool):
        if enabled:
            self.flags |= BC_NO_BREAK_AFTER
        else:
            self.flags &= ~BC_NO_BREAK_AFTER

    def reset_for_line(mut self, shaped: ShapedParagraph):
        var root = SpanStyleMetrics.default()
        if len(shaped.span_metrics) > 0:
            root = shaped.span_metrics[0]
        self.x = 0.0
        self.max_over = root.over
        self.max_under = root.under
        self.content_over = root.ascent
        self.content_under = root.descent
        self.top_height = 0.0
        self.bottom_height = 0.0
        self.num_word_separators = 0
        self.last_style_idx = 0xFFFF_FFFF
        self.flags = 0
        if shaped.span_text_wrap(0):
            self.flags |= BC_TEXT_WRAP

    def add_span_box(mut self, shaped: ShapedParagraph, style_idx: UInt32):
        if Int(style_idx) >= len(shaped.span_metrics):
            return
        var metrics = shaped.span_metrics[Int(style_idx)]
        var flags = UInt8(0)
        if Int(style_idx) < len(shaped.span_flags):
            flags = shaped.span_flags[Int(style_idx)]
        if (flags & SPAN_FLAG_VA_TOP) != 0:
            self.top_height = max(self.top_height, metrics.over + metrics.under)
        elif (flags & SPAN_FLAG_VA_BOTTOM) != 0:
            self.bottom_height = max(self.bottom_height, metrics.over + metrics.under)
        else:
            self.max_over = max(self.max_over, metrics.over + metrics.baseline_offset)
            self.max_under = max(self.max_under, metrics.under - metrics.baseline_offset)
            self.content_over = max(self.content_over, metrics.ascent + metrics.baseline_offset)
            self.content_under = max(self.content_under, metrics.descent - metrics.baseline_offset)


union PendingItem(Copyable, ImplicitlyCopyable):
    case Text(UInt32, UInt32, UInt32, BidiLevel)
    case Box(UInt32, UInt32, BidiLevel, Float32)


@fieldwise_init
struct LineConstraint(Copyable, ImplicitlyCopyable):
    var line_x: Float32
    var break_max: Float32
    var align_width: Optional[Float32]
    var indent: Float32
    var char_cap: Optional[UInt32]

    @staticmethod
    def default() -> LineConstraint:
        return LineConstraint(0.0, Float32(3.4028234663852886e38), None, 0.0, None)


struct BreakParams(Movable):
    var max_width: Optional[Float32]
    var alignment: Alignment
    var alignment_options: AlignmentOptions
    var y_frac: Float64
    var line_gaps: List[Tuple[Int, Float64]]
    var line_boxes: List[Tuple[Int, Int, Float32, Float32]]
    var line_constraints: List[Tuple[Int, Int, LineConstraint]]
    var first_indent: Float32
    var hanging_indent: Float32
    var wrap_anywhere: Bool
    var total_fit_text: Optional[String]
    var total_fit: Optional[TotalFitConfig]

    def __init__(out self):
        self.max_width = None
        self.alignment = Alignment.Start
        self.alignment_options = AlignmentOptions.default()
        self.y_frac = 0.0
        self.line_gaps = List[Tuple[Int, Float64]]()
        self.line_boxes = List[Tuple[Int, Int, Float32, Float32]]()
        self.line_constraints = List[Tuple[Int, Int, LineConstraint]]()
        self.first_indent = 0.0
        self.hanging_indent = 0.0
        self.wrap_anywhere = False
        self.total_fit_text = None
        self.total_fit = None

    @staticmethod
    def default() -> BreakParams:
        return BreakParams()


def _intact_atom_boundaries(shaped: ShapedParagraph, start: UInt32, end: UInt32) -> Bool:
    if shaped.clusters[Int(start)].is_ligature_cont():
        return False
    if Int(end) < len(shaped.clusters) and shaped.clusters[Int(end)].is_ligature_cont():
        return False
    return True


def _text_advance(
    shaped: ShapedParagraph,
    reuse_line_x: Bool,
    run_cluster_start: UInt32,
    run_cluster_end: UInt32,
    run_advance: Float32,
    cluster_start: UInt32,
    cluster_end: UInt32,
    line_x: Float32,
) -> Float32:
    if reuse_line_x:
        return line_x
    if (
        cluster_start == run_cluster_start and cluster_end == run_cluster_end
        and _intact_atom_boundaries(shaped, cluster_start, cluster_end)
    ):
        return run_advance
    return slice_advance(shaped, Int(cluster_start), Int(cluster_end))


def _resolve_overlay_x(
    shaped: ShapedParagraph,
    items: List[VisualItem],
    glyph_slices: List[GlyphSliceRecord],
    vis_start: Int,
    text_items_end: Int,
    target_box_idx: Int,
    at: Int,
    fallback_x: Float32,
    para_level: BidiLevel,
) -> Tuple[Float32, BidiLevel]:
    var best_prev_box: Optional[Tuple[Int, Float32, BidiLevel]] = None
    var best_next_box: Optional[Tuple[Int, Float32, BidiLevel]] = None
    for item_idx in range(vis_start, text_items_end):
        var item = items[item_idx]
        if not item.is_inline_box():
            continue
        var box_idx = Int(item.index)
        var box = shaped.inline_boxes[box_idx].inline_box
        if box.is_transparent_overlay() or box.index != at:
            continue
        var level = item.bidi_level()
        if box_idx < target_box_idx:
            var closer = True
            if best_prev_box:
                closer = box_idx > best_prev_box.value()[0]
            if closer:
                var edge = item.x + item.advance
                if level.is_rtl():
                    edge = item.x
                best_prev_box = Optional[Tuple[Int, Float32, BidiLevel]]((box_idx, edge, level))
        elif box_idx > target_box_idx:
            var closer = True
            if best_next_box:
                closer = box_idx < best_next_box.value()[0]
            if closer:
                var edge = item.x
                if level.is_rtl():
                    edge = item.x + item.advance
                best_next_box = Optional[Tuple[Int, Float32, BidiLevel]]((box_idx, edge, level))
    if best_prev_box:
        var found = best_prev_box.value()
        return (found[1], found[2])
    if best_next_box:
        var found = best_next_box.value()
        return (found[1], found[2])

    var best_after: Optional[Tuple[Int, Float32, BidiLevel]] = None
    for item_idx in range(vis_start, text_items_end):
        var item = items[item_idx]
        if item.is_inline_box():
            var box_idx = Int(item.index)
            var box = shaped.inline_boxes[box_idx].inline_box
            if not box.is_transparent_overlay() and box.index <= at:
                var should_replace = True
                if best_after:
                    should_replace = box.index >= best_after.value()[0]
                if should_replace:
                    var level = item.bidi_level()
                    var edge = item.x + item.advance
                    if level.is_rtl():
                        edge = item.x
                    best_after = Optional[Tuple[Int, Float32, BidiLevel]]((box.index, edge, level))
            continue

        var slice = glyph_slices[Int(item.index)]
        var slice_start = Int(slice.cluster_start)
        var slice_end = Int(slice.cluster_end)
        if slice_start >= slice_end:
            continue
        var level = item.bidi_level()
        var rtl = level.is_rtl()
        var local_x = Float32(0.0)
        var cluster_idx = slice_start
        while cluster_idx < slice_end:
            var byte_range = shaped.cluster_byte_range(cluster_idx)
            if at >= Int(byte_range[0]) and at < Int(byte_range[1]):
                var x = item.x + local_x
                if rtl:
                    x = item.x + item.advance - local_x
                return (x, level)
            if shaped.clusters[cluster_idx].is_ligature_cont():
                local_x += shaped.clusters[cluster_idx].advance
                cluster_idx += 1
                continue
            var atom_end = cluster_idx + 1
            while atom_end < len(shaped.clusters) and shaped.clusters[atom_end].is_ligature_cont():
                atom_end += 1
            if atom_end <= slice_end:
                var atom_advance = shaped.atom_raw_advance(cluster_idx, atom_end)
                if atom_end > cluster_idx + 1:
                    var sub_x = local_x + shaped.clusters[cluster_idx].advance
                    for sub_idx in range(cluster_idx + 1, atom_end):
                        var sub_range = shaped.cluster_byte_range(sub_idx)
                        if at >= Int(sub_range[0]) and at < Int(sub_range[1]):
                            var x = item.x + sub_x
                            if rtl:
                                x = item.x + item.advance - sub_x
                            return (x, level)
                        sub_x += shaped.clusters[sub_idx].advance
                local_x += atom_advance
                cluster_idx = atom_end
            else:
                local_x += shaped.clusters[cluster_idx].advance
                cluster_idx += 1
        var last_range = shaped.cluster_byte_range(slice_end - 1)
        var last_end = Int(last_range[1])
        if last_end <= at:
            var should_replace = True
            if best_after:
                should_replace = last_end >= best_after.value()[0]
            if should_replace:
                var edge = item.x + item.advance
                if rtl:
                    edge = item.x
                best_after = Optional[Tuple[Int, Float32, BidiLevel]]((last_end, edge, level))
    if best_after:
        var found = best_after.value()
        return (found[1], found[2])
    return (fallback_x, para_level)


struct LineSink(Movable):
    var lines: List[LineRecord]
    var items: List[VisualItem]
    var glyph_slices: List[GlyphSliceRecord]
    var line_extras: List[LineExtra]
    var large_line_item_lens: List[Tuple[UInt32, UInt32]]
    var line_y: Float64
    var height_f64: Float64
    var width: Float32
    var full_width: Float32
    var gap_cursor: Int
    var isolate_cursor: IsolateCursor
    var overlay_cursor: Int

    def __init__(out self, y_frac: Float64):
        self.lines = List[LineRecord]()
        self.items = List[VisualItem]()
        self.glyph_slices = List[GlyphSliceRecord]()
        self.line_extras = List[LineExtra]()
        self.large_line_item_lens = List[Tuple[UInt32, UInt32]]()
        self.line_y = y_frac
        self.height_f64 = 0.0
        self.width = 0.0
        self.full_width = 0.0
        self.gap_cursor = 0
        self.isolate_cursor = IsolateCursor()
        self.overlay_cursor = 0

    def commit(
        mut self,
        shaped: ShapedParagraph,
        mut cur: BreakerCursor,
        mut start_item: UInt32,
        mut start_cluster: UInt32,
        reason: BreakReason,
        line_x: Float32,
        line_max: Float32,
        line_indent: Float32,
        align_override: Optional[Float32],
        mut scratch: BreakerScratch,
        line_gaps: List[Tuple[Int, Float64]],
    ):
        scratch.raw_items.clear()
        var item_count = shaped.logical_item_count()
        var end_item = min(cur.item_idx, UInt32(item_count))
        var lo_byte = UInt32(0xFFFF_FFFF)
        var hi_byte = UInt32(0)
        var ii = start_item
        while ii <= end_item and Int(ii) < item_count:
            var logical = shaped.logical_item(Int(ii))
            if ii == end_item:
                match logical:
                    case LogicalItem.InlineBox(_):
                        break
                    case _:
                        pass
            match logical:
                case LogicalItem.InlineBox(box_idx):
                    var box = shaped.inline_boxes[Int(box_idx)]
                    if box.inline_box.kind != InlineBoxKind.OutOfFlow:
                        scratch.raw_items.append(
                            PendingItem.Box(box_idx, box.span_id, box.bidi_level, box.inline_box.width)
                        )
                case LogicalItem.TextRun(run_idx):
                    var run = shaped.runs[Int(run_idx)]
                    var cluster_start = run.cluster_start
                    var cluster_end = run.cluster_end
                    if ii == start_item:
                        cluster_start = max(cluster_start, start_cluster)
                    if ii == end_item:
                        cluster_end = min(cluster_end, cur.cluster_idx)
                    if cluster_start < cluster_end:
                        var first_byte = shaped.clusters[Int(cluster_start)].byte_start
                        var last_range = shaped.cluster_byte_range(Int(cluster_end - 1))
                        lo_byte = min(lo_byte, first_byte)
                        hi_byte = max(hi_byte, last_range[1])
                        scratch.raw_items.append(
                            PendingItem.Text(run_idx, cluster_start, cluster_end, run.bidi_level)
                        )
            if ii == end_item:
                break
            ii += 1

        var has_text = lo_byte != UInt32(0xFFFF_FFFF)
        var line_start = UInt32(0)
        var line_end = UInt32(0)
        if has_text:
            line_start = lo_byte
            line_end = hi_byte
        elif len(self.lines) > 0:
            line_start = self.lines[len(self.lines) - 1].byte_end
            line_end = line_start
        var para_level = shaped.paragraph_level_at_byte(line_start)
        var wrapped = reason == BreakReason.Regular or reason == BreakReason.Emergency
        var needs_reorder = apply_line_l1(shaped, scratch.raw_items, para_level, wrapped, self.isolate_cursor)
        var overflow = cur.x - (line_max - line_indent)
        if wrapped:
            overflow = Float32(3.4028234663852886e38)
        var hanging = compute_hanging_whitespace(shaped, scratch.raw_items, para_level, overflow)
        var num_justify_gaps = cur.num_word_separators
        if hanging[2] < num_justify_gaps:
            num_justify_gaps -= hanging[2]

        if needs_reorder and len(scratch.raw_items) > 1:
            var levels = List[BidiLevel]()
            for item in scratch.raw_items:
                match item:
                    case PendingItem.Text(_, _, _, level) | PendingItem.Box(_, _, level, _):
                        levels.append(level)
            var order = reorder_visual(levels)
            var reordered = List[PendingItem]()
            for idx in order:
                reordered.append(scratch.raw_items[idx])
            scratch.raw_items = reordered^

        var vis_start = len(self.items)
        var reuse_line_x = False
        if len(scratch.raw_items) == 1:
            match scratch.raw_items[0]:
                case PendingItem.Text(_, cluster_start, cluster_end, _):
                    reuse_line_x = _intact_atom_boundaries(shaped, cluster_start, cluster_end)
                    if reuse_line_x and reason == BreakReason.Explicit:
                        var last = shaped.clusters[Int(cluster_end) - 1]
                        reuse_line_x = (
                            UInt32(cur.x.to_bits()) != UInt32(0x8000_0000)
                            and not last.is_ligature_cont()
                            and UInt32(last.advance.to_bits()) == UInt32(0)
                        )
                case _:
                    pass
        for item in scratch.raw_items:
            match item:
                case PendingItem.Box(box_idx, span_id, level, width):
                    var x = Float32(0.0)
                    if len(self.items) > vis_start:
                        x = self.items[len(self.items) - 1].x + self.items[len(self.items) - 1].advance
                    self.items.append(VisualItem.inline_box(x, width, box_idx, span_id, level))
                case PendingItem.Text(run_idx, cluster_start, cluster_end, level):
                    var run = shaped.runs[Int(run_idx)]
                    var style_idx = shaped.cluster_style_index(Int(run_idx), Int(cluster_start))
                    var multi_styles = run.has_multi_span()
                    if shaped.rare and len(shaped.rare.value().cluster_style_indices) > 0:
                        multi_styles = multi_styles and True
                    else:
                        multi_styles = False
                    if not multi_styles:
                        var advance = _text_advance(
                            shaped,
                            reuse_line_x,
                            run.cluster_start,
                            run.cluster_end,
                            run.advance,
                            cluster_start,
                            cluster_end,
                            cur.x,
                        )
                        var slice_idx = UInt32(len(self.glyph_slices))
                        self.glyph_slices.append(GlyphSliceRecord(run_idx, cluster_start, cluster_end))
                        var x = Float32(0.0)
                        if len(self.items) > vis_start:
                            x = self.items[len(self.items) - 1].x + self.items[len(self.items) - 1].advance
                        self.items.append(VisualItem.text_run(x, advance, slice_idx, style_idx, level))
                    else:
                        scratch.sub_slices.clear()
                        var sub_start = cluster_start
                        var current_style = style_idx
                        for ci in range(Int(cluster_start) + 1, Int(cluster_end)):
                            var next_style = shaped.cluster_style_index(Int(run_idx), ci)
                            if next_style != current_style:
                                scratch.sub_slices.append((sub_start, UInt32(ci), current_style))
                                sub_start = UInt32(ci)
                                current_style = next_style
                        scratch.sub_slices.append((sub_start, cluster_end, current_style))
                        for slice_order in range(len(scratch.sub_slices)):
                            var si = slice_order
                            if level.is_rtl():
                                si = len(scratch.sub_slices) - 1 - slice_order
                            var sub = scratch.sub_slices[si]
                            var advance = _text_advance(
                                shaped,
                                reuse_line_x and len(scratch.sub_slices) == 1,
                                run.cluster_start,
                                run.cluster_end,
                                run.advance,
                                sub[0],
                                sub[1],
                                cur.x,
                            )
                            var slice_idx = UInt32(len(self.glyph_slices))
                            self.glyph_slices.append(GlyphSliceRecord(run_idx, sub[0], sub[1]))
                            var x = Float32(0.0)
                            if len(self.items) > vis_start:
                                x = self.items[len(self.items) - 1].x + self.items[len(self.items) - 1].advance
                            self.items.append(VisualItem.text_run(x, advance, slice_idx, sub[2], level))

        var fallback_x = Float32(0.0)
        if len(self.items) > vis_start:
            var last_item = self.items[len(self.items) - 1]
            fallback_x = last_item.x + last_item.advance
        if len(shaped.runs) > 0 and self.overlay_cursor < len(shaped.inline_boxes):
            var text_items_end = len(self.items)
            var is_last_commit = reason == BreakReason.NoBreak
            while self.overlay_cursor < len(shaped.inline_boxes):
                var box_idx = self.overlay_cursor
                var shaped_box = shaped.inline_boxes[box_idx]
                var box = shaped_box.inline_box
                if not box.is_transparent_overlay():
                    self.overlay_cursor += 1
                    continue
                var at = box.index
                var previous_box = -1
                var search_idx = box_idx - 1
                while search_idx >= 0 and shaped.inline_boxes[search_idx].inline_box.index == at:
                    var candidate = shaped.inline_boxes[search_idx].inline_box
                    if candidate.kind != InlineBoxKind.OutOfFlow and not candidate.is_transparent_overlay():
                        previous_box = search_idx
                        break
                    search_idx -= 1
                var next_box = -1
                search_idx = box_idx + 1
                while search_idx < len(shaped.inline_boxes) and shaped.inline_boxes[search_idx].inline_box.index == at:
                    var candidate = shaped.inline_boxes[search_idx].inline_box
                    if candidate.kind != InlineBoxKind.OutOfFlow and not candidate.is_transparent_overlay():
                        next_box = search_idx
                        break
                    search_idx += 1

                var due = is_last_commit
                var target_box = previous_box if previous_box >= 0 else next_box
                if not due and target_box >= 0:
                    for item_idx in range(vis_start, text_items_end):
                        var item = self.items[item_idx]
                        if item.is_inline_box() and Int(item.index) == target_box:
                            due = True
                            break
                elif not due and target_box < 0:
                    due = has_text and at < Int(line_end)
                if not due:
                    break

                var overlay = _resolve_overlay_x(
                    shaped, self.items, self.glyph_slices, vis_start, text_items_end,
                    box_idx, at, fallback_x, para_level,
                )
                self.items.append(
                    VisualItem.inline_box(overlay[0], 0.0, UInt32(box_idx), shaped_box.span_id, overlay[1])
                )
                cur.flags |= BC_HAS_CONTENT
                cur.max_over = max(cur.max_over, shaped_box.ascent + shaped_box.baseline_offset)
                cur.max_under = max(cur.max_under, shaped_box.descent - shaped_box.baseline_offset)
                cur.content_over = max(cur.content_over, shaped_box.ascent + shaped_box.baseline_offset)
                cur.content_under = max(cur.content_under, shaped_box.descent - shaped_box.baseline_offset)
                self.overlay_cursor += 1

        var visible_len = len(self.items) - vis_start
        var item_len = UInt16(min(visible_len, 0xFFFF))
        var line_idx = len(self.lines)
        if visible_len >= 0xFFFF:
            self.large_line_item_lens.append((UInt32(line_idx), UInt32(visible_len)))
        var invisible = not cur.has_content() and visible_len > 0
        var over = Float32(0.0) if invisible else cur.max_over
        var under = Float32(0.0) if invisible else cur.max_under
        if cur.top_height > over + under:
            under += cur.top_height - over - under
        if cur.bottom_height > over + under:
            over += cur.bottom_height - over - under
        var line_height = Float32(0.0) if invisible else over + under
        var top = Float32(self.line_y)
        if shaped.quantize:
            top = _round_away(top)
        var baseline = top + over
        var bottom = baseline + under
        if shaped.quantize:
            bottom = _round_away(bottom)
        var content_top = baseline if invisible else baseline - cur.content_over
        var content_bottom = baseline if invisible else baseline + cur.content_under
        self.line_y += Float64(line_height)
        self.height_f64 += Float64(line_height)
        var rec = LineRecord.new(
            UInt32(vis_start), item_len, reason, top, baseline, bottom, cur.x
        ).with_byte_range(line_start, line_end)
        var inline_max = line_x + (align_override.value() if align_override else line_max)
        var need_extra = (
            line_x != 0.0 or line_indent != 0.0 or hanging[0] != 0.0
            or num_justify_gaps != 0 or align_override
            or content_top != top or content_bottom != bottom
            or line_height != bottom - top
        )
        if need_extra:
            var extra_idx = len(self.line_extras)
            self.line_extras.append(
                LineExtra(
                    UInt32(line_idx), 0.0, line_indent, hanging[0], line_x, inline_max,
                    content_top, content_bottom, line_height, 0.0, hanging[1], num_justify_gaps,
                )
            )
            rec.set_extra_index(extra_idx)
        self.lines.append(rec)
        while self.gap_cursor < len(line_gaps) and line_gaps[self.gap_cursor][0] < line_idx:
            self.gap_cursor += 1
        if self.gap_cursor < len(line_gaps) and line_gaps[self.gap_cursor][0] == line_idx:
            self.line_y += line_gaps[self.gap_cursor][1]
            self.height_f64 += line_gaps[self.gap_cursor][1]
        start_cluster = cur.cluster_idx
        start_item = cur.item_idx
        cur.reset_for_line(shaped)


struct BreakerScratch(Movable):
    var raw_items: List[PendingItem]
    var sub_slices: List[Tuple[UInt32, UInt32, UInt32]]
    var total_fit: TotalFitScratch
    var inline_bytes: List[UInt32]

    def __init__(out self):
        self.raw_items = List[PendingItem]()
        self.sub_slices = List[Tuple[UInt32, UInt32, UInt32]]()
        self.total_fit = TotalFitScratch()
        self.inline_bytes = List[UInt32]()

    def clear_and_shrink(mut self):
        self.raw_items.clear()
        self.sub_slices.clear()
        self.total_fit.clear()
        self.inline_bytes.clear()


struct BrokenParagraph(Movable):
    var shaped: ShapedParagraph
    var lines: List[LineRecord]
    var items: List[VisualItem]
    var glyph_slices: List[GlyphSliceRecord]
    var line_extras: List[LineExtra]
    var large_line_item_lens: List[Tuple[UInt32, UInt32]]
    var inline_glyphs: Optional[InlineGlyphStorage]
    var layout_id: UInt64
    var cache_shape_key: UInt64
    var cache_key: UInt64
    var width: Float32
    var full_width: Float32
    var height: Float32
    var height_f64: Float64
    var alignment: Alignment
    var redacted: Bool
    var inline_glyphs_oversized: Bool
    var max_width: Optional[Float32]

    def __init__(out self):
        self.shaped = ShapedParagraph.empty()
        self.lines = List[LineRecord]()
        self.items = List[VisualItem]()
        self.glyph_slices = List[GlyphSliceRecord]()
        self.line_extras = List[LineExtra]()
        self.large_line_item_lens = List[Tuple[UInt32, UInt32]]()
        self.inline_glyphs = None
        self.layout_id = 0
        self.cache_shape_key = 0
        self.cache_key = 0
        self.width = 0.0
        self.full_width = 0.0
        self.height = 0.0
        self.height_f64 = 0.0
        self.alignment = Alignment.Start
        self.redacted = False
        self.inline_glyphs_oversized = False
        self.max_width = None

    @staticmethod
    def empty() -> BrokenParagraph:
        return BrokenParagraph()

    def clear(mut self):
        self.shaped.clear()
        self.lines.clear()
        self.items.clear()
        self.glyph_slices.clear()
        self.line_extras.clear()
        self.large_line_item_lens.clear()
        self.inline_glyphs = None
        self.layout_id = 0
        self.cache_shape_key = 0
        self.cache_key = 0
        self.width = 0.0
        self.full_width = 0.0
        self.height = 0.0
        self.height_f64 = 0.0
        self.alignment = Alignment.Start
        self.redacted = False
        self.inline_glyphs_oversized = False
        self.max_width = None

    def line_item_range(self, line_idx: Int) -> Tuple[Int, Int]:
        var line = self.lines[line_idx]
        var item_len = Int(line.item_len)
        if item_len == Int(0xFFFF):
            for extra in self.large_line_item_lens:
                if Int(extra[0]) == line_idx:
                    item_len = Int(extra[1])
                    break
        var start = Int(line.item_start)
        return (start, start + item_len)

    def heap_bytes(self) -> Int:
        var total = self.lines.capacity() * size_of[LineRecord]()
        total += self.items.capacity() * size_of[VisualItem]()
        total += self.glyph_slices.capacity() * size_of[GlyphSliceRecord]()
        total += self.line_extras.capacity() * size_of[LineExtra]()
        total += self.large_line_item_lens.capacity() * size_of[Tuple[UInt32, UInt32]]()
        if self.inline_glyphs:
            total += self.inline_glyphs.value().heap_bytes()
        return total

    def has_inline_glyphs(self) -> Bool:
        if self.inline_glyphs:
            return len(self.inline_glyphs.value().broken_glyphs) != 0
        return False

    def inline_glyph_id(self, glyph_idx: Int) -> UInt32:
        if self.inline_glyphs:
            return self.inline_glyphs.value().glyph_id(glyph_idx)
        return 0

    def rebreak_into(mut self, var shaped: ShapedParagraph, params: BreakParams, mut scratch: BreakerScratch):
        var sink = break_lines(shaped, params, scratch)
        self.shaped = shaped^
        self.lines = sink.lines^
        sink.lines = List[LineRecord]()
        self.items = sink.items^
        sink.items = List[VisualItem]()
        self.glyph_slices = sink.glyph_slices^
        sink.glyph_slices = List[GlyphSliceRecord]()
        self.line_extras = sink.line_extras^
        sink.line_extras = List[LineExtra]()
        self.large_line_item_lens = sink.large_line_item_lens^
        sink.large_line_item_lens = List[Tuple[UInt32, UInt32]]()
        self.width = sink.width
        self.full_width = sink.full_width
        self.height_f64 = sink.height_f64
        self.height = Float32(sink.height_f64)
        self.alignment = params.alignment
        self.max_width = params.max_width
        self.inline_glyphs = None
        self.inline_glyphs_oversized = False
        self.layout_id = 0
        self.cache_shape_key = 0
        self.cache_key = 0
