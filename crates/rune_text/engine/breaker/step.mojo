# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/breaker/step.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Greedy width-dependent line breaking over shaped runs and clusters."""

from std.collections import List
from rune_text.engine.breaker.align import FitLine, align_lines, plan_total_fit_vec
from rune_text.engine.breaker.mod import (
    BreakParams,
    BreakerCursor,
    BreakerScratch,
    LineConstraint,
    LineSink,
)
from rune_text.engine.shaped.mod import LogicalItem, ShapedInlineBox, ShapedParagraph
from rune_text.engine.unicode import Whitespace
from rune_text_types.engine_types import BreakReason, InlineBoxKind
from rune_text_types.engine_types import Alignment


def _is_horizontal_ws(ws: Whitespace) -> Bool:
    return (
        ws == Whitespace.Space or ws == Whitespace.NoBreakSpace
        or ws == Whitespace.IdeographicSpace or ws == Whitespace.OtherSpaceSeparator
        or ws == Whitespace.Tab
    )


def _has_zero_keep_next_in(shaped: ShapedParagraph, start: Int, end: Int) -> Bool:
    for shaped_box in shaped.inline_boxes:
        var box = shaped_box.inline_box
        if box.index >= start and box.index < end and box.is_transparent_overlay() and box.keep_with_next:
            return True
    return False


def _has_zero_keep_prev_at(shaped: ShapedParagraph, byte: Int) -> Bool:
    for shaped_box in shaped.inline_boxes:
        var box = shaped_box.inline_box
        if box.index == byte and box.is_transparent_overlay() and box.keep_with_prev:
            return True
    return False


struct KeepPrevCursor(Movable):
    var enabled: Bool
    var has_zero_keep_prev: Bool
    var start_item: UInt32
    var start_cluster: UInt32
    var end_item: UInt32
    var end_cluster: UInt32
    var result: Bool

    def __init__(out self, shaped: ShapedParagraph):
        self.enabled = False
        self.has_zero_keep_prev = False
        self.start_item = UInt32(0xFFFF_FFFF)
        self.start_cluster = UInt32(0xFFFF_FFFF)
        self.end_item = 0
        self.end_cluster = 0
        self.result = False
        for shaped_box in shaped.inline_boxes:
            var box = shaped_box.inline_box
            if box.kind != InlineBoxKind.OutOfFlow and box.keep_with_prev:
                self.enabled = True
                if box.is_transparent_overlay():
                    self.has_zero_keep_prev = True

    def at(mut self, shaped: ShapedParagraph, item_idx: UInt32, cluster_idx: UInt32) -> Bool:
        if not self.enabled:
            return False
        var after_start = item_idx > self.start_item or (
            item_idx == self.start_item and cluster_idx >= self.start_cluster
        )
        var before_end = item_idx < self.end_item or (
            item_idx == self.end_item and cluster_idx < self.end_cluster
        )
        if after_start and before_end:
            return self.result
        return self.scan(shaped, item_idx, cluster_idx)

    def scan(mut self, shaped: ShapedParagraph, item_idx: UInt32, cluster_idx: UInt32) -> Bool:
        self.start_item = item_idx
        self.start_cluster = cluster_idx
        var ii = Int(item_idx)
        while ii < shaped.logical_item_count():
            match shaped.logical_item(ii):
                case LogicalItem.InlineBox(box_idx):
                    var box = shaped.inline_boxes[Int(box_idx)].inline_box
                    if (
                        box.kind == InlineBoxKind.OutOfFlow
                        or (box.is_transparent_overlay() and not box.keep_with_prev)
                    ):
                        ii += 1
                        continue
                    self.end_item = UInt32(ii)
                    self.end_cluster = 1
                    self.result = box.keep_with_prev
                    return self.result
                case LogicalItem.TextRun(run_idx):
                    var run = shaped.runs[Int(run_idx)]
                    var ci = Int(run.cluster_start)
                    if ii == Int(item_idx):
                        ci = max(ci, Int(cluster_idx))
                    var run_end = Int(run.cluster_end)
                    while ci < run_end:
                        var ws = shaped.clusters[ci].whitespace()
                        if self.has_zero_keep_prev:
                            var byte_range = shaped.cluster_byte_range(ci)
                            if _has_zero_keep_prev_at(shaped, Int(byte_range[0])):
                                self.end_item = UInt32(ii)
                                self.end_cluster = UInt32(ci + 1)
                                self.result = True
                                return True
                            if not _is_horizontal_ws(ws):
                                self.end_item = UInt32(ii)
                                self.end_cluster = UInt32(ci)
                                self.result = False
                                return False
                            if ci + 1 == run_end and _has_zero_keep_prev_at(shaped, Int(byte_range[1])):
                                self.end_item = UInt32(ii)
                                self.end_cluster = UInt32(ci + 1)
                                self.result = True
                                return True
                        elif not _is_horizontal_ws(ws):
                            self.end_item = UInt32(ii)
                            self.end_cluster = UInt32(ci)
                            self.result = False
                            return False
                        ci += 1
                    ii += 1
        self.end_item = UInt32(shaped.logical_item_count())
        self.end_cluster = 0
        self.result = False
        return False


def _next_break_at_index(
    shaped: ShapedParagraph, params: BreakParams, from_item: UInt32, box_byte: Int,
) -> Tuple[Bool, Bool, Bool]:
    var ii = Int(from_item) + 1
    while ii < shaped.logical_item_count():
        match shaped.logical_item(ii):
            case LogicalItem.InlineBox(box_idx):
                var box = shaped.inline_boxes[Int(box_idx)].inline_box
                if (
                    box.kind == InlineBoxKind.OutOfFlow
                    or (box.transparent_break and box.index == box_byte)
                ):
                    ii += 1
                    continue
                return (False, False, False)
            case LogicalItem.TextRun(run_idx):
                var run = shaped.runs[Int(run_idx)]
                if run.cluster_start >= run.cluster_end:
                    ii += 1
                    continue
                var cluster_idx = Int(run.cluster_start)
                var cluster = shaped.clusters[cluster_idx]
                if Int(cluster.byte_start) != box_byte or cluster.whitespace() == Whitespace.Newline:
                    return (False, False, False)
                var style_idx = shaped.cluster_style_index(Int(run_idx), cluster_idx)
                var overflow_wrap = params.wrap_anywhere or shaped.span_overflow_wrap(style_idx)
                var ws = cluster.whitespace()
                var hangs = (
                    ws == Whitespace.Space or ws == Whitespace.Tab
                    or ws == Whitespace.IdeographicSpace or ws == Whitespace.OtherSpaceSeparator
                )
                return (cluster.is_soft_wrap_before(), overflow_wrap, hangs)
    return (False, False, False)


def _constraint(
    params: BreakParams,
    paragraph_idx: Int,
    line_idx: Int,
    fit_plan: List[Tuple[Tuple[Int, Int], FitLine]],
) -> LineConstraint:
    for entry in params.line_constraints:
        if entry[0] == paragraph_idx and entry[1] == line_idx:
            return entry[2]
    var indent = Float32(0.0)
    if paragraph_idx == 0 and line_idx == 0:
        indent = params.first_indent
    elif line_idx > 0:
        indent = params.hanging_indent
    var line_x = Float32(0.0)
    var break_max = Float32(3.4028234663852886e38)
    var align_width: Optional[Float32] = None
    if params.max_width:
        break_max = params.max_width.value()
    for box in params.line_boxes:
        if box[0] == paragraph_idx and box[1] == line_idx:
            line_x = box[2]
            break_max = box[3]
            break
    for entry in fit_plan:
        if entry[0][0] == paragraph_idx and entry[0][1] == line_idx:
            break_max = entry[1].cap + indent
            align_width = Optional[Float32](entry[1].width + indent)
            break
    return LineConstraint(line_x, break_max, align_width, indent, None)


def _consume_cluster(
    mut cur: BreakerCursor,
    shaped: ShapedParagraph,
    run_idx: UInt32,
    cluster_idx: Int,
    cluster_end: Int,
    has_zero_keep_next: Bool,
):
    var cluster = shaped.clusters[cluster_idx]
    var whitespace = cluster.whitespace()
    var style_idx = shaped.cluster_style_index(Int(run_idx), cluster_idx)
    cur.x += shaped.atom_raw_advance(cluster_idx, cluster_end)
    cur.flags |= 1
    if style_idx != cur.last_style_idx:
        cur.add_span_box(shaped, style_idx)
        cur.last_style_idx = style_idx
    if whitespace.is_space_or_nbsp():
        cur.num_word_separators += 1
    if (
        whitespace != Whitespace.Space and whitespace != Whitespace.NoBreakSpace
        and whitespace != Whitespace.Tab and whitespace != Whitespace.IdeographicSpace
        and whitespace != Whitespace.OtherSpaceSeparator
    ):
        cur.set_no_break_after(False)
    elif has_zero_keep_next:
        var byte_range = shaped.cluster_byte_range(cluster_idx)
        if _has_zero_keep_next_in(shaped, Int(byte_range[0]), Int(byte_range[1])):
            cur.set_no_break_after(True)
    cur.cluster_idx = UInt32(cluster_end)


def _consume_inline_box(mut cur: BreakerCursor, shaped_box: ShapedInlineBox, width: Float32):
    cur.x += width
    cur.flags |= 1
    cur.max_over = max(cur.max_over, shaped_box.ascent + shaped_box.baseline_offset)
    cur.max_under = max(cur.max_under, shaped_box.descent - shaped_box.baseline_offset)
    cur.content_over = max(cur.content_over, shaped_box.ascent + shaped_box.baseline_offset)
    cur.content_under = max(cur.content_under, shaped_box.descent - shaped_box.baseline_offset)
    cur.item_idx += 1


def break_lines(
    shaped: ShapedParagraph,
    params: BreakParams,
    mut scratch: BreakerScratch,
) -> LineSink:
    var fit_plan = List[Tuple[Tuple[Int, Int], FitLine]]()
    if params.total_fit and params.total_fit_text:
        fit_plan = plan_total_fit_vec(
            shaped,
            StringSpan(params.total_fit_text.value()),
            params.total_fit.value(),
            params.max_width,
            params.first_indent,
            params.hanging_indent,
            scratch.total_fit,
        )
    var sink = LineSink(params.y_frac)
    var cur = BreakerCursor()
    cur.reset_for_line(shaped)
    var start_item = UInt32(0)
    var start_cluster = UInt32(0)
    var paragraph_idx = 0
    var line_idx = 0
    var line_chars = UInt32(0)
    var available = Float32(3.4028234663852886e38)
    var constraint = _constraint(params, paragraph_idx, line_idx, fit_plan)
    if params.max_width:
        available = constraint.break_max - constraint.indent
    var soft_break: Optional[BreakerCursor] = None
    var emergency_break: Optional[BreakerCursor] = None
    var keep_prev = KeepPrevCursor(shaped)
    var has_zero_keep_next = False
    for shaped_box in shaped.inline_boxes:
        var box = shaped_box.inline_box
        if box.is_transparent_overlay() and box.keep_with_next:
            has_zero_keep_next = True
            break
    var trailing_explicit = False
    while cur.item_idx < UInt32(shaped.logical_item_count()):
        var logical = shaped.logical_item(Int(cur.item_idx))
        match logical:
            case LogicalItem.InlineBox(box_idx):
                var shaped_box = shaped.inline_boxes[Int(box_idx)]
                var box = shaped_box.inline_box
                if box.kind == InlineBoxKind.OutOfFlow:
                    cur.item_idx += 1
                    continue
                var transparent = box.transparent_break
                var natural_break_at_index = False
                var overflow_wrap_at_index = False
                var next_hangs_ws = False
                if transparent:
                    var breaks = _next_break_at_index(shaped, params, cur.item_idx, box.index)
                    natural_break_at_index = breaks[0]
                    overflow_wrap_at_index = breaks[1]
                    next_hangs_ws = breaks[2]
                var can_break_before = (
                    not cur.no_break_after() and not box.keep_with_prev
                    and (not transparent or natural_break_at_index)
                )
                var can_emergency_before = (
                    not cur.no_break_after() and not box.keep_with_prev and transparent
                    and overflow_wrap_at_index and not next_hangs_ws
                )
                var recorded_transparent_break = False
                if not constraint.char_cap and cur.x != 0.0 and cur.text_wrap():
                    if can_break_before:
                        soft_break = Optional[BreakerCursor](cur)
                        if transparent:
                            recorded_transparent_break = True
                    elif can_emergency_before:
                        emergency_break = Optional[BreakerCursor](cur)
                        recorded_transparent_break = True
                var next_x = cur.x + box.width
                var char_ok = True
                if constraint.char_cap:
                    char_ok = line_chars < constraint.char_cap.value()
                var fits = char_ok if constraint.char_cap else (
                    not cur.text_wrap() or next_x <= available or (transparent and box.width == 0.0)
                )
                if fits:
                    _consume_inline_box(cur, shaped_box, box.width)
                    if constraint.char_cap:
                        line_chars += 1
                        if line_chars >= constraint.char_cap.value():
                            sink.commit(
                                shaped, cur, start_item, start_cluster, BreakReason.Emergency,
                                constraint.line_x, constraint.break_max, constraint.indent,
                                constraint.align_width, scratch, params.line_gaps,
                            )
                            line_idx += 1
                            line_chars = 0
                            constraint = _constraint(params, paragraph_idx, line_idx, fit_plan)
                            available = constraint.break_max - constraint.indent
                            soft_break = None
                            emergency_break = None
                            continue
                    if box.keep_with_next:
                        cur.set_no_break_after(True)
                    elif transparent:
                        if recorded_transparent_break:
                            cur.set_no_break_after(True)
                    else:
                        cur.set_no_break_after(False)
                        if cur.text_wrap() and not keep_prev.at(shaped, cur.item_idx, 0):
                            soft_break = Optional[BreakerCursor](cur)
                elif constraint.char_cap:
                    if cur.x == 0.0:
                        _consume_inline_box(cur, shaped_box, box.width)
                        line_chars += 1
                        sink.commit(
                            shaped, cur, start_item, start_cluster, BreakReason.Emergency,
                            constraint.line_x, constraint.break_max, constraint.indent,
                            constraint.align_width, scratch, params.line_gaps,
                        )
                    else:
                        sink.commit(
                            shaped, cur, start_item, start_cluster, BreakReason.Regular,
                            constraint.line_x, constraint.break_max, constraint.indent,
                            constraint.align_width, scratch, params.line_gaps,
                        )
                    line_idx += 1
                    line_chars = 0
                    constraint = _constraint(params, paragraph_idx, line_idx, fit_plan)
                    available = constraint.break_max - constraint.indent
                    soft_break = None
                    emergency_break = None
                elif soft_break:
                    cur = soft_break.value()
                    emergency_break = None
                    sink.commit(
                        shaped, cur, start_item, start_cluster, BreakReason.Regular,
                        constraint.line_x, constraint.break_max, constraint.indent,
                        constraint.align_width, scratch, params.line_gaps,
                    )
                    line_idx += 1
                    line_chars = 0
                    constraint = _constraint(params, paragraph_idx, line_idx, fit_plan)
                    available = constraint.break_max - constraint.indent
                    soft_break = None
                elif emergency_break:
                    cur = emergency_break.value()
                    sink.commit(
                        shaped, cur, start_item, start_cluster, BreakReason.Emergency,
                        constraint.line_x, constraint.break_max, constraint.indent,
                        constraint.align_width, scratch, params.line_gaps,
                    )
                    line_idx += 1
                    line_chars = 0
                    constraint = _constraint(params, paragraph_idx, line_idx, fit_plan)
                    available = constraint.break_max - constraint.indent
                    emergency_break = None
                else:
                    _consume_inline_box(cur, shaped_box, box.width)
                    if box.keep_with_next:
                        cur.set_no_break_after(True)
                    elif transparent:
                        if recorded_transparent_break:
                            cur.set_no_break_after(True)
                    else:
                        cur.set_no_break_after(False)
                        if cur.text_wrap() and not keep_prev.at(shaped, cur.item_idx, 0):
                            soft_break = Optional[BreakerCursor](cur)
            case LogicalItem.TextRun(run_idx):
                var run = shaped.runs[Int(run_idx)]
                if cur.cluster_idx < run.cluster_start:
                    cur.cluster_idx = run.cluster_start
                var broke = False
                while cur.cluster_idx < run.cluster_end:
                    var cluster_idx = Int(cur.cluster_idx)
                    var cluster_end = cluster_idx + 1
                    while (
                        cluster_end < Int(run.cluster_end)
                        and shaped.clusters[cluster_end].is_ligature_cont()
                    ):
                        cluster_end += 1
                    var cluster = shaped.clusters[cluster_idx]
                    var whitespace = cluster.whitespace()
                    var style_idx = shaped.cluster_style_index(Int(run_idx), cluster_idx)
                    var previous_wrap = cur.text_wrap()
                    cur.set_text_wrap(shaped.span_text_wrap(style_idx))
                    var overflow_wrap = params.wrap_anywhere or shaped.span_overflow_wrap(style_idx)
                    if whitespace == Whitespace.Newline:
                        if style_idx != cur.last_style_idx:
                            cur.add_span_box(shaped, style_idx)
                            cur.last_style_idx = style_idx
                        cur.flags |= 1
                        cur.cluster_idx = UInt32(cluster_end)
                        if cluster_end >= Int(run.cluster_end):
                            cur.item_idx += 1
                        sink.commit(
                            shaped, cur, start_item, start_cluster, BreakReason.Explicit,
                            constraint.line_x, constraint.break_max, constraint.indent,
                            constraint.align_width, scratch, params.line_gaps,
                        )
                        line_idx = 0
                        paragraph_idx += 1
                        line_chars = 0
                        constraint = _constraint(params, paragraph_idx, line_idx, fit_plan)
                        available = constraint.break_max - constraint.indent
                        soft_break = None
                        emergency_break = None
                        trailing_explicit = True
                        broke = True
                        break
                    trailing_explicit = False
                    if constraint.char_cap:
                        var atom_clusters = UInt32(cluster_end - cluster_idx)
                        _consume_cluster(
                            cur, shaped, run_idx, cluster_idx, cluster_end, has_zero_keep_next
                        )
                        line_chars += atom_clusters
                        if line_chars >= constraint.char_cap.value():
                            if cur.cluster_idx >= run.cluster_end:
                                cur.item_idx += 1
                            sink.commit(
                                shaped, cur, start_item, start_cluster, BreakReason.Emergency,
                                constraint.line_x, constraint.break_max, constraint.indent,
                                constraint.align_width, scratch, params.line_gaps,
                            )
                            line_idx += 1
                            line_chars = 0
                            constraint = _constraint(params, paragraph_idx, line_idx, fit_plan)
                            available = constraint.break_max - constraint.indent
                            soft_break = None
                            emergency_break = None
                            broke = True
                            break
                        continue
                    var byte_range = shaped.cluster_byte_range(cluster_idx)
                    var suppress_before = False
                    if _is_horizontal_ws(whitespace) and keep_prev.at(shaped, cur.item_idx, UInt32(cluster_idx)):
                        suppress_before = True
                    if keep_prev.has_zero_keep_prev and _has_zero_keep_prev_at(shaped, Int(byte_range[0])):
                        suppress_before = True
                    if (
                        not cur.no_break_after() and not suppress_before and previous_wrap and cur.x != 0.0
                        and cluster.is_soft_wrap_before()
                    ):
                        soft_break = Optional[BreakerCursor](cur)
                    elif (
                        not cur.no_break_after() and not suppress_before and previous_wrap
                        and cur.x != 0.0 and overflow_wrap
                    ):
                        emergency_break = Optional[BreakerCursor](cur)
                    var advance = shaped.atom_raw_advance(cluster_idx, cluster_end)
                    var next_x = cur.x + advance
                    var hangs = (
                        whitespace == Whitespace.Space or whitespace == Whitespace.Tab
                        or whitespace == Whitespace.IdeographicSpace
                        or whitespace == Whitespace.OtherSpaceSeparator
                    )
                    if next_x <= available or hangs or not cur.text_wrap():
                        _consume_cluster(cur, shaped, run_idx, cluster_idx, cluster_end, has_zero_keep_next)
                    elif soft_break:
                        cur = soft_break.value()
                        emergency_break = None
                        sink.commit(
                            shaped, cur, start_item, start_cluster, BreakReason.Regular,
                            constraint.line_x, constraint.break_max, constraint.indent,
                            constraint.align_width, scratch, params.line_gaps,
                        )
                        line_idx += 1
                        line_chars = 0
                        constraint = _constraint(params, paragraph_idx, line_idx, fit_plan)
                        available = constraint.break_max - constraint.indent
                        soft_break = None
                        broke = True
                        break
                    elif emergency_break:
                        cur = emergency_break.value()
                        sink.commit(
                            shaped, cur, start_item, start_cluster, BreakReason.Emergency,
                            constraint.line_x, constraint.break_max, constraint.indent,
                            constraint.align_width, scratch, params.line_gaps,
                        )
                        line_idx += 1
                        line_chars = 0
                        constraint = _constraint(params, paragraph_idx, line_idx, fit_plan)
                        available = constraint.break_max - constraint.indent
                        emergency_break = None
                        broke = True
                        break
                    else:
                        _consume_cluster(cur, shaped, run_idx, cluster_idx, cluster_end, has_zero_keep_next)
                if not broke and cur.cluster_idx >= run.cluster_end:
                    cur.item_idx += 1
        
    if cur.has_content() or len(sink.lines) == 0 or trailing_explicit:
        sink.commit(
            shaped, cur, start_item, start_cluster, BreakReason.NoBreak,
            constraint.line_x, constraint.break_max, constraint.indent,
            constraint.align_width, scratch, params.line_gaps,
        )
    var width = Float32(0.0)
    var full_width = Float32(0.0)
    for line_idx in range(len(sink.lines)):
        var line = sink.lines[line_idx]
        var x0 = Float32(0.0)
        var indent = Float32(0.0)
        var hanging = Float32(0.0)
        var extra_pos = line.extra_pos(UInt32(line_idx), sink.line_extras)
        if extra_pos:
            var extra = sink.line_extras[extra_pos.value()]
            x0 = extra.inline_min_coord
            indent = extra.indent
            hanging = extra.hanging_advance
        width = max(width, x0 + indent + line.advance - hanging)
        full_width = max(full_width, x0 + indent + line.advance)
    if not params.max_width:
        for extra_idx in range(len(sink.line_extras)):
            if sink.line_extras[extra_idx].inline_max_coord >= Float32(3.4028234663852886e38) * 0.5:
                sink.line_extras[extra_idx].inline_max_coord = (
                    sink.line_extras[extra_idx].inline_min_coord + width
                )
    var align_width = params.max_width.value() if params.max_width else width
    var alignment_options = params.alignment_options
    if len(fit_plan) > 0:
        alignment_options.last_line_alignment = Optional[Alignment](Alignment.Justify)
    align_lines(shaped, sink.lines, sink.line_extras, align_width, params.alignment, alignment_options)
    sink.width = width
    sink.full_width = full_width
    return sink^
