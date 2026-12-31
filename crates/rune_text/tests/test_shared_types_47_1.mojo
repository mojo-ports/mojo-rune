# Shared declaration checks for rune-text plan step 47.1.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import Dict, List
from std.memory import Pointer
from std.sys import size_of
from std.testing import TestSuite, assert_equal, assert_true
from rune_text import shared_types_47_1 as shared
from rune_core.tok import OpticalSize, TextStyle
from rune_core.text import Affinity
from rune_text.engine.breaker.mod import BrokenParagraph, GlyphSliceRecord, LineExtra, LineRecord, VisualItem
from rune_text.engine.shaped.mod import ShapedCluster, ShapedInlineBox, ShapedParagraph, ShapedRun
from rune_text.engine.unicode import Whitespace
from rune_text_types.tt_boxes import INLINE_BOX, SpanBox, SpanBoxRun
from rune_text_types.tt_span import PILL_BARE, PILL_BOX, Span
from rune_text_types.tt_pill import PillChip
from rune_text_types.engine_types import Alignment, BidiLevel, BoundingBox, BreakReason, FontMetrics, InlineBox
from rune_text_types.tt_block import CodeBlockLayout
from rune_text_types.tt_direction import Flow
from rune_text_types.tt_edit_hint_records import (
    DisplaySplice,
    EditHintRecord,
    EditSplice,
)
from rune_text_types.tt_span_proof import SpanProof
from rune_text_types.tt_spec import HangingIndent, LineLayout


def test_keep_and_line_end_variants() raises:
    assert_true(shared.Keep.Cached != shared.Keep.Owned)
    assert_true(shared.Keep.Owned != shared.Keep.Secret)
    assert_true(shared.LineEnd.SoftWrap != shared.LineEnd.HardBreak)
    assert_true(shared.LineEnd.HardBreak != shared.LineEnd.EndOfText)
    assert_true(shared.CaretSide.Upstream != shared.CaretSide.Downstream)


def test_inside_requires_nonempty_pill_contained_by_piece() raises:
    var pill = PillChip[Int](3, 7)
    assert_true(shared.inside(pill, 3, 7))
    assert_true(shared.inside(pill, 2, 8))
    assert_true(not shared.inside(pill, 4, 8))
    assert_true(not shared.inside(pill, 2, 6))
    var empty = PillChip[Int](5, 5)
    assert_true(not shared.inside(empty, 0, 10))


def sample_range_boxes_layout() -> BrokenParagraph:
    var layout = BrokenParagraph.empty()
    var lead = InlineBox.new(PILL_BOX | UInt64(2), 0, 5.0, 5.0)
    var trail = InlineBox.new(PILL_BOX | UInt64(3), 2, 3.0, 5.0)
    var generic = InlineBox.new(INLINE_BOX | UInt64(1), 3, 2.0, 5.0)
    var replaced = InlineBox.new(PILL_BOX | UInt64(4), 4, 4.0, 8.0)
    replaced.baseline = Optional[Float32](3.0)
    var replaced_trail = InlineBox.new(PILL_BOX | UInt64(5), 6, 0.0, 8.0)
    var next_line = InlineBox.new(PILL_BOX | UInt64(6), 8, 5.0, 5.0)
    var boxes = List[InlineBox]()
    boxes.append(lead)
    boxes.append(trail)
    boxes.append(generic)
    boxes.append(replaced)
    boxes.append(replaced_trail)
    boxes.append(next_line)
    for i in range(len(boxes)):
        var ascent = Float32(3.0 if i == 3 else 2.0)
        var descent = Float32(5.0 if i == 3 else 3.0)
        layout.shaped.inline_boxes.append(
            ShapedInlineBox(boxes[i], BidiLevel(0), 0, ascent, descent, 0.0)
        )
    layout.shaped.clusters.append(
        ShapedCluster.new(
            3, 1, 0.0, 0, 0, False, Whitespace.None_, False, False, False, True
        )
    )
    layout.shaped.runs.append(
        ShapedRun(3, 4, 0, 1, 0, 0, 0, 0, 12.0, 0.0, 0.0, 0, 0, 0, BidiLevel(UInt8(0)), False, 0)
    )
    layout.shaped.font_metrics.append(FontMetrics.fallback(12.0))
    layout.items.append(VisualItem.inline_box(0.0, 5.0, 0, 0, BidiLevel(0)))
    layout.items.append(VisualItem.inline_box(5.0, 3.0, 1, 0, BidiLevel(0)))
    layout.items.append(VisualItem.inline_box(8.0, 2.0, 2, 0, BidiLevel(0)))
    layout.items.append(VisualItem.inline_box(10.0, 4.0, 3, 0, BidiLevel(0)))
    layout.items.append(VisualItem.inline_box(14.0, 0.0, 4, 0, BidiLevel(0)))
    layout.items.append(VisualItem.inline_box(0.0, 5.0, 5, 0, BidiLevel(0)))
    layout.lines.append(
        LineRecord.new(0, 5, BreakReason.Regular, 0.0, 8.0, 12.0, 14.0).with_byte_range(0, 8)
    )
    layout.lines.append(
        LineRecord.new(5, 1, BreakReason.Regular, 8.0, 15.0, 20.0, 5.0).with_byte_range(8, 11)
    )
    return layout^


def test_pill_box_iteration_and_cached_lookup() raises:
    var layout = sample_range_boxes_layout()
    var all_boxes = List[Tuple[shared.InlineBoxView, Int, Optional[Int]]]()
    shared.for_each_pill_box(layout, 0, False, all_boxes)
    assert_equal(len(all_boxes), 3)
    assert_equal(all_boxes[0][1], 0)
    assert_equal(all_boxes[1][1], 2)
    assert_equal(all_boxes[2][1], 4)
    assert_true(all_boxes[2][2])
    assert_equal(all_boxes[2][2].value(), 6)
    shared.for_each_pill_box(layout, 0, True, all_boxes)
    assert_equal(len(all_boxes), 1)
    assert_equal(all_boxes[0][2].value(), 6)
    var lookup = shared.PillBoxLookup()
    var initialized = False
    shared.for_each_pill_box_with_lookup(
        layout, 0, False, lookup, initialized, all_boxes
    )
    assert_true(initialized)
    assert_equal(len(lookup), 5)
    assert_equal(lookup[PILL_BOX | UInt64(5)][0], UInt(6))


def test_pill_box_iteration_uses_the_pill_box_id_bit() raises:
    var layout = BrokenParagraph.empty()
    var tagged_bare = InlineBox.new(PILL_BOX | PILL_BARE | UInt64(8), 7, 2.0, 4.0)
    var bare_only = InlineBox.new(PILL_BARE | UInt64(9), 8, 2.0, 4.0)
    layout.shaped.inline_boxes.append(
        ShapedInlineBox(tagged_bare, BidiLevel(0), 0, 2.0, 2.0, 0.0)
    )
    layout.shaped.inline_boxes.append(
        ShapedInlineBox(bare_only, BidiLevel(0), 0, 2.0, 2.0, 0.0)
    )
    layout.items.append(VisualItem.inline_box(0.0, 2.0, 0, 0, BidiLevel(0)))
    layout.items.append(VisualItem.inline_box(2.0, 2.0, 1, 0, BidiLevel(0)))
    layout.lines.append(
        LineRecord.new(0, 2, BreakReason.Regular, 0.0, 4.0, 6.0, 4.0).with_byte_range(7, 9)
    )
    var out = List[Tuple[shared.InlineBoxView, Int, Optional[Int]]]()
    shared.for_each_pill_box(layout, 0, False, out)
    assert_equal(len(out), 1)
    assert_equal(out[0][1], 7)
    assert_equal(out[0][0].id, PILL_BOX | PILL_BARE | UInt64(8))


def test_range_boxes_merges_intervals_filters_replaced_images_and_clamps_seam() raises:
    var layout = sample_range_boxes_layout()
    var rects = List[Tuple[BoundingBox, UInt]]()
    var intervals = List[Tuple[Float64, Float64, Float64, Float64]]()
    shared.range_boxes_into(layout, 0, 11, True, rects, intervals)
    assert_equal(len(rects), 2)
    assert_equal(rects[0][0].x0, 0.0)
    assert_equal(rects[0][0].x1, 14.0)
    assert_equal(rects[0][0].y0, 0.0)
    assert_equal(rects[0][0].y1, 8.0)
    assert_equal(rects[1][0].x1, 5.0)
    assert_equal(rects[1][0].y0, 8.0)
    assert_equal(rects[1][0].y1, 20.0)
    shared.range_boxes_into(layout, 4, 6, False, rects, intervals)
    assert_equal(len(rects), 1)
    assert_equal(rects[0][0].x0, 10.0)
    assert_equal(rects[0][0].x1, 14.0)
    assert_equal(rects[0][0].y0, 5.0)
    assert_equal(rects[0][0].y1, 13.0)
    shared.range_boxes_into(layout, 3, 4, True, rects, intervals)
    assert_equal(len(rects), 1)
    assert_equal(rects[0][0].x0, 8.0)
    assert_equal(rects[0][0].x1, 10.0)
    assert_equal(rects[0][0].y0, 0.0)
    assert_equal(rects[0][0].y1, 12.0)
    shared.range_boxes_into(layout, 1, 2, True, rects, intervals)
    assert_equal(len(rects), 1)
    assert_equal(rects[0][0].x0, 5.0)
    assert_equal(rects[0][0].x1, 8.0)


def sample_newline_layout(rtl: Bool) -> BrokenParagraph:
    var layout = BrokenParagraph.empty()
    var level = BidiLevel(UInt8(1 if rtl else 0))
    layout.alignment = Alignment.Start if rtl else Alignment.Justify
    layout.shaped.clusters.append(
        ShapedCluster.new(
            0, 1, 5.0, 0, 0, False, Whitespace.None_, False, False, False, True
        )
    )
    layout.shaped.clusters.append(
        ShapedCluster.new(
            1, 1, 0.0, 0, 0, False, Whitespace.Newline, False, False, False, True
        )
    )
    layout.shaped.runs.append(
        ShapedRun(0, 2, 0, 2, 0, 0, 0, 0, 12.0, 3.0, 0.0, 0, 0, 0, level, False, 0)
    )
    layout.shaped.font_metrics.append(
        FontMetrics(8.0, 4.0, 0.0, 0.0, 0.0, 0.0, 0.0, None, None)
    )
    layout.line_extras.append(
        LineExtra(0, 2.0, 0.0, 0.0, 10.0, 20.0, 0.0, 12.0, 12.0, 0.0, 0, 0)
    )
    var record = LineRecord.new(0, 1, BreakReason.Explicit, 0.0, 8.0, 12.0, 3.0)
    record.set_extra_index(0)
    layout.lines.append(record.with_byte_range(0, 2))
    layout.items.append(VisualItem.text_run(0.0, 3.0, 0, 0, level))
    layout.glyph_slices.append(GlyphSliceRecord(0, 0, 2))
    return layout^


def test_range_boxes_uses_font_metrics_for_ltr_and_rtl_newlines() raises:
    var rects = List[Tuple[BoundingBox, UInt]]()
    var intervals = List[Tuple[Float64, Float64, Float64, Float64]]()
    var ltr = sample_newline_layout(False)
    shared.range_boxes_into(ltr, 1, 2, False, rects, intervals)
    assert_equal(len(rects), 1)
    assert_equal(rects[0][0].x0, 17.0)
    assert_equal(rects[0][0].x1, 20.0)
    var rtl = sample_newline_layout(True)
    shared.range_boxes_into(rtl, 1, 2, False, rects, intervals)
    assert_equal(len(rects), 1)
    assert_equal(rects[0][0].x0, 9.0)
    assert_equal(rects[0][0].x1, 12.0)


def test_verified_edit_bounds_for_direct_chained_and_invalid_edits() raises:
    var direct_edit = EditSplice(1, 2, 10, 20, 6, 0, 6)
    var direct = EditHintRecord(
        0,
        0,
        9,
        2,
        20,
        Optional[DisplaySplice](),
        Optional[UInt64](),
        Optional[EditSplice](),
        Optional[EditSplice](direct_edit),
    )
    var direct_bounds = shared.verified_edit_bounds(
        1, 10, 11, direct, 17, "hello brave world"
    )
    assert_true(Bool(direct_bounds))
    assert_equal(direct_bounds.value(), (6, 5))

    var first = EditSplice(1, 2, 10, 20, 1, 1, 2)
    var second = EditSplice(2, 3, 20, 30, 8, 1, 1)
    var chained = EditHintRecord(
        0,
        0,
        9,
        3,
        30,
        Optional[DisplaySplice](),
        Optional[UInt64](),
        Optional[EditSplice](first),
        Optional[EditSplice](second),
    )
    var chained_bounds = shared.verified_edit_bounds(
        1, 10, 10, chained, 11, "abcdefghijk"
    )
    assert_true(Bool(chained_bounds))
    assert_equal(chained_bounds.value(), (1, 2))

    var bad_hash = EditHintRecord(
        0,
        0,
        9,
        2,
        21,
        Optional[DisplaySplice](),
        Optional[UInt64](),
        Optional[EditSplice](),
        Optional[EditSplice](direct_edit),
    )
    assert_true(
        not shared.verified_edit_bounds(
            1, 10, 11, bad_hash, 17, "hello brave world"
        )
    )

    var split_utf8_edit = EditSplice(1, 2, 10, 20, 1, 1, 1)
    var split_utf8 = EditHintRecord(
        0,
        0,
        9,
        2,
        20,
        Optional[DisplaySplice](),
        Optional[UInt64](),
        Optional[EditSplice](),
        Optional[EditSplice](split_utf8_edit),
    )
    assert_true(not shared.verified_edit_bounds(1, 10, 2, split_utf8, 2, "é"))


def test_line_for_cursor_respects_soft_wrap_affinity() raises:
    var layout = BrokenParagraph.empty()
    var first = LineRecord.new(
        0, 1, BreakReason.Regular, 0.0, 8.0, 14.0, 16.0
    ).with_byte_range(0, 3)
    var second = LineRecord.new(
        1, 2, BreakReason.NoBreak, 16.0, 24.0, 30.0, 16.0
    ).with_byte_range(3, 6)
    layout.lines.append(first)
    layout.lines.append(second)
    var upstream = shared.line_for_cursor(layout, 3, Affinity.Upstream)
    var downstream = shared.line_for_cursor(layout, 3, Affinity.Downstream)
    assert_true(Bool(upstream))
    assert_true(Bool(downstream))
    assert_equal(upstream.value()[0], 0)
    assert_equal(downstream.value()[0], 1)

    var explicit_layout = BrokenParagraph.empty()
    var explicit = LineRecord.new(
        0, 1, BreakReason.Explicit, 0.0, 8.0, 14.0, 16.0
    ).with_byte_range(0, 3)
    var trailing = LineRecord.new(
        1, 2, BreakReason.NoBreak, 16.0, 24.0, 30.0, 16.0
    ).with_byte_range(3, 6)
    explicit_layout.lines.append(explicit)
    explicit_layout.lines.append(trailing)
    var after_newline = shared.line_for_cursor(
        explicit_layout, 3, Affinity.Upstream
    )
    assert_true(Bool(after_newline))
    assert_equal(after_newline.value()[0], 1)


def test_layout_heap_bytes_includes_stage_one_when_present() raises:
    var layout = BrokenParagraph.empty()
    assert_equal(
        shared.layout_heap_bytes(layout),
        layout.heap_bytes() + 2 * size_of[UInt](),
    )
    var shaped = ShapedParagraph.empty()
    shaped.text_len = 3
    layout.shaped = shaped^
    assert_equal(
        shared.layout_heap_bytes(layout),
        layout.heap_bytes()
        + 2 * size_of[UInt]()
        + layout.shaped.heap_bytes()
        + 2 * size_of[UInt](),
    )


def test_plain_hit_l0_matches_exact_text_style_and_key_bits() raises:
    var style = TextStyle(12.0, 400.0)
    style.line_height = 15.0
    style.tracking = -0.0
    style.optical_size = OpticalSize.Fixed(10.0)
    style.features = "liga=0"
    var hit = shared.PlainHitL0.from_keys(
        "abc", style, 2.0, Optional[Float32](80.0), 17, 23, 29, 31
    )
    assert_true(
        hit.matches("abc", style.copy(), 2.0, Optional[Float32](80.0), 17)
    )
    assert_true(
        not hit.matches("abd", style.copy(), 2.0, Optional[Float32](80.0), 17)
    )
    assert_true(
        not hit.matches("abc", style.copy(), 2.0, Optional[Float32](81.0), 17)
    )
    assert_true(
        not hit.matches("abc", style.copy(), 2.0, Optional[Float32](80.0), 18)
    )
    var other_style = style.copy()
    other_style.tracking = 0.0
    assert_true(
        not hit.matches("abc", other_style, 2.0, Optional[Float32](80.0), 17)
    )
    hit.update("xy", style.copy(), 1.0, Optional[Float32](), 5, 7, 11, 13)
    assert_true(hit.matches("xy", style.copy(), 1.0, Optional[Float32](), 5))
    assert_equal(hit.raw_sk, UInt64(7))
    assert_equal(hit.shape_key, UInt64(11))
    assert_equal(hit.layout_key, UInt64(13))


def test_paragraph_ranges_are_clipped_and_shifted_for_isolates() raises:
    var isolates = List[Tuple[UInt32, UInt32]]()
    isolates.append((UInt32(2), UInt32(4)))

    var no_wrap = List[Tuple[UInt32, UInt32]]()
    no_wrap.append((UInt32(0), UInt32(6)))
    no_wrap.append((UInt32(7), UInt32(9)))
    var clipped_no_wrap = shared.no_wrap_ranges_in(no_wrap, 1, 6, isolates)
    assert_equal(len(clipped_no_wrap), 1)
    assert_equal(clipped_no_wrap[0], (UInt32(0), UInt32(11)))

    var spans = List[Span]()
    spans.append(Span(1, 5).with_italic())
    spans.append(Span(7, 9))
    var clipped_spans = shared.spans_in(spans, 2, 6, isolates, False)
    assert_equal(len(clipped_spans), 1)
    assert_equal(clipped_spans[0].start, UInt32(0))
    assert_equal(clipped_spans[0].end, UInt32(6))
    assert_true(clipped_spans[0].italic)

    var pills = List[PillChip[Int]]()
    pills.append(PillChip[Int](2, 4))
    pills.append(PillChip[Int](1, 7))
    var clipped_pills = shared.pills_in(pills, 0, 6, isolates)
    assert_equal(len(clipped_pills), 1)
    assert_equal(clipped_pills[0].start, UInt32(5))
    assert_equal(clipped_pills[0].end, UInt32(7))

    var boxes = List[SpanBoxRun]()
    boxes.append(SpanBoxRun(0, 5, SpanBox.new().pad_x(2.0, 3.0)))
    var clipped_boxes = shared.span_boxes_in(
        boxes, 1, 4, List[Tuple[UInt32, UInt32]]()
    )
    assert_equal(len(clipped_boxes), 1)
    assert_equal(clipped_boxes[0].start, UInt32(0))
    assert_equal(clipped_boxes[0].end, UInt32(3))
    assert_equal(clipped_boxes[0].style.pad_left(), 0.0)
    assert_equal(clipped_boxes[0].style.pad_right(), 0.0)
    assert_true(clipped_boxes[0].style.is_open_start())
    assert_true(clipped_boxes[0].style.is_open_end())


def test_top_two_width_tracks_strict_second_and_max_count() raises:
    var widths = shared.Top2Width.default()
    widths.push(3.0)
    widths.push(7.0)
    widths.push(5.0)
    widths.push(7.0)
    assert_equal(widths.max, 7.0)
    assert_equal(widths.second, 5.0)
    assert_equal(widths.max_count, 2)


def test_measured_text_bounds_ignore_negative_and_nonfinite_values() raises:
    var measured = shared.MeasuredText()
    var empty_line = shared.MeasuredLine(
        shared.ByteRange(0, 0),
        shared.LineEnd.EndOfText,
        2.0,
        4.0,
        5.0,
        -1.0,
        7.0,
        List[shared.VisualCluster](),
        List[shared.CaretStop](),
    )
    measured.lines.append(empty_line^)
    assert_true(not measured.is_empty())
    assert_equal(measured.width(), 0.0)
    assert_equal(measured.full_width(), 7.0)
    assert_equal(measured.height(), 6.0)


def test_nonzero_wrappers_cell_and_layout_id_source() raises:
    assert_true(not shared.NonZeroU8.new(0))
    var tab_columns = shared.NonZeroU8.new(4)
    assert_true(Bool(tab_columns))
    assert_equal(tab_columns.value().get(), UInt8(4))
    assert_true(not shared.NonZeroU64.new(0))

    var id = shared.ParagraphLayoutId.new(81)
    assert_true(Bool(id))
    assert_equal(id.value().get().get(), UInt64(81))
    assert_true(not shared.ParagraphLayoutId.new(0))

    var source = shared.ParagraphLayoutIdSource.new()
    assert_equal(source.next().get().get(), UInt64(1))
    assert_equal(source.next().get().get(), UInt64(2))
    var wrapping = shared.ParagraphLayoutIdSource(UInt64.max)
    assert_equal(wrapping.next().get().get(), UInt64.max)
    assert_equal(wrapping.next().get().get(), UInt64(1))

    var cell = shared.Cell[UInt32](7)
    assert_equal(cell.get(), UInt32(7))
    cell.set(UInt32(9))
    assert_equal(cell.get(), UInt32(9))


def assert_delta_equal(actual: shared.ShiftDelta, expected: shared.ShiftDelta) raises:
    assert_equal(actual.d_byte, expected.d_byte)
    assert_equal(actual.d_y, expected.d_y)
    assert_equal(actual.d_line, expected.d_line)


def test_shift_delta_span_and_table_variants() raises:
    var zero = shared.ShiftDelta.zero()
    assert_true(zero.is_zero())
    var delta = shared.ShiftDelta(12, -3, 2)
    assert_true(not delta.is_zero())
    var sum = delta.checked_add(shared.ShiftDelta(-5, 7, 1))
    assert_true(Bool(sum))
    assert_equal(sum.value().d_byte, Int32(7))
    assert_equal(sum.value().d_y, Int32(4))
    assert_equal(sum.value().d_line, Int32(3))
    assert_true(
        not shared.ShiftDelta(Int32(2147483647), 0, 0).checked_add(
            shared.ShiftDelta(1, 0, 0)
        )
    )

    var span = shared.ShiftSpan.new(UInt32(3), delta)
    assert_equal(span.from_index, UInt32(3))
    assert_equal(span.delta().d_byte, delta.d_byte)
    assert_equal(span.delta().d_y, delta.d_y)
    assert_equal(span.delta().d_line, delta.d_line)

    var empty = shared.ShiftTable.empty()
    assert_true(empty.is_empty())
    assert_delta_equal(empty.delta_at(UInt(3)), zero)
    var one = shared.ShiftTable.one(span)
    assert_true(not one.is_empty())
    assert_delta_equal(one.delta_at(UInt(2)), zero)
    assert_delta_equal(one.delta_at(UInt(3)), delta)
    var spans = List[shared.ShiftSpan]()
    spans.append(shared.ShiftSpan.new(UInt32(1), delta))
    spans.append(shared.ShiftSpan.new(UInt32(4), shared.ShiftDelta(8, 6, -2)))
    var many = shared.ShiftTable.many(spans^)
    assert_delta_equal(many.delta_at(UInt(0)), zero)
    assert_delta_equal(many.delta_at(UInt(2)), delta)
    assert_delta_equal(many.delta_at(UInt(4)), shared.ShiftDelta(8, 6, -2))


def test_range_box_cache_preserves_nested_lookup_type() raises:
    var cache = shared.RangeBoxCache(
        Dict[Tuple[UInt, UInt], shared.CachedBoxLine](),
        Dict[UInt, Optional[Dict[UInt64, Tuple[UInt, Bool]]]](),
        List[Tuple[Float64, Float64, Float64, Float64]](),
    )
    var lookup = Dict[UInt64, Tuple[UInt, Bool]]()
    lookup[UInt64(42)] = (UInt(5), True)
    cache.pill_lookups[UInt(3)] = Optional[
        Dict[UInt64, Tuple[UInt, Bool]]
    ](lookup^)
    assert_equal(cache.pill_lookups[UInt(3)].value()[UInt64(42)], (UInt(5), True))


def test_lazy_meta_and_keyed_cell_shapes() raises:
    var features = List[Tuple[UInt8, UInt8, UInt8, UInt8, UInt16]]()
    features.append((UInt8(1), UInt8(2), UInt8(3), UInt8(4), UInt16(5)))
    var meta = shared.LazyMeta(
        TextStyle(12.0, 400.0),
        Optional[Flow](Flow.Rtl),
        features^,
        shared.NonZeroU8.new(4).value(),
        True,
        False,
        True,
        False,
        True,
    )
    var evict_state: Optional[
        Tuple[
            Tuple[UInt64, UInt32, UInt32, UInt64, UInt32],
            UInt,
            UInt32,
            UInt16,
        ]
    ] = Optional[
        Tuple[
            Tuple[UInt64, UInt32, UInt32, UInt64, UInt32],
            UInt,
            UInt32,
            UInt16,
        ]
    ](((UInt64(10), UInt32(11), UInt32(12), UInt64(13), UInt32(14)), UInt(15), UInt32(16), UInt16(17)))
    var key = shared.Keyed(
        Optional[String]("abc"),
        Optional[UInt64](7),
        shared.Cell[Optional[UInt64]](Optional[UInt64](8)),
        9,
        Optional[DisplaySplice](),
        UInt(10),
        Optional[List[Span]](),
        True,
        11,
        Flow.Ltr,
        Optional[Flow](Flow.Rtl),
        shared.Top2Width.default(),
        shared.Top2Width.default(),
        True,
        shared.ShiftTable.empty(),
        Optional[Pointer[UInt8, MutUntrackedOrigin]](),
        UInt32(12),
        shared.Cell[UInt32](13),
        shared.Cell[Optional[Tuple[UInt, UInt]]](
            Optional[Tuple[UInt, UInt]]((UInt(14), UInt(15)))
        ),
        shared.Cell[UInt32](16),
        17,
        Optional[shared.LazyMeta](meta^),
        shared.Cell[Optional[
            Tuple[
                Tuple[UInt64, UInt32, UInt32, UInt64, UInt32],
                UInt,
                UInt32,
                UInt16,
            ]
        ]](evict_state),
        shared.Cell[Optional[Float32]](Optional[Float32](18.0)),
    )
    assert_equal(key.rev.get().value(), UInt64(8))
    assert_equal(key.cost_units.get(), UInt32(13))
    assert_equal(key.cost_shaped.get().value(), (UInt(14), UInt(15)))
    assert_equal(key.tracked_bytes.get(), UInt32(16))
    assert_equal(key.evict_state.get().value()[0][0], UInt64(10))
    assert_equal(key.evict_state.get().value()[1], UInt(15))
    assert_equal(key.recent_narrow_width.get().value(), Float32(18.0))
    assert_equal(key.lazy_meta.value().element_features[0][3], UInt8(4))
    assert_equal(key.lazy_meta.value().mono_tab_columns.get(), UInt8(4))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
