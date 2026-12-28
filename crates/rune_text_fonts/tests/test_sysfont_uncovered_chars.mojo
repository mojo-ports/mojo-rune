# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal
from rune_text_fonts.golden.golden_sysfont_uncovered_chars import windows_uncovered_char_cases
from rune_text_fonts.sysfont_uncovered_chars import windows_uncovered_chars_in_blobs

comptime ASSETS = "upstream/src/crates/rune-text-fonts/assets/"


def _read_file(path: String) raises -> List[UInt8]:
    with open(path, "r") as file:
        return file.read_bytes()


def test_windows_uncovered_character_scan_matches_rust() raises:
    for names, face_index, chars, expected in windows_uncovered_char_cases():
        var blobs = List[List[UInt8]]()
        for name in names:
            blobs.append(_read_file(ASSETS + name))
        assert_equal(windows_uncovered_chars_in_blobs(blobs, face_index, chars), expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
