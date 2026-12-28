# Ported from Rune (https://github.com/anomalyco/rune), system_fonts.rs symbol family policy.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal

from rune_text_fonts.golden.golden_sysfont_50_family_parity import rust_linux_symbol_families
from rune_text_fonts.sysfont_linux_symbol_families import linux_symbol_family_names


def test_linux_symbol_family_candidates_match_rust_order() raises:
    assert_equal(linux_symbol_family_names(), rust_linux_symbol_families())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
