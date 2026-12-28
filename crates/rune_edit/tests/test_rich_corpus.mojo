# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/html/color_tests.rs
# (css_color_parser_covers_formats_named_table_and_rejects_unsafe_values) and the pure parts of
# crates/rune-edit/src/substitutions_tests.rs (flag defaults, predicates, text replacement table).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Not ported here: the TextEdit-based tests (color_tests.rs apart from the parser case; substitutions_tests.rs
# apart from the flag defaults). They need the TextEdit core, which is not in Mojo yet.
# The rich corpus replays (rich_tests.rs, 500 HTML fixtures) need the HTML parse and serialize parts (46.6, 46.7).
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_edit.color import named_color_at, named_color_count, normalize_hex, parse_css_color, parse_font_color
from rune_edit.substitutions import (
    QuoteStyle,
    TextReplacement,
    TextSubstitutions,
    has_period_preceding_char,
    is_opening_quote_context,
    is_replacement_boundary,
    is_replacement_prefix_boundary,
    match_text_replacement,
    smart_dash_match,
)


def _replacements() -> List[TextReplacement]:
    var t = List[TextReplacement]()
    t.append(TextReplacement.new("omw", "On my way!"))
    t.append(TextReplacement.new("ty", "thank you"))
    t.append(TextReplacement.new("mm", "mm"))
    t.append(TextReplacement.new("\u00e9", "e"))
    t.append(TextReplacement.new("", "z"))
    return t^


def test_named_table_is_sorted_and_round_trips_through_hex() raises:
    assert_equal(named_color_count(), 148)
    var prev = String("")
    for i in range(named_color_count()):
        var entry = named_color_at(i)
        assert_true(prev < entry[0], "named colors not sorted at " + entry[0])
        prev = entry[0]
        var rgb = entry[1]
        var hex = String("#")
        var digits = String("0123456789abcdef")
        var shift = 20
        while shift >= 0:
            var d = (rgb >> shift) & 15
            hex += String(digits[byte=d : d + 1])
            shift -= 4
        assert_equal(normalize_hex(hex), hex)
        assert_equal(parse_css_color(entry[0]), hex)


def test_css_color_parser_covers_formats_named_table_and_rejects_unsafe_values() raises:
    var cases = List[Tuple[String, String]]()
    cases.append(("#abc", "#aabbcc"))
    cases.append(("#AbC", "#aabbcc"))
    cases.append(("#123456", "#123456"))
    cases.append(("#123456 !important", "#123456"))
    cases.append(("#123456!IMPORTANT", "#123456"))
    cases.append(("#f0a8", "#ff00aa"))
    cases.append(("#f0a0", ""))
    cases.append(("#11223380", "#112233"))
    cases.append(("#11223300", ""))
    cases.append(("rgb(255, 0, 128)", "#ff0080"))
    cases.append(("RGB( 0 , 128 , 255 )", "#0080ff"))
    cases.append(("rgb(100%, 0%, 50%)", "#ff0080"))
    cases.append(("rgb(255 0 128)", "#ff0080"))
    cases.append(("rgb(255 0 128 / 0.5)", "#ff0080"))
    cases.append(("rgb(255 0 128 / 50%)", "#ff0080"))
    cases.append(("rgb(255 0 128 / 0)", ""))
    cases.append(("rgb(255 0 128 / 0%)", ""))
    cases.append(("rgba(29, 28, 29, 1)", "#1d1c1d"))
    cases.append(("rgba(29, 28, 29, 0)", ""))
    cases.append(("rgb(-10, 300, 127.6)", "#00ff80"))
    cases.append(("hsl(0, 100%, 50%)", "#ff0000"))
    cases.append(("hsl(120deg 100% 50%)", "#00ff00"))
    cases.append(("hsl(240 100% 50% / 1)", "#0000ff"))
    cases.append(("hsl(0.5turn 100% 50%)", "#00ffff"))
    cases.append(("hsla(210, 100%, 50%, 0)", ""))
    cases.append(("ReBeCcApUrPlE", "#663399"))
    cases.append(("crimson", "#dc143c"))
    cases.append(("darkslategrey", "#2f4f4f"))
    cases.append(("LIGHTGOLDENRODYELLOW", "#fafad2"))
    cases.append(("lightgoldenrodyellowx", ""))
    cases.append(("caf\u00e9", ""))
    cases.append(("currentColor", ""))
    cases.append(("transparent", ""))
    cases.append(("inherit", ""))
    cases.append(("initial", ""))
    cases.append(("unset", ""))
    cases.append(("revert", ""))
    cases.append(("var(--brand)", ""))
    cases.append(("rgb(var(--r), 0, 0)", ""))
    cases.append(("rgb(255, 0, 0 / 0.5)", ""))
    cases.append(("rgb(255, 0, 0,)", ""))
    cases.append(("rgb(NaN, 0, 0)", ""))
    cases.append(("notacolor", ""))
    cases.append(("", ""))
    for c in cases:
        assert_equal(parse_css_color(c[0]), c[1], "parse_css_color(" + c[0] + ")")

    # Legacy <font color> accepts bare 3- and 6-digit hex too.
    assert_equal(parse_font_color("ff00aa"), "#ff00aa")
    assert_equal(parse_font_color("F0A"), "#ff00aa")
    assert_equal(parse_font_color("navy"), "#000080")
    assert_equal(parse_font_color("currentColor"), "")


def test_substitution_flag_defaults_and_builders() raises:
    var none = TextSubstitutions.none()
    assert_false(none.any())
    assert_false(none.smart_quotes or none.smart_dashes or none.text_replacement or none.smart_period)
    assert_true(TextSubstitutions.prose().any())
    assert_true(TextSubstitutions.prose() == TextSubstitutions.all())
    var one = TextSubstitutions.none().with_smart_dashes(True)
    assert_true(one.smart_dashes)
    assert_false(one.smart_quotes)
    assert_true(one.any())


def test_quote_style_falls_back_to_english_for_empty_slots() raises:
    var english = QuoteStyle.english()
    assert_equal(english.double_quote(True), "\u201c")
    assert_equal(english.double_quote(False), "\u201d")
    assert_equal(english.single_quote(True), "\u2018")
    assert_equal(english.single_quote(False), "\u2019")
    var custom = QuoteStyle.from_quad(String(""), String("\u00bb"), String("\u2039"), String(""))
    assert_equal(custom.double_quote(True), "\u201c")
    assert_equal(custom.double_quote(False), "\u00bb")
    assert_equal(custom.single_quote(True), "\u2039")
    assert_equal(custom.single_quote(False), "\u2019")


def test_opening_quote_context() raises:
    assert_true(is_opening_quote_context(String("")))
    assert_false(is_opening_quote_context(String("a")))
    assert_true(is_opening_quote_context(String("a ")))
    assert_true(is_opening_quote_context(String("(")))
    assert_true(is_opening_quote_context(String("\u2013")))
    assert_true(is_opening_quote_context(String("\u201c")))
    assert_false(is_opening_quote_context(String("\u201d")))


def test_smart_dash_matches_double_hyphen_and_em_dash_cases() raises:
    var en = smart_dash_match(String("a-"), 2)
    assert_true(en[0])
    assert_equal(en[1], 1)
    assert_equal(en[2], "\u2013")
    var em_from_pair = smart_dash_match(String("a--"), 3)
    assert_true(em_from_pair[0])
    assert_equal(em_from_pair[1], 1)
    assert_equal(em_from_pair[2], "\u2014")
    var em_from_en = smart_dash_match(String("a\u2013"), 4)
    assert_true(em_from_en[0])
    assert_equal(em_from_en[1], 1)
    assert_equal(em_from_en[2], "\u2014")
    assert_false(smart_dash_match(String("a"), 1)[0])


def test_replacement_boundaries() raises:
    assert_true(is_replacement_boundary(32))
    assert_true(is_replacement_boundary(46))
    assert_true(is_replacement_boundary(0x201D))
    assert_false(is_replacement_boundary(97))
    assert_true(is_replacement_prefix_boundary(False, 0))
    assert_true(is_replacement_prefix_boundary(True, 40))
    assert_false(is_replacement_prefix_boundary(True, 97))


def test_text_replacement_matches_longest_key_on_a_boundary() raises:
    var table = _replacements()
    var hit = match_text_replacement(String("say omw"), table)
    assert_true(hit[0])
    assert_equal(hit[1], 4)
    assert_equal(hit[2], "On my way!")
    var start = match_text_replacement(String("omw"), table)
    assert_true(start[0])
    assert_equal(start[1], 0)
    assert_false(match_text_replacement(String("xomw"), table)[0])
    var nothing = match_text_replacement(String("hello"), table)
    assert_false(nothing[0])


def test_period_preceding_char() raises:
    assert_true(has_period_preceding_char(String("hello world"), 5))
    assert_false(has_period_preceding_char(String("a, b"), 2))
    assert_true(has_period_preceding_char(String("(x) y"), 3))
    assert_false(has_period_preceding_char(String("abc"), 1))
    assert_true(has_period_preceding_char(String("caf\u00e9 x"), 5))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
