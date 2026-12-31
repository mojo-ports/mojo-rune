# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/tabular/tables/run_tests.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Reachable glyph-set storage tests for tabular OpenType verification."""
from std.collections import List
from std.testing import assert_equal, assert_false, assert_true, TestSuite

from rune_core.tok import TextStyle
from rune_font.be import Tag
from rune_text.layout.tabular.tables.mod import verify_run_tables
from rune_text.layout.tabular.tables.run import PosGlyphs


def test_pos_glyphs_stays_inline_up_to_12_and_spills_on_13() raises:
    var glyphs = PosGlyphs.single(UInt16(1))
    assert_false(glyphs.spilled)
    for raw in range(1, 13):
        glyphs.push_unique(UInt16(raw))
    assert_false(glyphs.spilled)
    assert_equal(glyphs.len(), 12)
    glyphs.push_unique(UInt16(6))
    assert_false(glyphs.spilled)
    for i in range(12):
        assert_true(glyphs.contains(UInt16(i + 1)))
    glyphs.push_unique(UInt16(13))
    glyphs.push_unique(UInt16(13))
    assert_true(glyphs.spilled)
    assert_equal(glyphs.len(), 13)
    for i in range(13):
        assert_true(glyphs.contains(UInt16(i + 1)))


def test_table_verifier_rejects_malformed_font() raises:
    var font = List[UInt8]()
    font.append(UInt8(0))
    var run_mask = List[UInt8]()
    var defaults = List[Tuple[Tag, UInt16]]()
    var observed_digits = List[List[UInt32]]()
    var observed_fixed = List[Tuple[Int, UInt32]]()
    assert_false(verify_run_tables(font, 0, run_mask, TextStyle(12.0, 400.0), defaults, observed_digits, observed_fixed))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
