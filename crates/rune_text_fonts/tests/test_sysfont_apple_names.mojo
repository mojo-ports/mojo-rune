# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/apple_names.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_fonts.golden.golden_sysfont_apple_names import system_family_cases
from rune_text_fonts.sysfont_apple_names import (
    SYSTEM_UI_SIBLING,
    is_hidden,
    is_last_resort,
    sibling_file,
    system_face_suffix,
    system_family,
)


def test_system_family_aliases_and_rejections_match_rust_cases() raises:
    for name, expected in system_family_cases():
        var actual = system_family(name)
        assert_equal(Bool(actual), Bool(expected))
        if Bool(actual) and Bool(expected):
            assert_equal(actual.value().kind, expected.value().kind)
            assert_equal(actual.value().sibling, expected.value().sibling)
    var rounded = system_family(".SF NS Rounded")
    assert_true(Bool(rounded))
    assert_equal(rounded.value().kind, SYSTEM_UI_SIBLING)


def test_sibling_filename_and_hidden_family_rules() raises:
    assert_equal(sibling_file("SFNS", "Mono"), "SFNSMono.ttf")
    assert_equal(sibling_file("SFUI", "SymbolsDisplay"), "SFUISymbolsDisplay.ttf")
    assert_true(is_hidden(".SF Arabic"))
    assert_true(is_hidden(".Hiragino Kaku Gothic Interface"))
    assert_false(is_hidden("PingFang SC"))
    assert_true(is_last_resort("LastResort"))
    assert_true(is_last_resort(".LastResort"))
    assert_false(is_last_resort("LastResort Sans"))


def test_face_suffix_keeps_ui_distinct_from_siblings() raises:
    var ui = system_family(".SF UI")
    var mono = system_family(".SF NS Mono")
    var sibling = system_family(".SF UI Compact Rounded")
    assert_false(Bool(system_face_suffix(ui.value())))
    assert_equal(system_face_suffix(mono.value()).value(), "Mono")
    assert_equal(sibling.value().sibling, "Compact Rounded")
    assert_equal(system_face_suffix(sibling.value()).value(), "CompactRounded")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
