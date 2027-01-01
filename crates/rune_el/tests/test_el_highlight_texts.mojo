# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/highlight_texts_tests.rs (3 upstream
# tests; tests 1 and 2 are partial: `rich`, `Link`, `text_input` and `secure` are not ported) and the scroll-edge
# setters of crates/rune-el/src/el/scroll.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_core.color import Color
from rune_el.el_el import El, col, el, text
from rune_el.el.highlight_texts import highlight_texts
from rune_el.el.rare import ANCHOR_OFF_TOP, ANCHOR_VIEWPORT, ElKeyboardDismiss, ElOverscroll, ScrollEdges
from rune_text_types.tt_span import TextHighlight


struct State:
    var n: Int

    def __init__(out self):
        self.n = 0


def find_all(s: String, q: String) -> List[TextHighlight]:
    """Highlights every non-overlapping match of `q` in `s`, as upstream's `matches` test helper does."""
    var out = List[TextHighlight]()
    var qlen = q.byte_length()
    var at = s.find(q).or_else(-1)
    while at >= 0:
        out.append(TextHighlight(at, at + qlen, Color.WHITE()))
        at = s.find(q, at + qlen).or_else(-1)
    return out^


def dark(s: String) -> List[TextHighlight]:
    return find_all(s, "dark")


def ranges(e: El[State], idx: Int) -> List[Tuple[Int, Int]]:
    var out = List[Tuple[Int, Int]]()
    for k in range(len(e.nodes[idx].t_highlights)):
        var h = e.nodes[idx].t_highlights[k].copy()
        out.append((Int(h.start), Int(h.end)))
    return out^


def test_highlights_matches_in_nested_text() raises:
    var page = highlight_texts(
        col[State]()
        .child(text[State]("dark mode"))
        .child(el[State]().child(text[State]("follow the dark setting, dark")))
        .child(text[State]("light")),
        dark,
    )
    var first = Int(page.child_index(0, 0))
    var nested = Int(page.child_index(Int(page.child_index(0, 1)), 0))
    var last = Int(page.child_index(0, 2))
    assert_equal(len(ranges(page, first)), 1)
    assert_equal(ranges(page, first)[0][0], 0)
    assert_equal(ranges(page, first)[0][1], 4)
    assert_equal(len(ranges(page, nested)), 2)
    assert_equal(ranges(page, nested)[0][0], 11)
    assert_equal(ranges(page, nested)[1][0], 25)
    assert_equal(len(ranges(page, last)), 0)
    # The container element has no text, so `dark` is never offered to it.
    assert_equal(len(ranges(page, Int(page.child_index(0, 1)))), 0)


def test_skips_ranges_that_do_not_fit() raises:
    # "é" is two bytes, so byte 1 is inside it. Byte 4 is an empty range, 3..99 runs past the end.
    def picks(s: String) -> List[TextHighlight]:
        var out = List[TextHighlight]()
        out.append(TextHighlight(1, 2, Color.WHITE()))
        out.append(TextHighlight(3, 7, Color.WHITE()))
        out.append(TextHighlight(3, 99, Color.WHITE()))
        out.append(TextHighlight(4, 4, Color.WHITE()))
        return out^

    var page = highlight_texts(col[State]().child(text[State]("é dark")), picks)
    var only = Int(page.child_index(0, 0))
    assert_equal(len(ranges(page, only)), 1)
    assert_equal(ranges(page, only)[0][0], 3)
    assert_equal(ranges(page, only)[0][1], 7)


def test_caret_differs_from_empty_range() raises:
    assert_false(TextHighlight(4, 4, Color.WHITE()).is_caret())
    assert_true(TextHighlight.caret(4, Color.WHITE()).is_caret())

    def carets(s: String) -> List[TextHighlight]:
        var out = List[TextHighlight]()
        out.append(TextHighlight(4, 4, Color.WHITE()))
        out.append(TextHighlight.caret(1, Color.WHITE()))
        out.append(TextHighlight.caret(4, Color.WHITE()))
        out.append(TextHighlight.caret(99, Color.WHITE()))
        return out^

    var page = highlight_texts(text[State]("é dark"), carets)
    assert_equal(len(ranges(page, 0)), 1)
    assert_equal(ranges(page, 0)[0][0], 4)
    assert_equal(ranges(page, 0)[0][1], 4)


def test_text_highlight_only_on_text() raises:
    var t = text[State]("abc").text_highlight(TextHighlight(0, 2, Color.WHITE()))
    assert_equal(len(t.nodes[0].t_highlights), 1)
    var plain = el[State]().text_highlight(TextHighlight(0, 2, Color.WHITE()))
    assert_equal(len(plain.nodes[0].t_highlights), 0)


def test_scroll_edges_defaults_and_setters() raises:
    var d = ScrollEdges()
    assert_equal(d.margin, 0.0)
    assert_equal(d.anchor, 0)
    assert_true(d.overscroll_x == ElOverscroll.Auto)
    assert_true(d.keyboard_dismiss == ElKeyboardDismiss.None_)

    var a = col[State]().scroll_margin(-3.0).scroll_anchor()
    assert_equal(a.nodes[0].cold.rare.scroll_edges.margin, 0.0)
    assert_equal(a.nodes[0].cold.rare.scroll_edges.anchor, ANCHOR_VIEWPORT)
    var b = col[State]().scroll_margin(4.0).scroll_anchor().scroll_anchor_off_top()
    assert_equal(b.nodes[0].cold.rare.scroll_edges.anchor, ANCHOR_VIEWPORT | ANCHOR_OFF_TOP)
    var c = col[State]().scroll_anchor().no_scroll_anchor()
    assert_equal(c.nodes[0].cold.rare.scroll_edges.anchor, 0)
    assert_true(c.nodes[0].cold.rare.scroll_edges.no_anchor)
    var x = col[State]().scroll_x_wheel(True)
    assert_true(x.nodes[0].cold.rare.scroll_edges.x_wheel)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
