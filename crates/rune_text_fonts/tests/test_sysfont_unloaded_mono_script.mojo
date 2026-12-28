# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/coverage/load.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_unloaded_mono_script import unloaded_mono_script_cases
from rune_text_fonts.sysfont_unloaded_mono_script import has_unloaded_mono_script


def test_unloaded_monospace_script_mask_matches_rust() raises:
    for mask, indices, expected in unloaded_mono_script_cases():
        assert_equal(has_unloaded_mono_script(mask, indices), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
