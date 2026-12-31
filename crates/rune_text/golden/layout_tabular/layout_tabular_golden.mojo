# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/views/.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List

from rune_text.engine.breaker.mod import (
    BrokenParagraph,
    GlyphSliceRecord,
    LineExtra,
    LineRecord,
    VisualItem,
)
from rune_text.engine.shaped.mod import (
    ShapedCluster,
    ShapedParagraph,
    ShapedRun,
)
from rune_text.engine.unicode import Whitespace
from rune_text.engine.views.mod import (
    PositionedItem,
    cluster_at_byte,
    get,
    line,
    line_at_byte,
    line_at_y,
    lines,
)
from rune_text_types.engine_types import BidiLevel, BreakReason
from rune_text.engine.spans import SpanStyleMetrics
from rune_text.layout.underline import line_end, underline_edges_with_end


def main():
    var shaped = ShapedParagraph.empty()
    var advances: List[Float32] = [5.0, 4.0, 6.0]
    var whitespace: List[Whitespace] = [
        Whitespace.None_,
        Whitespace.Space,
        Whitespace.None_,
    ]
    for i in range(3):
        shaped.clusters.append(
            ShapedCluster.new(
                UInt32(i),
                1,
                advances[i],
                UInt32(97 + i),
                1,
                True,
                whitespace[i],
                False,
                False,
                False,
                True,
            )
        )
    shaped.runs.append(
        ShapedRun(
            0,
            3,
            0,
            3,
            0,
            3,
            0,
            0,
            12.0,
            15.0,
            0.0,
            0,
            0,
            0,
            BidiLevel(0),
            False,
            0,
        )
    )
    shaped.run_style_indices.append(0)
    shaped.style_span_ids.append(23)
    shaped.span_metrics.append(SpanStyleMetrics.default())
    shaped.span_flags.append(0)

    var broken = BrokenParagraph.empty()
    broken.shaped = shaped^
    broken.width = 24.0
    broken.max_width = Optional[Float32](24.0)
    broken.line_extras.append(
        LineExtra(
            0,
            1.0,
            2.0,
            0.0,
            4.0,
            24.0,
            3.0,
            13.0,
            12.0,
            1.0,
            3,
            1,
        )
    )
    var record = LineRecord.new(0, 1, BreakReason.Regular, 2.0, 8.0, 14.0, 16.0)
    record.set_extra_index(0)
    record = record.with_byte_range(0, 3)
    broken.lines.append(record)
    broken.items.append(VisualItem.text_run(0.0, 16.0, 0, 0, BidiLevel(0)))
    broken.glyph_slices.append(GlyphSliceRecord(0, 0, 3))

    var line_result = line(broken, 0)
    var line_view = line_result.value()
    var underline_end = line_end(line_view)
    print("underline-line-end|" + String(underline_end.to_bits()))
    var metrics = line_view.metrics()
    print(
        String(
            "line|",
            line_view.index(),
            "|",
            line_view.len(),
            "|",
            line_view.text_range()[0],
            "|",
            line_view.text_range()[1],
            "|",
            line_view.advance().to_bits(),
            "|",
            metrics.max_coord.to_bits(),
        )
    )
    print(
        String(
            "metrics|",
            metrics.ascent.to_bits(),
            "|",
            metrics.descent.to_bits(),
            "|",
            metrics.leading.to_bits(),
            "|",
            metrics.line_height.to_bits(),
            "|",
            metrics.baseline.to_bits(),
            "|",
            metrics.offset.to_bits(),
            "|",
            metrics.advance.to_bits(),
            "|",
            metrics.trailing_whitespace.to_bits(),
            "|",
            metrics.min_coord.to_bits(),
            "|",
            metrics.max_coord.to_bits(),
            "|",
            metrics.block_min_coord.to_bits(),
            "|",
            metrics.block_max_coord.to_bits(),
            "|",
            metrics.content_block_min_coord.to_bits(),
            "|",
            metrics.content_block_max_coord.to_bits(),
            "|",
            metrics.inline_min_coord.to_bits(),
            "|",
            metrics.inline_max_coord.to_bits(),
            "|",
            metrics.indent.to_bits(),
            "|",
            metrics.hanging_advance.to_bits(),
        )
    )
    var line_runs = line_view.runs()
    var run = line_runs.next().value()
    var run_range = run.byte_range()
    print(
        String(
            "run|",
            run.index(),
            "|",
            run_range[0],
            "|",
            run_range[1],
            "|",
            run.offset().to_bits(),
            "|",
            run.advance().to_bits(),
            "|",
            Int(run.is_rtl()),
        )
    )
    var items = line_view.items()
    while True:
        var next_item = items.next()
        if not next_item:
            break
        match next_item.value():
            case PositionedItem.GlyphRun(var item_glyph_run):
                print(String("item|glyph-run|", item_glyph_run.index()))
            case PositionedItem.InlineBox(var item_box):
                print(String("item|inline-box|", item_box.index))
    var visual = line_view.visual_clusters()
    while True:
        var next_visual = visual.next()
        if not next_visual:
            break
        var item = next_visual.value()
        var cluster_range = item.cluster.byte_range()
        print(
            String(
                "visual|",
                cluster_range[0],
                "|",
                cluster_range[1],
                "|",
                item.x0.to_bits(),
                "|",
                item.x1.to_bits(),
                "|",
                item.cluster.advance().to_bits(),
            )
        )
    var glyph_runs = line_view.glyph_runs()
    var glyph_run = glyph_runs.next().value()
    var gr_range = glyph_run.text_range()
    print(
        String(
            "glyph-run|",
            gr_range[0],
            "|",
            gr_range[1],
            "|",
            glyph_run.span_id(),
            "|",
            glyph_run.offset().to_bits(),
            "|",
            glyph_run.baseline().to_bits(),
            "|",
            glyph_run.advance().to_bits(),
        )
    )
    var positioned = glyph_run.positioned_glyphs()
    while True:
        var glyph = positioned.next()
        if not glyph:
            break
        var g = glyph.value()
        print(
            String(
                "positioned|",
                g.id,
                "|",
                g.x.to_bits(),
                "|",
                g.y.to_bits(),
                "|",
                g.advance.to_bits(),
            )
        )
    var cluster = cluster_at_byte(broken, 1).value()
    var c_range = cluster.byte_range()
    print(
        String(
            "cluster|",
            c_range[0],
            "|",
            c_range[1],
            "|",
            cluster.style_index(),
            "|",
            cluster.span_id(),
            "|",
            Int(cluster.is_space_or_nbsp()),
            "|",
            cluster.advance().to_bits(),
        )
    )
    print(
        String(
            "lookup|",
            line_at_y(broken, 100.0).value().index(),
            "|",
            line_at_byte(broken, 100).value().index(),
        )
    )
    var all_lines = lines(broken)
    print(
        String(
            "lines|",
            all_lines.len(),
            "|",
            all_lines.next().value().index(),
            "|",
            get(broken, 0).value().index(),
        )
    )
    var actual_edges = underline_edges_with_end(
        underline_end, 1.25, 2.5, underline_end - 0.02
    )
    print(
        String(
            "underline-line-edges|",
            actual_edges[0].to_bits(),
            "|",
            actual_edges[1].to_bits(),
        )
    )
    var snap_edges = underline_edges_with_end(20.25, 1.5, 2.5, 9.6)
    print(
        String(
            "underline-snap|",
            snap_edges[0].to_bits(),
            "|",
            snap_edges[1].to_bits(),
        )
    )
    var tail_edges = underline_edges_with_end(10.5, 0.01, 2.5, 10.49)
    print(
        String(
            "underline-continuous-tail|",
            tail_edges[0].to_bits(),
            "|",
            tail_edges[1].to_bits(),
        )
    )
    var before_edges = underline_edges_with_end(10.5, 0.01, 2.5, 10.489)
    print(
        String(
            "underline-threshold-before|",
            before_edges[0].to_bits(),
            "|",
            before_edges[1].to_bits(),
        )
    )
    var negative_edges = underline_edges_with_end(4.0, -0.5, -2.5, 3.49)
    print(
        String(
            "underline-negative-half|",
            negative_edges[0].to_bits(),
            "|",
            negative_edges[1].to_bits(),
        )
    )
