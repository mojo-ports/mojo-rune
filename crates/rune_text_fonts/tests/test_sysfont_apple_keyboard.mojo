# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/keyboard.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_apple_keyboard import apple_ui_symbol_cases
from rune_text_fonts.sysfont_apple_keyboard import prefers_apple_ui_symbol


def test_apple_ui_symbol_preference_matches_rust_golden() raises:
    for ch, expected in apple_ui_symbol_cases():
        assert_equal(prefers_apple_ui_symbol(ch), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
