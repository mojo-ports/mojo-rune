# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_os2_metadata import os2_metadata_cases
from rune_text_fonts.sysfont_os2_metadata import read_os2_metadata


def test_os2_metadata_matches_rust_fixtures() raises:
    for row in os2_metadata_cases():
        var actual = read_os2_metadata(row.table)
        assert_equal(Bool(actual.weight_class), Bool(row.weight))
        if Bool(actual.weight_class) and Bool(row.weight):
            assert_equal(actual.weight_class.value(), row.weight.value())
        assert_equal(actual.monospace, row.monospace)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
