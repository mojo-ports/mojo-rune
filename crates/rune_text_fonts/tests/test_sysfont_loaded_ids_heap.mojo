# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/loaded_files.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_loaded_ids_heap import loaded_ids_heap_cases
from rune_text_fonts.sysfont_loaded_ids_heap import cached_family_ids_heap_bytes_64


def test_loaded_family_id_slice_heap_estimate_matches_rust_64_bit() raises:
    for ids, expected in loaded_ids_heap_cases():
        assert_equal(cached_family_ids_heap_bytes_64(ids), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
