# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_sfnt_family_name import sfnt_family_name_cases
from rune_text_fonts.sysfont_sfnt_family_name import sfnt_family_name


def test_sfnt_family_name_selection_matches_rust_fixtures() raises:
    for row in sfnt_family_name_cases():
        var actual = sfnt_family_name(row.table)
        assert_equal(Bool(actual), Bool(row.expected))
        if Bool(actual) and Bool(row.expected):
            assert_equal(actual.value(), row.expected.value())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
