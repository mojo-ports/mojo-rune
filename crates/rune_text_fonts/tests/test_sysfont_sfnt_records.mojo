# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_sfnt_records import sfnt_records_cases
from rune_text_fonts.sysfont_sfnt_records import sfnt_table_records


def test_sfnt_table_directory_reader_matches_rust_fixtures() raises:
    for row in sfnt_records_cases():
        var actual = sfnt_table_records(row.data, row.index)
        assert_equal(Bool(actual), Bool(row.expected))
        if Bool(actual) and Bool(row.expected):
            assert_equal(actual.value(), row.expected.value())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
