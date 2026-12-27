# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/shared_fonts.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`shared_fonts.rs` has no `#[cfg(test)]` module; these tests exercise its documented contracts
(lazy bundled Inter weights, store cloning, the bounded custom font-set cache keyed by the face
weights snapshot). Run from the repository root."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_text_fonts.fonts_default import BundledInterMask
from rune_text_fonts.fonts_globals import FontGlobals
from rune_text_fonts.fonts_shared import MAX_CUSTOM_FONT_SETS, CustomFontCache, SharedDefaultFonts
from rune_text_fonts.fonts_weights import FaceWeights
from rune_text_fonts.golden.golden_collection import read_file

comptime ASSETS = "upstream/src/crates/rune-text-fonts/assets/"


def test_default_store_starts_with_regular_only_and_inflates_lazily() raises:
    var g = FontGlobals(ASSETS)
    var shared = SharedDefaultFonts(g)
    assert_equal(shared.bundled_inter_mask().bits(), BundledInterMask.REGULAR_400.bits())
    assert_equal(len(shared.registered), 1)
    assert_false(shared.has_embedded_inter)
    assert_equal(shared.state.mutation_epoch, 0)
    var faces_before = len(shared.collection.families)

    assert_false(shared.ensure_bundled_inter(BundledInterMask.NONE, g))
    assert_false(shared.ensure_bundled_inter(BundledInterMask.REGULAR_400, g))
    assert_equal(shared.state.mutation_epoch, 0)

    assert_true(shared.ensure_bundled_inter(BundledInterMask.MEDIUM_500, g))
    assert_equal(shared.bundled_inter_mask().bits(), BundledInterMask(3).bits())
    assert_equal(shared.state.mutation_epoch, 1)
    # Purely additive: `non_additive_mutation_epoch` is left alone.
    assert_equal(shared.state.non_additive_mutation_epoch, 0)
    assert_false(shared.ensure_bundled_inter(BundledInterMask.MEDIUM_500, g))
    assert_equal(shared.state.mutation_epoch, 1)

    shared.warm_remaining_bundled_inter(g)
    assert_equal(shared.bundled_inter_mask().bits(), BundledInterMask.ALL.bits())
    assert_equal(shared.state.mutation_epoch, 2)
    assert_true(len(shared.collection.families) >= faces_before)
    shared.state.bump_mutation_epoch()
    assert_equal(shared.state.mutation_epoch, 3)
    assert_equal(shared.state.non_additive_mutation_epoch, 1)


def test_clone_parts_hands_out_independent_copies_of_the_store() raises:
    var g = FontGlobals(ASSETS)
    var shared = SharedDefaultFonts(g)
    var parts = shared.clone_parts()
    assert_equal(len(parts.registered), len(shared.registered))
    assert_equal(len(parts.collection.families), len(shared.collection.families))
    assert_equal(parts.state.bundled_inter_mask.bits(), BundledInterMask.REGULAR_400.bits())
    shared.warm_remaining_bundled_inter(g)
    assert_equal(parts.state.bundled_inter_mask.bits(), BundledInterMask.REGULAR_400.bits())
    assert_equal(parts.state.mutation_epoch, 0)


def test_custom_font_cache_is_bounded_and_keyed_by_set_and_face_weights() raises:
    var g = FontGlobals(ASSETS)
    var plex = read_file(ASSETS + "IBMPlexMono-Regular.ttf")
    var inter = read_file(ASSETS + "Inter-Regular.ttf")
    var set_a = List[List[UInt8]]()
    set_a.append(plex.copy())
    var set_a_again = List[List[UInt8]]()
    set_a_again.append(plex.copy())
    var cache = CustomFontCache()
    var a = cache.get_or_init(set_a, g)
    assert_true(Bool(a))
    assert_equal(cache.len(), 1)
    var a2 = cache.get_or_init(set_a_again, g)
    assert_equal(a2.value(), a.value())
    assert_equal(cache.len(), 1)
    assert_true(cache.stores[a.value()].has_embedded_inter == False)
    assert_equal(cache.stores[a.value()].bundled_inter_mask().bits(), BundledInterMask.ALL.bits())
    assert_true(len(cache.stores[a.value()].registered) >= 1)

    var set_b = List[List[UInt8]]()
    set_b.append(inter.copy())
    var b = cache.get_or_init(set_b, g)
    assert_true(a.value() != b.value())
    assert_equal(cache.len(), 2)

    # A different `FaceWeights` declaration snapshot is a different key for the same set.
    g.declared.append(FaceWeights("Plex Declared", 400.0, 100.0, 900.0))
    var a3 = cache.get_or_init(set_a, g)
    assert_true(a3.value() != a.value())
    assert_equal(cache.len(), 3)

    # Overflow: past `MAX_CUSTOM_FONT_SETS` distinct sets there is no shared store.
    var i = 0
    while cache.len() < MAX_CUSTOM_FONT_SETS:
        var s = List[List[UInt8]]()
        s.append(plex.copy())
        s.append(List[UInt8]([UInt8(i)]))
        i += 1
        _ = cache.get_or_init(s, g)
    assert_equal(cache.len(), MAX_CUSTOM_FONT_SETS)
    var over = List[List[UInt8]]()
    over.append(inter.copy())
    over.append(plex.copy())
    assert_false(Bool(cache.get_or_init(over, g)))
    assert_equal(cache.len(), MAX_CUSTOM_FONT_SETS)
    # A cached set is still found when the cache is full.
    assert_equal(cache.get_or_init(set_a, g).value(), a3.value())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
