# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal, assert_true
from rune_text_fonts.collection import FamilyId, FontCollection
from rune_text_fonts.fonts_aliases import FamilyAliases
from rune_text_fonts.golden.golden_sysfont_preferred_family import preferred_family_order_cases
from rune_text_fonts.sysfont_preferred_family import select_preferred_family

comptime ASSETS = "upstream/src/crates/rune-text-fonts/assets/"


def _read_file(path: String) raises -> List[UInt8]:
    with open(path, "r") as file:
        return file.read_bytes()


def test_preferred_family_selection_matches_rust() raises:
    var collection = FontCollection()
    var inter_added = collection.register_fonts(_read_file(ASSETS + "Inter-Regular.ttf"), None)
    var mono_added = collection.register_fonts(_read_file(ASSETS + "IBMPlexMono-Regular.ttf"), None)
    var inter = inter_added[0].family
    var mono = mono_added[0].family
    var aliases = FamilyAliases()
    var added = List[FamilyId]([inter, mono])
    for preferred, expected in preferred_family_order_cases():
        var selected = select_preferred_family(collection, aliases, added, preferred)
        assert_equal(len(selected), 1)
        assert_equal(collection.family_name(selected[0]).value(), expected)

    var inter_only = List[FamilyId]([inter])
    var one = inter_only.copy()
    assert_true(aliases.record_requested(collection, "Interface", one))
    var alias_preference = List[String](["Interface", "IBM Plex Mono"])
    var alias_selected = select_preferred_family(collection, aliases, added, alias_preference)
    assert_equal(collection.family_name(alias_selected[0]).value(), "Inter")
    var empty = select_preferred_family(collection, aliases, [], alias_preference)
    assert_equal(len(empty), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
