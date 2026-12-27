# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_sfnt_name_rank import sfnt_name_rank_cases
from rune_text_fonts.sysfont_sfnt_name_rank import sfnt_name_record_rank


def test_sfnt_name_record_rank_matches_rust_cases() raises:
    for platform, encoding, language, name_id, expected in sfnt_name_rank_cases():
        var actual = sfnt_name_record_rank(platform, encoding, language, name_id)
        assert_equal(Bool(actual), Bool(expected))
        if Bool(actual) and Bool(expected):
            assert_equal(actual.value(), expected.value())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
