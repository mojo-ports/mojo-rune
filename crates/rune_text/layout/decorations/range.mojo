# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/decorations/range.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cluster-snapped byte ranges and BiDi visual-fragment resolution."""

from std.collections import Optional
from rune_text.engine.breaker.mod import BrokenParagraph
from rune_text.engine.views.mod import LineView, PositionedItem, cluster_at_byte
from rune_text.shared_types_47_1 import CustomTextLayout, LineEnd
from rune_text_types.engine_types import Alignment, BreakReason
from rune_text_types.tt_span import is_hidden_size


def snap_range_to_clusters(
    mut layout: BrokenParagraph, a: Int, b: Int
) -> Tuple[Int, Int]:
    if a >= b:
        return (a, b)
    var start = a
    var end = b
    var first = cluster_at_byte(layout, a)
    if first:
        start = min(a, first.value().text_range()[0])
    var last = cluster_at_byte(layout, b - 1)
    if last:
        end = max(b, last.value().text_range()[1])
    return (start, end)


def snap_custom_range(
    custom: CustomTextLayout, a: Int, b: Int
) -> Tuple[Int, Int]:
    if a >= b:
        return (a, b)
    var start = a
    var end = b
    var last_b = b - 1
    for li in range(len(custom.measured.lines)):
        ref line = custom.measured.lines[li]
        if line.bytes.end < a:
            continue
        if line.bytes.start > last_b:
            break
        for ci in range(len(line.clusters)):
            var cluster = line.clusters[ci]
            if cluster.bytes.start <= a and a < cluster.bytes.end:
                start = min(start, cluster.bytes.start)
            if cluster.bytes.start <= last_b and last_b < cluster.bytes.end:
                end = max(end, cluster.bytes.end)
    return (start, end)


def line_fragment_byte_range(
    mut layout: BrokenParagraph,
    line: LineView,
    a: Int,
    b: Int,
    bx0: Float32,
    bx1: Float32,
) -> Optional[Tuple[Int, Int]]:
    if a >= b:
        return None
    var min_s = Int.max
    var max_e = 0
    var nl_s = Int.max
    var nl_e = 0
    var nl_rtl = False
    var last_run: Optional[Int] = None
    for item in line.items():
        match item:
            case PositionedItem.GlyphRun(gr):
                var run = gr.run()
                var ridx = run.index()
                if last_run and last_run.value() == ridx:
                    continue
                last_run = Optional[Int](ridx)
                if is_hidden_size(run.font_size()):
                    continue
                var rr = run.text_range()
                if rr[1] <= a or b <= rr[0]:
                    continue
                var cx = gr.offset()
                for cluster in run.visual_clusters():
                    var advance = cluster.advance()
                    var cr = cluster.text_range()
                    if cluster.is_hard_line_break():
                        if cr[0] < cr[1]:
                            nl_s = min(nl_s, cr[0])
                            nl_e = max(nl_e, cr[1])
                            nl_rtl = cluster.is_rtl()
                    elif cr[0] < b and a < cr[1]:
                        var hit = False
                        if advance > 0.0:
                            hit = cx + advance > bx0 + 1e-3 and cx < bx1 - 1e-3
                        else:
                            hit = cx >= bx0 - 0.25 and cx <= bx1 + 0.25
                        if hit:
                            min_s = min(min_s, cr[0])
                            max_e = max(max_e, cr[1])
                    cx += advance
            case PositionedItem.InlineBox(ib):
                if not (
                    ib.width > 0.0
                    and ib.x + ib.width > bx0 + 1e-3
                    and ib.x < bx1 - 1e-3
                ):
                    continue
                var index = -1
                for box_i in range(len(layout.shaped.inline_boxes)):
                    if layout.shaped.inline_boxes[box_i].inline_box.id == ib.id:
                        index = layout.shaped.inline_boxes[box_i].inline_box.index
                        break
                if index < 0:
                    continue
                var maybe_cluster = cluster_at_byte(layout, index)
                if not maybe_cluster:
                    continue
                var cr = maybe_cluster.value().text_range()
                if cr[0] < b and a < cr[1]:
                    min_s = min(min_s, cr[0])
                    max_e = max(max_e, cr[1])
    var lr = line.text_range()
    if line.break_reason() == BreakReason.Explicit and lr[1] > lr[0]:
        if nl_s >= nl_e:
            var maybe_newline = cluster_at_byte(layout, lr[1] - 1)
            if maybe_newline:
                var r = maybe_newline.value().text_range()
                nl_s = r[0]
                nl_e = r[1]
                nl_rtl = maybe_newline.value().is_rtl()
        if nl_s < nl_e and nl_s < b and a < nl_e:
            var metrics = line.metrics()
            var line_start = metrics.inline_min_coord + metrics.offset
            var plain = len(layout.shaped.inline_boxes) == 0
            var line_end = line_start + metrics.advance
            if layout.alignment == Alignment.Justify and plain:
                line_end = line_start
                for run in line.runs():
                    line_end += run.advance()
            var covers_nl = bx0 < line_start - 0.25 if nl_rtl else bx1 > line_end + 0.25
            if covers_nl:
                min_s = min(min_s, nl_s)
                max_e = max(max_e, nl_e)
    if min_s <= max_e:
        return Optional[Tuple[Int, Int]]((min_s, max_e))
    return None


def custom_fragment_byte_range(
    custom: CustomTextLayout,
    line_idx: Int,
    a: Int,
    b: Int,
    bx0: Float32,
    bx1: Float32,
) -> Tuple[Int, Int]:
    var end = max(b, a)
    if line_idx < 0 or line_idx >= len(custom.measured.lines):
        return (a, end)
    ref line = custom.measured.lines[line_idx]
    var scale = custom.scale
    var min_s = Int.max
    var max_e = 0
    var max_cluster_x = -Float32.max_finite
    var has_max_cluster_x = False
    for ci in range(len(line.clusters)):
        var cluster = line.clusters[ci]
        var lo = min(cluster.x.start, cluster.x.end) * scale
        var hi = max(cluster.x.start, cluster.x.end) * scale
        if isfinite(hi):
            max_cluster_x = max(max_cluster_x, hi)
            has_max_cluster_x = True
        if (
            cluster.bytes.start < end
            and a < cluster.bytes.end
            and hi > lo
            and hi > bx0 + 1e-3
            and lo < bx1 - 1e-3
        ):
            min_s = min(min_s, cluster.bytes.start)
            max_e = max(max_e, cluster.bytes.end)
    var crosses_nl = line.end == LineEnd.HardBreak and a <= line.bytes.end and line.bytes.end < end
    var next_start = end
    if line_idx + 1 < len(custom.measured.lines):
        next_start = min(custom.measured.lines[line_idx + 1].bytes.start, end)
    var nl_end = max(next_start, line.bytes.end)
    if min_s <= max_e:
        if crosses_nl and (not has_max_cluster_x or bx1 > max_cluster_x + 0.25):
            max_e = max(max_e, nl_end)
        return (min_s, max_e)
    if crosses_nl:
        return (line.bytes.end, nl_end)
    var start = min(max(line.bytes.start, a), end)
    return (start, max(min(line.bytes.end, end), start))
