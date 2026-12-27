# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/{installed_tests,fontconfig_tests}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.sys.info import CompilationTarget
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_fonts.sysfont_fontconfig import fc_face_index, fc_weight_to_css
from rune_text_fonts.sysfont_installed import (
    RawFamily,
    apple_weight_trait_to_css,
    count_mapped_chars,
    finalize,
    push_weight_range,
)
from rune_text_fonts.system_fonts import SystemFonts


def test_finalize_merges_filters_sorts_and_clamps() raises:
    var rows: List[RawFamily] = [
        RawFamily(" Zebra ", False, []),
        RawFamily("alpha", False, [50, 900]),
        RawFamily("ALPHA", True, [400, 950]),
        RawFamily(".Private", True, [500]),
        RawFamily(" ", False, []),
    ]
    var families = finalize(rows)
    assert_equal(len(families), 2)
    assert_equal(families[0].name, "alpha")
    assert_true(families[0].monospace)
    assert_equal(len(families[0].weights), 3)
    assert_equal(families[0].weights[0], 100)
    assert_equal(families[0].weights[1], 400)
    assert_equal(families[0].weights[2], 900)
    assert_equal(families[1].name, "Zebra")
    assert_false(families[1].monospace)
    assert_equal(families[1].weights[0], 400)


def test_platform_weight_metadata() raises:
    assert_equal(apple_weight_trait_to_css(-0.80), 100)
    assert_equal(apple_weight_trait_to_css(0.30), 600)
    assert_equal(apple_weight_trait_to_css(0.62), 900)
    var weights = List[UInt16]()
    push_weight_range(weights, 250, 680)
    push_weight_range(weights, 900, 100)
    assert_equal(len(weights), 4)
    assert_equal(weights[0], 300)
    assert_equal(weights[3], 600)
    assert_equal(fc_weight_to_css(80), 400)
    assert_equal(fc_weight_to_css(90), 450)
    assert_equal(fc_weight_to_css(215), 950)
    assert_equal(fc_face_index(-1), 0)
    assert_equal(fc_face_index(0x10453), 0x453)


def test_count_mapped_preserves_duplicates_and_rejects_bad_face() raises:
    var data = open("upstream/src/crates/rune/assets/Inter-Regular.ttf", "r").read_bytes()
    var chars: List[UInt32] = [0x41, 0x41, 0x10FFFF]
    assert_equal(count_mapped_chars(data.copy(), 0, chars).value(), 2)
    assert_false(Bool(count_mapped_chars(data^, 1, chars)))
    assert_false(Bool(count_mapped_chars([], 0, chars)))


def test_registry_coverage_respects_switch() raises:
    var system = SystemFonts()
    system.set_system_fonts(False)
    assert_false(system.system_fonts_enabled())
    assert_false(Bool(system.family_maps("Helvetica", 0x41)))
    system.set_system_fonts(True)
    assert_true(system.system_fonts_enabled())
    assert_false(Bool(system.family_maps(" ", 0x41)))
    assert_false(Bool(system.family_maps(".Rune Missing Family", 0x41)))
    comptime if CompilationTarget.is_macos():
        var files = system.installed_family_files("Helvetica")
        assert_true(len(files) > 0)
        assert_true(system.family_maps("Helvetica", 0x41).value())
        assert_false(system.family_maps("Helvetica", 0x10FFFF).value())
        assert_true(len(system.installed_families()) > 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
