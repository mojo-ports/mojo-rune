# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path/direct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_windows_sync_gate import windows_sync_gate_cases
from rune_text_fonts.sysfont_windows_sync_gate import should_sync_windows_primary


def test_windows_primary_sync_gate_matches_rust() raises:
    for async_enabled, counting, expected in windows_sync_gate_cases():
        assert_equal(should_sync_windows_primary(async_enabled, counting), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
