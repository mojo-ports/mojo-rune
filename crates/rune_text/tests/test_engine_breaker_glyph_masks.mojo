# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/breaker/glyph_masks_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_true
from rune_text.engine.breaker.glyph_masks import (
    BrokenGlyph,
    InlineGlyphStorage,
    MASK_COLOR,
    MASK_EMPTY,
    MASK_PLACED,
    MaskEpochStamp,
    PackedMask,
)
from rune_text.engine.breaker.align import (
    IsolateCursor,
    align_lines,
    apply_line_l1,
    compute_hanging_whitespace,
    slice_advance,
)
from rune_text.engine.breaker.mod import (
    BreakParams,
    BreakerScratch,
    BreakerCursor,
    BrokenParagraph,
    LineConstraint,
    LineExtra,
    LineRecord,
    LineSink,
    PendingItem,
    VisualItem,
)
from rune_text.engine.breaker.step import KeepPrevCursor
from rune_text.engine.shaped.mod import (
    LogicalItem,
    ShapedCluster,
    ShapedInlineBox,
    ShapedParagraph,
    ShapedRare,
    ShapedRun,
)
from rune_text.engine.spans import SpanStyleMetrics
from rune_text_raster.atlas.mod import AtlasGlyph, ColorGlyph
from rune_text.engine.unicode import Whitespace
from rune_text_types.engine_types import (
    Alignment,
    AlignmentOptions,
    BidiLevel,
    BreakReason,
    InlineBox,
)


def test_packed_mask_roundtrips_atlas_empty_color_and_rejects_oversized() raises:
    var atlas = AtlasGlyph.new(3, 101, 202, 64, 32, -9, 27, True)
    var sub = (UInt8(17), UInt8(2))
    var bucket = UInt8(5)
    var placed = PackedMask.pack_atlas(atlas, sub, bucket)
    assert_true(placed)
    assert_equal(placed.value().state(), MASK_PLACED)
    assert_equal(placed.value().page(), 3)
    assert_true(placed.value().matches_bucket_sub(PackedMask.bucket_sub_key(bucket, sub).value()))
    var unpacked = placed.value().unpack_atlas()
    assert_equal(unpacked.x, 101)
    assert_equal(unpacked.y, 202)
    assert_equal(unpacked.w, 64)
    assert_equal(unpacked.h, 32)
    assert_equal(unpacked.left, -9)
    assert_equal(unpacked.top, 27)
    assert_true(unpacked.lcd)

    var empty = PackedMask.pack_empty(sub, bucket)
    assert_true(empty)
    assert_equal(empty.value().state(), MASK_EMPTY)
    var color = ColorGlyph(123456, False, -24, 64, 96, 48)
    var packed_color = PackedMask.pack_color(color)
    assert_true(packed_color)
    assert_equal(packed_color.value().state(), MASK_COLOR)
    var unpacked_color = packed_color.value().unpack_color()
    assert_equal(unpacked_color.index, 123456)
    assert_equal(unpacked_color.left, -24)
    assert_equal(unpacked_color.top, 64)
    assert_equal(unpacked_color.w, 96)
    assert_equal(unpacked_color.h, 48)
    assert_true(unpacked_color.used)
    var oversized = AtlasGlyph.new(0, 0, 0, 129, 1, 0, 0, False)
    assert_true(not PackedMask.pack_atlas(oversized, (UInt8(0), UInt8(0)), UInt8(0)))


def test_inline_glyph_storage_clear_resets_stamp_and_geometry() raises:
    var storage = InlineGlyphStorage()
    storage.broken_glyphs.append(BrokenGlyph(1.0, 2.0, 3, 4, 5))
    storage.mask_stamp.owner_id = 99
    storage.clear()
    assert_equal(len(storage.broken_glyphs), 0)
    assert_equal(storage.mask_stamp.owner_id, 0)


def test_breaker_line_and_visual_records_roundtrip_packed_fields() raises:
    var line = LineRecord.new(7, 3, BreakReason.Emergency, 1.0, 2.0, 3.0, 4.0)
    assert_true(line.break_reason() == BreakReason.Emergency)
    assert_true(not line.has_extra())
    line.set_extra_index(12)
    assert_true(line.has_extra())
    assert_equal(line.extra_pos(0, List[LineExtra]()).value(), 12)

    var visual = VisualItem.inline_box(4.0, 8.0, 19, 42, BidiLevel(3))
    assert_true(visual.is_inline_box())
    assert_equal(visual.index, 19)
    assert_true(visual.bidi_level() == BidiLevel(3))
    var paragraph = BrokenParagraph.empty()
    paragraph.lines.append(line)
    var item_range = paragraph.line_item_range(0)
    assert_equal(item_range[0], 7)
    assert_equal(item_range[1], 10)
    var cursor = BreakerCursor()
    cursor.reset_for_line(paragraph.shaped)
    assert_true(cursor.text_wrap())
    var constraint = LineConstraint.default()
    assert_equal(constraint.line_x, 0.0)
    assert_true(constraint.break_max > 1.0e30)
    paragraph.shaped.span_metrics.append(SpanStyleMetrics(8.0, 2.0, 9.0, 3.0, 1.0, 0.0, 0.0))
    cursor.add_span_box(paragraph.shaped, 0)
    assert_equal(cursor.max_over, 10.0)
    assert_equal(cursor.max_under, 2.0)
    var params = BreakParams.default()
    assert_true(not params.max_width)
    assert_true(params.alignment == Alignment.Start)
    assert_true(not params.wrap_anywhere)


def test_line_l1_hanging_whitespace_and_alignment_helpers() raises:
    var shaped = ShapedParagraph(2, BidiLevel(0), False)
    shaped.clusters.append(
        ShapedCluster.new(0, 1, 2.0, 0, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(1, 1, 1.0, 0, 1, True, Whitespace.Space, False, False, False, True)
    )
    var pending: List[PendingItem] = [PendingItem.Text(0, 0, 2, BidiLevel(1))]
    var isolate_cursor = IsolateCursor()
    assert_true(apply_line_l1(shaped, pending, BidiLevel(0), False, isolate_cursor))
    assert_equal(len(pending), 2)
    match pending[1]:
        case PendingItem.Text(_, _, _, level):
            assert_true(level == BidiLevel(0))
        case _:
            assert_true(False, "expected trailing text slice")
    assert_equal(slice_advance(shaped, 0, 2), 3.0)
    var hanging = compute_hanging_whitespace(shaped, pending, BidiLevel(0), 0.5)
    assert_equal(hanging[0], 0.5)
    var lines: List[LineRecord] = [
        LineRecord.new(0, 1, BreakReason.Regular, 0.0, 8.0, 10.0, 3.0).with_byte_range(0, 2)
    ]
    var extras = List[LineExtra]()
    align_lines(shaped, lines, extras, 8.0, Alignment.End, AlignmentOptions.default())
    assert_equal(lines[0].extra_pos(0, extras).value(), 0)
    assert_equal(extras[0].offset, 5.0)


def test_line_sink_commits_text_slice_and_metrics() raises:
    var shaped = ShapedParagraph(2, BidiLevel(0), False)
    shaped.clusters.append(
        ShapedCluster.new(0, 1, 1.25, 0, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(1, 1, 1.75, 1, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.runs.append(
        ShapedRun(0, 2, 0, 2, 0, 2, 0, 0, 12.0, 3.0, 0.0, 0, 0, 0, BidiLevel(0), False, 0)
    )
    shaped.run_style_indices.append(0)
    var sink = LineSink(0.0)
    var cur = BreakerCursor()
    cur.item_idx = 1
    cur.cluster_idx = 2
    cur.x = 3.0
    cur.flags = 1
    cur.max_over = 8.0
    cur.max_under = 2.0
    cur.content_over = 8.0
    cur.content_under = 2.0
    var start_item = UInt32(0)
    var start_cluster = UInt32(0)
    var scratch = BreakerScratch()
    sink.commit(
        shaped,
        cur,
        start_item,
        start_cluster,
        BreakReason.NoBreak,
        0.0,
        100.0,
        0.0,
        None,
        scratch,
        List[Tuple[Int, Float64]](),
    )
    assert_equal(len(sink.lines), 1)
    assert_equal(len(sink.items), 1)
    assert_equal(len(sink.glyph_slices), 1)
    assert_equal(sink.items[0].advance, 3.0)
    assert_equal(sink.lines[0].byte_start, 0)
    assert_equal(sink.lines[0].byte_end, 2)
    assert_equal(start_item, 1)
    assert_equal(start_cluster, 2)


def test_rebreak_into_wraps_at_soft_break_and_preserves_slices() raises:
    var shaped = ShapedParagraph(2, BidiLevel(0), False)
    shaped.clusters.append(
        ShapedCluster.new(0, 1, 1.25, 0, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(1, 1, 1.75, 1, 1, True, Whitespace.None_, True, False, False, True)
    )
    shaped.runs.append(
        ShapedRun(0, 2, 0, 2, 0, 2, 0, 0, 12.0, 3.0, 0.0, 0, 0, 0, BidiLevel(0), False, 0)
    )
    shaped.run_style_indices.append(0)
    var params = BreakParams.default()
    params.max_width = Optional[Float32](2.0)
    var broken = BrokenParagraph.empty()
    var scratch = BreakerScratch()
    broken.rebreak_into(shaped^, params, scratch)
    assert_equal(len(broken.lines), 2)
    assert_equal(len(broken.items), 2)
    assert_equal(broken.items[0].advance, 1.25)
    assert_equal(broken.items[1].advance, 1.75)
    assert_true(broken.lines[0].break_reason() == BreakReason.Regular)
    assert_true(broken.lines[1].break_reason() == BreakReason.NoBreak)
    assert_equal(broken.width, 1.75)


def test_transparent_overlays_resolve_to_cluster_edges_and_keep_prev() raises:
    var shaped = ShapedParagraph(2, BidiLevel(0), False)
    shaped.clusters.append(
        ShapedCluster.new(0, 1, 2.0, 0, 1, True, Whitespace.Space, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(1, 1, 3.0, 1, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.runs.append(
        ShapedRun(0, 2, 0, 2, 0, 2, 0, 0, 12.0, 5.0, 0.0, 0, 0, 0, BidiLevel(0), False, 0)
    )
    shaped.run_style_indices.append(0)
    var keep_prev_box = InlineBox.new(1, 1, 0.0, 10.0)
    keep_prev_box.transparent_break = True
    keep_prev_box.keep_with_prev = True
    shaped.inline_boxes.append(ShapedInlineBox(keep_prev_box, BidiLevel(0), 0, 8.0, 2.0, 0.0))
    var end_box = InlineBox.new(2, 2, 0.0, 10.0)
    end_box.transparent_break = True
    shaped.inline_boxes.append(ShapedInlineBox(end_box, BidiLevel(0), 0, 8.0, 2.0, 0.0))
    var rare = ShapedRare()
    rare.logical_items.append(LogicalItem.TextRun(0))
    shaped.rare = Optional[ShapedRare](rare^)

    var keep_prev = KeepPrevCursor(shaped)
    assert_true(keep_prev.at(shaped, 0, 0))

    var sink = LineSink(0.0)
    var cur = BreakerCursor()
    cur.item_idx = 1
    cur.cluster_idx = 2
    cur.x = 5.0
    cur.flags = 1
    cur.max_over = 8.0
    cur.max_under = 2.0
    cur.content_over = 8.0
    cur.content_under = 2.0
    var start_item = UInt32(0)
    var start_cluster = UInt32(0)
    var scratch = BreakerScratch()
    sink.commit(
        shaped,
        cur,
        start_item,
        start_cluster,
        BreakReason.NoBreak,
        0.0,
        100.0,
        0.0,
        None,
        scratch,
        List[Tuple[Int, Float64]](),
    )
    assert_equal(len(sink.items), 3)
    assert_true(sink.items[1].is_inline_box())
    assert_true(sink.items[2].is_inline_box())
    assert_equal(sink.items[1].x, 2.0)
    assert_equal(sink.items[2].x, 5.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
