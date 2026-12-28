# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_core.svg_scan import check_svg_control_bytes


def test_xml_control_allowlist_and_error_order() raises:
    assert_equal(check_svg_control_bytes("tab\t newline\n return\r"), None)
    assert_equal(check_svg_control_bytes("unicode: λ"), None)
    assert_equal(check_svg_control_bytes(String(unsafe_from_utf8=[65, 0, 66])), Optional[String]("SVG contains NUL byte"))
    assert_equal(
        check_svg_control_bytes(String(unsafe_from_utf8=[65, 7, 1])),
        Optional[String]("SVG contains disallowed control byte 0x07"),
    )
    assert_equal(
        check_svg_control_bytes(String(unsafe_from_utf8=[0x1F])),
        Optional[String]("SVG contains disallowed control byte 0x1f"),
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
