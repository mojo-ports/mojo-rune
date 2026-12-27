# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_core_text_lookup_policy import core_text_lookup_policy_cases
from rune_text_fonts.sysfont_core_text_lookup_policy import core_text_family_lookup_kind


def test_core_text_family_lookup_kind_matches_rust_cases() raises:
    for name, expected in core_text_lookup_policy_cases():
        assert_equal(core_text_family_lookup_kind(name), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
