# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_core.svg_sanitize_types import SanitizedSvg, SvgDiagnostic, SvgDiagnosticKind


def test_diagnostic_context_and_display() raises:
    var plain = SvgDiagnostic.new(SvgDiagnosticKind.Empty, "empty SVG")
    assert_equal(plain.display(), "empty SVG")
    assert_equal(plain.element, None)
    assert_equal(plain.attribute, None)
    var on_element = SvgDiagnostic.on_element(
        SvgDiagnosticKind.DisallowedElement, "script", "element <script> is not allowed"
    )
    assert_equal(on_element.element, Optional[String]("script"))
    var on_attribute = SvgDiagnostic.on_attribute(
        SvgDiagnosticKind.DisallowedAttribute, "path", "onload", "attribute onload is not allowed"
    )
    assert_equal(on_attribute.element, Optional[String]("path"))
    assert_equal(on_attribute.attribute, Optional[String]("onload"))
    assert_equal(on_attribute.display(), "attribute onload is not allowed")


def test_sanitized_svg_preserves_all_result_fields() raises:
    var clean = SanitizedSvg(24.0, "<path d=\"M0 0\"/>", True, False)
    var same = SanitizedSvg(24.0, "<path d=\"M0 0\"/>", True, False)
    var different = SanitizedSvg(24.0, "<path d=\"M0 0\"/>", False, False)
    assert_equal(clean == same, True)
    assert_equal(clean.animated, True)
    assert_equal(clean.is_color, False)
    assert_equal(clean.body, "<path d=\"M0 0\"/>")
    assert_equal(clean == different, False)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
