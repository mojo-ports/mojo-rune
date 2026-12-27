# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_face_rank import installed_face_rank_cases
from rune_text_fonts.sysfont_face_rank import installed_face_rank


def test_installed_face_ranking_matches_rust_cases() raises:
    for matches, style, width, weight, expected in installed_face_rank_cases():
        assert_equal(installed_face_rank(matches, style, width, weight), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
