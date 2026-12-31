# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/tests.rs and shaped_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_text.analyze_core import AnalysisMode, LineBreakConfig, NoWrapRange
from rune_text.engine.breaker.mod import BreakParams
from rune_text.engine.family_stack import FamilyStack
from rune_text.engine.mod import EngineScratch, count_level_transitions
from rune_text.engine.shaped.mod import RUN_FLAG_HAS_MULTI_SPAN, ShapedParagraph
from rune_text.engine.spans import SpanInput
from rune_text_fonts.collection import FontCollection
from rune_text_types.engine_types import BidiLevel, BaseDirection, InlineBox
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


def _copy_spans(ref source: List[SpanInput]) -> List[SpanInput]:
    var out = List[SpanInput]()
    for i in range(len(source)):
        out.append(source[i].copy())
    return out^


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


def test_fresh_multi_style_shape_presizes_runs_faces_and_metrics() raises:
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
    assert_equal(shaped.clusters.capacity(), len(shaped.clusters))
    assert_equal(shaped.faces.capacity(), len(shaped.faces))
    assert_equal(shaped.font_metrics.capacity(), len(shaped.font_metrics))

    var link_text = String("Read the highlighted guide section carefully today")
    var link = plain.copy()
    link.span_id = 7
    _set_span_range(link, 9, 26)
    var link_overrides = List[SpanInput]()
    link_overrides.append(link^)
    var linked = _shape(
        scratch,
        link_text,
        plain.copy(),
        link_overrides,
        collection,
    )
    assert_equal(len(linked.runs), 1)
    assert_true(linked.runs[0].has_multi_span())
    assert_true(Bool(linked.rare))
    assert_equal(
        len(linked.rare.value().cluster_style_indices), len(linked.clusters)
    )
    assert_equal(
        linked.rare.value().cluster_style_indices.capacity(),
        link_text.byte_length(),
    )
    for i in range(len(linked.clusters)):
        var expected_style = UInt32(0)
        if i >= 9 and i < 26:
            expected_style = UInt32(1)
        assert_equal(linked.cluster_style_index(0, i), expected_style)

def test_actual_harf_notdef_and_clear_state() raises:
    var empty = ShapedParagraph.empty()
    assert_false(empty.has_notdef)
    var collection = FontCollection()
    _register_test_fonts(collection)
    var plain = SpanInput.plain(_family_stack(collection, "Inter"), 14.0)
    var scratch = EngineScratch.new()
    var mapped = _shape(scratch, "The quick brown fox.", plain.copy(), List[SpanInput](), collection)
    assert_false(mapped.has_notdef)
    var missing = _shape(scratch, "\u6f22\u5b57", plain.copy(), List[SpanInput](), collection)
    assert_true(missing.has_notdef)
    missing.clear()
    assert_false(missing.has_notdef)


def test_nnbsp_and_isolate_l1_events_match_reference_shape() raises:
    var collection = FontCollection()
    _register_test_fonts(collection)
    var plain = SpanInput.plain(_family_stack(collection, "Inter"), 14.0)
    var fast = EngineScratch.new()
    var reference = EngineScratch.new()
    reference.shaper.ascii_fast_path = False
    var warm = _shape(fast, "Warm ASCII shaping table.", plain.copy(), List[SpanInput](), collection)
    assert_true(len(warm.runs) > 0)
    var nested = String(
        "Paragraph \u20661.0\u2069 and \u200b\u202f\u2066outer \u2066inner\u2069 end\u2069\u202f\u200b."
    )
    for no_wrap in [False, True]:
        var mode = AnalysisMode.default()
        mode.no_wrap = no_wrap
        var got = fast.shape_paragraph(
            nested,
            plain.copy(),
            List[SpanInput](),
            List[InlineBox](),
            List[NoWrapRange](),
            BaseDirection.Ltr,
            mode,
            LineBreakConfig.default(),
            True,
            collection,
        )
        var expected = reference.shape_paragraph(
            nested,
            plain.copy(),
            List[SpanInput](),
            List[InlineBox](),
            List[NoWrapRange](),
            BaseDirection.Ltr,
            mode,
            LineBreakConfig.default(),
            True,
            collection,
        )
        assert_equal(fast.analysis.l1_count, UInt32(8))
        assert_equal(fast.analysis.isolate_count, UInt32(6))
        assert_equal(len(got.l1_resettable_clusters), 8)
        assert_equal(got.l1_resettable_clusters.capacity(), 8)
        assert_equal(len(got.isolate_events), 6)
        assert_equal(got.isolate_events.capacity(), 6)
        assert_equal(got.l1_resettable_clusters, expected.l1_resettable_clusters)
        assert_equal(got.isolate_events, expected.isolate_events)
        assert_equal(got.has_notdef, expected.has_notdef)


def test_multispan_shape_setup_breaks_like_single_span_reference() raises:
    var collection = FontCollection()
    _register_test_fonts(collection)
    var inter = _family_stack(collection, "Inter")
    var mono = _family_stack(collection, "IBM Plex Mono")
    var plain = SpanInput.plain(inter.copy(), 14.0)
    var link = plain.copy()
    link.span_id = 7
    _set_span_range(link, 9, 22)
    var code = SpanInput.plain(mono.copy(), 12.6)
    code.text_wrap = False
    _set_span_range(code, 28, 40)
    var bold = plain.copy()
    bold.weight = FontWeight.new(600.0)
    bold.overflow_wrap = True
    var text = String(
        "Read the linked phrase then nowrap_token and superlongoverflowword\nnext line"
    )
    _set_span_range(bold, 45, text.byte_length())
    var overrides = List[SpanInput]()
    overrides.append(link^)
    overrides.append(code^)
    overrides.append(bold^)
    var scratch = EngineScratch.new()
    var shaped = _shape(scratch, text, plain.copy(), _copy_spans(overrides), collection)
    assert_true(len(shaped.runs) >= 3)
    assert_true(len(shaped.style_span_ids) >= 3)
    var has_multi = False
    var has_single = False
    for i in range(len(shaped.runs)):
        if shaped.runs[i].has_multi_span():
            has_multi = True
        else:
            has_single = True
    assert_true(has_multi and has_single)
    assert_true(Bool(shaped.rare))
    assert_equal(
        len(shaped.rare.value().cluster_style_indices), len(shaped.clusters)
    )
    assert_equal(
        shaped.rare.value().cluster_style_indices.capacity(), len(shaped.clusters)
    )

    for max_width in [Float32(48), Float32(110), Float32(220)]:
        var params = BreakParams.default()
        params.max_width = Optional[Float32](max_width)
        var got_shaped = _shape(scratch, text, plain.copy(), _copy_spans(overrides), collection)
        var slow = _shape(scratch, text, plain.copy(), _copy_spans(overrides), collection)
        for i in range(len(slow.runs)):
            slow.runs[i].flags = slow.runs[i].flags | RUN_FLAG_HAS_MULTI_SPAN
        var got = scratch.break_paragraph(got_shaped^, params)
        var expected = scratch.break_paragraph(slow^, params)
        assert_equal(len(got.lines), len(expected.lines))
        assert_equal(len(got.items), len(expected.items))
        assert_equal(len(got.glyph_slices), len(expected.glyph_slices))
        for i in range(len(got.lines)):
            assert_equal(got.lines[i].item_start, expected.lines[i].item_start)
            assert_equal(got.lines[i].item_len, expected.lines[i].item_len)
            assert_equal(got.lines[i].byte_start, expected.lines[i].byte_start)
            assert_equal(got.lines[i].byte_end, expected.lines[i].byte_end)
        for i in range(len(got.items)):
            assert_equal(got.items[i].x.to_bits(), expected.items[i].x.to_bits())
            assert_equal(got.items[i].advance.to_bits(), expected.items[i].advance.to_bits())
            assert_equal(got.items[i].index, expected.items[i].index)
            assert_equal(got.items[i].kind_and_meta, expected.items[i].kind_and_meta)
        for i in range(len(got.glyph_slices)):
            assert_equal(got.glyph_slices[i].run_index, expected.glyph_slices[i].run_index)
            assert_equal(got.glyph_slices[i].cluster_start, expected.glyph_slices[i].cluster_start)
            assert_equal(got.glyph_slices[i].cluster_end, expected.glyph_slices[i].cluster_end)


def test_swar_level_transition_count_matches_scalar_windows() raises:
    for length in range(27):
        var levels = List[BidiLevel]()
        for i in range(length):
            var level = UInt8(0)
            var slot = i % 7
            if slot == 2:
                level = UInt8(1)
            elif slot == 3 or slot == 4:
                level = UInt8(2)
            elif slot == 6:
                level = UInt8(125)
            levels.append(BidiLevel.new(level))
        var expected = 0
        for i in range(1, len(levels)):
            if levels[i] != levels[i - 1]:
                expected += 1
        assert_equal(count_level_transitions(Span(levels)), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
