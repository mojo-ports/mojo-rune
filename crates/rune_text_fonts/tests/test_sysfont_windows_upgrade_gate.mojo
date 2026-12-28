# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/direct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_windows_upgrade_gate import windows_upgrade_gate_cases
from rune_text_fonts.sysfont_windows_upgrade_gate import windows_direct_upgrade_decision


def test_windows_direct_family_upgrade_gate_matches_rust() raises:
    for mask, bit, name, installed, enqueue_ok, expected in windows_upgrade_gate_cases():
        assert_equal(windows_direct_upgrade_decision(mask, bit, name, installed, enqueue_ok), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
