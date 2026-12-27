# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/map_tests.rs (flatten cases)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for locale, direction, span flattening and spec types.

Run with `pixi run mojo run --Werror -I text_types -I core -I unicode -I motion text_types/test_tt_types.mojo`."""
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_core.color import Color
from rune_text_types.tt_locale import *
from rune_text_types.tt_direction import *
from rune_text_types.tt_span import *
from rune_text_types.tt_spec import *
from rune_text_types.tt_hints import common_start, common_end


def test_language_parse_canonicalizes() raises:
    var l = language_parse("zh_hant_tw").value()
    assert_equal(l.as_str(), "zh-Hant-TW")
    assert_equal(l.language(), "zh")
    assert_equal(l.script().value(), "Hant")
    assert_equal(l.region().value(), "TW")
    assert_equal(Language.parse("").err.message(), "invalid BCP-47 primary language subtag")
    assert_true(Language.parse("ab-cde").err == ParseLanguageError.InvalidRegion)
    assert_true(Language.parse("en--US").err == ParseLanguageError.InvalidSubtag)
    assert_equal(Language.UND().as_str(), "und")


def test_fallback_key_canonical_locale() raises:
    var hant = language_parse("zh-Hant").value()
    var k = FallbackKey(Script.from_str("Hani"), hant)
    assert_equal(k.locale_str().value(), "zh-TW")
    assert_false(k.is_default())
    var ar = FallbackKey(Script.from_str("Arab"), language_parse("ar").value())
    assert_equal(ar.locale_str().value(), "ar")
    assert_true(ar.is_default())
    var none = FallbackKey(Script.from_str("Latn"), language_parse("en").value())
    assert_false(none.is_tracked())


def test_direction_first_strong() raises:
    assert_true(Direction.of("hello").value() == Direction.Ltr)
    assert_true(Direction.of("שלום").value() == Direction.Rtl)
    assert_false(Bool(Direction.of("123")))
    var r = paragraph_ranges("a\r\nb\nc")
    assert_equal(len(r), 3)
    assert_equal(r[1][0], 3)


def test_flatten_spans_later_wins() raises:
    var spans = List[Span]()
    spans.append(Span(0, 5).bold())
    spans.append(Span(3, 8).with_italic())
    var f = flatten_spans(spans)
    assert_equal(len(f), 3)
    assert_true(f[0].end == 3 and not f[0].italic)
    assert_true(f[1].start == 3 and f[1].italic and f[1].weight.value() == 600.0)
    assert_true(f[2].start == 5 and f[2].end == 8)


def test_flatten_into_overlapping_matches_brute_force() raises:
    # upstream: overlapping_and_unsorted_preserve_later_wins_precedence
    var input = List[Tuple[Int, Int, Int]]()
    input.append((10, 20, 1))
    input.append((0, 15, 2))
    input.append((5, 12, 3))
    input.append((12, 18, 4))
    var flat = flatten_into(input)
    for at in range(24):
        var expected = -1
        for k in range(len(input) - 1, -1, -1):
            if input[k][0] <= at and at < input[k][1]:
                expected = input[k][2]
                break
        var got = -1
        for k in range(len(flat)):
            if flat[k][0] <= at and at < flat[k][1]:
                got = flat[k][2]
        assert_equal(got, expected)


def test_span_style_builders_and_flatten() raises:
    var s = SpanStyle(0, 4).family(SpanFamily.named("  ")).letter_spacing(Float32(1.5))
    assert_false(Bool(s.span_family()))
    assert_true(s.has_effect())
    var a = SpanStyle(0, 4).family(SpanFamily.Mono())
    var b = SpanStyle(4, 8).family(SpanFamily.Mono())
    var styles = List[SpanStyle]()
    styles.append(a^)
    styles.append(b^)
    var f = flatten_span_styles(styles)
    assert_equal(len(f), 1)
    assert_equal(Int(f[0].end()), 8)


def test_decoration_and_highlight_builders() raises:
    var d = TextDecoration.underline(1, 3).thickness(Float32(-1.0)).offset(Float32(2.0))
    assert_false(Bool(d.decoration_thickness()))
    assert_equal(d.decoration_offset().value(), 2.0)
    var h = TextHighlight.caret(2, Color(0.0, 0.0, 0.0, 1.0)).caret_width(Float32(1000.0))
    assert_true(h.is_caret())
    assert_equal(h.caret_width_pt, 64.0)


def test_spec_types() raises:
    var cols = TextColumns(3, 4.0).policy(ColumnPolicy.Sequential)
    assert_true(cols.is_active())
    assert_false(TextColumns(1, 4.0).policy(ColumnPolicy.Sequential).is_active())
    assert_true(HangingIndent.chars(0).is_none())
    assert_true(LineLayout.default().is_default())
    var ls = List[LineLayout]()
    ls.append(LineLayout(1.0, 0.0, False))
    ls.append(LineLayout.default())
    assert_equal(len(trim_line_layouts(ls)), 1)
    var o = MiddleTruncateOptions.new().path()
    assert_true(o.is_separator_cluster("/"))
    assert_false(o.is_separator_cluster("a"))


def test_common_start_end() raises:
    assert_equal(common_start("abc", "abd"), 2)
    assert_equal(common_end("xabc", "yabc"), 3)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
