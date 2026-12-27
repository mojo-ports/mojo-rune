# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_fvar_weight_axis import fvar_weight_axis_cases
from rune_text_fonts.sysfont_fvar_weight_axis import fvar_wght_axis


def test_fvar_weight_axis_matches_rust_fixtures() raises:
    for row in fvar_weight_axis_cases():
        var actual = fvar_wght_axis(row.table)
        assert_equal(Bool(actual), Bool(row.expected))
        if Bool(actual) and Bool(row.expected):
            assert_equal(actual.value()[0], row.expected.value()[0])
            assert_equal(actual.value()[1], row.expected.value()[1])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
