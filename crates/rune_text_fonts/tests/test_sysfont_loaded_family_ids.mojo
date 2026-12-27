# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/loaded_files.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_loaded_family_ids import loaded_family_ids_cases
from rune_text_fonts.sysfont_loaded_family_ids import extend_cached_family_ids


def test_loaded_family_id_cache_extension_matches_rust_cases() raises:
    for row in loaded_family_ids_cases():
        assert_equal(extend_cached_family_ids(row.cached, row.added), row.expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
