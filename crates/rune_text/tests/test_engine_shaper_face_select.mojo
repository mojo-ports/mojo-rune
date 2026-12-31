# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/face_select_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_text.engine.shaper.face_select.mod import (
    AsciiCoverageCache,
    FaceBucketCache,
    FirstFaceCache,
    face_covers_ascii,
    collection_identity,
)
from rune_text.engine.shaper.cluster_map import (
    Coverage,
    GraphemeCluster,
    emit_shaped_run,
    select_face_for_cluster,
)
from rune_text.engine.shaper.run import (
    shape_paragraph_runs_cached,
    shape_selected_run,
)
from rune_text.engine.shaper.mod import AsciiFontHint, Shaper
from rune_text.engine.shaper.span_metrics import finalize_span_metrics_cached
from rune_text.engine.family_stack import FamilyStack
from rune_text.engine.shaped.mod import ShapedParagraphBuilder
from rune_text.engine.spans import SpanInput, SpanScratch, flatten_spans
from rune_text.analyze_core import Analysis, CharInfo
from rune_text.bidi_unicode import EmojiSegmentationCategory, Whitespace
from rune_text.bidi_ascii import punct_tok
from rune_text_fonts.collection import FamilyId, FontCollection, GenericFamily
from rune_text_types.engine_types import BidiLevel
from rune_text_types.tt_locale import (
    Attributes,
    FontStyle,
    FontWeight,
    FontWidth,
    Script as FontScript,
)
from rune_unicode.script import Script as UnicodeScript
from rune_font.shape_buffer import GlyphInfo, GlyphPosition

comptime ASSETS = "upstream/src/crates/rune-text-fonts/assets/"


def _read_file(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


def _one(id: FamilyId) -> List[FamilyId]:
    var out = List[FamilyId]()
    out.append(id)
    return out^


def test_first_face_cache_reuses_exact_queries() raises:
    var collection = FontCollection()
    _ = collection.register_fonts(
        _read_file(ASSETS + "Inter-Regular.ttf"), None
    )
    var family = collection.family_id("Inter").value()
    var families = _one(family)
    var cache = FirstFaceCache()
    var first = cache.get_or_insert(collection, families, Attributes.default())
    assert_true(first)
    assert_true(first.value().family == family)
    assert_equal(cache.misses(), 1)
    var second = cache.get_or_insert(collection, families, Attributes.default())
    assert_true(second)
    assert_equal(second.value().face.blob_id, first.value().face.blob_id)
    assert_equal(cache.misses(), 1)


def test_first_face_cache_matches_only_the_winning_family_prefix() raises:
    var collection = FontCollection()
    _ = collection.register_fonts(
        _read_file(ASSETS + "Inter-Regular.ttf"), None
    )
    var family = collection.family_id("Inter").value()
    var absent = FamilyId(99999)
    var first = List[FamilyId]()
    first.append(absent)
    first.append(family)
    var extended = List[FamilyId]()
    extended.append(absent)
    extended.append(family)
    extended.append(FamilyId(100000))
    var cache = FirstFaceCache()
    var matched = cache.get_or_insert(collection, first, Attributes.default())
    assert_true(matched)
    assert_true(matched.value().family == family)
    var cached = cache.get_or_insert(collection, extended, Attributes.default())
    assert_true(cached)
    assert_equal(cache.misses(), 1)


def test_first_face_cache_negative_entries_are_reused() raises:
    var collection = FontCollection()
    var families = _one(FamilyId(99999))
    var cache = FirstFaceCache()
    assert_false(
        cache.get_or_insert(collection, families, Attributes.default())
    )
    assert_false(
        cache.get_or_insert(collection, families, Attributes.default())
    )
    assert_equal(cache.misses(), 1)
    assert_equal(cache.len(), 1)


def test_first_face_cache_sanitizes_attributes_before_lookup() raises:
    var collection = FontCollection()
    _ = collection.register_fonts(
        _read_file(ASSETS + "Inter-Regular.ttf"), None
    )
    var families = _one(collection.family_id("Inter").value())
    var cache = FirstFaceCache()
    var first = (
        collection.first_matching_face(families, Attributes.default())
        .value()
        .copy()
    )
    assert_true(cache.get_or_insert(collection, families, Attributes.default()))
    var clamped = Attributes.new(
        FontWidth.from_ratio(500.0),
        FontStyle.Oblique(Optional[Float32](120.0)),
        FontWeight.new(2000.0),
    )
    var normalized = Attributes.new(
        FontWidth.from_ratio(100.0),
        FontStyle.Oblique(Optional[Float32](90.0)),
        FontWeight.new(1000.0),
    )
    assert_true(cache.get_or_insert(collection, families, clamped))
    assert_true(cache.get_or_insert(collection, families, normalized))
    assert_equal(cache.misses(), 2)
    assert_true(first.family == families[0])


def test_first_face_cache_invalidates_on_font_collection_mutation() raises:
    var collection = FontCollection()
    _ = collection.register_fonts(
        _read_file(ASSETS + "Inter-Regular.ttf"), None
    )
    var families = _one(collection.family_id("Inter").value())
    var cache = FirstFaceCache()
    assert_true(cache.get_or_insert(collection, families, Attributes.default()))
    assert_equal(cache.misses(), 1)
    _ = collection.register_fonts(
        _read_file(ASSETS + "Inter-SemiBold.ttf"), None
    )
    assert_true(cache.get_or_insert(collection, families, Attributes.default()))
    assert_equal(cache.misses(), 2)


def test_first_face_cache_bounded_eviction_preserves_pinned_slot() raises:
    var collection = FontCollection()
    var cache = FirstFaceCache()
    for i in range(16):
        var families = _one(FamilyId(UInt32(1000 + i)))
        _ = cache.get_or_insert(collection, families, Attributes.default())
    assert_equal(cache.len(), 16)
    var pinned = cache.entries[0].prefix[0]
    for i in range(16):
        var families = _one(FamilyId(UInt32(2000 + i)))
        _ = cache.get_or_insert(
            collection, families, Attributes.default(), Optional[Int](0)
        )
    assert_equal(cache.len(), 16)
    assert_true(cache.entries[0].prefix[0] == pinned)


def test_first_face_cache_separates_collections_with_equal_epochs() raises:
    var first_collection = FontCollection()
    var second_collection = FontCollection()
    _ = first_collection.register_fonts(
        _read_file(ASSETS + "Inter-Regular.ttf"), None
    )
    _ = second_collection.register_fonts(
        _read_file(ASSETS + "Inter-SemiBold.ttf"), None
    )
    assert_equal(
        first_collection.mutation_epoch, second_collection.mutation_epoch
    )
    var first_families = _one(first_collection.family_id("Inter").value())
    var second_families = _one(second_collection.family_id("Inter").value())
    var cache = FirstFaceCache()
    var first = (
        cache.get_or_insert(
            first_collection, first_families, Attributes.default()
        )
        .value()
        .copy()
    )
    var second = (
        cache.get_or_insert(
            second_collection, second_families, Attributes.default()
        )
        .value()
        .copy()
    )
    assert_true(first.face.weight != second.face.weight)
    assert_equal(cache.misses(), 2)
    assert_equal(cache.len(), 1)


def test_ascii_coverage_cache_reuses_and_invalidates_collection_masks() raises:
    var collection = FontCollection()
    _ = collection.register_fonts(
        _read_file(ASSETS + "Inter-Regular.ttf"), None
    )
    var family = collection.family_id("Inter").value()
    var face = collection.matching_faces(family, Attributes.default())[0].copy()
    var cache = AsciiCoverageCache()
    var used = (UInt128(1) << UInt128(65)) | (UInt128(1) << UInt128(122))
    var identity = collection_identity(collection)
    assert_true(cache.covers(collection, identity, face, used))
    assert_equal(cache.misses(), UInt64(1))
    assert_true(cache.covers(collection, identity, face, used))
    assert_equal(cache.misses(), UInt64(1))

    _ = collection.register_fonts(
        _read_file(ASSETS + "Inter-SemiBold.ttf"), None
    )
    assert_true(
        cache.covers(collection, collection_identity(collection), face, used)
    )
    assert_equal(cache.misses(), UInt64(2))


def test_face_bucket_ascii_selection_uses_hint_and_cache() raises:
    var collection = FontCollection()
    _ = collection.register_fonts(
        _read_file(ASSETS + "Inter-Regular.ttf"), None
    )
    var family = collection.family_id("Inter").value()
    var families = _one(family)
    var face = collection.matching_faces(family, Attributes.default())[0].copy()
    var cache = FaceBucketCache()
    var used = (UInt128(1) << UInt128(65)) | (UInt128(1) << UInt128(122))
    var selected = cache.select_ascii_face_cached(
        collection, families, Attributes.default(), used
    )
    assert_true(selected)
    assert_true(selected.value().family.value() == family)
    assert_equal(cache.ascii_cov.misses(), UInt64(1))
    var hint = Optional[Tuple[UInt64, UInt32]]((face.blob_id, face.index))
    var hinted = cache.select_ascii_face_cached(
        collection, families, Attributes.default(), used, hint
    )
    assert_true(hinted)
    assert_equal(cache.ascii_cov.misses(), UInt64(1))
    var dash = UInt128(1) << UInt128(punct_tok(4))
    var ascii_and_dash = used | dash
    var punct = cache.select_ascii_face_cached(
        collection, families, Attributes.default(), ascii_and_dash, hint
    )
    assert_true(punct)
    assert_equal(cache.ascii_cov.misses(), UInt64(1))
    assert_true(cache.retained_bytes() > 0)
    cache.clear_and_shrink()
    assert_equal(cache.retained_bytes(), 0)


def test_coverage_prefers_direct_and_complete_glyphs() raises:
    var partial = Coverage(1, 2, True)
    var decomposed = Coverage(2, 2, False)
    var direct = Coverage(2, 2, True)
    assert_true(decomposed.better_than(partial))
    assert_true(direct.better_than(decomposed))
    assert_true(direct.is_complete())
    assert_true(decomposed.covers_all())
    assert_false(decomposed.is_complete())


def test_cluster_face_selection_uses_family_and_cmap_coverage() raises:
    var collection = FontCollection()
    _ = collection.register_fonts(
        _read_file(ASSETS + "Inter-Regular.ttf"), None
    )
    var family = collection.family_id("Inter").value()
    var families = FamilyStack()
    families.push(family)
    var cluster = GraphemeCluster()
    cluster.chars.append((UInt32(65), False, True))
    var family_buf = List[FamilyId]()
    var selected = select_face_for_cluster(
        collection,
        families,
        Attributes.default(),
        FontScript.from_str("Latn"),
        None,
        cluster,
        family_buf,
    )
    assert_true(selected)
    assert_true(selected.value().family.value() == family)
    assert_true(selected.value().face.blob_id != 0)
    assert_true(selected.value().is_emoji == False)
    assert_equal(len(family_buf), 1)


def test_face_bucket_cluster_selection_reuses_ascii_coverage() raises:
    var collection = FontCollection()
    _ = collection.register_fonts(
        _read_file(ASSETS + "Inter-Regular.ttf"), None
    )
    var family = collection.family_id("Inter").value()
    var families = FamilyStack()
    families.push(family)
    var cluster = GraphemeCluster()
    cluster.chars.append((UInt32(65), False, True))
    var family_buf = List[FamilyId]()
    var cache = FaceBucketCache()
    var first = cache.select_face_for_cluster_cached(
        collection,
        UInt32(0),
        families,
        Attributes.default(),
        FontScript.from_str("Latn"),
        None,
        cluster,
        family_buf,
    )
    assert_true(first)
    assert_true(first.value().family.value() == family)
    assert_equal(cache.ascii_cov.misses(), UInt64(1))
    var second = cache.select_face_for_cluster_cached(
        collection,
        UInt32(1),
        families,
        Attributes.default(),
        FontScript.from_str("Latn"),
        None,
        cluster,
        family_buf,
    )
    assert_true(second)
    assert_equal(cache.ascii_cov.misses(), UInt64(1))


def test_cluster_face_selection_reaches_generic_fallback_after_empty_primary() raises:
    var collection = FontCollection()
    _ = collection.register_fonts(
        _read_file(ASSETS + "Inter-Regular.ttf"), None
    )
    _ = collection.register_fonts(
        _read_file(ASSETS + "IBMPlexMono-Regular.ttf"), None
    )
    var inter = collection.family_id("Inter").value()
    var mono = collection.family_id("IBM Plex Mono").value()
    var generic = List[FamilyId]()
    generic.append(mono)
    collection.set_generic_families(GenericFamily.SansSerif, generic)
    var families = FamilyStack()
    families.push(inter)
    var cluster = GraphemeCluster()
    # U+0149 is absent in Inter and present in IBM Plex Mono.
    cluster.chars.append((UInt32(0x0149), False, True))
    var family_buf = List[FamilyId]()
    var selected = select_face_for_cluster(
        collection,
        families,
        Attributes.default(),
        FontScript.from_str("Latn"),
        None,
        cluster,
        family_buf,
    )
    assert_true(selected)
    assert_true(selected.value().family.value() == mono)


def test_cluster_population_detects_emoji_presentation() raises:
    var infos = List[CharInfo]()
    infos.append(
        CharInfo(
            UnicodeScript.Common,
            Whitespace.None_,
            EmojiSegmentationCategory.EmojiPresentation,
            UInt16(1 << 0 | 1 << 4 | 1 << 6),
        )
    )
    var cluster = GraphemeCluster()
    cluster.populate("😀", infos, 0, 1, 0, 4)
    assert_true(cluster.is_emoji())
    assert_equal(len(cluster.chars), 1)
    assert_equal(cluster.chars[0][0], UInt32(0x1F600))


def test_face_ascii_coverage_checks_only_used_printable_bytes() raises:
    var collection = FontCollection()
    _ = collection.register_fonts(
        _read_file(ASSETS + "Inter-Regular.ttf"), None
    )
    var family = collection.family_id("Inter").value()
    var faces = collection.matching_faces(family, Attributes.default())
    var face = faces[0].copy()
    var used = (UInt128(1) << UInt128(32)) | (UInt128(1) << UInt128(65))
    assert_true(face_covers_ascii(collection, face, used))
    assert_true(face_covers_ascii(collection, face, UInt128(0)))


def test_shaped_run_emits_inline_glyph_and_letter_spacing() raises:
    var style = SpanInput.plain(FamilyStack(), 10.0)
    style.letter_spacing = 1.0
    var infos = List[CharInfo]()
    infos.append(
        CharInfo(
            UnicodeScript.Latin,
            Whitespace.None_,
            EmojiSegmentationCategory.Other,
            UInt16(1 | (1 << 4)),
        )
    )
    var glyphs = List[GlyphInfo]()
    glyphs.append(GlyphInfo(88, 0))
    var positions = List[GlyphPosition]()
    positions.append(GlyphPosition(500, 0, 0, 0))
    var builder = ShapedParagraphBuilder(UInt32(1), BidiLevel.default(), True)
    var coords = List[Int16]()
    var byte_offsets = List[UInt32]()
    emit_shaped_run(
        builder,
        "a",
        0,
        1,
        0,
        1,
        infos,
        List[UInt32](),
        style,
        0,
        0,
        0,
        1000.0,
        BidiLevel.default(),
        False,
        glyphs,
        positions,
        coords,
        byte_offsets,
    )
    assert_equal(len(builder.runs), 1)
    assert_equal(len(builder.clusters), 1)
    assert_true(builder.clusters[0].is_inline_glyph())
    assert_equal(builder.clusters[0].glyph_data, UInt32(88))
    assert_equal(builder.clusters[0].advance, Float32(6.0))
    assert_equal(builder.runs[0].advance, Float32(6.0))


def test_shaped_run_splits_ligature_advance_over_graphemes() raises:
    var style = SpanInput.plain(FamilyStack(), 10.0)
    var infos = List[CharInfo]()
    for _ in range(2):
        infos.append(
            CharInfo(
                UnicodeScript.Latin,
                Whitespace.None_,
                EmojiSegmentationCategory.Other,
                UInt16(1 | (1 << 4)),
            )
        )
    var glyphs = List[GlyphInfo]()
    glyphs.append(GlyphInfo(91, 0))
    var positions = List[GlyphPosition]()
    positions.append(GlyphPosition(900, 0, 0, 0))
    var builder = ShapedParagraphBuilder(UInt32(2), BidiLevel.default(), True)
    var coords = List[Int16]()
    var byte_offsets = List[UInt32]()
    emit_shaped_run(
        builder,
        "fi",
        0,
        2,
        0,
        2,
        infos,
        List[UInt32](),
        style,
        0,
        0,
        0,
        1000.0,
        BidiLevel.default(),
        False,
        glyphs,
        positions,
        coords,
        byte_offsets,
    )
    assert_equal(len(builder.clusters), 2)
    assert_true(builder.clusters[0].is_inline_glyph())
    assert_equal(builder.clusters[0].advance, Float32(4.5))
    assert_equal(builder.clusters[1].advance, Float32(4.5))
    assert_true(builder.clusters[1].is_ligature_cont())
    assert_equal(builder.clusters[1].glyph_len(), 0)
    assert_equal(builder.runs[0].advance, Float32(9.0))
    assert_equal(len(builder.ligature_advances), 1)

    var trailing_infos = List[CharInfo]()
    trailing_infos.append(
        CharInfo(
            UnicodeScript.Latin,
            Whitespace.None_,
            EmojiSegmentationCategory.Other,
            UInt16(1 | (1 << 4)),
        )
    )
    trailing_infos.append(
        CharInfo(
            UnicodeScript.Latin,
            Whitespace.None_,
            EmojiSegmentationCategory.Other,
            UInt16(1 | (1 << 4)),
        )
    )
    trailing_infos.append(
        CharInfo(
            UnicodeScript.Common,
            Whitespace.None_,
            EmojiSegmentationCategory.Other,
            UInt16(1 | (1 << 4)),
        )
    )
    var trailing_builder = ShapedParagraphBuilder(
        UInt32(5), BidiLevel.default(), True
    )
    var trailing_bytes = List[UInt32]()
    emit_shaped_run(
        trailing_builder,
        "ab\u200B",
        0,
        5,
        0,
        3,
        trailing_infos,
        List[UInt32](),
        style,
        0,
        0,
        0,
        1000.0,
        BidiLevel.default(),
        False,
        glyphs,
        positions,
        coords,
        trailing_bytes,
    )
    assert_equal(len(trailing_builder.clusters), 3)
    assert_equal(trailing_builder.clusters[0].advance, Float32(4.5))
    assert_equal(trailing_builder.clusters[1].advance, Float32(4.5))
    assert_equal(trailing_builder.clusters[2].advance, Float32(0.0))
    assert_equal(trailing_builder.runs[0].advance, Float32(9.0))


def test_shape_selected_run_uses_rune_font_and_appends_builder_records() raises:
    var collection = FontCollection()
    _ = collection.register_fonts(
        _read_file(ASSETS + "Inter-Regular.ttf"), None
    )
    var family = collection.family_id("Inter").value()
    var families = FamilyStack()
    families.push(family)
    var cluster = GraphemeCluster()
    cluster.chars.append((UInt32(72), False, True))
    var family_buf = List[FamilyId]()
    var selected_opt = select_face_for_cluster(
        collection,
        families,
        Attributes.default(),
        FontScript.from_str("Latn"),
        None,
        cluster,
        family_buf,
    )
    var selected = selected_opt.take()
    var text = "Hello"
    var infos = List[CharInfo]()
    for _ in range(text.byte_length()):
        infos.append(
            CharInfo(
                UnicodeScript.Latin,
                Whitespace.None_,
                EmojiSegmentationCategory.Other,
                UInt16(1 | (1 << 4)),
            )
        )
    var style = SpanInput.plain(families.copy(), 12.0)
    var builder = ShapedParagraphBuilder(
        UInt32(text.byte_length()), BidiLevel.default(), True
    )
    var byte_offsets = List[UInt32]()
    var ok = shape_selected_run(
        builder,
        collection,
        selected,
        text,
        0,
        text.byte_length(),
        0,
        text.byte_length(),
        infos,
        List[UInt32](),
        style,
        0,
        FontScript.from_str("Latn"),
        BidiLevel.default(),
        byte_offsets,
    )
    assert_true(ok)
    assert_equal(len(builder.runs), 1)
    assert_equal(len(builder.faces), 1)
    assert_equal(len(builder.font_metrics), 1)
    assert_true(len(builder.clusters) > 0)
    assert_true(builder.runs[0].advance > 0.0)
    var no_overrides = List[SpanInput]()
    var span_scratch = SpanScratch()
    var flattened = flatten_spans(
        text, style.copy(), no_overrides, span_scratch
    )
    var metrics_cache = FirstFaceCache()
    metrics_cache.style_metrics.prepare(1)
    metrics_cache.style_metrics.record(0, builder.runs[0].metrics_index)
    metrics_cache.style_metrics.commit(
        collection_identity(collection), 1, builder
    )
    finalize_span_metrics_cached(
        flattened, collection, builder, True, metrics_cache
    )
    assert_equal(len(builder.span_metrics), 1)
    assert_true(builder.span_metrics[0].ascent > 0.0)
    assert_equal(metrics_cache.misses(), UInt64(0))
    assert_equal(len(metrics_cache.style_metrics.entries), 0)
    finalize_span_metrics_cached(
        flattened, collection, builder, True, metrics_cache
    )
    var misses = metrics_cache.misses()
    assert_equal(misses, UInt64(1))
    finalize_span_metrics_cached(
        flattened, collection, builder, True, metrics_cache
    )
    assert_equal(metrics_cache.misses(), misses)


def test_shaper_ascii_state_is_instance_local() raises:
    var first = Shaper.new()
    var second = Shaper.new()
    first.ascii_font_hint = Optional[AsciiFontHint](AsciiFontHint(81, 1))
    first.record_ascii_hit()
    assert_true(first.ascii_fast_path)
    assert_true(first.ascii_font_hint)
    assert_equal(first.ascii_hits, UInt64(1))
    assert_false(second.ascii_font_hint)
    assert_equal(second.ascii_hits, UInt64(0))
    first.clear_caches()
    assert_false(first.ascii_font_hint)
    assert_equal(first.ascii_hits, UInt64(1))


def test_paragraph_itemizer_merges_matching_grapheme_faces() raises:
    var collection = FontCollection()
    _ = collection.register_fonts(
        _read_file(ASSETS + "Inter-Regular.ttf"), None
    )
    var family = collection.family_id("Inter").value()
    var families = FamilyStack()
    families.push(family)
    var text = "Hello"
    var analysis = Analysis()
    for _ in range(text.byte_length()):
        analysis.info.append(
            CharInfo(
                UnicodeScript.Latin,
                Whitespace.None_,
                EmojiSegmentationCategory.Other,
                UInt16(1 | (1 << 4)),
            )
        )
    var style = SpanInput.plain(families^, 12.0)
    var no_overrides = List[SpanInput]()
    var span_scratch = SpanScratch()
    var flattened = flatten_spans(
        text, style.copy(), no_overrides, span_scratch
    )
    var builder = ShapedParagraphBuilder(
        UInt32(text.byte_length()), BidiLevel.default(), True
    )
    var char_offsets = List[UInt32]()
    var shaper = Shaper.new()
    var ok = shaper.shape_paragraph_runs(
        builder, collection, analysis, flattened, text, char_offsets
    )
    assert_true(ok)
    assert_equal(len(builder.runs), 1)
    assert_equal(len(builder.faces), 1)
    assert_equal(len(builder.clusters), text.byte_length())
    assert_true(builder.runs[0].advance > 0.0)
    assert_equal(len(shaper.data_cache.entries), 1)
    assert_equal(len(shaper.instance_cache.entries), 1)
    assert_equal(len(shaper.plan_cache.entries), 1)
    assert_equal(len(shaper.metrics_cache.entries), 1)
    assert_equal(shaper.face_buckets.ascii_cov.misses(), UInt64(1))
    assert_true(shaper.retained_cache_bytes() > 0)
    var shaper_builder_again = ShapedParagraphBuilder(
        UInt32(text.byte_length()), BidiLevel.default(), True
    )
    var shaper_offsets_again = List[UInt32]()
    assert_true(
        shaper.shape_paragraph_runs(
            shaper_builder_again,
            collection,
            analysis,
            flattened,
            text,
            shaper_offsets_again,
        )
    )
    assert_equal(len(shaper.data_cache.entries), 1)
    assert_equal(len(shaper.instance_cache.entries), 1)
    assert_equal(len(shaper.plan_cache.entries), 1)
    assert_equal(len(shaper.metrics_cache.entries), 1)
    assert_equal(shaper.face_buckets.ascii_cov.misses(), UInt64(1))
    assert_true(shaper.face_buckets.retained_bytes() > 0)
    shaper.clear_caches()
    assert_equal(shaper.retained_cache_bytes(), 0)
    assert_equal(shaper.face_buckets.retained_bytes(), 0)
    assert_equal(len(shaper.data_cache.entries), 0)
    assert_equal(len(shaper.instance_cache.entries), 0)
    assert_equal(len(shaper.plan_cache.entries), 0)
    assert_equal(len(shaper.metrics_cache.entries), 0)
    assert_equal(shaper.ascii_hot.len(), 0)

    var face_cache = FaceBucketCache()
    var cached_builder = ShapedParagraphBuilder(
        UInt32(text.byte_length()), BidiLevel.default(), True
    )
    var cached_offsets = List[UInt32]()
    assert_true(
        shape_paragraph_runs_cached(
            cached_builder,
            collection,
            analysis,
            flattened,
            text,
            cached_offsets,
            face_cache,
        )
    )
    assert_equal(face_cache.ascii_cov.misses(), UInt64(1))
    var cached_builder_again = ShapedParagraphBuilder(
        UInt32(text.byte_length()), BidiLevel.default(), True
    )
    var cached_offsets_again = List[UInt32]()
    assert_true(
        shape_paragraph_runs_cached(
            cached_builder_again,
            collection,
            analysis,
            flattened,
            text,
            cached_offsets_again,
            face_cache,
        )
    )
    assert_equal(face_cache.ascii_cov.misses(), UInt64(1))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
