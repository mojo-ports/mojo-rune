# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/face_select_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_text.engine.shaper.face_select.mod import FirstFaceCache
from rune_text_fonts.collection import FamilyId, FontCollection
from rune_text_types.tt_locale import Attributes, FontStyle, FontWeight, FontWidth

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
    _ = collection.register_fonts(_read_file(ASSETS + "Inter-Regular.ttf"), None)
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
    _ = collection.register_fonts(_read_file(ASSETS + "Inter-Regular.ttf"), None)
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
    assert_false(cache.get_or_insert(collection, families, Attributes.default()))
    assert_false(cache.get_or_insert(collection, families, Attributes.default()))
    assert_equal(cache.misses(), 1)
    assert_equal(cache.len(), 1)


def test_first_face_cache_sanitizes_attributes_before_lookup() raises:
    var collection = FontCollection()
    _ = collection.register_fonts(_read_file(ASSETS + "Inter-Regular.ttf"), None)
    var families = _one(collection.family_id("Inter").value())
    var cache = FirstFaceCache()
    var first = collection.first_matching_face(families, Attributes.default()).value().copy()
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
    _ = collection.register_fonts(_read_file(ASSETS + "Inter-Regular.ttf"), None)
    var families = _one(collection.family_id("Inter").value())
    var cache = FirstFaceCache()
    assert_true(cache.get_or_insert(collection, families, Attributes.default()))
    assert_equal(cache.misses(), 1)
    _ = collection.register_fonts(_read_file(ASSETS + "Inter-SemiBold.ttf"), None)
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
        _ = cache.get_or_insert(collection, families, Attributes.default(), Optional[Int](0))
    assert_equal(cache.len(), 16)
    assert_true(cache.entries[0].prefix[0] == pinned)


def test_first_face_cache_separates_collections_with_equal_epochs() raises:
    var first_collection = FontCollection()
    var second_collection = FontCollection()
    _ = first_collection.register_fonts(_read_file(ASSETS + "Inter-Regular.ttf"), None)
    _ = second_collection.register_fonts(_read_file(ASSETS + "Inter-SemiBold.ttf"), None)
    assert_equal(first_collection.mutation_epoch, second_collection.mutation_epoch)
    var first_families = _one(first_collection.family_id("Inter").value())
    var second_families = _one(second_collection.family_id("Inter").value())
    var cache = FirstFaceCache()
    var first = (
        cache.get_or_insert(first_collection, first_families, Attributes.default()).value().copy()
    )
    var second = (
        cache.get_or_insert(second_collection, second_families, Attributes.default()).value().copy()
    )
    assert_true(first.face.weight != second.face.weight)
    assert_equal(cache.misses(), 2)
    assert_equal(cache.len(), 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
