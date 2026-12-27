# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/loaded_files.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_loaded_file_state import loaded_file_state_expected, loaded_file_state_ids
from rune_text_fonts.sysfont_loaded_file_state import LoadedSystemFileState


def test_loaded_file_path_state_matches_rust_cases() raises:
    var ids = loaded_file_state_ids()
    var expected = loaded_file_state_expected()
    var state = LoadedSystemFileState()
    assert_equal(state.load_path("/Fonts/A.ttc", ids[0]), expected[0])
    assert_equal(state.load_path("/Fonts/B.ttc", ids[1]), expected[1])
    assert_equal(state.load_path("/Fonts//./A.ttc", ids[2]), expected[2])
    assert_equal(state.load_path("/Fonts/missing.ttc", ids[3]), expected[3])
    assert_equal(state.load_path("/Fonts/missing.ttc", ids[4]), expected[4])
    assert_equal(state.file_count(), 3)
    assert_equal(state.registered_file_count(), 2)
    assert_equal(state.cached_family_ids(), [UInt32(1), UInt32(2), UInt32(3)])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
