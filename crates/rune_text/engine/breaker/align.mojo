# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/breaker/align.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Line-local bidi fixes, trailing whitespace, and horizontal alignment."""

from std.collections import List
from rune_text.engine.breaker.mod import LineExtra, LineRecord, PendingItem, VisualItem
from rune_text.engine.shaped.mod import L1Class, ShapedParagraph
from rune_text.engine.unicode import Whitespace
from rune_text_types.engine_types import Alignment, AlignmentOptions, BidiLevel, BreakReason


struct IsolateCursor(Movable):
    var next_event: Int
    var depth: Int

    def __init__(out self):
        self.next_event = 0
        self.depth = 0

    def has_unclosed(mut self, events: List[Tuple[UInt32, Int8]], items: List[PendingItem]) -> Bool:
        if len(events) == 0:
            return False
        var last_cluster = UInt32(0)
        var has_text = False
        for item in items:
            match item:
                case PendingItem.Text(_, _, cluster_end, _):
                    last_cluster = max(last_cluster, cluster_end)
                    has_text = True
                case _:
                    pass
        if not has_text:
            return False
        if self.next_event > 0 and events[self.next_event - 1][0] >= last_cluster:
            self.next_event = 0
            self.depth = 0
        while self.next_event < len(events) and events[self.next_event][0] < last_cluster:
            if events[self.next_event][1] > 0:
                self.depth += 1
            elif self.depth > 0:
                self.depth -= 1
            self.next_event += 1
        return self.depth > 0


def _has_nonzero(items: List[PendingItem]) -> Bool:
    for item in items:
        match item:
            case PendingItem.Text(_, _, _, level) | PendingItem.Box(_, _, level, _):
                if level.to_u8() != 0:
                    return True
    return False


def apply_line_l1(
    shaped: ShapedParagraph,
    mut items: List[PendingItem],
    para_level: BidiLevel,
    is_wrapped: Bool,
    mut isolate_cursor: IsolateCursor,
) -> Bool:
    if is_wrapped and isolate_cursor.has_unclosed(shaped.isolate_events, items):
        return _has_nonzero(items)
    var has_nonzero = _has_nonzero(items)
    if para_level.to_u8() == 0 and not has_nonzero:
        return False
    var committed = -1
    var split_cluster = UInt32(0)
    for i in range(len(items) - 1, -1, -1):
        match items[i]:
            case PendingItem.Box(box_idx, _, _, _):
                var box = shaped.inline_boxes[Int(box_idx)].inline_box
                if box.transparent_break and box.width == 0.0:
                    continue
                break
            case PendingItem.Text(_, cluster_start, cluster_end, _):
                var cur = cluster_end
                var stopped_on_other = False
                while cur > cluster_start:
                    var prev = cur - 1
                    var class_ = shaped.l1_class(Int(prev))
                    if class_ == L1Class.Resettable:
                        committed = i
                        split_cluster = prev
                        cur = prev
                    elif class_ == L1Class.X9Transparent:
                        cur = prev
                    else:
                        stopped_on_other = True
                        break
                if stopped_on_other:
                    break
    if committed >= 0:
        for i in range(committed + 1, len(items)):
            var item = items[i]
            match item:
                case PendingItem.Text(run_idx, cluster_start, cluster_end, _):
                    items[i] = PendingItem.Text(run_idx, cluster_start, cluster_end, para_level)
                case PendingItem.Box(box_idx, span_id, _, width):
                    var box = shaped.inline_boxes[Int(box_idx)].inline_box
                    if box.transparent_break and box.width == 0.0:
                        items[i] = PendingItem.Box(box_idx, span_id, para_level, width)
        var committed_item = items[committed]
        match committed_item:
            case PendingItem.Text(run_idx, cluster_start, cluster_end, level):
                if level != para_level:
                    if split_cluster == cluster_start:
                        items[committed] = PendingItem.Text(
                            run_idx, cluster_start, cluster_end, para_level
                        )
                    else:
                        items[committed] = PendingItem.Text(
                            run_idx, cluster_start, split_cluster, level
                        )
                        items.insert(
                            committed + 1,
                            PendingItem.Text(run_idx, split_cluster, cluster_end, para_level),
                        )
            case _:
                pass
    has_nonzero = _has_nonzero(items)
    return has_nonzero


def slice_advance(shaped: ShapedParagraph, start: Int, end: Int) -> Float32:
    if not shaped.rare or len(shaped.rare.value().ligature_advances) == 0:
        var total = Float32(0.0)
        for ci in range(start, end):
            total += shaped.clusters[ci].advance
        return total
    var total = Float32(0.0)
    var ci = start
    var total_clusters = len(shaped.clusters)
    while ci < end:
        if shaped.clusters[ci].is_ligature_cont():
            total += shaped.clusters[ci].advance
            ci += 1
            continue
        var atom_end = ci + 1
        while atom_end < total_clusters and shaped.clusters[atom_end].is_ligature_cont():
            atom_end += 1
        if atom_end <= end:
            total += shaped.atom_raw_advance(ci, atom_end)
            ci = atom_end
        else:
            for i in range(ci, end):
                total += shaped.clusters[i].advance
            ci = end
    return total


def compute_hanging_whitespace(
    shaped: ShapedParagraph,
    items: List[PendingItem],
    para_level: BidiLevel,
    overflow: Float32,
) -> Tuple[Float32, UInt32, UInt32]:
    var hanging = Float32(0.0)
    var justify_end = UInt32(0xFFFF_FFFF)
    var hanging_gaps = UInt32(0)
    var in_cond_suffix = True
    var cond_advance = Float32(0.0)
    var has_cond_advance = False
    for item_idx in range(len(items) - 1, -1, -1):
        match items[item_idx]:
            case PendingItem.Box(box_idx, _, _, _):
                var box = shaped.inline_boxes[Int(box_idx)].inline_box
                if box.transparent_break and box.width == 0.0:
                    continue
                break
            case PendingItem.Text(run_idx, cluster_start, cluster_end, level):
                if level != para_level:
                    break
                var ci = cluster_end
                while ci > cluster_start:
                    var atom_end = ci
                    ci -= 1
                    while ci > cluster_start and shaped.clusters[Int(ci)].is_ligature_cont():
                        ci -= 1
                    var whitespace = shaped.clusters[Int(ci)].whitespace()
                    var hangs = (
                        whitespace == Whitespace.Space or whitespace == Whitespace.Tab
                        or whitespace == Whitespace.IdeographicSpace
                        or whitespace == Whitespace.OtherSpaceSeparator
                        or whitespace == Whitespace.Newline
                    )
                    if not hangs:
                        return (hanging, justify_end, hanging_gaps)
                    var advance = shaped.atom_raw_advance(Int(ci), Int(atom_end))
                    if in_cond_suffix and whitespace != Whitespace.Newline:
                        var style_idx = shaped.cluster_style_index(Int(run_idx), Int(ci))
                        if shaped.span_preserve_ws(style_idx):
                            cond_advance += advance
                            has_cond_advance = True
                        else:
                            in_cond_suffix = False
                            if has_cond_advance and (cond_advance <= 0.0 or cond_advance > overflow):
                                return (hanging, justify_end, hanging_gaps)
                    hanging += advance
                    justify_end = ci
                    if whitespace.is_space_or_nbsp():
                        hanging_gaps += 1
    if has_cond_advance:
        var retained = min(cond_advance, overflow)
        if retained < 0.0:
            retained = 0.0
        hanging -= cond_advance - retained
    return (hanging, justify_end, hanging_gaps)


def align_lines(
    shaped: ShapedParagraph,
    mut lines: List[LineRecord],
    mut line_extras: List[LineExtra],
    default_line_width: Float32,
    alignment: Alignment,
    options: AlignmentOptions,
):
    if (
        (alignment == Alignment.Start or alignment == Alignment.Left)
        and not options.last_line_alignment
        and not shaped.base_level.is_rtl()
        and len(shaped.para_base_levels) == 0
        and len(line_extras) == 0
    ):
        return
    for line_idx in range(len(lines)):
        var line = lines[line_idx]
        var is_rtl = shaped.paragraph_level_at_byte(line.byte_start).is_rtl()
        var extra_pos = line.extra_pos(UInt32(line_idx), line_extras)
        var indent = Float32(0.0)
        var hanging = Float32(0.0)
        var line_width = default_line_width
        var num_gaps = UInt32(0)
        if extra_pos:
            var extra = line_extras[extra_pos.value()]
            indent = extra.indent
            hanging = extra.hanging_advance
            line_width = extra.inline_max_coord - extra.inline_min_coord
            num_gaps = extra.num_justify_gaps
        var offset = -hanging if is_rtl else indent
        var justify_per_gap = Float32(0.0)
        var free_space = line_width - indent - line.advance + hanging
        if not options.align_when_overflowing and free_space <= 0.0:
            if is_rtl:
                offset += free_space
        else:
            var is_last = line.break_reason() == BreakReason.NoBreak or line.break_reason() == BreakReason.Explicit
            var line_align = alignment
            if is_last:
                if options.last_line_alignment:
                    line_align = options.last_line_alignment.value()
                elif alignment == Alignment.Justify:
                    line_align = Alignment.Start
            if line_align == Alignment.Right or (line_align == Alignment.Start and is_rtl) or (
                line_align == Alignment.End and not is_rtl
            ):
                offset += free_space
            elif line_align == Alignment.Center:
                offset += free_space * 0.5
            elif line_align == Alignment.Justify and free_space > 0.0:
                if num_gaps == 0:
                    if is_rtl:
                        offset += free_space
                else:
                    justify_per_gap = free_space / Float32(num_gaps)
        if extra_pos:
            line_extras[extra_pos.value()].offset = offset
            line_extras[extra_pos.value()].justify_per_gap = justify_per_gap
        elif offset != 0.0 or justify_per_gap != 0.0:
            var extra = LineExtra(
                UInt32(line_idx), offset, 0.0, 0.0, 0.0, default_line_width,
                line.top, line.bottom, line.bottom - line.top, justify_per_gap,
                0xFFFF_FFFF, 0,
            )
            var idx = len(line_extras)
            line_extras.append(extra)
            lines[line_idx].set_extra_index(idx)
