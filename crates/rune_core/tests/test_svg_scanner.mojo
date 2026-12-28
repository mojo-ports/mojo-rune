# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_core.svg_scanner import SvgAttribute, SvgScanner, SvgToken, SvgTokenKind
from rune_core.svg_sanitize_types import SvgDiagnostic, SvgDiagnosticKind


def _token() -> SvgToken:
    return SvgToken(SvgTokenKind.End, "", "", False, List[SvgAttribute]())


def _no_error(error: Optional[SvgDiagnostic]) -> Bool:
    if error:
        return False
    return True


def test_scanner_reads_open_close_tokens_and_decodes_attributes() raises:
    var scanner = SvgScanner.new(
        "<svg viewBox=\"0 0 2 2\"><path d='M0 0' title=\"a&amp;b\"/></svg>", 8
    )
    var token = _token()
    var error = scanner.next_token(token)
    assert_equal(_no_error(error), True)
    assert_equal(token.kind == SvgTokenKind.Open, True)
    assert_equal(token.name, "svg")
    assert_equal(token.attrs[0].name, "viewBox")
    assert_equal(token.attrs[0].value, "0 0 2 2")
    error = scanner.next_token(token)
    assert_equal(_no_error(error), True)
    assert_equal(token.kind == SvgTokenKind.Open, True)
    assert_equal(token.name, "path")
    assert_equal(token.self_closing, True)
    assert_equal(token.attrs[1].value, "a&b")
    error = scanner.next_token(token)
    assert_equal(_no_error(error), True)
    assert_equal(token.kind == SvgTokenKind.Close, True)
    assert_equal(token.name, "svg")
    error = scanner.next_token(token)
    assert_equal(_no_error(error), True)
    assert_equal(token.kind == SvgTokenKind.End, True)


def test_scanner_reports_open_tag_attribute_errors() raises:
    var scanner = SvgScanner.new("<path x='1' x='2'/>", 8)
    var token = _token()
    var error = scanner.next_token(token)
    assert_equal(error.value().kind == SvgDiagnosticKind.MalformedXml, True)
    assert_equal(error.value().display(), "duplicate attribute \"x\" on <path>")
    assert_equal(error.value().element, Optional[String]("path"))
    assert_equal(error.value().attribute, Optional[String]("x"))

    var limited = SvgScanner.new("<path a='1' b='2'/>", 1)
    var limit_error = limited.next_token(token)
    assert_equal(limit_error.value().kind == SvgDiagnosticKind.LimitExceeded, True)
    assert_equal(limit_error.value().display(), "too many attributes on <path> (limit 1)")

    var no_equals_scanner = SvgScanner.new("<path x/>", 8)
    var no_equals = no_equals_scanner.next_token(token)
    assert_equal(no_equals.value().display(), "expected '=' after attribute \"x\" on <path>")
    var unquoted_scanner = SvgScanner.new("<path x=1/>", 8)
    var unquoted = unquoted_scanner.next_token(token)
    assert_equal(unquoted.value().display(), "attribute \"x\" on <path> must be quoted")
    var raw_lt_scanner = SvgScanner.new("<path x='a<b'/>", 8)
    var raw_lt = raw_lt_scanner.next_token(token)
    assert_equal(raw_lt.value().display(), "unescaped '<' in attribute \"x\" on <path>")
    var unterminated_scanner = SvgScanner.new("<path x='a", 8)
    var unterminated = unterminated_scanner.next_token(token)
    assert_equal(unterminated.value().display(), "unterminated attribute \"x\" on <path>")
    var no_space_scanner = SvgScanner.new("<pathx='1'/>", 8)
    var no_space = no_space_scanner.next_token(token)
    assert_equal(no_space.value().display(), "missing whitespace before attribute on <pathx>")


def test_scanner_handles_comments_entities_and_prolog_rejection() raises:
    var scanner = SvgScanner.new("<?xml version='1.0'?><!--safe--><path title='&nope;' />", 8)
    var token = _token()
    var error = scanner.next_token(token)
    assert_equal(error.value().kind == SvgDiagnosticKind.DisallowedEntity, True)
    assert_equal(error.value().display(), "disallowed XML entity &nope;")
    var bad = SvgScanner.new("<!DOCTYPE svg>", 8)
    var bad_error = bad.next_token(token)
    assert_equal(bad_error.value().kind == SvgDiagnosticKind.DisallowedProlog, True)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
