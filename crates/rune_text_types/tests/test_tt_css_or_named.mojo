# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.tt_locale import GenericFamily
from rune_text_types.tt_css_or_named import css_or_named


def test_css_families_keep_named_and_generic_entries() raises:
    var parsed = css_or_named("Inter, serif")
    assert_equal(len(parsed), 2)
    match parsed[0]:
        case FontFamilyName.Named(name):
            assert_equal(name, "Inter")
        case FontFamilyName.Generic(_):
            assert_equal(True, False)
    match parsed[1]:
        case FontFamilyName.Generic(family):
            assert_equal(family.index(), GenericFamily.Serif.index())
        case FontFamilyName.Named(_):
            assert_equal(True, False)


def test_literal_fallback_and_empty_failure_lists() raises:
    var hidden = css_or_named(".SF NS")
    assert_equal(len(hidden), 1)
    match hidden[0]:
        case FontFamilyName.Named(name):
            assert_equal(name, ".SF NS")
        case FontFamilyName.Generic(_):
            assert_equal(True, False)
    assert_equal(len(css_or_named("initial")), 1)
    assert_equal(len(css_or_named("  ")), 0)
    assert_equal(len(css_or_named(",,")), 0)


def test_quoted_comma_name_uses_css_parser() raises:
    var parsed = css_or_named("\"A, B\"")
    assert_equal(len(parsed), 1)
    match parsed[0]:
        case FontFamilyName.Named(name):
            assert_equal(name, "A, B")
        case FontFamilyName.Generic(_):
            assert_equal(True, False)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
