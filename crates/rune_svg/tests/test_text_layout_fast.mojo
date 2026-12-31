# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/text/layout_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported: fresh layout scratch, stream_svg_ws_into against a reference, multi-span carry and
# trailing trim. Not ported: warm_text_compile_scratch_reuses_buffers_across_elements_and_errors,
# which needs the text traversal, the Mojo rune_font shaping API and the compile engine.
from std.testing import TestSuite, assert_equal, assert_true

from rune_svg.compile_style import InheritedStyle
from rune_svg.text.layout import (
    WsStreamState,
    collapse_svg_ws_into,
    stream_svg_ws_into,
    trim_trailing_default_ws,
)
from rune_svg.text.layout_types import SpanRun
from rune_svg.text.scratch import TextCompileScratch


def _ref_stream(raw: String, preserve: Bool, mut started: Bool, mut prev_ws: Bool) -> String:
    """Char-level reference for stream_svg_ws_into (the upstream `ref_stream_svg_ws`)."""
    var out = String("")
    if preserve:
        var last_is_space = False
        var any = False
        for ch in raw.codepoint_slices():
            var c = String(ch)
            if c == "\r" or c == "\n" or c == "\t":
                out += " "
                last_is_space = True
            else:
                out += c
                last_is_space = c == " "
            any = True
        if any:
            started = True
            prev_ws = last_is_space
        return out
    for ch in raw.codepoint_slices():
        var c = String(ch)
        if c == "\r" or c == "\n":
            continue
        if c == " " or c == "\t":
            if started and not prev_ws:
                out += " "
                prev_ws = True
        else:
            out += c
            started = True
            prev_ws = False
    return out


def _check_stream_case(raw: String, preserve: Bool, started0: Bool, prev0: Bool) raises:
    var started = started0
    var prev = prev0
    var expected = _ref_stream(raw, preserve, started, prev)
    var state = WsStreamState()
    state.started_non_ws = started0
    state.prev_was_ws = prev0
    var arena = String("PREFIX:")
    var rng = stream_svg_ws_into(raw, preserve, state, arena)
    assert_true(arena.startswith("PREFIX:"))
    assert_equal(String(unsafe_from_utf8=arena.as_bytes()[rng[0] : rng[1]]), expected)
    assert_equal(state.started_non_ws, started)
    assert_equal(state.prev_was_ws, prev)


def test_fresh_text_compile_scratch_layout_is_empty() raises:
    """Layout rule: the Rust capacity-zero check becomes a value check on the empty containers."""
    var scratch = TextCompileScratch.new()
    assert_equal(len(scratch.layout.runs), 0)
    assert_equal(scratch.layout.text_arena.byte_length(), 0)
    assert_equal(len(scratch.layout.chunk_items), 0)
    assert_equal(len(scratch.layout.chunks), 0)
    assert_equal(len(scratch.layout.ancestors), 0)
    assert_equal(len(scratch.layout.stack), 0)
    assert_true(not scratch.layout.css_scratch)


def test_stream_svg_ws_into_matches_reference_across_controls_crlf_and_utf8() raises:
    var cases = List[String]()
    cases.append("")
    cases.append(" ")
    cases.append("\t")
    cases.append("\r")
    cases.append("\n")
    cases.append("\r\n")
    cases.append("\n\r")
    cases.append("\r\n\t ")
    cases.append("a")
    cases.append("a\nb")
    cases.append("a\r\nb")
    cases.append("  a   b  ")
    cases.append("1234567")
    cases.append("12345678")
    cases.append("123456789")
    cases.append("1234567\n8")
    cases.append("12345678\r\n9")
    cases.append("\t2345678")
    cases.append("       8")
    cases.append("abcdefghijklmno ")
    cases.append("abcdefghijklmno\t")
    cases.append("1234567é")
    cases.append("123456🦀 ")
    cases.append("café \t naïve\r\n日本語  🦀🚀\u00a0\u2003end")
    cases.append("0123456789abcdef\r\n\t ghijklmnopqrstuvwxyz")
    for b in range(0x21):
        var ch = chr(b)
        cases.append(String(ch))
        cases.append("abcdefg" + String(ch) + "hijklmno")
        cases.append(" " + String(ch) + "\r\n\t" + String(ch) + " ")

    for raw in cases:
        for preserve in [False, True]:
            for started in [False, True]:
                for prev_ws in [False, True]:
                    _check_stream_case(raw, preserve, started, prev_ws)


def test_stream_svg_ws_into_multi_span_carry_matches_reference() raises:
    """Whitespace state carries across spans; a span boundary never doubles a space."""
    var arena = String("")
    var state = WsStreamState()
    var r1 = stream_svg_ws_into("a ", False, state, arena)
    var r2 = stream_svg_ws_into("  b", False, state, arena)
    assert_equal(String(unsafe_from_utf8=arena.as_bytes()[r1[0] : r1[1]]), "a ")
    assert_equal(String(unsafe_from_utf8=arena.as_bytes()[r2[0] : r2[1]]), "b")
    assert_equal(arena, "a b")


def test_collapse_svg_ws_trims_trailing_default_space() raises:
    var arena = String("P:")
    var rng = collapse_svg_ws_into("  a   b  ", False, arena)
    assert_equal(String(unsafe_from_utf8=arena.as_bytes()[rng[0] : rng[1]]), "a b")
    assert_equal(arena, "P:a b")


def test_trim_trailing_default_ws_stops_without_truncating_sentinel() raises:
    var style = InheritedStyle.root(SIMD[DType.uint8, 4](0, 0, 0, 255))
    var arena = String("Hi   KEEP")
    var runs = List[SpanRun]()
    runs.append(SpanRun(0, 5, style.copy(), False, 0.0, False, 0.0, 0.0, 0.0))
    trim_trailing_default_ws(runs, arena)
    assert_equal(runs[0].text_start, 0)
    assert_equal(runs[0].text_end, 2)
    assert_equal(arena, "Hi   KEEP")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
