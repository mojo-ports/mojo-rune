# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/breaker/step.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Greedy width-dependent line breaking over shaped runs and clusters."""

from std.collections import List
from rune_text.engine.breaker.align import align_lines
from rune_text.engine.breaker.mod import (
    BreakParams,
    BreakerCursor,
    BreakerScratch,
    LineConstraint,
    LineSink,
)
from rune_text.engine.shaped.mod import LogicalItem, ShapedParagraph
from rune_text.engine.unicode import Whitespace
from rune_text_types.engine_types import BreakReason, InlineBoxKind


def _constraint(params: BreakParams, paragraph_idx: Int, line_idx: Int) -> LineConstraint:
    var indent = Float32(0.0)
    if paragraph_idx == 0 and line_idx == 0:
        indent = params.first_indent
    elif line_idx > 0:
        indent = params.hanging_indent
    var line_x = Float32(0.0)
    var break_max = Float32(3.4028234663852886e38)
    if params.max_width:
        break_max = params.max_width.value()
    for box in params.line_boxes:
        if box[0] == paragraph_idx and box[1] == line_idx:
            line_x = box[2]
            break_max = box[3]
            break
    return LineConstraint(line_x, break_max, None, indent, None)


def _consume_cluster(mut cur: BreakerCursor, shaped: ShapedParagraph, run_idx: UInt32, cluster_idx: Int, cluster_end: Int):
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
    cur.cluster_idx = UInt32(cluster_end)


def break_lines(
    shaped: ShapedParagraph,
    params: BreakParams,
    mut scratch: BreakerScratch,
) -> LineSink:
    var sink = LineSink(params.y_frac)
    var cur = BreakerCursor()
    cur.reset_for_line(shaped)
    var start_item = UInt32(0)
    var start_cluster = UInt32(0)
    var paragraph_idx = 0
    var line_idx = 0
    var available = Float32(3.4028234663852886e38)
    var constraint = _constraint(params, paragraph_idx, line_idx)
    if params.max_width:
        available = constraint.break_max - constraint.indent
    var soft_break: Optional[BreakerCursor] = None
    var emergency_break: Optional[BreakerCursor] = None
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
                var next_x = cur.x + box.width
                if not cur.text_wrap() or next_x <= available or (box.transparent_break and box.width == 0.0):
                    cur.x = next_x
                    cur.flags |= 1
                    cur.max_over = max(cur.max_over, shaped_box.ascent + shaped_box.baseline_offset)
                    cur.max_under = max(cur.max_under, shaped_box.descent - shaped_box.baseline_offset)
                    cur.content_over = max(cur.content_over, shaped_box.ascent + shaped_box.baseline_offset)
                    cur.content_under = max(cur.content_under, shaped_box.descent - shaped_box.baseline_offset)
                    cur.item_idx += 1
                    if not box.keep_with_next and not box.transparent_break and cur.text_wrap():
                        soft_break = Optional[BreakerCursor](cur)
                    elif box.keep_with_next:
                        cur.set_no_break_after(True)
                elif soft_break:
                    cur = soft_break.value()
                    emergency_break = None
                    sink.commit(
                        shaped, cur, start_item, start_cluster, BreakReason.Regular,
                        constraint.line_x, constraint.break_max, constraint.indent,
                        constraint.align_width, scratch, params.line_gaps,
                    )
                    line_idx += 1
                    constraint = _constraint(params, paragraph_idx, line_idx)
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
                    constraint = _constraint(params, paragraph_idx, line_idx)
                    available = constraint.break_max - constraint.indent
                    emergency_break = None
                else:
                    cur.x = next_x
                    cur.flags |= 1
                    cur.max_over = max(cur.max_over, shaped_box.ascent + shaped_box.baseline_offset)
                    cur.max_under = max(cur.max_under, shaped_box.descent - shaped_box.baseline_offset)
                    cur.content_over = max(cur.content_over, shaped_box.ascent + shaped_box.baseline_offset)
                    cur.content_under = max(cur.content_under, shaped_box.descent - shaped_box.baseline_offset)
                    cur.item_idx += 1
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
                        _consume_cluster(cur, shaped, run_idx, cluster_idx, cluster_end)
                        if cluster_end >= Int(run.cluster_end):
                            cur.item_idx += 1
                        sink.commit(
                            shaped, cur, start_item, start_cluster, BreakReason.Explicit,
                            constraint.line_x, constraint.break_max, constraint.indent,
                            constraint.align_width, scratch, params.line_gaps,
                        )
                        line_idx = 0
                        paragraph_idx += 1
                        constraint = _constraint(params, paragraph_idx, line_idx)
                        available = constraint.break_max - constraint.indent
                        soft_break = None
                        emergency_break = None
                        trailing_explicit = True
                        broke = True
                        break
                    trailing_explicit = False
                    if (
                        not cur.no_break_after() and previous_wrap and cur.x != 0.0
                        and cluster.is_soft_wrap_before()
                    ):
                        soft_break = Optional[BreakerCursor](cur)
                    elif not cur.no_break_after() and previous_wrap and cur.x != 0.0 and overflow_wrap:
                        emergency_break = Optional[BreakerCursor](cur)
                    var advance = shaped.atom_raw_advance(cluster_idx, cluster_end)
                    var next_x = cur.x + advance
                    var hangs = (
                        whitespace == Whitespace.Space or whitespace == Whitespace.Tab
                        or whitespace == Whitespace.IdeographicSpace
                        or whitespace == Whitespace.OtherSpaceSeparator
                    )
                    if next_x <= available or hangs or not cur.text_wrap():
                        _consume_cluster(cur, shaped, run_idx, cluster_idx, cluster_end)
                    elif soft_break:
                        cur = soft_break.value()
                        emergency_break = None
                        sink.commit(
                            shaped, cur, start_item, start_cluster, BreakReason.Regular,
                            constraint.line_x, constraint.break_max, constraint.indent,
                            constraint.align_width, scratch, params.line_gaps,
                        )
                        line_idx += 1
                        constraint = _constraint(params, paragraph_idx, line_idx)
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
                        constraint = _constraint(params, paragraph_idx, line_idx)
                        available = constraint.break_max - constraint.indent
                        emergency_break = None
                        broke = True
                        break
                    else:
                        _consume_cluster(cur, shaped, run_idx, cluster_idx, cluster_end)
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
    var align_width = params.max_width.value() if params.max_width else width
    align_lines(shaped, sink.lines, sink.line_extras, align_width, params.alignment, params.alignment_options)
    sink.width = width
    sink.full_width = full_width
    return sink^
