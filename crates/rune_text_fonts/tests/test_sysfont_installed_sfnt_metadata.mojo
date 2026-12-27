# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_installed_sfnt_metadata import installed_sfnt_metadata_cases
from rune_text_fonts.sysfont_installed_sfnt_metadata import read_installed_sfnt_metadata


def test_installed_sfnt_metadata_matches_rust_fixtures() raises:
    for row in installed_sfnt_metadata_cases():
        var actual = read_installed_sfnt_metadata(row.data)
        assert_equal(Bool(actual), True)
        assert_equal(actual.value().family, row.family)
        assert_equal(Bool(actual.value().weight_class), Bool(row.weight))
        if Bool(row.weight):
            assert_equal(actual.value().weight_class.value(), row.weight.value())
        assert_equal(Bool(actual.value().wght_axis), Bool(row.axis))
        if Bool(row.axis):
            assert_equal(actual.value().wght_axis.value()[0], row.axis.value()[0])
            assert_equal(actual.value().wght_axis.value()[1], row.axis.value()[1])
        assert_equal(actual.value().monospace, row.monospace)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
