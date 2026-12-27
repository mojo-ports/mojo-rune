# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/tests/ucd_conformance.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Property lookup, script extension, bidi mirroring and emoji/identifier tests."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_unicode.lib import *
from rune_unicode.lookup import lookup
from rune_unicode.props import CharProps
from rune_unicode.script import Script
from rune_unicode.script_ext import script_extensions, has_script_extension
from rune_unicode.bidi_data import (
    bidi_mirroring_glyph,
    BidiPairedBracketType,
    canonical_bracket_equivalent,
    bidi_brackets_match,
)
from rune_unicode.enums import (
    GeneralCategory,
    EastAsianWidth,
    BidiClass,
    IndicConjunctBreak,
    GraphemeClusterBreak,
    WordBreak,
    LineBreakClass,
)


def cp(c: String) raises -> UInt32:
    return UInt32(ord(c))


def test_ascii_bmp_and_high_plane_constants() raises:
    assert_equal(script(cp("A")), Script.Latin)
    assert_equal(general_category(cp("A")), GeneralCategory.UppercaseLetter)
    assert_equal(bidi_class(cp("A")), BidiClass.LeftToRight)
    assert_equal(east_asian_width(cp("A")), EastAsianWidth.Narrow)
    assert_equal(word_break(cp("A")), WordBreak.ALetter)
    assert_equal(line_break_class(cp("A")), LineBreakClass.Alphabetic)
    assert_equal(grapheme_cluster_break(13), GraphemeClusterBreak.CR)
    assert_equal(grapheme_cluster_break(10), GraphemeClusterBreak.LF)
    assert_equal(grapheme_cluster_break(0), GraphemeClusterBreak.Control)

    # Planes 4..13 unassigned vs noncharacters
    assert_equal(lookup(0x40000), CharProps.UNASSIGNED())
    assert_equal(lookup(0xDFFFD), CharProps.UNASSIGNED())
    assert_equal(lookup(0xDFFFF), CharProps.NONCHARACTER())
    assert_equal(lookup(0x4FFFE), CharProps.NONCHARACTER())
    assert_equal(lookup(0xFFFFE), CharProps.NONCHARACTER())
    assert_equal(lookup(0x10FFFF), CharProps.NONCHARACTER())
    assert_equal(bidi_class(0x4FFFE), BidiClass.BoundaryNeutral)

    # Plane 14 tags, variation selectors supplement, and default-ignorable tail
    assert_equal(general_category(0xE0001), GeneralCategory.Format)
    assert_true(is_variation_selector(0xE0100))
    assert_true(is_variation_selector(0xE01EF))
    assert_false(is_variation_selector(0xE01F0))
    assert_equal(lookup(0xE0200), CharProps.PLANE14_IGNORABLE())
    assert_equal(lookup(0xE0FFF), CharProps.PLANE14_IGNORABLE())
    assert_equal(lookup(0xE1000), CharProps.UNASSIGNED())

    # Planes 15..16 Supplementary PUA
    assert_equal(lookup(0xF0000), CharProps.PRIVATE_USE())
    assert_equal(lookup(0xFFFFD), CharProps.PRIVATE_USE())
    assert_equal(lookup(0x100000), CharProps.PRIVATE_USE())
    assert_equal(lookup(0x10FFFD), CharProps.PRIVATE_USE())
    assert_equal(general_category(0xF0000), GeneralCategory.PrivateUse)
    assert_equal(east_asian_width(0xF0000), EastAsianWidth.Ambiguous)


def test_scripts_and_extensions() raises:
    var sl = script_extensions(cp("A"))
    assert_equal(len(sl), 1)
    assert_equal(sl[0], Script.Latin)
    assert_true(has_script_extension(cp("A"), Script.Latin))
    assert_false(has_script_extension(cp("A"), Script.Greek))
    # Arabic comma U+060C extends to Arabic, Syriac, Thaana, ... (not Common)
    assert_equal(script(0x060C), Script.Common)
    assert_true(has_script_extension(0x060C, Script.Arabic))
    assert_true(has_script_extension(0x060C, Script.Syriac))
    assert_false(has_script_extension(0x060C, Script.Common))
    assert_true(len(script_extensions(0x060C)) >= 3)


def test_bidi_mirroring_and_paired_brackets() raises:
    var m = bidi_mirroring_glyph(cp("("))
    assert_equal(m.mirroring_glyph.value(), cp(")"))
    assert_true(m.mirrored)
    assert_equal(m.paired_bracket_type, BidiPairedBracketType.Open)
    var c = bidi_mirroring_glyph(cp(")"))
    assert_equal(c.mirroring_glyph.value(), cp("("))
    assert_equal(c.paired_bracket_type, BidiPairedBracketType.Close)
    var lt = bidi_mirroring_glyph(cp("<"))
    assert_equal(lt.mirroring_glyph.value(), cp(">"))
    assert_equal(lt.paired_bracket_type, BidiPairedBracketType.None_)
    assert_equal(bidi_mirroring_glyph(0x2329).mirroring_glyph.value(), UInt32(0x232A))
    assert_equal(bidi_mirroring_glyph(0x3008).mirroring_glyph.value(), UInt32(0x3009))
    assert_equal(canonical_bracket_equivalent(0x2329), UInt32(0x3008))
    assert_equal(canonical_bracket_equivalent(0x232A), UInt32(0x3009))
    assert_true(bidi_brackets_match(0x232A, 0x3009))
    assert_true(bidi_brackets_match(0x3009, 0x232A))
    assert_false(bidi_brackets_match(cp(")"), cp("]")))
    # Mirrored without a mirroring glyph (U+2140 DOUBLE-STRUCK N-ARY SUMMATION)
    assert_true(is_bidi_mirrored(0x2140))
    var n = bidi_mirroring_glyph(0x2140)
    assert_false(Bool(n.mirroring_glyph))
    assert_true(n.mirrored)
    assert_equal(n.paired_bracket_type, BidiPairedBracketType.None_)
    var a = bidi_mirroring_glyph(cp("A"))
    assert_false(Bool(a.mirroring_glyph))
    assert_false(a.mirrored)
    assert_equal(a.paired_bracket_type, BidiPairedBracketType.None_)


def test_emoji_and_identifier_flags() raises:
    assert_true(is_emoji(0x1F600))
    assert_true(is_emoji_presentation(0x1F600))
    assert_true(is_extended_pictographic(0x1F600))
    assert_true(is_emoji(cp("#")))
    assert_false(is_emoji_presentation(cp("#")))
    assert_true(is_emoji_modifier(0x1F3FB))
    assert_true(is_emoji_modifier_base(0x1F44B))
    assert_true(is_variation_selector(0xFE0F))
    assert_true(is_regional_indicator(0x1F1FA))
    assert_equal(indic_conjunct_break(0x0915), IndicConjunctBreak.Consonant)
    assert_equal(indic_conjunct_break(0x094D), IndicConjunctBreak.Linker)
    assert_equal(indic_conjunct_break(0x200D), IndicConjunctBreak.Extend)

    # UAX #31: ID_Start / XID_Start difference (U+037A GREEK YPOGEGRAMMENI, U+309B)
    assert_true(is_id_start(cp("a")) and is_xid_start(cp("a")))
    assert_true(is_id_continue(cp("0")) and is_xid_continue(cp("0")) and not is_id_start(cp("0")))
    assert_true(is_id_start(0x037A) and not is_xid_start(0x037A))
    assert_true(is_id_start(0x309B) and not is_xid_start(0x309B))
    assert_true(is_id_continue(0x0300) and is_xid_continue(0x0300))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
