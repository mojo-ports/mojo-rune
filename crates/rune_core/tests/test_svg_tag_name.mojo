# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_core.svg_tag_name import scan_svg_tag_name


def test_tag_name_scan_stops_and_checks_full_name() raises:
    var element = scan_svg_tag_name("path d=\"M0 0\"", 0)
    assert_equal(element.end, 4)
    assert_equal(element.valid, True)
    var attr = scan_svg_tag_name("aria-label=\"x\"", 0)
    assert_equal(attr.end, 10)
    assert_equal(attr.valid, True)
    var bad = scan_svg_tag_name("svg:bad?name>", 0)
    assert_equal(bad.end, 12)
    assert_equal(bad.valid, False)


def test_tag_name_scan_rejects_bad_start_and_handles_bounds() raises:
    assert_equal(scan_svg_tag_name("8path>", 0).valid, False)
    assert_equal(scan_svg_tag_name("/path>", 0).end, 0)
    var clamped = scan_svg_tag_name("path>", -7)
    assert_equal(clamped.end, 4)
    assert_equal(clamped.valid, True)
    assert_equal(scan_svg_tag_name("path>", 99).valid, False)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
