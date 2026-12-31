# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/face_select_tests.rs.
# EngineScratch-backed coverage for persistent ASCII coverage, collection identity, shape parity,
# and first-face span-metric reuse. Shared FirstFaceCache/COW storage identity is not portable.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_true
from rune_text.analyze_core import AnalysisMode, LineBreakConfig, NoWrapRange
from rune_text.engine.family_stack import FamilyStack
from rune_text.engine.mod import EngineScratch
from rune_text.engine.shaped.mod import ShapedParagraph
from rune_text.engine.spans import SpanInput
from rune_text_fonts.collection import FamilyId, FontCollection
from rune_text_types.engine_types import BaseDirection, InlineBox
from rune_text_types.tt_locale import FontStyle, FontWeight

comptime ASSETS = "upstream/src/crates/rune-text-fonts/assets/"


def _read_file(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


def _register(mut collection: FontCollection, path: String) raises:
    _ = collection.register_fonts(_read_file(ASSETS + path), None)


def _stack(family: FamilyId) -> FamilyStack:
    var out = FamilyStack()
    out.push(family)
    return out^


def _shape(
    mut scratch: EngineScratch,
    collection: FontCollection,
    text: String,
    base: SpanInput,
    overrides: List[SpanInput],
) raises -> ShapedParagraph:
    return scratch.shape_paragraph(
        text,
        base,
        overrides,
        List[InlineBox](),
        List[NoWrapRange](),
        BaseDirection.Ltr,
        AnalysisMode.default(),
        LineBreakConfig.default(),
        True,
        collection,
    )


def _set_range(mut span: SpanInput, start: Int, end: Int):
    var range = span.range
    range.start = start
    range.end = end
    span.range = range


def _assert_paragraphs_match(expected: ShapedParagraph, actual: ShapedParagraph) raises:
    assert_equal(expected.text_len, actual.text_len)
    assert_equal(expected.base_level.to_u8(), actual.base_level.to_u8())
    assert_equal(expected.has_notdef, actual.has_notdef)
    assert_equal(expected.run_style_indices, actual.run_style_indices)
    assert_equal(expected.normalized_coords, actual.normalized_coords)
    assert_equal(len(expected.runs), len(actual.runs))
    assert_equal(len(expected.clusters), len(actual.clusters))
    assert_equal(len(expected.glyphs), len(actual.glyphs))
    assert_equal(len(expected.faces), len(actual.faces))
    assert_equal(len(expected.span_metrics), len(actual.span_metrics))
    for i in range(len(expected.span_metrics)):
        assert_equal(expected.span_metrics[i].ascent.to_bits(), actual.span_metrics[i].ascent.to_bits())
        assert_equal(expected.span_metrics[i].descent.to_bits(), actual.span_metrics[i].descent.to_bits())
        assert_equal(expected.span_metrics[i].over.to_bits(), actual.span_metrics[i].over.to_bits())
        assert_equal(expected.span_metrics[i].under.to_bits(), actual.span_metrics[i].under.to_bits())
        assert_equal(expected.span_metrics[i].baseline_offset.to_bits(), actual.span_metrics[i].baseline_offset.to_bits())
        assert_equal(expected.span_metrics[i].letter_spacing.to_bits(), actual.span_metrics[i].letter_spacing.to_bits())
        assert_equal(expected.span_metrics[i].word_spacing.to_bits(), actual.span_metrics[i].word_spacing.to_bits())
    assert_equal(expected.span_flags, actual.span_flags)
    for i in range(len(expected.runs)):
        ref a = expected.runs[i]
        ref b = actual.runs[i]
        assert_equal(a.byte_start, b.byte_start)
        assert_equal(a.byte_end, b.byte_end)
        assert_equal(a.cluster_start, b.cluster_start)
        assert_equal(a.cluster_end, b.cluster_end)
        assert_equal(a.glyph_start, b.glyph_start)
        assert_equal(a.glyph_end, b.glyph_end)
        assert_equal(a.face_id, b.face_id)
        assert_equal(a.span_id, b.span_id)
        assert_equal(a.font_size.to_bits(), b.font_size.to_bits())
        assert_equal(a.advance.to_bits(), b.advance.to_bits())
        assert_equal(a.flags, b.flags)
    for i in range(len(expected.clusters)):
        ref a = expected.clusters[i]
        ref b = actual.clusters[i]
        assert_equal(a.byte_start, b.byte_start)
        assert_equal(a.byte_len, b.byte_len)
        assert_equal(a.glyph_data, b.glyph_data)
        assert_equal(a.flags, b.flags)
        assert_equal(a.advance.to_bits(), b.advance.to_bits())
    for i in range(len(expected.glyphs)):
        assert_equal(expected.glyphs[i].id, actual.glyphs[i].id)
        assert_equal(expected.glyphs[i].x.to_bits(), actual.glyphs[i].x.to_bits())
        assert_equal(expected.glyphs[i].y.to_bits(), actual.glyphs[i].y.to_bits())
        assert_equal(
            expected.glyphs[i].advance.to_bits(),
            actual.glyphs[i].advance.to_bits(),
        )
    for i in range(len(expected.faces)):
        assert_equal(expected.faces[i].blob.id(), actual.faces[i].blob.id())
        assert_equal(expected.faces[i].index, actual.faces[i].index)


def test_engine_ascii_coverage_cache_persists_clears_and_invalidates() raises:
    var collection = FontCollection()
    _register(collection, "Inter-Regular.ttf")
    var family = collection.family_id("Inter").value()
    var base = SpanInput.plain(_stack(family), 14.0)
    var scratch = EngineScratch.new()
    assert_equal(scratch.shaper.face_buckets.ascii_cov.misses(), UInt64(0))

    var first = _shape(scratch, collection, "first paragraph hello", base.copy(), List[SpanInput]())
    assert_true(len(first.runs) > 0)
    var after_first = scratch.shaper.face_buckets.ascii_cov.misses()
    assert_equal(after_first, UInt64(1))
    _ = _shape(scratch, collection, "second paragraph world", base.copy(), List[SpanInput]())
    _ = _shape(scratch, collection, "third 0123456789 !@#$%", base.copy(), List[SpanInput]())
    assert_equal(scratch.shaper.face_buckets.ascii_cov.misses(), after_first)

    scratch.clear_caches()
    assert_equal(scratch.shaper.face_buckets.ascii_cov.len(), 0)
    assert_equal(scratch.shaper.retained_cache_bytes(), 0)
    _ = _shape(scratch, collection, "after clear", base.copy(), List[SpanInput]())
    assert_equal(scratch.shaper.face_buckets.ascii_cov.misses(), after_first + 1)
    var before_epoch = scratch.shaper.face_buckets.ascii_cov.misses()
    _register(collection, "Inter-SemiBold.ttf")
    _ = _shape(scratch, collection, "after epoch change", base.copy(), List[SpanInput]())
    assert_equal(scratch.shaper.face_buckets.ascii_cov.misses(), before_epoch + 1)


def test_engine_shape_reuses_first_face_cache_in_span_metrics() raises:
    var collection = FontCollection()
    _register(collection, "Inter-Regular.ttf")
    var family = collection.family_id("Inter").value()
    var base = SpanInput.plain(_stack(family), 14.0)
    var scratch = EngineScratch.new()

    var first = _shape(scratch, collection, "", base.copy(), List[SpanInput]())
    assert_equal(scratch.shaper.face_buckets.first_face.len(), 1)
    assert_equal(scratch.shaper.face_buckets.first_face.misses(), UInt64(1))
    var second = _shape(scratch, collection, "", base.copy(), List[SpanInput]())
    assert_equal(scratch.shaper.face_buckets.first_face.misses(), UInt64(1))
    assert_equal(len(first.span_metrics), len(second.span_metrics))
    assert_equal(first.span_metrics[0].ascent.to_bits(), second.span_metrics[0].ascent.to_bits())
    assert_equal(first.span_metrics[0].descent.to_bits(), second.span_metrics[0].descent.to_bits())


def test_engine_shape_keeps_equal_family_ids_from_distinct_collections_separate() raises:
    var first_collection = FontCollection()
    _register(first_collection, "Inter-Regular.ttf")
    var first_family = first_collection.family_id("Inter").value()

    var second_collection = FontCollection()
    _register(second_collection, "IBMPlexMono-Regular.ttf")
    var second_family = second_collection.family_id("IBM Plex Mono").value()
    assert_true(first_family == second_family)
    assert_equal(first_collection.mutation_epoch, second_collection.mutation_epoch)

    var base = SpanInput.plain(_stack(first_family), 14.0)
    var scratch = EngineScratch.new()
    var first = _shape(scratch, first_collection, "hello", base.copy(), List[SpanInput]())
    var second = _shape(scratch, second_collection, "hello", base.copy(), List[SpanInput]())
    assert_equal(len(first.runs), 1)
    assert_equal(len(second.runs), 1)
    assert_true(
        first.faces[Int(first.runs[0].face_id)].blob.len()
        != second.faces[Int(second.runs[0].face_id)].blob.len()
    )


def test_multi_span_markdown_shape_matches_uncached_reference() raises:
    var collection = FontCollection()
    _register(collection, "Inter-Regular.ttf")
    _register(collection, "Inter-SemiBold.ttf")
    _register(collection, "IBMPlexMono-Regular.ttf")
    var inter = collection.family_id("Inter").value()
    var mono = collection.family_id("IBM Plex Mono").value()
    var base = SpanInput.plain(_stack(inter), 14.0)
    var bold = base.copy()
    bold.weight = FontWeight.new(600.0)
    bold.span_id = 1
    var italic = base.copy()
    italic.font_style = FontStyle.Italic()
    italic.span_id = 2
    var code = SpanInput.plain(_stack(mono), 14.0)
    code.span_id = 3
    var text = String("Item 1.a: bold and italic and code_fn plus ()*+-:<=>@[]{}~")
    var bold_span = bold.copy()
    _set_range(bold_span, Int(text.find("bold").value()), Int(text.find("bold").value()) + 4)
    var italic_span = italic.copy()
    _set_range(italic_span, Int(text.find("italic").value()), Int(text.find("italic").value()) + 6)
    var code_span = code.copy()
    _set_range(code_span, Int(text.find("code_fn").value()), Int(text.find("code_fn").value()) + 7)

    var reference = EngineScratch.new()
    reference.shaper.ascii_fast_path = False
    var cached = EngineScratch.new()
    var expected_overrides = List[SpanInput]()
    expected_overrides.append(bold_span.copy())
    expected_overrides.append(italic_span.copy())
    expected_overrides.append(code_span.copy())
    var actual_overrides = List[SpanInput]()
    actual_overrides.append(bold_span.copy())
    actual_overrides.append(italic_span.copy())
    actual_overrides.append(code_span.copy())
    var expected = _shape(reference, collection, text, base.copy(), expected_overrides)
    var actual = _shape(cached, collection, text, base.copy(), actual_overrides)
    _assert_paragraphs_match(expected, actual)
    assert_true(len(actual.runs) >= 3)


def test_shape_with_mixed_fonts_isolates_and_nnbsp_matches_reference() raises:
    var collection = FontCollection()
    _register(collection, "Inter-Regular.ttf")
    _register(collection, "Inter-SemiBold.ttf")
    _register(collection, "IBMPlexMono-Regular.ttf")
    var inter = collection.family_id("Inter").value()
    var mono = collection.family_id("IBM Plex Mono").value()
    var base = SpanInput.plain(_stack(inter), 14.0)
    var bold = base.copy()
    bold.weight = FontWeight.new(600.0)
    bold.span_id = 1
    var italic = base.copy()
    italic.font_style = FontStyle.Italic()
    italic.span_id = 2
    var code = SpanInput.plain(_stack(mono), 14.0)
    code.span_id = 3
    var text = String(
        "Paragraph 1.0 describes the key invariants for \u2066\u202f\u202f\u2066subsystem_1\u2069\u202f\u202f\u2069 including incremental layout\u202fand bounded caches."
    )
    var bold_span = bold.copy()
    var bold_start = Int(text.find("key invariants").value())
    _set_range(bold_span, bold_start, bold_start + 14)
    var code_span = code.copy()
    var code_start = Int(text.find("subsystem_1").value())
    _set_range(code_span, code_start, code_start + 11)
    var italic_span = italic.copy()
    var italic_start = Int(text.find("incremental layout").value())
    _set_range(italic_span, italic_start, italic_start + 18)
    var expected_overrides = List[SpanInput]()
    expected_overrides.append(bold_span.copy())
    expected_overrides.append(code_span.copy())
    expected_overrides.append(italic_span.copy())
    var actual_overrides = List[SpanInput]()
    actual_overrides.append(bold_span.copy())
    actual_overrides.append(code_span.copy())
    actual_overrides.append(italic_span.copy())

    var reference = EngineScratch.new()
    reference.shaper.ascii_fast_path = False
    var cached = EngineScratch.new()
    var expected = _shape(reference, collection, text, base.copy(), expected_overrides)
    var actual = _shape(cached, collection, text, base.copy(), actual_overrides)
    _assert_paragraphs_match(expected, actual)
    assert_true(len(actual.runs) >= 3)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
