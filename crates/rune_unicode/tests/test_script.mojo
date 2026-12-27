# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unicode/tests/ucd_conformance.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for script discriminants and ISO 15924 tags."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_unicode.script import Script


def test_script_discriminants_and_unknown_fallback() raises:
    assert_equal(Script.COUNT, 213)
    assert_equal(Script.from_u8(0), Script.Common)
    assert_equal(Script.from_u8(25), Script.Latin)
    assert_equal(Script.from_u8(103), Script.Unknown)
    assert_equal(Script.from_u8(212), Script.TraditionalHanWithLatin)
    assert_equal(Script.from_u8(255), Script.Unknown)


def test_script_iso15924_tags() raises:
    assert_equal(Script.Common.iso15924_tag(), "Zyyy")
    assert_equal(Script.Inherited.iso15924_tag(), "Zinh")
    assert_equal(Script.Unknown.iso15924_tag(), "Zzzz")
    assert_equal(Script.Latin.iso15924_tag(), "Latn")
    assert_equal(Script.Arabic.iso15924_tag(), "Arab")
    assert_equal(Script.Han.iso15924_tag(), "Hani")
    assert_equal(Script.TaiYo.iso15924_tag(), "Tayo")
    assert_equal(Script.TraditionalHanWithLatin.iso15924_tag(), "Hntl")


def test_script_groups() raises:
    assert_true(Script.Common.is_neutral())
    assert_true(Script.Inherited.is_neutral())
    assert_true(Script.Unknown.is_neutral())
    assert_false(Script.Latin.is_neutral())
    assert_true(Script.Han.is_cjk())
    assert_true(Script.Hiragana.is_cjk())
    assert_true(Script.Katakana.is_cjk())
    assert_true(Script.Hangul.is_cjk())
    assert_true(Script.Bopomofo.is_cjk())
    assert_false(Script.Thai.is_cjk())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
