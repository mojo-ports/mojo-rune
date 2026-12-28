# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_core.svg_attribute_safety import validate_svg_attribute_safety
from rune_core.svg_sanitize_types import SvgDiagnosticKind


def test_attribute_name_policy_checks_local_names_and_case() raises:
    assert_equal(validate_svg_attribute_safety("path", "d", "M0 0") == None, True)
    var event = validate_svg_attribute_safety("svg", "ONLOAD", "alert(1)")
    assert_equal(event.value().kind == SvgDiagnosticKind.DisallowedAttribute, True)
    assert_equal(event.value().display(), "disallowed attribute \"ONLOAD\" on <svg>")
    var namespaced_event = validate_svg_attribute_safety("path", "svg:onClick", "x")
    assert_equal(namespaced_event.value().kind == SvgDiagnosticKind.DisallowedAttribute, True)
    var namespaced_href = validate_svg_attribute_safety("path", "xlink:href", "#x")
    assert_equal(namespaced_href.value().display(), "disallowed attribute \"xlink:href\" on <path>")


def test_reference_scan_removes_ascii_space_controls_and_folds_case() raises:
    var script = validate_svg_attribute_safety("path", "aria-label", "java\tscript:alert(1)")
    assert_equal(script.value().kind == SvgDiagnosticKind.DisallowedReference, True)
    assert_equal(
        script.value().display(),
        "disallowed reference \"javascript:\" in attribute \"aria-label\" on <path>",
    )
    var url = validate_svg_attribute_safety("path", "style", "u r l (#paint)")
    assert_equal(url.value().display(), "disallowed reference \"url(\" in attribute \"style\" on <path>")
    assert_equal(validate_svg_attribute_safety("path", "aria-label", "safe text") == None, True)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
