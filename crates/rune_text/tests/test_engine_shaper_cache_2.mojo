# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/cache_tests.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text.analyze_core import AnalysisMode, LineBreakConfig, NoWrapRange
from rune_text.engine.mod import EngineScratch
from rune_text.engine.family_stack import FamilyStack
from rune_text.engine.shaped.mod import ShapedParagraph
from rune_text.engine.spans import SpanInput
from rune_text_fonts.collection import FontCollection
from rune_text_types.engine_types import (
    BaseDirection,
    ByteTag,
    Feature,
    InlineBox,
    Variation,
)
from rune_text_types.tt_locale import FontWeight

comptime ASSET_DIR = "upstream/src/crates/rune-text-fonts/assets/"
comptime INTER_PATH = ASSET_DIR + "Inter-Regular.ttf"
comptime INTER_SEMIBOLD_PATH = ASSET_DIR + "Inter-SemiBold.ttf"
comptime MONO_PATH = ASSET_DIR + "IBMPlexMono-Regular.ttf"
comptime INTER_VARIABLE_PATH = "upstream/src/themes/opencode/assets/fonts/InterVariable.ttf"


def _read_font(path: String) raises -> List[UInt8]:
    with open(path, "r") as file:
        return file.read_bytes()


def _register_inter(mut collection: FontCollection) raises:
    _ = collection.register_fonts(_read_font(INTER_PATH), None)
    _ = collection.register_fonts(_read_font(INTER_SEMIBOLD_PATH), None)
    _ = collection.register_fonts(_read_font(MONO_PATH), None)


def _register_inter_variable(mut collection: FontCollection) raises:
    _ = collection.register_fonts(_read_font(INTER_VARIABLE_PATH), None)


def _span(collection: FontCollection, safe_ascii: Bool) -> SpanInput:
    var family = collection.family_id("Inter").value()
    var families = FamilyStack()
    families.push(family)
    var span = SpanInput.plain(families^, 14.0)
    if safe_ascii:
        # These settings disable all ordinary Latin GSUB/GPOS features. The remaining fractional
        # feature lookups only activate for U+2044, which the ASCII table rejects.
        for tag in [
            ByteTag(107, 101, 114, 110),
            ByteTag(108, 105, 103, 97),
            ByteTag(99, 108, 105, 103),
            ByteTag(99, 97, 108, 116),
            ByteTag(99, 99, 109, 112),
            ByteTag(108, 111, 99, 108),
            ByteTag(109, 97, 114, 107),
            ByteTag(109, 107, 109, 107),
        ]:
            span.features.append(Feature(tag, UInt16(0)))
    return span^


def _shape(
    mut scratch: EngineScratch,
    text: String,
    style: SpanInput,
    collection: FontCollection,
) raises -> ShapedParagraph:
    return scratch.shape_paragraph(
        text,
        style,
        List[SpanInput](),
        List[InlineBox](),
        List[NoWrapRange](),
        BaseDirection.Ltr,
        AnalysisMode.default(),
        LineBreakConfig.default(),
        True,
        collection,
    )


def _assert_same_shape(left: ShapedParagraph, right: ShapedParagraph) raises:
    assert_equal(left.has_notdef, right.has_notdef)
    assert_equal(len(left.runs), len(right.runs))
    assert_equal(len(left.clusters), len(right.clusters))
    assert_equal(len(left.glyphs), len(right.glyphs))
    assert_equal(len(left.faces), len(right.faces))
    assert_equal(len(left.font_metrics), len(right.font_metrics))
    assert_equal(len(left.normalized_coords), len(right.normalized_coords))
    for i in range(len(left.runs)):
        assert_equal(left.runs[i].byte_start, right.runs[i].byte_start)
        assert_equal(left.runs[i].byte_end, right.runs[i].byte_end)
        assert_equal(left.runs[i].cluster_start, right.runs[i].cluster_start)
        assert_equal(left.runs[i].cluster_end, right.runs[i].cluster_end)
        assert_equal(left.runs[i].glyph_start, right.runs[i].glyph_start)
        assert_equal(left.runs[i].glyph_end, right.runs[i].glyph_end)
        assert_equal(left.runs[i].advance.to_bits(), right.runs[i].advance.to_bits())
        assert_equal(left.runs[i].coords_len, right.runs[i].coords_len)
    for i in range(len(left.clusters)):
        assert_equal(left.clusters[i].byte_start, right.clusters[i].byte_start)
        assert_equal(left.clusters[i].advance.to_bits(), right.clusters[i].advance.to_bits())
        assert_equal(left.clusters[i].glyph_data, right.clusters[i].glyph_data)
        assert_equal(left.clusters[i].flags, right.clusters[i].flags)
        assert_equal(left.clusters[i].byte_len, right.clusters[i].byte_len)
    for i in range(len(left.glyphs)):
        assert_equal(left.glyphs[i].id, right.glyphs[i].id)
        assert_equal(left.glyphs[i].x.to_bits(), right.glyphs[i].x.to_bits())
        assert_equal(left.glyphs[i].y.to_bits(), right.glyphs[i].y.to_bits())
        assert_equal(
            left.glyphs[i].advance.to_bits(), right.glyphs[i].advance.to_bits()
        )
    for i in range(len(left.normalized_coords)):
        assert_equal(left.normalized_coords[i], right.normalized_coords[i])


def test_ascii_cache_promotes_after_warmup_and_emits_bit_identical_paragraphs() raises:
    var collection = FontCollection()
    _register_inter(collection)
    var safe_span = _span(collection, True)
    var fast = EngineScratch.new()
    var reference = EngineScratch.new()
    reference.shaper.ascii_fast_path = False
    var text = String("Quiet harbor makes amber light")

    for _ in range(4):
        var actual = _shape(fast, text.copy(), safe_span.copy(), collection)
        var expected = _shape(reference, text.copy(), safe_span.copy(), collection)
        assert_true(len(actual.clusters) > 0)
        _assert_same_shape(expected, actual)

    assert_equal(len(fast.shaper.ascii_cache.entries), 1)
    assert_true(fast.shaper.ascii_cache.entries[0].value.is_ready())
    assert_equal(fast.shaper.ascii_hits, UInt64(1))
    assert_equal(fast.shaper.ascii_hot.len(), 1)
    var retained = fast.shaper.retained_cache_bytes()

    var warmed = _shape(fast, text.copy(), safe_span.copy(), collection)
    var expected_warmed = _shape(reference, text.copy(), safe_span.copy(), collection)
    _assert_same_shape(expected_warmed, warmed)
    assert_equal(fast.shaper.ascii_hits, UInt64(2))
    assert_equal(fast.shaper.retained_cache_bytes(), retained)


def test_ascii_cache_rejects_active_ligature_and_kerning_features() raises:
    var collection = FontCollection()
    _register_inter(collection)
    var plain_span = _span(collection, False)
    var fast = EngineScratch.new()
    var reference = EngineScratch.new()
    reference.shaper.ascii_fast_path = False
    var text = String("office affinity and harbor")
    var actual = _shape(fast, text.copy(), plain_span.copy(), collection)
    var expected = _shape(reference, text.copy(), plain_span.copy(), collection)
    assert_true(len(actual.clusters) > 0)
    _assert_same_shape(expected, actual)
    assert_equal(fast.shaper.ascii_hits, UInt64(0))
    assert_equal(len(fast.shaper.ascii_cache.entries), 1)
    assert_true(fast.shaper.ascii_cache.entries[0].value.is_ineligible())


def test_ascii_cache_preserves_variable_advance_coordinates() raises:
    var collection = FontCollection()
    _register_inter_variable(collection)
    var variable_span = _span(collection, True)
    variable_span.weight = FontWeight.new(600.0)
    variable_span.variations.append(
        Variation(ByteTag(111, 112, 115, 122), 18.0)
    )
    var fast = EngineScratch.new()
    var reference = EngineScratch.new()
    reference.shaper.ascii_fast_path = False
    var text = String("Variable type settles into place")

    for _ in range(4):
        var actual = _shape(fast, text.copy(), variable_span.copy(), collection)
        var expected = _shape(reference, text.copy(), variable_span.copy(), collection)
        _assert_same_shape(expected, actual)

    assert_equal(len(fast.shaper.ascii_cache.entries), 1)
    assert_true(fast.shaper.ascii_cache.entries[0].value.is_ready())
    assert_equal(len(fast.shaper.ascii_hot.entries), 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
