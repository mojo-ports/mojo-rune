# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/cursor.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.memory import bitcast

from rune_core.text import Affinity
from rune_text.engine.breaker.mod import (
    BrokenParagraph,
    GlyphSliceRecord,
    LineRecord,
    VisualItem,
)
from rune_text.engine.shaped.mod import (
    ShapedCluster,
    ShapedParagraph,
    ShapedRun,
)
from rune_text.engine.unicode import Whitespace
from rune_text.layout.cursor.mod import (
    Cursor,
    cursor_from_point,
    cursor_geometry,
)
from rune_text.layout.cursor.selection import line_stops, range_boxes
from rune_text.engine.views.mod import get
from rune_text_types.engine_types import BidiLevel, BreakReason


def sample_layout() -> BrokenParagraph:
    var layout = BrokenParagraph.empty()
    layout.shaped = ShapedParagraph(3, BidiLevel(0), False)
    layout.shaped.clusters.append(
        ShapedCluster.new(
            0, 1, 5.0, 97, 1, True, Whitespace.None_, False, False, False, True
        )
    )
    layout.shaped.clusters.append(
        ShapedCluster.new(
            1, 1, 4.0, 98, 1, True, Whitespace.Space, False, False, False, True
        )
    )
    layout.shaped.clusters.append(
        ShapedCluster.new(
            2, 1, 6.0, 99, 1, True, Whitespace.None_, False, False, False, True
        )
    )
    layout.shaped.runs.append(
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
    layout.items.append(VisualItem.text_run(0.0, 15.0, 0, 0, BidiLevel(0)))
    layout.glyph_slices.append(GlyphSliceRecord(0, 0, 3))
    layout.lines.append(
        LineRecord.new(
            0, 1, BreakReason.NoBreak, 0.0, 8.0, 12.0, 15.0
        ).with_byte_range(0, 3)
    )
    layout.width = 15.0
    layout.full_width = 15.0
    return layout^


def main() raises:
    var layout = sample_layout()
    var cursor = Cursor.from_byte_index(layout, 1, Affinity.Downstream)
    print(String("cursor|", cursor.index(), "|", cursor.affinity().value()))
    var left = cursor_from_point(layout, 2.0, 5.0)
    var right = cursor_from_point(layout, 3.0, 5.0)
    print(
        String(
            "point|",
            left.index(),
            "|",
            left.affinity().value(),
            "|",
            right.index(),
            "|",
            right.affinity().value(),
        )
    )
    var box = cursor_geometry(cursor, layout, 1.0)
    print(
        String(
            "geometry|",
            bitcast[DType.uint32](box.x0),
            "|",
            bitcast[DType.uint32](box.y0),
            "|",
            bitcast[DType.uint32](box.x1),
            "|",
            bitcast[DType.uint32](box.y1),
        )
    )
    var line = get(layout, 0).value()
    var stops = line_stops(line, False)
    var stops_text = String()
    for i in range(len(stops)):
        if i > 0:
            stops_text += ";"
        stops_text += String(
            stops[i][0], "@", bitcast[DType.uint32](stops[i][1])
        )
    print(String("stops|", stops_text))
    var boxes = range_boxes(layout, 0, 3, False)
    print(
        String(
            "range|",
            len(boxes),
            "|",
            boxes[0][1],
            "|",
            bitcast[DType.uint32](boxes[0][0].x0),
            "|",
            bitcast[DType.uint32](boxes[0][0].x1),
            "|",
            bitcast[DType.uint32](boxes[0][0].y0),
            "|",
            bitcast[DType.uint32](boxes[0][0].y1),
        )
    )
