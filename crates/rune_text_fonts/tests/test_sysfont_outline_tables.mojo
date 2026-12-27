# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_outline_tables import outline_tables_cases
from rune_text_fonts.sysfont_outline_tables import has_supported_outline_table, is_supported_outline_table


def test_core_text_supported_outline_table_tags_match_rust_cases() raises:
    for row in outline_tables_cases():
        assert_equal(has_supported_outline_table(row.tags), row.expected)
    assert_equal(is_supported_outline_table(UInt32(0x676C7966)), True)
    assert_equal(is_supported_outline_table(UInt32(0x73626978)), False)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
