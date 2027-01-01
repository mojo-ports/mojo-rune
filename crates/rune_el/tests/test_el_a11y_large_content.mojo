# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/a11y/large_content.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_el.el.a11y.large_content import LargeContentSpec


def test_empty_title_normalizes_to_none() raises:
    var s = LargeContentSpec("", False)
    assert_true(s.title_text() is None)
    assert_true(s.is_empty())


def test_title_and_icon_presence() raises:
    var s = LargeContentSpec("Home", False)
    assert_equal(s.title_text().value(), "Home")
    assert_false(s.icon_present())
    assert_false(s.is_empty())
    var icon_only = LargeContentSpec("", True)
    assert_true(icon_only.title_text() is None)
    assert_true(icon_only.icon_present())
    assert_false(icon_only.is_empty())


def test_static_constructor_matches_owned() raises:
    assert_true(LargeContentSpec.from_static("Tab", False) == LargeContentSpec("Tab", False))
    assert_false(LargeContentSpec.from_static("Tab", False) == LargeContentSpec("Tab", True))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
