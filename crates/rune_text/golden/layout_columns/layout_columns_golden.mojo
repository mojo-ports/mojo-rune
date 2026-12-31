from std.collections import List, Optional
from std.memory import Pointer
from rune_core.text import Affinity
from rune_text.layout.columns import (
    ColumnLayout,
    partition_balanced_for_golden,
    partition_sequential_for_golden,
)
from rune_text.layout.span import FeatureCache, LIGATURES_OFF, LIGATURES_ON
from rune_text.engine.breaker.mod import BrokenParagraph, LineRecord
from rune_text_types.engine_types import BreakReason, ByteTag
from rune_text_types.tt_spec import TextColumns


def _emit(label: String, ranges: List[Tuple[Int, Int]]):
    var out = label
    for i in range(len(ranges)):
        out += " " + String(ranges[i][0]) + ":" + String(ranges[i][1])
    print(out)


def main():
    var bounds = List[Tuple[Float32, Float32]]()
    var heights = List[Float32]()
    heights.append(10.0)
    heights.append(10.0)
    heights.append(20.0)
    heights.append(10.0)
    heights.append(10.0)
    var top = Float32(0.0)
    for i in range(5):
        bounds.append((top, top + heights[i]))
        top += heights[i]
    var paragraphs = List[Tuple[Int, Int]]()
    paragraphs.append((0, 2))
    paragraphs.append((0, 2))
    paragraphs.append((2, 5))
    paragraphs.append((2, 5))
    paragraphs.append((2, 5))
    _emit(
        "balanced",
        partition_balanced_for_golden(bounds, 2, paragraphs, 1, 1),
    )
    _emit(
        "sequential",
        partition_sequential_for_golden(
            bounds, 2, Optional[Float32](21.0), paragraphs, 1, 1
        ),
    )
    _emit(
        "balanced_constrained",
        partition_balanced_for_golden(bounds, 3, paragraphs, 2, 2),
    )
    _emit(
        "sequential_constrained",
        partition_sequential_for_golden(
            bounds, 3, Optional[Float32](21.0), paragraphs, 2, 2
        ),
    )
    var columns = TextColumns(3, 12.0)
    var col_width = ColumnLayout.column_width_for(
        Optional[Float32](100.0), columns, 2.0
    )
    print("width " + String(col_width.value()))
    var empty = BrokenParagraph.empty()
    var empty_ptr = Pointer(to=empty).unsafe_origin_cast[MutUntrackedOrigin]()
    var empty_columns = ColumnLayout.build(
        empty_ptr, TextColumns(2, 8.0), 1.0, None, None
    )
    print("empty " + String(empty_columns.column_count()))
    var content = BrokenParagraph.empty()
    content.shaped.text_len = UInt32(10)
    content.width = 80.0
    content.full_width = 80.0
    content.lines.append(
        LineRecord.new(0, 0, BreakReason.Regular, 0.0, 7.0, 10.0, 30.0)
            .with_byte_range(0, 5)
    )
    content.lines.append(
        LineRecord.new(0, 0, BreakReason.Regular, 10.0, 17.0, 20.0, 30.0)
            .with_byte_range(5, 10)
    )
    var content_ptr = Pointer(to=content).unsafe_origin_cast[MutUntrackedOrigin]()
    var content_columns = ColumnLayout.build(
        content_ptr, TextColumns(2, 4.0), 1.0, Optional[Float32](100.0), None
    )
    print(
        "layout " + String(content_columns.column_count()) + " "
        + String(content_columns.col_width) + " "
        + String(content_columns.full_width) + " "
        + String(content_columns.height)
    )
    var line_column = content_columns.column_for_line(1).value()
    print("line " + String(line_column.lines[0]))
    print(
        "byte "
        + String(content_columns.column_index_for_byte(5, Affinity.Upstream).value())
        + " "
        + String(content_columns.column_index_for_byte(5, Affinity.Downstream).value())
    )
    print("gutter " + String(content_columns.column_for_x(50.0).value().x))
    print("span " + String(len(LIGATURES_ON)) + " " + String(len(LIGATURES_OFF)))
    var cache = FeatureCache()
    var no_element_features = List[Tuple[ByteTag, UInt16]]()
    var resolved = cache.resolve("\"liga\" off, \"trak\" off", no_element_features)
    print(
        "features " + String(len(resolved.features())) + " "
        + String(resolved.tracked()) + " " + String(resolved.stripped()) + " "
        + String(len(resolved.ligated().value())) + " " + String(cache.len())
        + " " + String(cache.heap_bytes() > 0) + " " + String(cache.gauge_bytes() > 0)
    )
    var element_features = List[Tuple[ByteTag, UInt16]]()
    element_features.append((ByteTag(108, 105, 103, 97), UInt16(1)))
    element_features.append((ByteTag(116, 114, 97, 107), UInt16(1)))
    var overridden = cache.resolve("\"liga\" off, \"trak\" off", element_features)
    var has_ligated = Bool(overridden.ligated())
    print(
        "overridden " + String(len(overridden.features())) + " "
        + String(overridden.features()[0].value) + " "
        + String(overridden.tracked()) + " " + String(overridden.stripped()) + " "
        + String(has_ligated) + " " + String(cache.len())
    )
    cache.clear()
    print("cache_clear " + String(cache.len()))

