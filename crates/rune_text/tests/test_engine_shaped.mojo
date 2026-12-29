# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaped_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_true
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
)
from rune_text.engine.unicode import Whitespace
from rune_text_fonts.fonts_blob import BlobIds, FontBlob
from rune_text_types.engine_types import BidiLevel, FontMetrics, InlineBox
from rune_text_types.tt_locale import Synthesis


def _cluster(byte_len: UInt16, glyph_len: UInt8, ws: Whitespace) -> ShapedCluster:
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
        ShapedRun(0, 3, 0, 2, 0, 0, 0, 0, 12.0, 0.0, 0.0, 0, 0, 0, BidiLevel(0), False, 0)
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
    var face0 = ShapedFace(FontBlob.from_raw_parts(List[UInt8](), 17, ids), 2, Synthesis(), None)
    var face1 = ShapedFace(FontBlob.from_raw_parts(List[UInt8](), 17, ids), 2, Synthesis(), None)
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
        ShapedCluster.new(0, 2, 1.0, 0, 1, True, Whitespace.None_, False, False, False, True)
    )
    builder.clusters.append(
        ShapedCluster.new(2, 2, 1.0, 0, 1, True, Whitespace.None_, False, False, False, False)
    )
    builder.runs.append(
        ShapedRun(2, 4, 1, 2, 0, 0, 0, 0, 12.0, 1.0, 0.0, 0, 0, 0, BidiLevel(1), False, 0)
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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
