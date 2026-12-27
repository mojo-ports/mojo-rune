# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/css_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.engine_types import ByteTag, Feature
from rune_text_types.tt_css import (
    FontFamilyName,
    features_css,
    parse_css_feature_list,
    parse_css_features,
    parse_css_variation_list,
)
from rune_text_types.tt_locale import GenericFamily
from rune_text_types.tt_span import SpanStyle


def _check_named(entry: Optional[FontFamilyName], expected: String) raises:
    match entry.value():
        case FontFamilyName.Named(name):
            assert_equal(name, expected)
        case FontFamilyName.Generic(_):
            assert_true(False)


def _check_generic(entry: Optional[FontFamilyName], expected: GenericFamily) raises:
    match entry.value():
        case FontFamilyName.Named(_):
            assert_true(False)
        case FontFamilyName.Generic(family):
            assert_true(family == expected)


def _check_feature(entry: Feature, tag: String, value: UInt16) raises:
    var bytes = tag.as_bytes()
    assert_true(entry.tag == ByteTag(bytes[0], bytes[1], bytes[2], bytes[3]))
    assert_equal(entry.value, value)


def test_css_family_list_handles_quoted_unquoted_generics_and_escapes() raises:
    var parsed = FontFamilyName.parse_css_list(
        "Inter, \"IBM Plex Mono\", 'Apple Color Emoji', ui-monospace, sans-serif, Noto   Sans   JP,"
        " Noto Sans Symbols 2"
    )
    assert_equal(len(parsed), 7)
    _check_named(parsed[0], "Inter")
    _check_named(parsed[1], "IBM Plex Mono")
    _check_named(parsed[2], "Apple Color Emoji")
    _check_generic(parsed[3], GenericFamily.UiMonospace)
    _check_generic(parsed[4], GenericFamily.SansSerif)
    _check_named(parsed[5], "Noto Sans JP")
    _check_named(parsed[6], "Noto Sans Symbols 2")
    var quoted = FontFamilyName.parse_css_list("\"ui-monospace\", 'serif'")
    _check_named(quoted[0], "ui-monospace")
    _check_named(quoted[1], "serif")
    assert_false(Bool(FontFamilyName.parse_css_list(".SF NS")[0]))
    var escaped = FontFamilyName.parse_css_list('"A, \\"B\\"", Inter')
    _check_named(escaped[0], 'A, "B"')
    _check_named(escaped[1], "Inter")


def test_css_feature_list_handles_on_off_ints_normal_and_stop_at_error() raises:
    var entries = parse_css_feature_list("'tnum' 1, \"liga\" off, 'ss01' on, 'zero'")
    assert_equal(len(entries), 4)
    _check_feature(entries[0].value(), "tnum", 1)
    _check_feature(entries[1].value(), "liga", 0)
    _check_feature(entries[2].value(), "ss01", 1)
    _check_feature(entries[3].value(), "zero", 1)
    assert_equal(len(parse_css_feature_list("normal")), 0)
    var invalid = parse_css_feature_list("'tnum' 1, 'ss01' 99999, 'zero' 1")
    assert_equal(len(invalid), 3)
    _check_feature(invalid[0].value(), "tnum", 1)
    assert_false(Bool(invalid[1]))
    _check_feature(invalid[2].value(), "zero", 1)
    var flattened = parse_css_features("'tnum' 1, 'bad' 1, 'zero' 1, 'tnum' 3")
    assert_equal(len(flattened), 2)
    _check_feature(flattened[0], "tnum", 3)
    _check_feature(flattened[1], "zero", 1)
    var style = features_css(SpanStyle.new(0, 1), "'tnum' 3, 'bad' 1, 'zero' 0")
    _check_feature(style._features[0], "tnum", 3)
    _check_feature(style._features[1], "zero", 0)


def test_css_variation_list_handles_floats_normal_and_errors() raises:
    var entries = parse_css_variation_list("'wght' 550, \"opsz\" 14.5, 'slnt' -10")
    assert_equal(len(entries), 3)
    assert_equal(entries[0].value().value, Float32(550))
    assert_equal(entries[1].value().value, Float32(14.5))
    assert_equal(entries[2].value().value, Float32(-10))
    assert_equal(len(parse_css_variation_list("normal")), 0)
    assert_false(Bool(parse_css_variation_list("'wght'")[0]))
    assert_false(Bool(parse_css_variation_list("'wght' NaN")[0]))


def test_css_family_list_matches_ui_sans_serif_generic_and_escaped_commas() raises:
    var generics = FontFamilyName.parse_css_list("ui-sans-serif, UI-SANS-SERIF, ui-monospace")
    _check_generic(generics[0], GenericFamily.UiSansSerif)
    _check_generic(generics[1], GenericFamily.UiSansSerif)
    _check_generic(generics[2], GenericFamily.UiMonospace)
    var escaped = FontFamilyName.parse_css_list("Foo\\,Bar, serif")
    _check_named(escaped[0], "Foo,Bar")
    _check_generic(escaped[1], GenericFamily.Serif)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
