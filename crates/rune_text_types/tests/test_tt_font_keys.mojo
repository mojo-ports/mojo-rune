# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_font_keys import normalize_emoji_family, normalize_family_feature_key, to_lowercase_owned


def test_unicode_lowercase_and_expansions() raises:
    assert_equal(to_lowercase_owned("ABC"), "abc")
    assert_equal(to_lowercase_owned("ÄΣİẞK"), "äσi̇ßk")
    assert_equal(to_lowercase_owned(""), "")


def test_family_feature_key_trim_quotes_and_empty() raises:
    assert_equal(normalize_family_feature_key("  \" Noto Sans \"  ").value(), "noto sans")
    assert_equal(normalize_family_feature_key("'İstanbul'").value(), "i̇stanbul")
    assert_false(Bool(normalize_family_feature_key("  ")))
    assert_equal(normalize_family_feature_key("Name"), normalize_family_feature_key(" name "))


def test_optional_emoji_family_normalization() raises:
    assert_equal(normalize_emoji_family(None), None)
    assert_false(Bool(normalize_emoji_family(Optional(" 	 "))))
    assert_equal(normalize_emoji_family(Optional("  Twemoji 17  ")).value(), "Twemoji 17")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
