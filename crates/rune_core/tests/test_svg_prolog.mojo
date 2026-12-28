# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_core.svg_prolog import validate_xml_declaration
from rune_core.svg_sanitize_types import SvgDiagnosticKind


def _has_error(input: String) -> Bool:
    var result = validate_xml_declaration(input)
    if result:
        return True
    return False


def test_valid_xml_declarations() raises:
    assert_equal(_has_error("xml version=\"1.0\""), False)
    assert_equal(_has_error("xml version='1.1' encoding=\"UTF-8\" standalone='yes'"), False)
    assert_equal(_has_error("xml version=\"1.0\" encoding='ascii'"), False)


def test_invalid_xml_declarations_keep_upstream_diagnostics() raises:
    var wrong_target = validate_xml_declaration("xml-stylesheet href='x'")
    assert_equal(wrong_target.value().kind == SvgDiagnosticKind.DisallowedProlog, True)
    assert_equal(wrong_target.value().display(), "XML processing instruction is not allowed")
    var no_version = validate_xml_declaration("xml encoding='utf-8'")
    assert_equal(no_version.value().display(), "XML declaration missing version")
    var duplicate = validate_xml_declaration("xml version='1.0' version='1.1'")
    assert_equal(duplicate.value().display(), "disallowed XML declaration parameter \"version\"")
    var unquoted = validate_xml_declaration("xml version=1.0")
    assert_equal(unquoted.value().display(), "malformed XML declaration attribute")
    var unterminated = validate_xml_declaration("xml version='1.0")
    assert_equal(unterminated.value().kind == SvgDiagnosticKind.MalformedXml, True)
    assert_equal(unterminated.value().display(), "unterminated XML declaration attribute")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
