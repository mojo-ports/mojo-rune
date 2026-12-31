# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaped_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_true
from rune_text.analyze_core import CharInfo
from rune_text.bidi_unicode import EmojiSegmentationCategory, Whitespace as CharWhitespace
from rune_text.engine.shaped.mod import (
    L1Class,
    L1_ENTRY_X9_BIT,
    LogicalItem,
    ShapedCluster,
    ShapedFace,
    ShapedParagraph,
    ShapedParagraphBuilder,
    ShapedRare,
    ShapedRun,
    RUN_FLAG_HAS_MARK_POS,
    RUN_FLAG_HAS_MULTI_SPAN,
    RUN_FLAG_IS_CJK,
    RUN_FLAG_IS_EMOJI,
)
from rune_text.engine.unicode import Whitespace
from rune_text.engine.spans import SPAN_FLAG_OVERFLOW_WRAP
from rune_text.engine.spans import (
    SpanInput,
    SpanRange,
    SpanStyleMetrics,
    SpanScratch,
    flatten_spans,
)
from rune_text.engine.family_stack import FamilyStack
from rune_text.engine.shaper.mod import AsciiFontHint
from rune_text.engine.shaper.span_metrics import finalize_span_metrics
from rune_text_fonts.collection import FamilyId, FontCollection
from rune_text_fonts.fonts_blob import BlobIds, FontBlob
from rune_text_types.engine_types import (
    AlignmentBaseline,
    BaselineShift,
    BidiLevel,
    FontMetrics,
    InlineBox,
    VerticalAlign,
)
from rune_text_types.tt_locale import FontStyle, FontWeight, Synthesis
from rune_unicode.script import Script as UnicodeScript


def _cluster(
    byte_len: UInt16, glyph_len: UInt8, ws: Whitespace
) -> ShapedCluster:
    return ShapedCluster.new(
        0, byte_len, 1.5, 77, glyph_len, False, ws, True, True, False, True
    )


def test_shaped_cluster_packs_flags_and_round_trips_values() raises:
    var cluster = _cluster(12, 3, Whitespace.Tab)
    assert_equal(cluster.byte_start, 0)
    assert_equal(cluster.byte_len, 12)
    assert_equal(cluster.glyph_len(), 3)
    assert_true(cluster.whitespace() == Whitespace.Tab)
    assert_true(cluster.is_soft_wrap_before())
    assert_true(cluster.is_word_boundary())
    assert_true(cluster.is_grapheme_start())
    assert_true(not cluster.is_inline_glyph())


def test_paragraph_resolves_overflow_tables_and_l1_classes() raises:
    var para = ShapedParagraph(70000, BidiLevel(1), False)
    para.clusters.append(_cluster(0xFFFF, 0xFF, Whitespace.OtherSpaceSeparator))
    para.l1_resettable_clusters.append(L1_ENTRY_X9_BIT)
    var rare = ShapedRare()
    rare.large_cluster_byte_lens.append((UInt32(0), UInt32(70000)))
    rare.large_cluster_glyph_lens.append((UInt32(0), UInt32(300)))
    rare.logical_items.append(LogicalItem.TextRun(9))
    para.rare = Optional[ShapedRare](rare^)
    assert_equal(para.cluster_byte_len(0), 70000)
    assert_equal(para.cluster_glyph_len(0), 300)
    assert_true(para.l1_class(0) == L1Class.X9Transparent)
    assert_equal(para.logical_item_count(), 1)
    match para.logical_item(0):
        case LogicalItem.TextRun(idx):
            assert_equal(idx, 9)
        case _:
            assert_true(False, "expected TextRun")


def test_builder_backfills_prior_run_styles_before_current_cluster() raises:
    var builder = ShapedParagraphBuilder(6, BidiLevel(0), False)
    builder.runs.append(
        ShapedRun(
            0,
            3,
            0,
            2,
            0,
            0,
            0,
            0,
            12.0,
            0.0,
            0.0,
            0,
            0,
            0,
            BidiLevel(0),
            False,
            0,
        )
    )
    builder.run_style_indices.append(4)
    var run_multi_span = False
    builder.push_cluster_style(True, 3, 9, 11, run_multi_span)
    assert_true(run_multi_span)
    assert_true(builder.has_multi_span_cluster)
    assert_equal(len(builder.cluster_style_indices), 4)
    assert_equal(builder.cluster_style_indices[0], 4)
    assert_equal(builder.cluster_style_indices[1], 4)
    assert_equal(builder.cluster_style_indices[2], 9)
    assert_equal(builder.cluster_style_indices[3], 11)


def test_builder_interns_faces_and_metrics_and_packs_coordinates() raises:
    var builder = ShapedParagraphBuilder(0, BidiLevel(0), True)
    var ids = BlobIds()
    var face0 = ShapedFace(
        FontBlob.from_raw_parts(List[UInt8](), 17, ids), 2, Synthesis(), None
    )
    var face1 = ShapedFace(
        FontBlob.from_raw_parts(List[UInt8](), 17, ids), 2, Synthesis(), None
    )
    assert_equal(builder.intern_face(face0^), 0)
    assert_equal(builder.intern_face(face1^), 0)
    var metrics = FontMetrics.fallback(12.0)
    assert_equal(builder.intern_metrics(metrics), 0)
    assert_equal(builder.intern_metrics(metrics), 0)
    var coords: List[Int16] = [-1024, 512]
    var packed = builder.push_coords(0, coords)
    assert_equal(packed[0], 0)
    assert_equal(packed[1], 2)
    assert_equal(builder.normalized_coords[0], -1024)
    assert_equal(builder.normalized_coords[1], 512)


def test_builder_snaps_and_interleaves_inline_boxes_in_stable_byte_order() raises:
    var builder = ShapedParagraphBuilder(4, BidiLevel(0), False)
    builder.clusters.append(
        ShapedCluster.new(
            0, 2, 1.0, 0, 1, True, Whitespace.None_, False, False, False, True
        )
    )
    builder.clusters.append(
        ShapedCluster.new(
            2, 2, 1.0, 0, 1, True, Whitespace.None_, False, False, False, False
        )
    )
    builder.runs.append(
        ShapedRun(
            2,
            4,
            1,
            2,
            0,
            0,
            0,
            0,
            12.0,
            1.0,
            0.0,
            0,
            0,
            0,
            BidiLevel(1),
            False,
            0,
        )
    )
    var boxes: List[InlineBox] = [
        InlineBox.new(1, 3, 4.0, 6.0),
        InlineBox.new(2, 0, 4.0, 6.0),
        InlineBox.new(3, 4, 4.0, 6.0),
    ]
    var para = builder.finish(boxes)
    assert_equal(len(para.inline_boxes), 3)
    assert_equal(para.inline_boxes[0].inline_box.id, 1)
    assert_equal(para.inline_boxes[0].inline_box.index, 0)
    assert_equal(para.inline_boxes[1].inline_box.id, 2)
    assert_equal(para.inline_boxes[1].inline_box.index, 0)
    assert_equal(para.inline_boxes[2].inline_box.index, 4)
    assert_equal(para.logical_item_count(), 4)
    match para.logical_item(0):
        case LogicalItem.InlineBox(idx):
            assert_equal(idx, 0)
        case _:
            assert_true(False, "expected first inline box")
    match para.logical_item(1):
        case LogicalItem.InlineBox(idx):
            assert_equal(idx, 1)
        case _:
            assert_true(False, "expected second inline box")
    match para.logical_item(2):
        case LogicalItem.TextRun(idx):
            assert_equal(idx, 0)
        case _:
            assert_true(False, "expected text run")
    match para.logical_item(3):
        case LogicalItem.InlineBox(idx):
            assert_equal(idx, 2)
        case _:
            assert_true(False, "expected trailing inline box")


def test_finish_with_graphemes_snaps_boxes_and_preserves_equal_offset_order() raises:
    var text = "A\u0301B"
    var infos: List[CharInfo] = [
        CharInfo(
            UnicodeScript.Latin,
            CharWhitespace.None_,
            EmojiSegmentationCategory.Other,
            UInt16(1),
        ),
        CharInfo(
            UnicodeScript.Inherited,
            CharWhitespace.None_,
            EmojiSegmentationCategory.Other,
            UInt16(0),
        ),
        CharInfo(
            UnicodeScript.Latin,
            CharWhitespace.None_,
            EmojiSegmentationCategory.Other,
            UInt16(1),
        ),
    ]
    var builder = ShapedParagraphBuilder(
        UInt32(text.byte_length()), BidiLevel(0), False
    )
    builder.runs.append(
        ShapedRun(
            0, 3, 0, 1, 0, 0, 0, 0, 12.0, 3.0, 0.0, 0, 0, 0, BidiLevel(0), False, 0
        )
    )
    builder.runs.append(
        ShapedRun(
            3, 4, 1, 2, 0, 0, 0, 0, 12.0, 1.0, 0.0, 0, 0, 0, BidiLevel(0), False, 0
        )
    )
    var boxes: List[InlineBox] = [
        InlineBox.new(11, 2, 4.0, 5.0),
        InlineBox.new(12, 1, 6.0, 7.0),
        InlineBox.new(13, 3, 8.0, 9.0),
        InlineBox.new(14, -2, 2.0, 3.0),
        InlineBox.new(15, 99, 3.0, 4.0),
    ]
    var para = builder.finish_with_graphemes(text, infos, boxes)
    assert_equal(len(para.inline_boxes), 5)
    assert_equal(para.inline_boxes[0].inline_box.id, 11)
    assert_equal(para.inline_boxes[0].inline_box.index, 0)
    assert_equal(para.inline_boxes[1].inline_box.id, 12)
    assert_equal(para.inline_boxes[1].inline_box.index, 0)
    assert_equal(para.inline_boxes[2].inline_box.id, 14)
    assert_equal(para.inline_boxes[2].inline_box.index, 0)
    assert_equal(para.inline_boxes[3].inline_box.id, 13)
    assert_equal(para.inline_boxes[3].inline_box.index, 3)
    assert_equal(para.inline_boxes[4].inline_box.id, 15)
    assert_equal(para.inline_boxes[4].inline_box.index, 4)
    assert_equal(para.logical_item_count(), 7)
    match para.logical_item(0):
        case LogicalItem.InlineBox(idx):
            assert_equal(idx, 0)
        case _:
            assert_true(False, "expected first grapheme box")
    match para.logical_item(1):
        case LogicalItem.InlineBox(idx):
            assert_equal(idx, 1)
        case _:
            assert_true(False, "expected second grapheme box")
    match para.logical_item(2):
        case LogicalItem.InlineBox(idx):
            assert_equal(idx, 2)
        case _:
            assert_true(False, "expected clamped grapheme box")
    match para.logical_item(3):
        case LogicalItem.TextRun(idx):
            assert_equal(idx, 0)
        case _:
            assert_true(False, "expected first run")
    match para.logical_item(4):
        case LogicalItem.InlineBox(idx):
            assert_equal(idx, 3)
        case _:
            assert_true(False, "expected second run's leading box")


def test_inline_box_baseline_alignment_quantizes_only_when_requested() raises:
    var box = InlineBox.new(21, 0, 3.0, 8.0)
    box.vertical_align = VerticalAlign(
        AlignmentBaseline.TextTop, BaselineShift.Length(1.5)
    )
    var boxes: List[InlineBox] = [box]
    var quantized = ShapedParagraphBuilder(0, BidiLevel(0), True)
    quantized.span_metrics.append(SpanStyleMetrics(10.0, 2.0, 0.0, 0.0, 0.25, 0.0, 0.0))
    var quantized_para = quantized.finish(boxes)
    assert_equal(quantized_para.inline_boxes[0].ascent, Float32(8.0))
    assert_equal(quantized_para.inline_boxes[0].descent, Float32(0.0))
    assert_equal(quantized_para.inline_boxes[0].baseline_offset, Float32(4.0))

    var unquantized = ShapedParagraphBuilder(0, BidiLevel(0), False)
    unquantized.span_metrics.append(
        SpanStyleMetrics(10.0, 2.0, 0.0, 0.0, 0.25, 0.0, 0.0)
    )
    var unquantized_para = unquantized.finish(boxes)
    assert_equal(unquantized_para.inline_boxes[0].baseline_offset, Float32(3.75))


def test_run_flags_and_direction_accessors() raises:
    var run = ShapedRun(
        1,
        8,
        2,
        4,
        0,
        3,
        0,
        9,
        14.0,
        20.0,
        0.0,
        0,
        0,
        0,
        BidiLevel(1),
        False,
        RUN_FLAG_HAS_MULTI_SPAN
        | RUN_FLAG_IS_EMOJI
        | RUN_FLAG_IS_CJK
        | RUN_FLAG_HAS_MARK_POS,
    )
    assert_equal(run.byte_range()[0], 1)
    assert_equal(run.byte_range()[1], 8)
    assert_equal(run.cluster_range()[0], 2)
    assert_equal(run.cluster_range()[1], 4)
    assert_true(run.is_rtl())
    assert_true(run.has_multi_span())
    assert_true(run.is_emoji())
    assert_true(run.is_cjk())
    assert_true(run.has_mark_pos())


def test_run_coords_support_inline_and_overflow_tables() raises:
    var builder = ShapedParagraphBuilder(0, BidiLevel(0), False)
    var short_coords: List[Int16] = [-10, 12]
    var short = builder.push_coords(0, short_coords)
    assert_equal(short[0], 0)
    assert_equal(short[1], 2)

    var long_coords = List[Int16]()
    for i in range(65536):
        long_coords.append(Int16(i % 101))
    var long = builder.push_coords(1, long_coords)
    assert_equal(long[0], 0xFFFF)
    assert_equal(long[1], 0)
    builder.runs.append(
        ShapedRun(
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            12.0,
            0.0,
            0.0,
            0,
            short[0],
            short[1],
            BidiLevel(0),
            False,
            0,
        )
    )
    builder.runs.append(
        ShapedRun(
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            12.0,
            0.0,
            0.0,
            0,
            long[0],
            long[1],
            BidiLevel(0),
            False,
            0,
        )
    )
    var no_boxes = List[InlineBox]()
    var para = builder.finish(no_boxes)
    var short_result = para.run_coords(0)
    assert_equal(len(short_result), 2)
    assert_equal(short_result[0], -10)
    assert_equal(short_result[1], 12)
    var long_result = para.run_coords(1)
    assert_equal(len(long_result), 65536)
    assert_equal(long_result[0], 0)
    assert_equal(long_result[65535], Int16(65535 % 101))


def test_span_flag_defaults_and_overrides() raises:
    var para = ShapedParagraph()
    assert_true(para.span_text_wrap(0))
    assert_true(not para.span_overflow_wrap(0))
    assert_true(para.span_preserve_ws(0))
    para.span_flags.append(SPAN_FLAG_OVERFLOW_WRAP)
    assert_true(not para.span_text_wrap(0))
    assert_true(para.span_overflow_wrap(0))
    assert_true(not para.span_preserve_ws(0))


def test_rare_heap_bytes_tracks_capacity_and_clear_keeps_it() raises:
    var rare = ShapedRare()
    rare.ligature_advances.append((UInt32(0), Float32(2.0)))
    rare.logical_items.append(LogicalItem.TextRun(1))
    var before = rare.heap_bytes()
    assert_true(before > 0)
    rare.clear()
    assert_true(rare.is_empty())
    assert_equal(rare.heap_bytes(), before)


def test_flatten_spans_keeps_single_style_sentinel_when_no_override_is_live() raises:
    var default = SpanInput.plain(FamilyStack(), 14.0)
    default.span_id = 17
    var scratch = SpanScratch()
    var no_overrides = List[SpanInput]()
    var flattened = flatten_spans(
        "plain text", default.copy(), no_overrides, scratch
    )
    assert_equal(len(flattened.styles), 1)
    assert_equal(len(flattened.runs), 1)
    assert_equal(flattened.runs[0].byte_start, 0)
    assert_equal(flattened.runs[0].byte_end, 10)
    assert_equal(flattened.runs[0].span_id, 17)
    assert_equal(len(flattened.char_style_indices), 0)
    assert_equal(flattened.char_style_index(4), 0)


def test_flatten_spans_resolves_overlaps_with_last_writer_wins() raises:
    var default = SpanInput.plain(FamilyStack(), 14.0)
    var first = SpanInput.plain(FamilyStack(), 15.0)
    first.range = SpanRange(1, 6)
    first.span_id = 31
    var second = SpanInput.plain(FamilyStack(), 16.0)
    second.range = SpanRange(3, 8)
    second.span_id = 32
    var overrides = List[SpanInput]()
    overrides.append(first^)
    overrides.append(second^)
    var scratch = SpanScratch()
    var flattened = flatten_spans("abcdefgh", default, overrides, scratch)
    assert_equal(len(flattened.styles), 3)
    assert_equal(len(flattened.runs), 3)
    assert_equal(flattened.char_style_index(0), 0)
    assert_equal(flattened.char_style_index(1), 1)
    assert_equal(flattened.char_style_index(2), 1)
    assert_equal(flattened.char_style_index(3), 2)
    assert_equal(flattened.char_style_index(7), 2)
    assert_equal(flattened.runs[1].span_id, 31)
    assert_equal(flattened.runs[2].span_id, 32)
    assert_true(flattened.has_multiple_styles)


def test_flatten_spans_snaps_utf8_ranges_and_reports_character_offsets() raises:
    var default = SpanInput.plain(FamilyStack(), 14.0)
    var override = SpanInput.plain(FamilyStack(), 18.0)
    override.range = SpanRange(2, 7)
    override.span_id = 41
    var overrides = List[SpanInput]()
    overrides.append(override^)
    var scratch = SpanScratch()
    var flattened = flatten_spans("aé日本", default, overrides, scratch)
    assert_equal(flattened.runs[0].byte_start, 0)
    assert_equal(flattened.runs[0].byte_end, 1)
    assert_equal(flattened.runs[0].char_start, 0)
    assert_equal(flattened.runs[0].char_end, 1)
    assert_equal(flattened.runs[1].byte_start, 1)
    assert_equal(flattened.runs[1].byte_end, 6)
    assert_equal(flattened.runs[1].char_start, 1)
    assert_equal(flattened.runs[1].char_end, 3)
    assert_equal(flattened.runs[2].byte_start, 6)
    assert_equal(flattened.runs[2].byte_end, 9)
    assert_equal(flattened.runs[2].char_start, 3)
    assert_equal(flattened.runs[2].char_end, 4)


def test_finalize_span_metrics_uses_fallback_and_preserves_style_flags() raises:
    var default = SpanInput.plain(FamilyStack(), 12.0)
    default.span_id = 3
    var override = SpanInput.plain(FamilyStack(), 16.0)
    override.range = SpanRange(0, 1)
    override.span_id = 7
    override.text_wrap = False
    override.overflow_wrap = True
    override.preserve_whitespace = False
    override.vertical_align = VerticalAlign.length(2.0)
    var overrides = List[SpanInput]()
    overrides.append(override^)
    var scratch = SpanScratch()
    var flattened = flatten_spans("ab", default, overrides, scratch)
    var builder = ShapedParagraphBuilder(UInt32(2), BidiLevel.default(), True)
    finalize_span_metrics(flattened, FontCollection(), builder, True)
    assert_equal(len(builder.span_metrics), 2)
    assert_equal(builder.span_metrics[0].ascent, Float32(10.0))
    assert_equal(builder.span_metrics[0].descent, Float32(2.0))
    assert_equal(builder.span_metrics[1].baseline_offset, Float32(2.0))
    assert_equal(builder.span_flags[0], UInt8(5))
    assert_equal(builder.span_flags[1], UInt8(2))
    assert_equal(len(builder.style_span_ids), 2)
    assert_equal(builder.style_span_ids[0], UInt32(3))
    assert_equal(builder.style_span_ids[1], UInt32(7))


def test_family_stack_eq_and_same_font_query_as_parity() raises:
    var ids = List[FamilyId]()
    for i in range(1, 10):
        ids.append(FamilyId(UInt32(i)))
    var inline_ids = List[FamilyId]()
    inline_ids.append(ids[0])
    inline_ids.append(ids[1])
    var inline = FamilyStack.from_slice(inline_ids)
    var heap = FamilyStack.from_slice(ids)
    heap.set_explicit_len(4)
    var shared = heap.into_shared()
    var same_shared = shared.copy()
    var different_explicit = shared.copy()
    different_explicit.set_explicit_len(2)
    var different_items = shared.copy()
    different_items.items[8] = FamilyId(99)
    var empty = FamilyStack()
    var empty_copy = empty.copy()
    assert_true(shared.equals(same_shared))
    assert_true(heap.equals(shared))
    assert_true(not shared.equals(different_explicit))
    assert_true(not shared.equals(different_items))
    assert_true(inline.equals(inline.copy()))
    assert_true(empty.equals(empty_copy))

    var base = SpanInput.plain(shared.copy(), 14.0)
    var same_query = base.copy()
    same_query.span_id = 42
    same_query.font_size = 18.0
    same_query.letter_spacing = 0.25
    assert_true(base.same_font_query_as(same_query))
    var diff_weight = base.copy()
    diff_weight.weight = FontWeight.new(600.0)
    assert_true(not base.same_font_query_as(diff_weight))
    var diff_style = base.copy()
    diff_style.font_style = FontStyle.Italic()
    assert_true(not base.same_font_query_as(diff_style))
    var diff_families = base.copy()
    diff_families.families.set_explicit_len(2)
    assert_true(not base.same_font_query_as(diff_families))


def test_ascii_font_hint_compares_face_identity() raises:
    var first = AsciiFontHint(71, 2)
    var same = AsciiFontHint(71, 2)
    var other_blob = AsciiFontHint(72, 2)
    var other_index = AsciiFontHint(71, 3)
    assert_true(first == same)
    assert_true(first != other_blob)
    assert_true(first != other_index)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
