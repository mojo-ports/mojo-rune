# Ported from Rune's EngineScratch-backed paragraph reuse behavior.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_text.analyze_core import AnalysisMode, LineBreakConfig, NoWrapRange
from rune_text.engine.mod import EngineScratch
from rune_text.engine.family_stack import FamilyStack
from rune_text.engine.shaped.mod import ShapedParagraph
from rune_text.engine.spans import SpanInput
from rune_text_fonts.collection import FontCollection
from rune_text_types.engine_types import BaseDirection, InlineBox

comptime ASSET_DIR = "upstream/src/crates/rune-text-fonts/assets/"
comptime INTER_PATH = ASSET_DIR + "Inter-Regular.ttf"


def _register_inter(mut collection: FontCollection) raises:
    var inter_bytes = open(INTER_PATH, "r").read_bytes()
    _ = collection.register_fonts(inter_bytes^, None)


def _inter_span(
    collection: FontCollection,
    start: Int,
    end: Int,
    span_id: UInt32 = 0,
) -> SpanInput:
    var family = collection.family_id("Inter").value()
    var stack = FamilyStack()
    stack.push(family)
    var span = SpanInput.plain(stack^, 14.0)
    span.span_id = span_id
    var range = span.range
    range.start = start
    range.end = end
    span.range = range
    return span^


def _shape_reusing(
    mut scratch: EngineScratch,
    var recycled: ShapedParagraph,
    text: String,
    default_span: SpanInput,
    overrides: List[SpanInput],
    boxes: List[InlineBox],
    collection: FontCollection,
) raises -> ShapedParagraph:
    return scratch.shape_paragraph_reusing(
        recycled^,
        text,
        default_span,
        overrides,
        boxes,
        List[NoWrapRange](),
        BaseDirection.Ltr,
        AnalysisMode.default(),
        LineBreakConfig.default(),
        True,
        collection,
    )


def test_engine_scratch_recycles_owned_shaped_paragraph_lists() raises:
    var collection = FontCollection()
    _register_inter(collection)
    var default_span = _inter_span(collection, 0, 100)
    var first_text = String("alpha alpha alpha alpha alpha alpha")
    var first_overrides = List[SpanInput]()
    first_overrides.append(_inter_span(collection, 6, 11, 10))
    first_overrides.append(_inter_span(collection, 18, 23, 20))
    var first_boxes = List[InlineBox]()
    first_boxes.append(InlineBox.new(1, 5, 8.0, 10.0))
    first_boxes.append(InlineBox.new(2, 25, 6.0, 9.0))

    var scratch = EngineScratch.new()
    var paragraph = scratch.shape_paragraph(
        first_text,
        default_span.copy(),
        first_overrides,
        first_boxes,
        List[NoWrapRange](),
        BaseDirection.Ltr,
        AnalysisMode.default(),
        LineBreakConfig.default(),
        True,
        collection,
    )
    assert_true(paragraph.rare)
    assert_equal(len(paragraph.runs), 1)
    assert_true(paragraph.runs[0].has_multi_span())
    assert_equal(
        len(paragraph.rare.value().cluster_style_indices), len(paragraph.clusters)
    )
    var runs_capacity = paragraph.runs.capacity()
    var run_styles_capacity = paragraph.run_style_indices.capacity()
    var clusters_capacity = paragraph.clusters.capacity()
    var glyphs_capacity = paragraph.glyphs.capacity()
    var faces_capacity = paragraph.faces.capacity()
    var metrics_capacity = paragraph.font_metrics.capacity()
    var coords_capacity = paragraph.normalized_coords.capacity()
    var span_metrics_capacity = paragraph.span_metrics.capacity()
    var span_flags_capacity = paragraph.span_flags.capacity()
    var style_ids_capacity = paragraph.style_span_ids.capacity()
    var inline_boxes_capacity = paragraph.inline_boxes.capacity()
    var cluster_styles_capacity = paragraph.rare.value().cluster_style_indices.capacity()
    var logical_items_capacity = paragraph.rare.value().logical_items.capacity()
    assert_true(style_ids_capacity > 0)
    assert_true(cluster_styles_capacity > 0)
    assert_true(inline_boxes_capacity > 0)
    assert_true(logical_items_capacity > 0)

    # A returned paragraph is owned by the caller. Giving it back lets shaping clear and
    # reuse its storage without retaining aliases or sharing mutable lists.
    paragraph.has_notdef = True
    var second_text = String("tiny reuse")
    var second_overrides = List[SpanInput]()
    second_overrides.append(_inter_span(collection, 2, 6, 40))
    var second_boxes = List[InlineBox]()
    second_boxes.append(InlineBox.new(3, 1, 4.0, 7.0))
    var reused = _shape_reusing(
        scratch,
        paragraph^,
        second_text,
        default_span.copy(),
        second_overrides,
        second_boxes,
        collection,
    )

    assert_false(reused.has_notdef)
    assert_equal(len(reused.runs), 1)
    assert_true(reused.runs[0].has_multi_span())
    assert_true(len(reused.inline_boxes) > 0)
    assert_equal(reused.logical_item_count(), 2)
    assert_equal(reused.runs.capacity(), runs_capacity)
    assert_equal(reused.run_style_indices.capacity(), run_styles_capacity)
    assert_equal(reused.clusters.capacity(), clusters_capacity)
    assert_equal(reused.glyphs.capacity(), glyphs_capacity)
    assert_equal(reused.faces.capacity(), faces_capacity)
    assert_equal(reused.font_metrics.capacity(), metrics_capacity)
    assert_equal(reused.normalized_coords.capacity(), coords_capacity)
    assert_equal(reused.span_metrics.capacity(), span_metrics_capacity)
    assert_equal(reused.span_flags.capacity(), span_flags_capacity)
    assert_equal(reused.style_span_ids.capacity(), style_ids_capacity)
    assert_equal(reused.inline_boxes.capacity(), inline_boxes_capacity)
    assert_true(reused.rare)
    assert_equal(
        reused.rare.value().cluster_style_indices.capacity(), cluster_styles_capacity
    )
    assert_equal(
        len(reused.rare.value().cluster_style_indices), len(reused.clusters)
    )
    assert_equal(reused.rare.value().logical_items.capacity(), logical_items_capacity)
    assert_equal(len(reused.rare.value().logical_items), 2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
