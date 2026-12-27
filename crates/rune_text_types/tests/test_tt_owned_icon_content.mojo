# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from std.testing import TestSuite, assert_false, assert_true
from rune_text_types.tt_owned_icon_content import OwnedIconContent


def test_same_content_checks_name_body_and_canonical_view() raises:
    var base = OwnedIconContent("star", 24.0, "<path/>")
    assert_true(base.same_content(OwnedIconContent("star", 24.0, "<path/>")))
    assert_false(base.same_content(OwnedIconContent("heart", 24.0, "<path/>")))
    assert_false(base.same_content(OwnedIconContent("star", 24.0, "<circle/>")))
    assert_false(base.same_content(OwnedIconContent("star", 25.0, "<path/>")))


def test_zero_and_nan_view_bits_are_canonicalized() raises:
    var positive_zero = OwnedIconContent("a", 0.0, "x")
    var negative_zero = OwnedIconContent("a", -0.0, "x")
    assert_true(positive_zero.same_content(negative_zero))
    var nan_a = bitcast[DType.float32](UInt32(0x7FC00001))
    var nan_b = bitcast[DType.float32](UInt32(0xFFC00002))
    assert_true(OwnedIconContent("a", nan_a, "x").same_content(OwnedIconContent("a", nan_b, "x")))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
