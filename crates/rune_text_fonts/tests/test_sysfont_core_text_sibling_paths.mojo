# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_core_text_sibling_paths import core_text_sibling_paths_cases
from rune_text_fonts.sysfont_apple_names import SystemFace
from rune_text_fonts.sysfont_core_text_sibling_paths import core_text_system_face_paths


def test_core_text_sibling_path_policy_matches_rust_cases() raises:
    for row in core_text_sibling_paths_cases():
        var italic = Optional[String](row.italic_path) if row.italic_path else Optional[String]()
        var face = SystemFace(row.kind, row.sibling)
        assert_equal(
            core_text_system_face_paths(face, row.ui_path, italic, row.available_paths),
            row.expected,
        )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
