# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_core_text_cache_policy import core_text_cache_policy_cases
from rune_text_fonts.sysfont_core_text_cache_policy import core_text_cached_family_files, core_text_cached_fallback_files


def test_core_text_cache_only_policy_matches_rust_cases() raises:
    for row in core_text_cache_policy_cases():
        var family = core_text_cached_family_files(row.names)
        var fallback = core_text_cached_fallback_files(row.chars)
        assert_equal(Bool(family), row.expect_family)
        assert_equal(Bool(fallback), row.expect_fallback)
        if Bool(family):
            assert_equal(len(family.value()), 0)
        if Bool(fallback):
            assert_equal(len(fallback.value()), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
