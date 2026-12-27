# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/src/percent.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_url.percent import UNRESERVED, PATH_SEGMENT, utf8_percent_encode, percent_decode_str


def test_percent_encoding() raises:
    assert_equal(utf8_percent_encode("a/é %", PATH_SEGMENT), "a%2F%C3%A9%20%25")
    assert_equal(utf8_percent_encode("AZaz09-._~", UNRESERVED), "AZaz09-._~")


def test_forgiving_decode() raises:
    var decoded = percent_decode_str("%41%G0+%")
    var expected = "A%G0+%".as_bytes()
    assert_equal(len(decoded), len(expected))
    for i in range(len(expected)):
        assert_equal(decoded[i], expected[i])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
