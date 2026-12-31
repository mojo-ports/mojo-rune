# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/tests.rs and shaped_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_true
from rune_text.analyze_core import AnalysisMode, LineBreakConfig, NoWrapRange
from rune_text.engine.breaker.mod import BreakParams
from rune_text.engine.family_stack import FamilyStack
from rune_text.engine.mod import EngineScratch
from rune_text.engine.shaped.mod import ShapedParagraph
from rune_text.engine.spans import SpanInput
from rune_text_fonts.collection import FontCollection
from rune_text_types.engine_types import BaseDirection, InlineBox
from rune_text_types.tt_locale import FontWeight

comptime ASSET_DIR = "upstream/src/crates/rune-text-fonts/assets/"
comptime INTER_PATH = ASSET_DIR + "Inter-Regular.ttf"
comptime INTER_SEMIBOLD_PATH = ASSET_DIR + "Inter-SemiBold.ttf"
comptime MONO_PATH = ASSET_DIR + "IBMPlexMono-Regular.ttf"


def _register_test_fonts(mut collection: FontCollection) raises:
    var inter_bytes = open(INTER_PATH, "r").read_bytes()
    _ = collection.register_fonts(inter_bytes^, None)
    var semibold_bytes = open(INTER_SEMIBOLD_PATH, "r").read_bytes()
    _ = collection.register_fonts(semibold_bytes^, None)
    var mono_bytes = open(MONO_PATH, "r").read_bytes()
    _ = collection.register_fonts(mono_bytes^, None)


def _family_stack(collection: FontCollection, family_name: String) -> FamilyStack:
    var family = collection.family_id(family_name).value()
    var stack = FamilyStack()
    stack.push(family)
    return stack^


def _set_span_range(mut span: SpanInput, start: Int, end: Int):
    var range = span.range
    range.start = start
    range.end = end
    span.range = range


def _shape(
    mut scratch: EngineScratch,
    text: String,
    default_span: SpanInput,
    overrides: List[SpanInput],
    collection: FontCollection,
) raises -> ShapedParagraph:
    var boxes = List[InlineBox]()
    var no_wrap = List[NoWrapRange]()
    return scratch.shape_paragraph(
        text,
        default_span,
        overrides,
        boxes,
        no_wrap,
        BaseDirection.Ltr,
        AnalysisMode.default(),
        LineBreakConfig.default(),
        True,
        collection,
    )


def test_engine_scratch_presizes_style_runs_and_bidi_clusters() raises:
    var collection = FontCollection()
    _register_test_fonts(collection)
    var plain = SpanInput.plain(_family_stack(collection, "Inter"), 14.0)
    var bold = plain.copy()
    bold.weight = FontWeight.new(600.0)
    _set_span_range(bold, 4, 8)
    var code = SpanInput.plain(_family_stack(collection, "IBM Plex Mono"), 12.6)
    _set_span_range(code, 8, 12)
    var overrides = List[SpanInput]()
    overrides.append(bold^)
    overrides.append(code^)
    var text = String("ReadBoldCodeNow")
    var scratch = EngineScratch.new()
    var shaped = _shape(scratch, text, plain.copy(), overrides, collection)
    assert_true(len(shaped.runs) >= 3)
    assert_equal(shaped.runs.capacity(), len(shaped.runs))
    assert_equal(shaped.run_style_indices.capacity(), len(shaped.run_style_indices))
    assert_equal(shaped.clusters.capacity(), text.byte_length())
    assert_equal(shaped.faces.capacity(), len(shaped.faces))
    assert_equal(shaped.font_metrics.capacity(), len(shaped.font_metrics))

    var bidi_text = String("a\u2066b\u2069c")
    var bidi = _shape(scratch, bidi_text, plain.copy(), List[SpanInput](), collection)
    assert_true(len(bidi.runs) >= 3)
    assert_equal(bidi.clusters.capacity(), len(bidi.clusters))


def test_engine_scratch_reuses_analysis_and_clear_releases_buffers() raises:
    var collection = FontCollection()
    _register_test_fonts(collection)
    var plain = SpanInput.plain(_family_stack(collection, "Inter"), 15.0)
    var text = String("Analysis can be reused for another shaping pass.")
    var scratch = EngineScratch.new()
    var no_wrap = List[NoWrapRange]()
    scratch.analyze_paragraph(
        text,
        no_wrap,
        BaseDirection.Ltr,
        AnalysisMode.default(),
        LineBreakConfig.default(),
    )
    var shaped = scratch.shape_analyzed_paragraph(
        text, plain.copy(), List[SpanInput](), List[InlineBox](), True, collection
    )
    assert_true(len(shaped.runs) > 0)
    assert_equal(scratch.shape_passes, UInt64(1))
    assert_true(scratch.analysis.info.capacity() > 0)
    scratch.clear_caches()
    assert_equal(scratch.analysis.info.capacity(), 0)
    assert_equal(scratch.analysis.fast_flags.capacity(), 0)
    assert_equal(scratch.analysis.levels.capacity(), 0)
    assert_equal(scratch.shaper.retained_cache_bytes(), 0)


def test_engine_scratch_rebreak_into_matches_fresh_lines() raises:
    var collection = FontCollection()
    _register_test_fonts(collection)
    var plain = SpanInput.plain(_family_stack(collection, "Inter"), 16.0)
    var text = String("The quick brown fox jumps over the lazy dog while ")
    text += "checking reusable line breaks."
    var params = BreakParams.default()
    params.max_width = Optional[Float32](180.0)
    var scratch = EngineScratch.new()
    var shaped = _shape(scratch, text, plain.copy(), List[SpanInput](), collection)
    var reused = scratch.break_paragraph(shaped^, params)

    var fresh_scratch = EngineScratch.new()
    var fresh_shaped = _shape(
        fresh_scratch, text, plain.copy(), List[SpanInput](), collection
    )
    var fresh = fresh_scratch.break_paragraph(fresh_shaped^, params)

    var shaped_again = _shape(
        scratch, text, plain.copy(), List[SpanInput](), collection
    )
    scratch.rebreak_into(reused, shaped_again^, params)
    assert_equal(len(reused.lines), len(fresh.lines))
    assert_equal(reused.width.to_bits(), fresh.width.to_bits())
    assert_equal(reused.full_width.to_bits(), fresh.full_width.to_bits())
    assert_equal(reused.height.to_bits(), fresh.height.to_bits())
    assert_equal(len(reused.items), len(fresh.items))
    assert_equal(len(reused.glyph_slices), len(fresh.glyph_slices))
    for i in range(len(reused.lines)):
        ref actual = reused.lines[i]
        ref expected = fresh.lines[i]
        assert_equal(actual.item_start, expected.item_start)
        assert_equal(actual.item_len, expected.item_len)
        assert_equal(actual.flags, expected.flags)
        assert_equal(actual.top.to_bits(), expected.top.to_bits())
        assert_equal(actual.baseline.to_bits(), expected.baseline.to_bits())
        assert_equal(actual.bottom.to_bits(), expected.bottom.to_bits())
        assert_equal(actual.advance.to_bits(), expected.advance.to_bits())
        assert_equal(actual.byte_start, expected.byte_start)
        assert_equal(actual.byte_end, expected.byte_end)
    for i in range(len(reused.items)):
        ref actual = reused.items[i]
        ref expected = fresh.items[i]
        assert_equal(actual.x.to_bits(), expected.x.to_bits())
        assert_equal(actual.advance.to_bits(), expected.advance.to_bits())
        assert_equal(actual.index, expected.index)
        assert_equal(actual.kind_and_meta, expected.kind_and_meta)
    for i in range(len(reused.glyph_slices)):
        assert_equal(reused.glyph_slices[i].run_index, fresh.glyph_slices[i].run_index)
        assert_equal(
            reused.glyph_slices[i].cluster_start,
            fresh.glyph_slices[i].cluster_start,
        )
        assert_equal(
            reused.glyph_slices[i].cluster_end,
            fresh.glyph_slices[i].cluster_end,
        )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
