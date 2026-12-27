# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_text_types.tt_dynamic_icon_error import DynamicIconError


def test_dynamic_icon_error_display_text() raises:
    assert_equal(DynamicIconError.InvalidSvg("bad viewBox").display(), "invalid icon SVG: bad viewBox")
    assert_equal(DynamicIconError.ExceedsByteBudget(4097, 4096).display(), "dynamic icon size 4097 bytes exceeds cache budget 4096 bytes")
    assert_equal(DynamicIconError.ZeroCapacity().display(), "dynamic icon cache capacity is zero")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
