# Ported from Rune (https://github.com/anomalyco/rune), system_fonts/installed.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.sys.info import CompilationTarget
from std.testing import TestSuite, assert_equal, assert_true

from rune_text_fonts.golden.golden_sysfont_50_family_parity import system_font_50_cases
from rune_text_fonts.system_fonts import SystemFonts


def _fnv64(bytes: List[UInt8]) -> UInt64:
    var hash: UInt64 = 0xcbf29ce484222325
    for byte in bytes:
        hash = (hash ^ UInt64(byte)) * UInt64(0x100000001b3)
    return hash


def test_core_text_first_50_family_metadata_and_default_face_coverage_match_rust() raises:
    comptime if CompilationTarget.is_macos():
        var system = SystemFonts()
        var actual = system.installed_families()
        var cases = system_font_50_cases()
        assert_true(len(cases) == 50)
        assert_true(len(actual) >= 50)
        var chars: List[UInt32] = [UInt32(65), UInt32(97), UInt32(48), UInt32(0x4E2D), UInt32(0x3042), UInt32(0x1F600)]
        for i in range(50):
            var name = cases[i][0]
            var monospace = cases[i][1]
            var weights = cases[i][2].copy()
            var coverage = cases[i][3]
            var expected_face_index = cases[i][4]
            var expected_face_hash = cases[i][5]
            assert_equal(actual[i].name, name)
            assert_equal(actual[i].monospace, monospace)
            assert_equal(actual[i].weights, weights)
            assert_equal(system.family_coverage(name, chars), coverage)
            var face = system.default_face(name)
            assert_true(Bool(face))
            assert_equal(face.value().index, expected_face_index)
            var data = open(face.value().path, "r").read_bytes()
            assert_equal(_fnv64(data), expected_face_hash)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
