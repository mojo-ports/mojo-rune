# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_core_text_outline_policy import core_text_outline_policy_cases
from rune_text_fonts.sysfont_core_text_outline_policy import is_unsupported_pingfang


def test_core_text_pingfang_outline_policy_matches_rust_cases() raises:
    for row in core_text_outline_policy_cases():
        assert_equal(
            is_unsupported_pingfang(row.family, row.path, row.has_supported_outlines),
            row.expected,
        )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
