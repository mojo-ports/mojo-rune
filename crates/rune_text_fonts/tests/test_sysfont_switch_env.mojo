# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/switch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_switch_env import system_fonts_env_cases
from rune_text_fonts.sysfont_switch_env import system_fonts_disabled_by_env


def test_system_font_environment_switch_matches_rust() raises:
    for value, expected in system_fonts_env_cases():
        assert_equal(system_fonts_disabled_by_env(value), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
