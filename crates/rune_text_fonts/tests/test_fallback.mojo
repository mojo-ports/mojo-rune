# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/fallback_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_unicode.grapheme import grapheme_indices
from rune_text_fonts.fallback import (
    Route,
    RouteRange,
    is_emoji,
    is_keyboard_symbol,
    is_math_alphanumeric,
    is_math_operator,
    is_math_symbol,
    routes,
    routes_into,
    _decode,
)


def is_ascii(s: String) -> Bool:
    for b in s.as_bytes():
        if b >= 0x80:
            return False
    return True


def naive_routes(text: String) -> List[RouteRange]:
    """Naive reference implementation over full `grapheme_indices(text)` for differential testing."""
    var out = List[RouteRange]()
    if is_ascii(text):
        return out^
    for gi in grapheme_indices(text):
        var g = gi.text
        var gb = g.as_bytes()
        var i = gi.start
        if is_emoji(g):
            _push(out, i, i + len(gb), Route.Emoji)
            continue
        var kb = False
        var j = 0
        while j < len(gb):
            var d = _decode(gb, j)
            if is_keyboard_symbol(d[0]):
                kb = True
            j += d[1]
        if kb:
            _push(out, i, i + len(gb), Route.Keyboard)
            continue
        j = 0
        while j < len(gb):
            var d = _decode(gb, j)
            if is_math_symbol(d[0]):
                _push(out, i + j, i + j + d[1], Route.Math)
            j += d[1]
    return out^


def _push(mut out: List[RouteRange], start: Int, end: Int, route: Route):
    if len(out) > 0:
        ref last = out[len(out) - 1]
        if last.route == route and last.end == start:
            last.end = end
            return
    out.append(RouteRange(start, end, route))


def assert_routes_equal(a: List[RouteRange], b: List[RouteRange], msg: String) raises:
    assert_equal(len(a), len(b), msg)
    for i in range(len(a)):
        assert_true(a[i] == b[i], msg)


def test_ascii_codepoints_never_trigger_routes() raises:
    var all_ascii = String()
    for b in range(128):
        var s = chr(b)
        assert_false(is_emoji(s))
        assert_false(is_keyboard_symbol(UInt32(b)))
        assert_false(is_math_alphanumeric(UInt32(b)) or is_math_operator(UInt32(b)))
        assert_equal(len(routes(s)), 0)
        all_ascii += s
    assert_equal(len(routes(all_ascii)), 0)


def test_routes_into_matches_naive_across_prose_keycaps_zwj_flags_and_selectors() raises:
    var cases: List[String] = [
        "",
        "a",
        "1234567",
        "12345678",
        "123456789",
        "The quick brown fox jumps over the lazy dog 0123456789 #*!",
        "Here\U00002019s a long English paragraph with smart quotes \U0000201Clike this\U0000201D \U00002014 and an em-dash \U00002022 bullet \U00002192 arrow.",
        "\U00002014 leading em-dash followed by a very long ASCII tail of plain English words.",
        "A very long ASCII prefix of plain English words ending with a smart quote\U00002019",
        "1\U0000FE0F\U000020E3",
        "#\U0000FE0F\U000020E3",
        "*\U0000FE0F\U000020E3",
        "0\U0000FE0F\U000020E39\U0000FE0F\U000020E3",
        "1\U000020E3#\U000020E3*\U000020E3",
        "1\U0000FE0E\U000020E3",
        "Step 1\U0000FE0F\U000020E3: press #\U0000FE0F\U000020E3 or *\U0000FE0F\U000020E3 to continue.",
        "1\U0000FE0F\U000020E3#\U0000FE0F\U000020E3*\U0000FE0F\U000020E3",
        "abcdefgh1\U0000FE0F\U000020E3ijklmnop",
        "a\U0000FE0F",
        "a\U0000FE0E",
        "a\U00000301",
        "a\U00000301\U0000FE0F",
        "a\U00000301\U0000FE0E",
        "prefix a\U0000FE0F middle b\U0000FE0E suffix",
        "\U0001F525\r\n\U0001F525",
        "\U0001F525\r\n1\U0000FE0F\U000020E3",
        "hello\r\n\U0000FE0Fworld",
        "hello\r\U0000FE0Fworld",
        "\r\n\U00002318\r\n",
        "1\U0000FE0F\U000020E3\r\n#\U0000FE0F\U000020E3",
        "\U00000600\r\n",
        "\U00000600\r\n1\U0000FE0F\U000020E3",
        "\U000000E9\r\n\U00000301",
        "\U000000E9\r\n\U0000FE0F",
        "a\r\U00000301",
        "\U0001F468\U0000200D\U0001F469\U0000200D\U0001F467\U0000200D\U0001F466",
        "Family: \U0001F468\U0000200D\U0001F469\U0000200D\U0001F467\U0000200D\U0001F466 and dev \U0001F469\U0000200D\U0001F4BB!",
        "\U0001F3F3\U0000FE0F\U0000200D\U0001F308 \U0001F469\U0001F3FD\U0000200D\U0001F91D\U0000200D\U0001F468\U0001F3FF",
        "\U0001F3F4\U000E0067\U000E0062\U000E0065\U000E006E\U000E0067\U000E007F",
        "\U0001F525\U0000FE0F\U0000200D1\U0000FE0F\U000020E3",
        "\U0001F1FA\U0001F1F8",
        "\U0001F1FA\U0001F1F8\U0001F1EB\U0001F1F7\U0001F1EF\U0001F1F5",
        "a\U0001F1FA\U0001F1F8b\U0001F1EB\U0001F1F7c",
        "\U0001F1FA\U0001F1F8  \U0001F1EB\U0001F1F7",
        "\U0001F1E6\U0001F1E7\U0001F1E8  \U0001F1E9",
        "\U0001F1E6\U0001F1E7\U0001F1E8d\U0001F1E9",
        "\U00002764\U0000FE0F vs \U00002764\U0000FE0E and \U00002600\U0000FE0F vs \U00002600\U0000FE0E and \U00002714\U0000FE0F vs \U00002713\U0000FE0E",
        "Press \U00002318\U000021E7K, \U000021A9\U0000FE0E, \U000023CF\U0000FE0E, not \U000021A9\U0000FE0F or \U000023CF\U0000FE0F, then \U0000238B \U000021E5 A \U00002192 B",
        "\U00002318\U0000FE0E\U00002318\U0000FE0F\U00002318",
        "\U0000211D",
        "\U0000210E\U0000212C",
        "For all \U0001D465 \U00002208 \U0000211D \U00002014 let \U0001D453: \U0000211D \U00002192 \U0000211D, \U0001D453(\U0001D465) = \U0001D44E\U0001D465\U000000B2 + \U0001D44F",
        "\U00000600a",
        "\U00000600a\U0000FE0F",
        "\U000006001\U0000FE0F\U000020E3",
        "long ascii prefix \U00000600a\U0000FE0F long ascii suffix",
        "\U0001F525\U00000600a\U0000FE0F\U00002318",
        "\U00002318\U000021E7\U0001F525\U0000211D",
        "\U00002318a\U0001F525b\U0000211D",
        "\U00002318  \U0001F525  \U0000211D",
        "\U0001F525a1\U0000FE0F\U000020E3",
        "\U0001F525aa1\U0000FE0F\U000020E3",
    ]
    var scratch = List[RouteRange]()
    for c in cases:
        var expected = naive_routes(c)
        assert_routes_equal(routes(c), expected, c)
        routes_into(c, scratch)
        assert_routes_equal(scratch, expected, c)


def test_routes_into_alignment_sweep_matches_naive() raises:
    var tokens: List[String] = [
        "\U00002019",
        "\U00002014",
        "1\U0000FE0F\U000020E3",
        "#\U000020E3",
        "\U0001F468\U0000200D\U0001F469\U0000200D\U0001F467\U0000200D\U0001F466",
        "\U0001F1FA\U0001F1F8",
        "\U00002318\U0000FE0E",
        "\U000021A9\U0000FE0F",
        "\U0000211D",
        "\U00000600a\U0000FE0F",
    ]
    var scratch = List[RouteRange]()
    var gaps: List[Int] = [0, 1, 2, 3, 7, 8, 9, 16]
    for ti in range(len(tokens)):
        var tok_a = tokens[ti]
        var tok_b = tokens[(ti + 3) % len(tokens)]
        for lead in range(19):
            for gap in gaps:
                var trail = (lead + gap) % 17
                var text = String()
                for _ in range(lead):
                    text += "x"
                text += tok_a
                for _ in range(gap):
                    text += " "
                text += tok_b
                for _ in range(trail):
                    text += "z"
                var expected = naive_routes(text)
                routes_into(text, scratch)
                assert_routes_equal(scratch, expected, text)


def test_routes_into_reuses_buffer_and_clears_previous_results() raises:
    var buf = List[RouteRange]()
    routes_into("Launch \U0001F680 with \u2318\u21E7P for \u211D and 1\uFE0F\u20E3 plus \U0001F525", buf)
    assert_equal(len(buf), 5)
    routes_into("plain ascii sentence without any routes", buf)
    assert_equal(len(buf), 0)
    routes_into("Smart quotes \u201Chello\u201D \u2014 no routes here.", buf)
    assert_equal(len(buf), 0)
    routes_into("One \U0001F525 and \u2318", buf)
    assert_equal(len(buf), 2)


def test_formal_math_operators_route_to_math_without_hijacking_prose_comparisons() raises:
    var ops: List[String] = ["∀", "∃", "∈", "∉", "∩", "∪", "⊂", "⊆", "⊕", "⊗", "∇", "≡", "∝", "⊥", "∥", "⌈", "⌉", "⌊", "⌋", "⟨", "⟩"]
    for op in ops:
        var r = routes(op)
        assert_equal(len(r), 1, op)
        assert_true(r[0] == RouteRange(0, len(op.as_bytes()), Route.Math), op)
    assert_equal(len(routes("Item · next… threshold ≥ 95% and a ≤ b ≠ c → d")), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
