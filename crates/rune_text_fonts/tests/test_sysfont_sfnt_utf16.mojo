# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_sfnt_utf16 import sfnt_utf16_cases
from rune_text_fonts.sysfont_sfnt_utf16 import decode_sfnt_utf16_be


def test_sfnt_utf16_name_decode_matches_rust_fixtures() raises:
    for row in sfnt_utf16_cases():
        var actual = decode_sfnt_utf16_be(row.raw)
        assert_equal(Bool(actual), Bool(row.expected))
        if Bool(actual) and Bool(row.expected):
            assert_equal(actual.value(), row.expected.value())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
