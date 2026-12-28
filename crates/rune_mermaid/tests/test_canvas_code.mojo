# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-mermaid/src/canvas/code_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_true, assert_false, assert_equal
from rune_core.color import Color
from rune_core.tok import TextStyle
from rune_mermaid.canvas.code import split, reads_as_code


def _code_of(s: String) -> List[String]:
    var parts = split(s)
    var text = parts[0].copy()
    var out = List[String]()
    for r in parts[1].ranges:
        out.append(String(unsafe_from_utf8=text.as_bytes()[r.start : r.end]))
    return out^


def _text_of(text: String, start: Int, end: Int) -> String:
    return String(unsafe_from_utf8=text.as_bytes()[start:end])


def test_typescript_steps_read_as_code_as_a_whole() raises:
    var cases = List[String]()
    cases.append("tokens: readonly Token[]")
    cases.append("map((tok, i) => ...)")
    cases.append("past = tokens.slice(0, i + 1)")
    cases.append("scores = past.map(src => tok.isAmbiguous * src.isWater)")
    cases.append("weights = normalize(scores)")
    cases.append("delta = sum(weights[j] * past[j].isWater)")
    cases.append("{ ...tok, meansRiverEdge: tok.meansRiverEdge + delta }")
    cases.append("unavailableLayer")
    cases.append("fetch()")
    for s in cases:
        var parts = split(s)
        assert_true(parts[1].whole, s + " reads as code")
        assert_equal(parts[0], s)


def test_prose_stays_prose() raises:
    var cases = List[String]()
    cases.append("Event arrives")
    cases.append("Quiet for 25 s?")
    cases.append("Close stream")
    cases.append("location + project + worktree")
    cases.append("Retry (3x)")
    cases.append("Call fetch()")
    cases.append("x = 1")
    cases.append("e.g. later")
    cases.append("Version 2.5.1")
    cases.append("read / write")
    cases.append("iPhone and macOS")
    cases.append("and/or")
    for s in cases:
        assert_false(split(s)[1].whole, s + " is prose")
    assert_true(split("Event arrives")[1].is_empty())
    assert_true(split("Version 2.5.1")[1].is_empty())
    assert_true(split("iPhone and macOS")[1].is_empty())


def test_paths_and_identifiers_inside_prose_are_code() raises:
    var a = _code_of("environment.ts (available)")
    assert_equal(len(a), 1)
    assert_equal(a[0], "environment.ts")
    var b = _code_of("local.ts + files.ts (stream, realpath)")
    assert_equal(len(b), 2)
    assert_equal(b[0], "local.ts")
    assert_equal(b[1], "files.ts")
    var c = _code_of("host.ts \u2605")
    assert_equal(len(c), 1)
    assert_equal(c[0], "host.ts")
    var d = _code_of("Call fetch()")
    assert_equal(len(d), 1)
    assert_equal(d[0], "fetch()")
    var e = _code_of("GET /api/users")
    assert_equal(len(e), 1)
    assert_equal(e[0], "/api/users")
    assert_true(split("packages/core/src/environment")[1].whole)
    assert_true(split("workerd.ts")[1].whole)


def test_backticks_mark_code_and_are_taken_out() raises:
    var parts = split("reads `config.toml` then `init()`")
    assert_equal(parts[0], "reads config.toml then init()")
    var got = _code_of("reads `config.toml` then `init()`")
    assert_equal(len(got), 2)
    assert_equal(got[0], "config.toml")
    assert_equal(got[1], "init()")
    assert_false(parts[1].whole)
    var whole = split("`Plain words`")
    assert_equal(whole[0], "Plain words")
    assert_true(whole[1].whole)
    assert_equal(split("one ` tick")[0], "one ` tick")


def test_spans_are_mono_with_a_pill_only_inside_prose() raises:
    var font = TextStyle(13.0, 400.0)
    var bg = Color.WHITE().alpha(0.1)
    var part = split("environment.ts (available)")[1].copy()
    var s = part.spans(font, Optional[Color](bg))
    assert_true(s[0].mono)
    assert_true(s[0].bg.value() == bg)
    assert_true(s[0].size.value() == 12.0)
    var whole = split("weights = normalize(scores)")[1].copy()
    assert_false(whole.spans(font, Optional[Color](bg))[0].bg.__bool__())


def test_non_ascii_whitespace_keeps_valid_utf8_span_offsets() raises:
    var s = String("Billing\u202fAPI.ts")
    var parts = split(s)
    assert_equal(parts[0], s)
    var got = _code_of(s)
    assert_equal(len(got), 1)
    assert_equal(got[0], "API.ts")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
