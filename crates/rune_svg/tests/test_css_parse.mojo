# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/css/parse_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Not ported (no Mojo counterpart, or only Rust allocation/pointer detail):
#   eq_byte_is_carry_free_across_all_bytes_and_lanes is ported as
#   test_find_any_matches_every_byte_value_at_every_lane (the scanner's public-behaviour analogue;
#   the SWAR word helper itself has no Mojo counterpart because Mojo scans bytes directly),
#   the Cow::Borrowed pointer checks in comment_free_and_quoted_only_inputs_borrow_without_allocating,
#   strip_css_comments_into buffer-reuse checks, and the Vec capacity checks in
#   single_and_last_selector_move_declarations_without_cloning.
from std.testing import TestSuite, assert_equal, assert_true

from rune_svg.css_parse import (
    Declaration,
    SheetBudget,
    StyleRule,
    _find2,
    _find4,
    _find_unquoted_comment,
    _skip_at_rule,
    _skip_quoted,
    parse_inline_style,
    parse_stylesheet,
    split_top_level,
    strip_css_comments,
    validate_inline_style_budget,
)
from rune_svg.css_props import PROP_FILL
from rune_svg.limits import MAX_CSS_EXPANDED_DECLARATIONS, MAX_CSS_RULES


def _split_all(s: String, delim: UInt8) -> List[String]:
    return split_top_level(s, delim)


def _expect_split(s: String, delim: UInt8, want: List[String]) raises:
    var got = _split_all(s, delim)
    assert_equal(len(got), len(want), "split count for " + s)
    for i in range(len(want)):
        assert_equal(got[i], want[i], "split part " + String(i) + " of " + s)


def _expect_stripped(input: String, want: String) raises:
    assert_equal(strip_css_comments(input), want, "strip_css_comments(" + input + ")")


def _parse_rules(css: String) raises -> Tuple[List[StyleRule], SheetBudget]:
    var rules = List[StyleRule]()
    var budget = SheetBudget.new()
    parse_stylesheet(css, rules, budget)
    return (rules^, budget)


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def test_find_any_and_skip_quoted_cover_alignments() raises:
    for prefix in range(25):
        for suffix in range(25):
            var buf = List[UInt8](length=prefix + 1 + suffix, fill=97)
            buf[prefix] = 44
            assert_equal(_find2(Span(buf), 0, 44, 59), prefix)
            assert_equal(_find2(Span(buf), 0, 123, 125), len(buf))
            if prefix > 0:
                buf[prefix - 1] = 0xFF
            if suffix > 0:
                buf[prefix + 1] = 0x80
            assert_equal(_find4(Span(buf), 0, 44, 59, 40, 41), prefix)

    assert_equal(_skip_quoted(Span(_bytes("abc\"def")), 0, 34), 4)
    assert_equal(_skip_quoted(Span(_bytes("ab\\\"cd\"ef")), 0, 34), 7)
    assert_equal(_skip_quoted(Span(_bytes("ab\\\\\"cd")), 0, 34), 5)
    assert_equal(_skip_quoted(Span(_bytes("unterminated\\")), 0, 34), 13)
    assert_equal(_skip_quoted(Span(_bytes("unterminated")), 0, 39), 12)
    assert_equal(_skip_quoted(Span(_bytes("x\\\u00e9\"")), 0, 34), 5)


def test_comment_free_and_quoted_only_inputs_unchanged() raises:
    var cases = List[String]()
    cases += [
        "",
        "/",
        "//",
        "*/",
        "a */ b",
        "rect { fill: #ff0000; stroke-width: 2; }",
        "text { font-family: \"/* not a comment */\", '/* also quoted */'; }",
        "text { content: \"\\\"/* still quoted */\\\"\"; }",
        "text { font-family: \"日本語 /* 中文 */\", '🎨'; }",
        "text { content: \"unclosed /*",
        "text { content: \"trailing escape \\\" /*",
    ]
    for item in cases:
        _expect_stripped(item, item)
        assert_equal(_find_unquoted_comment(Span(_bytes(item)), 0), -1, item)

    var sb = SheetBudget.new()
    var raw = "fill: red; font-family: \"/* safe */\";"
    assert_equal(validate_inline_style_budget(raw, sb), 2)


def test_strip_css_comments_handles_delimiters_quotes_escapes_and_eof() raises:
    _expect_stripped("/*", " ")
    _expect_stripped("/*/", " ")
    _expect_stripped("/**/", " ")
    _expect_stripped("/***/", " ")
    _expect_stripped("/**//**/", "  ")
    _expect_stripped("/**//**//**/", "   ")
    _expect_stripped("/* /* nested */ tail */", "  tail */")
    _expect_stripped("a/*b*/c", "a c")
    _expect_stripped("a /*/ b", "a  ")
    _expect_stripped("a /*/ */ b", "a   b")
    _expect_stripped("a /* unclosed", "a  ")
    _expect_stripped("a /* *", "a  ")
    _expect_stripped("/* lead */ a /* mid */ b /* trail */", "  a   b  ")
    _expect_stripped("a \"/* keep */\" /* drop */ b", "a \"/* keep */\"   b")
    _expect_stripped("a '/* keep */' /* drop */ b", "a '/* keep */'   b")
    _expect_stripped("a \"x\\\"/* keep */\" /* drop */", "a \"x\\\"/* keep */\"  ")
    _expect_stripped("a \"x\\\\\" /* drop */", "a \"x\\\\\"  ")
    _expect_stripped("a \"Café \\é /*\" /* drop */", "a \"Café \\é /*\"  ")
    _expect_stripped("a \"/* only\" b/c d/", "a \"/* only\" b/c d/")
    _expect_stripped("a '/*' /* unclosed", "a '/*'  ")

    var decls = parse_inline_style("/* c */ fill: red; font-family: \"/* q */\";")
    assert_equal(len(decls), 2)
    assert_equal(decls[0].prop, PROP_FILL)
    assert_equal(decls[0].value, "red")
    assert_equal(decls[1].value, "\"/* q */\"")


def test_multi_selector_declaration_counts_and_values() raises:
    var body = "fill: red; stroke: blue; opacity: 0.5;"
    var single = _parse_rules("rect { " + body + " }")
    assert_equal(len(single[0]), 1)
    assert_equal(single[1].rules, 1)
    assert_equal(single[1].expanded_decls, 3)
    assert_equal(len(single[0][0].declarations), 3)

    var five = _parse_rules("circle { fill: red; stroke: blue; opacity: 1; visibility: visible; display: inline; }")
    assert_equal(len(five[0][0].declarations), 5)

    var multi = _parse_rules("rect, circle, path { " + body + " }")
    assert_equal(len(multi[0]), 3)
    assert_equal(multi[1].rules, 3)
    assert_equal(multi[1].expanded_decls, 9)
    var tags: List[String] = ["rect", "circle", "path"]
    for idx in range(3):
        var rule = multi[0][idx].copy()
        assert_equal(rule.source_order, idx)
        assert_equal(len(rule.declarations), 3)
        assert_equal(rule.declarations[0].value, "red")
        assert_equal(rule.selector.parts[0].tag, tags[idx])

    var variants: List[String] = [
        "rect, , { " + body + " }",
        " , rect { " + body + " }",
        "rect, ., #, rect > { " + body + " }",
        "., rect, , /* gone */ { " + body + " }",
    ]
    for css in variants:
        var r = _parse_rules(css)
        assert_equal(len(r[0]), 1, css)
        assert_equal(r[1].rules, 1, css)
        assert_equal(r[0][0].selector.parts[0].tag, "rect")


def test_empty_selectors_empty_bodies_and_budgets_match_contract() raises:
    var e = _parse_rules("rect, circle { }")
    assert_equal(len(e[0]), 0)
    assert_equal(e[1].rules, 2)
    assert_equal(e[1].expanded_decls, 0)

    var blank = _parse_rules("   { fill: red; } , , { stroke: blue; }")
    assert_equal(len(blank[0]), 0)
    assert_equal(blank[1].rules, 1)

    var rules = List[StyleRule]()
    var cap_rules = SheetBudget.new()
    cap_rules.rules = MAX_CSS_RULES - 1
    var raised = False
    try:
        parse_stylesheet("a, b { fill: red; }", rules, cap_rules)
    except:
        raised = True
    assert_true(raised)

    var cap_exp = SheetBudget.new()
    cap_exp.expanded_decls = MAX_CSS_EXPANDED_DECLARATIONS - 2
    var raised2 = False
    try:
        parse_stylesheet("a, b { fill: red; stroke: blue; }", rules, cap_exp)
    except:
        raised2 = True
    assert_true(raised2)


def test_split_top_level_and_at_rule_scanners_handle_nesting_and_quotes() raises:
    _expect_split("", 44, [""])
    _expect_split("a,", 44, ["a", ""])
    _expect_split(",a", 44, ["", "a"])
    _expect_split(
        "a[data-x=\"1,2\"], b:not(c, d[e='3,4']), f[g=\"\\\"quoted\\\",\"], h",
        44,
        ["a[data-x=\"1,2\"]", " b:not(c, d[e='3,4'])", " f[g=\"\\\"quoted\\\",\"]", " h"],
    )
    _expect_split("a),b],{c,d}", 44, ["a)", "b]", "{c", "d}"])
    _expect_split("a: \"x;y\"; b: url(a;b); c: \"unclosed;tail", 59, ["a: \"x;y\"", " b: url(a;b)", " c: \"unclosed;tail"])

    var at_import = "@import \"a@b;c}d\"; rect { fill: red; }"
    assert_equal(_skip_at_rule(Span(_bytes(at_import)), 0), 18)
    var at_media = "@media (min-width: 1px) { a { fill: red; } } rect {}"
    assert_equal(_skip_at_rule(Span(_bytes(at_media)), 0), 44)
    var at_adj = "@first @second; rect {}"
    var next_at = _skip_at_rule(Span(_bytes(at_adj)), 0)
    assert_equal(at_adj[byte=next_at : next_at + 7], "@second")

    var r = _parse_rules("stray } @import \"x;y\"; rect { font-family: \"a}b\\\"c{d\"; fill: #123456; }")
    assert_equal(len(r[0]), 1)
    assert_equal(r[0][0].declarations[0].value, "\"a}b\\\"c{d\"")
    assert_equal(r[0][0].declarations[1].value, "#123456")


def test_comments_and_splits_hold_across_alignments_and_utf8() raises:
    for pad in range(25):
        var spaces = String("")
        for _ in range(pad):
            spaces += " "
        var no_comment = spaces + "rect { fill: red; font-family: \"日本語\"; }"
        _expect_stripped(no_comment, no_comment)
        var with_comment = spaces + "rect /* 🎨 日本語 */ { fill: blue; }"
        _expect_stripped(with_comment, spaces + "rect   { fill: blue; }")
        var first = spaces + "αβγ"
        _expect_split(first + ",\"日本語,🎨\",é(1,2),ω", 44, [first, "\"日本語,🎨\"", "é(1,2)", "ω"])


def test_find_any_matches_every_byte_value_at_every_lane() raises:
    for v in range(256):
        var target = UInt8(v)
        for pos in range(25):
            var fill = UInt8(0x42) if v != 0x42 and v != 0xFE else UInt8(0x43)
            var buf = List[UInt8](length=25 + 8, fill=fill)
            buf[pos] = target
            if pos > 0 and target != 0x80 and target != 0xFE:
                buf[pos - 1] = 0x80
            if pos + 1 < len(buf) and target != 0x01 and target != 0xFE:
                buf[pos + 1] = 0x01
            assert_equal(_find2(Span(buf), 0, target, target), pos)
            assert_equal(_find2(Span(buf), 0, 0xFE, target), pos)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
