# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/text_page_format_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for page stepping and format boundaries in text/mod.mojo (part 84.8).

Ported (6 of 6 upstream tests):
- page_lines_uses_viewport_and_scroll_bounds_clamps_to_one_and_falls_back
- page_navigation_steps_forward_backward_expands_and_clamps_with_and_without_bounds
- format_navigation_splits_semantic_language_direction_and_spelling_and_keeps_plain_runs_merged
- mixed_line_heights_keep_stable_round_trip_page_boundaries
- inverted_raw_bounds_fall_back_to_default_page_lines
- format_identity_distinguishes_link_none_vs_empty_and_heading_level_around_code
"""
from std.collections import Optional
from std.math import nan
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_a11y.geometry import Affine, Rect
from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind
from rune_a11y.model.props import (
    new_node,
    set_bounds,
    set_character_lengths,
    set_children,
    set_clips_children,
    set_is_spelling_error,
    set_language,
    set_level,
    set_list_style,
    set_text_direction,
    set_transform,
    set_url,
    set_value,
    value as node_value,
)
from rune_a11y.roles import ListStyle, Role, TextDirection
from rune_a11y.text.mod import TextPosition
from rune_a11y.text.node import (
    DEFAULT_PAGE_LINES,
    document_end,
    document_start,
    page_lines_from_bounds,
    positive_finite_height,
)
from rune_a11y.text.range import TextRange
from rune_a11y.tree.node_ref import NodeRef, node_by_id
from rune_a11y.tree.store import A11yTree


def mk_tree(var nodes: List[Tuple[NodeId, Node]]) raises -> A11yTree:
    return A11yTree.new(
        TreeUpdate(nodes^, Optional[TreeInfo](TreeInfo.new(NodeId(0))), TreeId.root(), NodeId(0), UpdateKind.Full),
        True,
    )


def run(value: String) -> Node:
    var n = new_node(Role.TextRun)
    set_value(n, value)
    var lens = List[UInt8]()
    for cp in value.codepoints():
        lens.append(UInt8(cp.utf8_byte_length()))
    set_character_lengths(n, lens)
    return n^


def wrap(role: Role, children: List[NodeId]) -> Node:
    var n = new_node(role)
    set_children(n, children)
    return n^


def two(i: Int) -> String:
    return "0" + String(i) if i < 10 else String(i)


def line_doc(count: Int, doc_h: Optional[Float64], line_h: Optional[Float64], scroll_h: Optional[Float64]) raises -> A11yTree:
    var nodes = List[Tuple[NodeId, Node]]()
    var line_ids = List[NodeId]()
    for i in range(count):
        var id = NodeId(UInt64(10 + i))
        var text = "L" + two(i) + ("\n" if i + 1 < count else "")
        var r = run(text)
        if line_h:
            var h = line_h.value()
            set_bounds(r, Rect(0.0, Float64(i) * h, 100.0, Float64(i + 1) * h))
        nodes.append((id, r^))
        line_ids.append(id)
    var doc = wrap(Role.Document, line_ids)
    if doc_h:
        set_bounds(doc, Rect(0.0, 0.0, 100.0, doc_h.value()))
    if scroll_h:
        var sv = wrap(Role.ScrollView, [NodeId(2)])
        set_bounds(sv, Rect(0.0, 0.0, 100.0, scroll_h.value()))
        set_clips_children(sv)
        nodes.append((NodeId(0), wrap(Role.Window, [NodeId(1)])))
        nodes.append((NodeId(1), sv^))
        nodes.append((NodeId(2), doc^))
    else:
        nodes.append((NodeId(0), wrap(Role.Window, [NodeId(2)])))
        nodes.append((NodeId(2), doc^))
    return mk_tree(nodes^)


def value_of(p: TextPosition) -> String:
    var v = node_value(p.inner.node._node())
    return v.value() if v else String("<none>")


def range_text(d: NodeRef, a: TextPosition, b: TextPosition) -> String:
    return TextRange.new(d, a.inner, b.inner).text()


def test_page_lines_uses_viewport_and_scroll_bounds_clamps_to_one_and_falls_back() raises:
    var bounded = line_doc(12, Optional[Float64](100.0), Optional[Float64](20.0), None)
    assert_equal(page_lines_from_bounds(node_by_id(bounded, NodeId(2)).value(), Optional[Float64](20.0)), 5)
    var scrolled = line_doc(12, Optional[Float64](240.0), Optional[Float64](20.0), Optional[Float64](60.0))
    assert_equal(page_lines_from_bounds(node_by_id(scrolled, NodeId(2)).value(), Optional[Float64](20.0)), 3)
    var tiny = line_doc(4, Optional[Float64](10.0), Optional[Float64](20.0), None)
    assert_equal(page_lines_from_bounds(node_by_id(tiny, NodeId(2)).value(), Optional[Float64](20.0)), 1)
    var unbounded = line_doc(4, None, None, None)
    var udoc = node_by_id(unbounded, NodeId(2)).value()
    assert_equal(page_lines_from_bounds(udoc, None), DEFAULT_PAGE_LINES)
    assert_equal(page_lines_from_bounds(udoc, Optional[Float64](0.0)), DEFAULT_PAGE_LINES)
    assert_equal(page_lines_from_bounds(udoc, Optional[Float64](nan[DType.float64]())), DEFAULT_PAGE_LINES)
    assert_equal(bounded.node_count() + scrolled.node_count() + tiny.node_count() + unbounded.node_count(), 41)


def test_page_navigation_steps_forward_backward_expands_and_clamps_with_and_without_bounds() raises:
    # 12 lines, viewport 100 / line 20 => 5 lines per page (starts at L00, L05, L10).
    var tree = line_doc(12, Optional[Float64](100.0), Optional[Float64](20.0), None)
    var doc = node_by_id(tree, NodeId(2)).value()
    var p0 = document_start(doc)
    assert_true(p0.is_page_start())
    assert_false(p0.forward_to_character_start().is_page_start())
    assert_true(p0.backward_to_page_start() == p0)

    var p5 = p0.forward_to_page_start()
    assert_true(p5.is_page_start())
    assert_equal(range_text(doc, p0, p0.forward_to_page_end()), "L00\nL01\nL02\nL03\nL04\n")

    var p10 = p5.forward_to_page_start()
    assert_true(p10.is_page_start())
    assert_equal(range_text(doc, p5, p5.forward_to_page_end()), "L05\nL06\nL07\nL08\nL09\n")

    assert_equal(
        range_text(doc, p0, p0.forward_to_page_end().forward_to_page_end()),
        "L00\nL01\nL02\nL03\nL04\nL05\nL06\nL07\nL08\nL09\n",
    )

    var end = p10.forward_to_page_start()
    assert_true(end == document_end(doc))
    assert_false(end.is_page_start())
    assert_true(end.forward_to_page_start() == document_end(doc))

    assert_true(end.backward_to_page_start() == p10)
    assert_true(p10.backward_to_page_start() == p5)
    assert_true(p5.backward_to_page_start() == p0)
    assert_true(p5.forward_to_line_start().forward_to_character_start().backward_to_page_start() == p5)

    # Without bounds, falls back to DEFAULT_PAGE_LINES (20) on a 45-line document.
    var fb_tree = line_doc(45, None, None, None)
    var fb_doc = node_by_id(fb_tree, NodeId(2)).value()
    var f0 = document_start(fb_doc)
    var f20 = f0.forward_to_page_start()
    var f40 = f20.forward_to_page_start()
    assert_equal(value_of(f20), "L20\n")
    assert_equal(value_of(f40), "L40\n")
    assert_true(f40.forward_to_page_start() == document_end(fb_doc))
    assert_true(f40.backward_to_page_start() == f20)
    assert_true(f20.backward_to_page_start() == f0)

    # Empty document stays clamped safely.
    var en = List[Tuple[NodeId, Node]]()
    en.append((NodeId(0), wrap(Role.Window, [NodeId(1)])))
    en.append((NodeId(1), new_node(Role.Document)))
    var empty_tree = mk_tree(en^)
    var ed = node_by_id(empty_tree, NodeId(1)).value()
    var es = document_start(ed)
    assert_true(es.is_page_start())
    assert_true(es.forward_to_page_start() == document_end(ed))
    assert_true(es.backward_to_page_start() == document_start(ed))
    assert_equal(tree.node_count() + fb_tree.node_count() + empty_tree.node_count(), 14 + 47 + 2)


def test_format_navigation_splits_semantic_language_direction_and_spelling_and_keeps_plain_runs_merged() raises:
    var h1 = wrap(Role.Heading, [NodeId(10)])
    set_level(h1, 0)
    var h2 = wrap(Role.Heading, [NodeId(11)])
    set_level(h2, 1)
    var link = wrap(Role.Link, [NodeId(14)])
    set_url(link, "https://example.com")
    var fr = run("bonjour")
    set_language(fr, "fr")
    var rtl = run("\u05d0\u05d1")
    set_text_direction(rtl, TextDirection.RightToLeft)
    var err = run("typo")
    set_is_spelling_error(err)
    var ol = wrap(Role.List, [NodeId(9)])
    set_list_style(ol, ListStyle.Numeric)

    var doc = wrap(Role.Document, [NodeId(2), NodeId(3), NodeId(4), NodeId(5), NodeId(6), NodeId(7), NodeId(8)])
    set_language(doc, "en")
    set_text_direction(doc, TextDirection.LeftToRight)

    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), wrap(Role.Window, [NodeId(1)])))
    nodes.append((NodeId(1), doc^))
    nodes.append((NodeId(2), h1^))
    nodes.append((NodeId(3), h2^))
    nodes.append((NodeId(4), wrap(Role.Label, [NodeId(12), NodeId(20), NodeId(13), NodeId(15), NodeId(16)])))
    nodes.append((NodeId(5), wrap(Role.Code, [NodeId(17)])))
    nodes.append((NodeId(6), wrap(Role.Paragraph, [NodeId(18), NodeId(19)])))
    nodes.append((NodeId(7), wrap(Role.Blockquote, [NodeId(21)])))
    nodes.append((NodeId(8), ol^))
    nodes.append((NodeId(9), wrap(Role.ListItem, [NodeId(22)])))
    nodes.append((NodeId(10), run("Title")))
    nodes.append((NodeId(11), run("Sub")))
    nodes.append((NodeId(12), run("Plain ")))
    nodes.append((NodeId(20), run("")))
    nodes.append((NodeId(13), run("text")))
    nodes.append((NodeId(14), run("docs")))
    nodes.append((NodeId(15), link^))
    nodes.append((NodeId(16), fr^))
    nodes.append((NodeId(17), run("code")))
    nodes.append((NodeId(18), rtl^))
    nodes.append((NodeId(19), err^))
    nodes.append((NodeId(21), run("quote")))
    nodes.append((NodeId(22), run("item")))
    var tree = mk_tree(nodes^)

    var d = node_by_id(tree, NodeId(1)).value()
    var cur = document_start(d)
    var spans = List[String]()
    while not cur.is_document_end():
        assert_true(cur.is_format_start())
        var end = cur.forward_to_format_end()
        spans.append(range_text(d, cur, end))
        var nxt = cur.forward_to_format_start()
        assert_true(nxt != cur)
        cur = nxt
    var want: List[String] = ["Title", "Sub", "Plain text", "docs", "bonjour", "code", "\u05d0\u05d1", "typo", "quote", "item"]
    assert_equal(len(spans), len(want))
    for k in range(len(want)):
        assert_equal(spans[k], want[k])

    var e1 = document_start(d).forward_to_format_end()
    var e2 = e1.forward_to_format_end()
    assert_equal(range_text(d, document_start(d), e2), "TitleSub")

    var back = List[String]()
    var bcur = document_end(d)
    while not bcur.is_document_start():
        bcur = bcur.backward_to_format_start()
        back.append(range_text(d, bcur, bcur.forward_to_format_end()))
    assert_equal(len(back), len(spans))
    for k in range(len(spans)):
        assert_equal(back[len(back) - 1 - k], spans[k])
    assert_equal(tree.node_count(), 23)


def test_mixed_line_heights_keep_stable_round_trip_page_boundaries() raises:
    var nodes = List[Tuple[NodeId, Node]]()
    var ids = List[NodeId]()
    var y = 0.0
    for i in range(12):
        var id = NodeId(UInt64(10 + i))
        var h = 30.0 if i == 5 else 20.0
        var r = run("L" + two(i) + ("\n" if i + 1 < 12 else ""))
        set_bounds(r, Rect(0.0, y, 100.0, y + h))
        y += h
        nodes.append((id, r^))
        ids.append(id)
    var doc = wrap(Role.Document, ids)
    set_bounds(doc, Rect(0.0, 0.0, 100.0, 100.0))
    nodes.append((NodeId(0), wrap(Role.Window, [NodeId(1)])))
    nodes.append((NodeId(1), doc^))
    var tree = mk_tree(nodes^)
    var d = node_by_id(tree, NodeId(1)).value()

    var p0 = document_start(d)
    var p1 = p0.forward_to_page_start()
    assert_equal(value_of(p1), "L05\n")
    assert_true(p1.is_page_start())
    assert_true(p1.backward_to_page_start() == p0, "backward from 30px L05 must return to L00")
    var p2 = p1.forward_to_page_start()
    assert_equal(value_of(p2), "L10\n")
    assert_true(p2.is_page_start())
    assert_true(p2.backward_to_page_start() == p1)
    assert_true(p2.forward_to_page_start() == document_end(d))
    assert_true(document_end(d).backward_to_page_start() == p2)
    assert_equal(tree.node_count(), 14)


def test_inverted_raw_bounds_fall_back_to_default_page_lines() raises:
    var r0 = run("a\n")
    set_bounds(r0, Rect(0.0, 0.0, 100.0, 20.0))
    var doc_inv_h = wrap(Role.Document, [NodeId(10)])
    set_bounds(doc_inv_h, Rect(0.0, 100.0, 100.0, 0.0))
    set_transform(doc_inv_h, Affine.identity())
    var nh = List[Tuple[NodeId, Node]]()
    nh.append((NodeId(0), wrap(Role.Window, [NodeId(1)])))
    nh.append((NodeId(1), doc_inv_h^))
    nh.append((NodeId(10), r0^))
    var t_h = mk_tree(nh^)
    assert_equal(page_lines_from_bounds(node_by_id(t_h, NodeId(1)).value(), Optional[Float64](20.0)), DEFAULT_PAGE_LINES)

    var r_inv = run("a\n")
    set_bounds(r_inv, Rect(100.0, 0.0, 0.0, 20.0))
    var doc_ok = wrap(Role.Document, [NodeId(10)])
    set_bounds(doc_ok, Rect(0.0, 0.0, 100.0, 100.0))
    var nw = List[Tuple[NodeId, Node]]()
    nw.append((NodeId(0), wrap(Role.Window, [NodeId(1)])))
    nw.append((NodeId(1), doc_ok^))
    nw.append((NodeId(10), r_inv^))
    var t_w = mk_tree(nw^)
    assert_false(Bool(positive_finite_height(node_by_id(t_w, NodeId(10)).value())))
    assert_equal(t_h.node_count() + t_w.node_count(), 6)


def test_format_identity_distinguishes_link_none_vs_empty_and_heading_level_around_code() raises:
    var link_none = wrap(Role.Link, [NodeId(10)])
    var link_empty = wrap(Role.Link, [NodeId(11)])
    set_url(link_empty, "")
    var link_url = wrap(Role.Link, [NodeId(12)])
    set_url(link_url, "https://example.com")
    var h1 = wrap(Role.Heading, [NodeId(20)])
    set_level(h1, 0)
    var h2 = wrap(Role.Heading, [NodeId(21)])
    set_level(h2, 1)

    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), wrap(Role.Window, [NodeId(1)])))
    nodes.append((NodeId(1), wrap(Role.Document, [NodeId(2), NodeId(3), NodeId(4), NodeId(5), NodeId(6)])))
    nodes.append((NodeId(2), link_none^))
    nodes.append((NodeId(3), link_empty^))
    nodes.append((NodeId(4), link_url^))
    nodes.append((NodeId(5), h1^))
    nodes.append((NodeId(6), h2^))
    nodes.append((NodeId(20), wrap(Role.Code, [NodeId(13)])))
    nodes.append((NodeId(21), wrap(Role.Code, [NodeId(14)])))
    nodes.append((NodeId(10), run("none")))
    nodes.append((NodeId(11), run("empty")))
    nodes.append((NodeId(12), run("url")))
    nodes.append((NodeId(13), run("c1")))
    nodes.append((NodeId(14), run("c2")))
    var tree = mk_tree(nodes^)

    var d = node_by_id(tree, NodeId(1)).value()
    var cur = document_start(d)
    var spans = List[String]()
    while not cur.is_document_end():
        spans.append(range_text(d, cur, cur.forward_to_format_end()))
        cur = cur.forward_to_format_start()
    var want: List[String] = ["none", "empty", "url", "c1", "c2"]
    assert_equal(len(spans), len(want))
    for k in range(len(want)):
        assert_equal(spans[k], want[k])
    assert_equal(tree.node_count(), 14)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
