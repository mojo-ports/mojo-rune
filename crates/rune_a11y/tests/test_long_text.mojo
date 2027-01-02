# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/long_text_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for long_text/mod.mojo and long_text/drawn.mojo (part 84.5).

Ported (9 of 9 upstream tests; the rest-hook test omits its RefCell borrow-skip check, see below):
- checkpoint_utf16_and_usv_round_trip_beyond_64k
- drawn_lines_spelling_geometry_and_hit_testing
- unkeyed_long_documents_never_alias_cached_checkpoints
- line_in_overflow_and_nan_drawn_points_or_metrics_return_cleanly
- line_in_and_line_of_in_count_partial_gap_lines_consistently
- format_run_at_splits_language_spelling_and_direction_and_merges_matching_drawn_lines
- virtualized_long_text_page_navigation_crosses_undrawn_gap_without_stalling
- checkpoints_match_scalar_reference_for_ascii_unicode_and_straddling_chars
- checkpoints_rest_hook_clears_slots (the borrow-skip step is not ported: no RefCell in Mojo)
"""
from std.collections import Optional
from std.math import inf, nan
from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_a11y.geometry import Affine, Point, Rect
from rune_a11y.long_text.drawn import (
    bounding_boxes,
    byte_at_point,
    drawn_state,
    format_run_at,
    move_page_range,
    page_next_at,
    page_prev_at,
    page_start_at,
    spelling_in_range,
    spelling_run_at,
    spelling_spans,
)
from rune_a11y.long_text.mod import (
    CHECKPOINT_STRIDE,
    LINE_CLASS,
    LINES_BOX_CLASS,
    Text,
    Unit,
    checkpoint_ring_next,
    checkpoint_slots_occupied,
    checkpoints,
    count_newlines_between,
    register_checkpoint_rest_hook,
    long_text,
    long_text_selection,
)
from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind
from rune_core.rest_hooks import RestHooks
from rune_a11y.model.props import (
    new_node,
    set_author_id,
    set_bounds,
    set_character_lengths,
    set_character_positions,
    set_character_widths,
    set_children,
    set_class_name,
    set_is_spelling_error,
    set_language,
    set_next_on_line,
    set_previous_on_line,
    set_text_direction,
    set_text_selection,
    set_transform,
    set_value,
)
from rune_a11y.roles import Role, TextDirection, TextPosition, TextSelection
from rune_a11y.tree.node_ref import NodeRef, node_by_id
from rune_a11y.tree.store import A11yTree


def make_tree(var nodes: List[Tuple[NodeId, Node]]) raises -> A11yTree:
    return A11yTree.new(
        TreeUpdate(nodes^, Optional[TreeInfo](TreeInfo.new(NodeId(0))), TreeId.root(), NodeId(1), UpdateKind.Full),
        True,
    )


def seg(span: String) -> Node:
    var n = new_node(Role.GenericContainer)
    set_class_name(n, LINE_CLASS)
    set_author_id(n, span)
    return n^


def field_node(value: String, anchor: Int, focus: Int, kids: List[NodeId]) -> Node:
    var f = new_node(Role.MultilineTextInput)
    set_value(f, value)
    set_text_selection(f, long_text_selection(NodeId(1), anchor, focus))
    set_children(f, kids)
    return f^


def lines_box(key: String, kids: List[NodeId]) -> Node:
    var b = new_node(Role.GenericContainer)
    set_class_name(b, LINES_BOX_CLASS)
    set_author_id(b, key)
    set_children(b, kids)
    return b^


def window(kids: List[NodeId]) -> Node:
    var r = new_node(Role.Window)
    set_children(r, kids)
    return r^


def utf16_of(s: String, end: Int) -> Int:
    var n = 0
    var k = 0
    for cp in s.codepoints():
        if k >= end:
            break
        n += 2 if cp.to_u32() >= 0x10000 else 1
        k += cp.utf8_byte_length()
    return n


def usv_of(s: String, end: Int) -> Int:
    var n = 0
    var k = 0
    for cp in s.codepoints():
        if k >= end:
            break
        n += 1
        k += cp.utf8_byte_length()
    return n


def test_checkpoint_utf16_and_usv_round_trip_beyond_64k() raises:
    var s = String()
    for i in range(4000):
        s += "line-" + String(i) + " \U0001F600 caf\u00e9\n"
    assert_true(s.byte_length() > 65536)
    var text = Text(s.copy())
    var probes: List[Int] = [0, 10, 65536, 70000, s.byte_length() // 2, s.byte_length()]
    for byte in probes:
        var clamped = text.clamp(byte)
        var u16_off = text.utf16_with(clamped, 42)
        var usv_off = text.usv_with(clamped, 42)
        assert_equal(text.from_utf16_with(u16_off, 42), clamped)
        assert_equal(text.from_usv_with(usv_off, 42), clamped)
        assert_equal(u16_off, utf16_of(s, clamped))
        assert_equal(usv_off, usv_of(s, clamped))


def test_drawn_lines_spelling_geometry_and_hit_testing() raises:
    var content = String("hello wrld\nnext")
    var seg1 = seg("0:6")
    set_next_on_line(seg1, NodeId(12))
    set_text_direction(seg1, TextDirection.LeftToRight)
    set_bounds(seg1, Rect(0.0, 0.0, 60.0, 20.0))
    set_character_lengths(seg1, [1, 1, 1, 1, 1, 1])
    set_character_positions(seg1, [0.0, 10.0, 20.0, 30.0, 40.0, 50.0])
    set_character_widths(seg1, [10.0, 10.0, 10.0, 10.0, 10.0, 10.0])
    var seg2 = seg("6:11")
    set_previous_on_line(seg2, NodeId(11))
    set_is_spelling_error(seg2)
    set_text_direction(seg2, TextDirection.LeftToRight)
    set_bounds(seg2, Rect(60.0, 0.0, 110.0, 20.0))
    set_character_lengths(seg2, [1, 1, 1, 1, 1])
    set_character_positions(seg2, [0.0, 10.0, 20.0, 30.0, 40.0])
    set_character_widths(seg2, [10.0, 10.0, 10.0, 10.0, 10.0])
    var line2 = seg("11:15")
    set_text_direction(line2, TextDirection.LeftToRight)
    set_bounds(line2, Rect(0.0, 20.0, 40.0, 40.0))
    set_character_lengths(line2, [1, 1, 1, 1])
    set_character_positions(line2, [0.0, 10.0, 20.0, 30.0])
    set_character_widths(line2, [10.0, 10.0, 10.0, 10.0])

    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), window([NodeId(1)])))
    nodes.append((NodeId(1), field_node(content, 6, 10, [NodeId(10)])))
    nodes.append((NodeId(10), lines_box("abc:0", [NodeId(11), NodeId(12), NodeId(13)])))
    nodes.append((NodeId(11), seg1^))
    nodes.append((NodeId(12), seg2^))
    nodes.append((NodeId(13), line2^))
    var tree = make_tree(nodes^)

    var fnode = node_by_id(tree, NodeId(1)).value()
    var lt = long_text(fnode)
    assert_true(Bool(lt))
    ref text = lt.value().text
    var state = drawn_state(fnode, text)
    assert_equal(state.content_key, UInt64(0xABC))
    var spans = spelling_spans(state.lines)
    assert_equal(len(spans), 1)
    assert_equal(spans[0][0], 6)
    assert_equal(spans[0][1], 11)
    var run = spelling_run_at(state.lines, text.len(), 7)
    assert_true(run[0] == 6 and run[1] == 11 and run[2])
    var r0 = spelling_in_range(state.lines, text.len(), 0, 6)
    assert_true(Bool(r0) and not r0.value())
    var r1 = spelling_in_range(state.lines, text.len(), 6, 10)
    assert_true(Bool(r1) and r1.value())
    assert_false(Bool(spelling_in_range(state.lines, text.len(), 4, 8)))
    var l0 = text.line_in(0, state)
    assert_true(Bool(l0) and l0.value()[0] == 0 and l0.value()[1] == 11)
    var l1 = text.line_in(1, state)
    assert_true(Bool(l1) and l1.value()[0] == 11 and l1.value()[1] == 15)
    var ra = text.range_at_offset(12, Unit.Line, state)
    assert_true(ra[0] == 11 and ra[1] == 15)
    var hit = byte_at_point(fnode, text, Point(75.0, 10.0), True)
    assert_true(Bool(hit) and hit.value() == 7)
    assert_equal(len(bounding_boxes(fnode, text, 6, 10)), 1)
    assert_equal(tree.node_count(), 6)


def test_unkeyed_long_documents_never_alias_cached_checkpoints() raises:
    var prefix = String("0123456789abcdef")
    var suffix = String("fedcba9876543210")
    var doc_a = prefix.copy()
    var doc_b = prefix.copy()
    for _ in range(20000):
        doc_a += "abcd"
        doc_b += "\U0001F600"
    doc_a += suffix
    doc_b += suffix
    assert_equal(doc_a.byte_length(), doc_b.byte_length())
    assert_true(doc_a.byte_length() > 65536)
    var ta = Text(doc_a.copy())
    var tb = Text(doc_b.copy())
    assert_equal(ta.utf16(doc_a.byte_length()), doc_a.byte_length())
    assert_equal(tb.utf16(doc_b.byte_length()), prefix.byte_length() + 20000 * 2 + suffix.byte_length())
    assert_equal(tb.usv(doc_b.byte_length()), prefix.byte_length() + 20000 + suffix.byte_length())


def test_line_in_overflow_and_nan_drawn_points_or_metrics_return_cleanly() raises:
    var big = String("a\nb\n")
    for _ in range(70000):
        big += "x"
    big += "\ny"
    var line0 = seg("0:4")
    set_text_direction(line0, TextDirection.LeftToRight)
    set_bounds(line0, Rect(0.0, 0.0, 40.0, 20.0))
    var nodes0 = List[Tuple[NodeId, Node]]()
    nodes0.append((NodeId(0), window([NodeId(1)])))
    nodes0.append((NodeId(1), field_node(big, 0, 0, [NodeId(10)])))
    nodes0.append((NodeId(10), lines_box("1234:0", [NodeId(11)])))
    nodes0.append((NodeId(11), line0^))
    var big_tree = make_tree(nodes0^)
    var big_node = node_by_id(big_tree, NodeId(1)).value()
    var big_lt = long_text(big_node)
    assert_true(Bool(big_lt))
    ref big_text = big_lt.value().text
    var big_state = drawn_state(big_node, big_text)
    assert_false(Bool(big_text.line_in(Int.max, big_state)))
    assert_false(Bool(big_text.line_in(Int.max - 1, big_state)))
    assert_equal(big_tree.node_count(), 4)

    var ln0 = seg("0:4")
    set_text_direction(ln0, TextDirection.LeftToRight)
    set_bounds(ln0, Rect(0.0, 0.0, 40.0, 20.0))
    set_character_lengths(ln0, [1, 1, 1, 1])
    set_character_positions(ln0, [nan[DType.float32](), 10.0, 20.0, 30.0])
    set_character_widths(ln0, [10.0, inf[DType.float32](), 10.0, 10.0])
    var ln1 = seg("4:8")
    set_text_direction(ln1, TextDirection.LeftToRight)
    set_bounds(ln1, Rect(nan[DType.float64](), 20.0, 40.0, 40.0))
    set_character_lengths(ln1, [1, 1, 1, 1])
    set_character_positions(ln1, [0.0, 10.0, 20.0, 30.0])
    set_character_widths(ln1, [10.0, 10.0, 10.0, 10.0])
    var ln2 = seg("8:11")
    set_text_direction(ln2, TextDirection.LeftToRight)
    set_bounds(ln2, Rect(0.0, 40.0, 30.0, 60.0))
    set_transform(ln2, Affine.scale(inf[DType.float64]()))
    set_character_lengths(ln2, [1, 1, 1])
    set_character_positions(ln2, [0.0, 10.0, 20.0])
    set_character_widths(ln2, [10.0, 10.0, 10.0])
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), window([NodeId(1)])))
    nodes.append((NodeId(1), field_node("abc\ndef\nghi", 0, 0, [NodeId(10)])))
    nodes.append((NodeId(10), lines_box("5678:0", [NodeId(11), NodeId(12), NodeId(13)])))
    nodes.append((NodeId(11), ln0^))
    nodes.append((NodeId(12), ln1^))
    nodes.append((NodeId(13), ln2^))
    var tree = make_tree(nodes^)
    var fnode = node_by_id(tree, NodeId(1)).value()
    var lt = long_text(fnode)
    ref text = lt.value().text

    assert_false(Bool(byte_at_point(fnode, text, Point(nan[DType.float64](), 10.0), True)))
    assert_false(Bool(byte_at_point(fnode, text, Point(10.0, inf[DType.float64]()), True)))
    var bp = byte_at_point(fnode, text, Point(25.0, 10.0), True)
    assert_true(Bool(bp) and bp.value() == 2)

    var caret = bounding_boxes(fnode, text, 0, 0)
    assert_equal(len(caret), 1)
    assert_true(caret[0].is_finite())
    var nan_span = bounding_boxes(fnode, text, 0, 1)
    assert_equal(len(nan_span), 1)
    assert_true(nan_span[0].is_finite())
    var b03 = bounding_boxes(fnode, text, 0, 3)
    assert_equal(len(b03), 1)
    assert_true(b03[0] == Rect(20.0, 0.0, 30.0, 20.0))
    assert_equal(len(bounding_boxes(fnode, text, 4, 8)), 0)
    assert_equal(len(bounding_boxes(fnode, text, 4, 4)), 0)
    assert_equal(len(bounding_boxes(fnode, text, 8, 11)), 0)
    assert_equal(len(bounding_boxes(fnode, text, 8, 8)), 0)
    var b011 = bounding_boxes(fnode, text, 0, 11)
    assert_equal(len(b011), 1)
    assert_true(b011[0] == Rect(0.0, 0.0, 40.0, 20.0))
    assert_equal(tree.node_count(), 6)


def check_gap_case(content: String, drawn: List[Tuple[Int, Int]], expected: List[Tuple[Int, Int]]) raises:
    var line_ids = List[NodeId]()
    for k in range(len(drawn)):
        line_ids.append(NodeId(UInt64(11 + k)))
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), window([NodeId(1)])))
    nodes.append((NodeId(1), field_node(content, 0, 0, [NodeId(10)])))
    nodes.append((NodeId(10), lines_box("1:0", line_ids)))
    for k in range(len(drawn)):
        nodes.append((line_ids[k], seg(String(drawn[k][0]) + ":" + String(drawn[k][1]))))
    var tree = make_tree(nodes^)
    var fnode = node_by_id(tree, NodeId(1)).value()
    var lt = long_text(fnode)
    ref text = lt.value().text
    var state = drawn_state(fnode, text)
    for n in range(len(expected)):
        var span = expected[n]
        var got = text.line_in(n, state)
        assert_true(Bool(got), "content=" + content + " line=" + String(n))
        assert_true(got.value()[0] == span[0] and got.value()[1] == span[1], "content=" + content + " line=" + String(n))
        for i in range(span[0], span[1]):
            assert_equal(text.line_of_in(i, state), n, "content=" + content + " byte=" + String(i))
    assert_false(Bool(text.line_in(len(expected), state)), "content=" + content)
    assert_equal(text.line_of_in(content.byte_length(), state), len(expected) - 1, "content=" + content)
    assert_true(tree.node_count() > 0)


def test_line_in_and_line_of_in_count_partial_gap_lines_consistently() raises:
    check_gap_case("abcdef", [(3, 6)], [(0, 3), (3, 6)])
    check_gap_case("ab\ncdefgh\nij", [(6, 10), (10, 12)], [(0, 3), (3, 6), (6, 10), (10, 12)])
    check_gap_case("abcdefghi", [(0, 2), (6, 9)], [(0, 2), (2, 6), (6, 9)])
    check_gap_case("ab\ncd\nef", [(6, 8)], [(0, 3), (3, 6), (6, 8)])
    check_gap_case("ab\ncdef\nghij", [(0, 1), (10, 12)], [(0, 1), (1, 3), (3, 8), (8, 10), (10, 12)])


def test_format_run_at_splits_language_spelling_and_direction_and_merges_matching_drawn_lines() raises:
    var field = new_node(Role.MultilineTextInput)
    set_value(field, "Hi monde! ok")
    set_language(field, "en")
    set_text_direction(field, TextDirection.LeftToRight)
    set_text_selection(field, TextSelection(TextPosition(NodeId(1), 0), TextPosition(NodeId(1), 0)))
    set_children(field, [NodeId(10)])
    var s1 = seg("3:5")
    set_language(s1, "fr")
    var s2 = seg("5:8")
    set_language(s2, "fr")
    var s3 = seg("8:10")
    set_language(s3, "fr")
    set_is_spelling_error(s3)
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), window([NodeId(1)])))
    nodes.append((NodeId(1), field^))
    nodes.append((NodeId(10), lines_box("7:0", [NodeId(11), NodeId(12), NodeId(13)])))
    nodes.append((NodeId(11), s1^))
    nodes.append((NodeId(12), s2^))
    nodes.append((NodeId(13), s3^))
    var tree = make_tree(nodes^)
    var fnode = node_by_id(tree, NodeId(1)).value()
    var lt = long_text(fnode)
    ref text = lt.value().text
    var state = drawn_state(fnode, text)

    var at: List[Int] = [0, 4, 6, 9, 11, 12]
    var want: List[Tuple[Int, Int]] = [(0, 3), (3, 8), (3, 8), (8, 10), (10, 12), (10, 12)]
    for k in range(len(at)):
        var got = format_run_at(state.lines, text.len(), at[k], fnode)
        assert_true(got[0] == want[k][0] and got[1] == want[k][1], "at=" + String(at[k]))
    assert_equal(tree.node_count(), 6)


def page_tree(value: String, caret: Int, key: String, spans: List[String]) raises -> A11yTree:
    var ids = List[NodeId]()
    for k in range(len(spans)):
        ids.append(NodeId(UInt64(11 + k)))
    var f = new_node(Role.MultilineTextInput)
    set_value(f, value)
    set_text_selection(f, TextSelection(TextPosition(NodeId(1), caret), TextPosition(NodeId(1), caret)))
    set_children(f, [NodeId(10)])
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), window([NodeId(1)])))
    nodes.append((NodeId(1), f^))
    nodes.append((NodeId(10), lines_box(key, ids)))
    for k in range(len(spans)):
        nodes.append((ids[k], seg(spans[k])))
    return make_tree(nodes^)


def test_virtualized_long_text_page_navigation_crosses_undrawn_gap_without_stalling() raises:
    var ups: List[String] = ["0", "1"]
    for up in ups:
        var tree = page_tree("abcdefghi", 2, "9:" + up, ["0:2", "6:9"])
        var fnode = node_by_id(tree, NodeId(1)).value()
        var lt = long_text(fnode)
        ref text = lt.value().text
        var state = drawn_state(fnode, text)
        assert_equal(page_next_at(text, state, 0, 1), 2)
        assert_equal(page_next_at(text, state, 2, 1), 6, "must not stall at 2")
        assert_equal(page_next_at(text, state, 6, 1), 9)
        assert_equal(page_next_at(text, state, 9, 1), 9)
        assert_equal(page_prev_at(text, state, 9, 1), 6)
        assert_equal(page_prev_at(text, state, 6, 1), 2)
        assert_equal(page_prev_at(text, state, 2, 1), 0)
        assert_equal(page_prev_at(text, state, 0, 1), 0)
        if up == "0":
            assert_equal(page_start_at(text, state, 2, 1), 2)
            assert_equal(page_start_at(text, state, 6, 1), 6)
        assert_true(tree.node_count() > 0)

    # 2 lines/page with visual line starts [0, 2, 4, 8, 10] (gap [4, 8)) and upstream caret at 4.
    var tree = page_tree("abcdefghijkl", 4, "11:1", ["0:2", "2:4", "8:10", "10:12"])
    var fnode = node_by_id(tree, NodeId(1)).value()
    var lt = long_text(fnode)
    ref text = lt.value().text
    var state = drawn_state(fnode, text)
    assert_equal(page_next_at(text, state, 0, 2), 4)
    assert_equal(page_next_at(text, state, 4, 2), 10)
    assert_equal(page_next_at(text, state, 10, 2), 12)
    assert_equal(page_prev_at(text, state, 12, 2), 10)
    assert_equal(page_prev_at(text, state, 10, 2), 4)
    assert_equal(page_prev_at(text, state, 4, 2), 0)

    var s = 0
    var e = 4
    var counts: List[Int] = [0, 1, 1, -1, -1, -1]
    var want_moved: List[Int] = [0, 1, 1, -1, -1, 0]
    var want_s: List[Int] = [0, 4, 10, 4, 0, 0]
    var want_e: List[Int] = [4, 10, 12, 10, 4, 4]
    for k in range(len(counts)):
        state.upstream_caret = True
        var moved = move_page_range(text, state, s, e, 2, counts[k])
        assert_equal(moved, want_moved[k], "count=" + String(counts[k]))
        assert_equal(s, want_s[k], "count=" + String(counts[k]))
        assert_equal(e, want_e[k], "count=" + String(counts[k]))
    assert_true(tree.node_count() > 0)


def scalar_marks(s: String) -> Tuple[List[Mark4], Int]:
    var marks = List[Mark4]()
    marks.append(Mark4(0, 0, 0, 0))
    var usv = 0
    var utf16 = 0
    var newlines = 0
    var next_at = CHECKPOINT_STRIDE
    var k = 0
    for cp in s.codepoints():
        if k >= next_at:
            marks.append(Mark4(k, utf16, usv, newlines))
            next_at = k + CHECKPOINT_STRIDE
        usv += 1
        utf16 += 2 if cp.to_u32() >= 0x10000 else 1
        if cp.to_u32() == 10:
            newlines += 1
        k += cp.utf8_byte_length()
    return (marks^, usv)


@fieldwise_init
struct Mark4(Copyable, Movable):
    var byte: Int
    var utf16: Int
    var usv: Int
    var newlines: Int


def check_case(idx: Int, label: String, s: String) raises:
    var key = UInt64(0x101000 + idx)
    var want = scalar_marks(s)
    var got = checkpoints(s, key)
    var ctx = "case " + String(idx) + " (" + label + ")"
    assert_equal(len(got.marks), len(want[0]), ctx)
    for k in range(len(want[0])):
        assert_equal(got.marks[k].byte, want[0][k].byte, ctx)
        assert_equal(got.marks[k].utf16, want[0][k].utf16, ctx)
        assert_equal(got.marks[k].usv, want[0][k].usv, ctx)
        assert_equal(got.marks[k].newlines, want[0][k].newlines, ctx)
    assert_true(Bool(got.total) and got.total.value() == want[1], ctx + " total usv")
    var text = Text(s.copy())
    var total_nl = 0
    for b in s.as_bytes():
        if b == 10:
            total_nl += 1
    assert_equal(count_newlines_between(s, 0, s.byte_length(), got.marks), total_nl, ctx)
    var probes: List[Int] = [CHECKPOINT_STRIDE - 1, CHECKPOINT_STRIDE, CHECKPOINT_STRIDE + 4, s.byte_length()]
    for probe in probes:
        var b = text.clamp(probe)
        var u16_off = text.utf16_with(b, key)
        var usv_off = text.usv_with(b, key)
        assert_equal(text.from_utf16_with(u16_off, key), b, ctx + " probe=" + String(probe))
        var back = text.checked_from_usv_with(usv_off, key)
        assert_true(Bool(back) and back.value() == b, ctx)
    assert_false(Bool(text.checked_from_usv_with(want[1] + 1, key)), ctx)


def test_checkpoints_match_scalar_reference_for_ascii_unicode_and_straddling_chars() raises:
    # Exactly at the stride threshold stays unindexed (single origin mark, `None` total).
    var at_stride = "a" * CHECKPOINT_STRIDE
    var cp0 = checkpoints(at_stride, 0x100001)
    assert_equal(len(cp0.marks), 1)
    assert_true(
        cp0.marks[0].byte == 0 and cp0.marks[0].utf16 == 0 and cp0.marks[0].usv == 0 and cp0.marks[0].newlines == 0
    )
    assert_false(Bool(cp0.total))

    var labels = List[String]()
    var cases = List[String]()
    labels.append("ascii_stride_plus_1")
    cases.append("a" * (CHECKPOINT_STRIDE + 1))
    labels.append("ascii_exact_2x")
    cases.append("a" * (2 * CHECKPOINT_STRIDE))
    labels.append("ascii_newlines_multi_chunk")
    cases.append(("a" * 63 + "\n") * 3100)
    labels.append("ascii_nl_around_boundary")
    cases.append("x" * (CHECKPOINT_STRIDE - 1) + "\n\n\n" + "y" * (CHECKPOINT_STRIDE + 17))
    labels.append("mixed_ascii_unicode_ascii")
    cases.append(("p" * 127 + "\n") * 512 + "caf\u00e9 \u4e2d \U0001F600\n" * 6000 + "q" * (CHECKPOINT_STRIDE + 25))

    # 2-byte, 3-byte and 4-byte (surrogate pair) chars straddling 64 KiB at every lead-byte offset.
    var chars: List[String] = ["\u00e9", "\u4e2d", "\U0001F600"]
    var names: List[String] = ["2b", "3b", "4b_surrogate"]
    for c in range(3):
        var ch = chars[c]
        var ln = ch.byte_length()
        for lead in range(CHECKPOINT_STRIDE - ln + 1, CHECKPOINT_STRIDE):
            labels.append(names[c])
            cases.append("a" * lead + ch)
            labels.append(names[c])
            cases.append("a" * lead + ch + "\n" + "b" * (CHECKPOINT_STRIDE - 2) + ch + "tail\n")

    for idx in range(len(cases)):
        check_case(idx, labels[idx], cases[idx])


def test_checkpoints_rest_hook_clears_slots() raises:
    var hooks = RestHooks()
    register_checkpoint_rest_hook(hooks)
    hooks.run_thread_rest_hooks()
    assert_equal(checkpoint_slots_occupied(), 0)

    var payload = "a" * (CHECKPOINT_STRIDE + 16)
    for i in range(4):
        var cp = checkpoints(payload, UInt64(0x20_0001 + i))
        assert_equal(len(cp.marks), 2)
    assert_equal(checkpoint_slots_occupied(), 4)

    hooks.run_thread_rest_hooks()
    assert_equal(checkpoint_slots_occupied(), 0)
    assert_equal(checkpoint_ring_next(), 0)

    # The registration survives a rest and caches again on the next insert.
    var cp = checkpoints(payload, UInt64(0x20_0099))
    assert_equal(len(cp.marks), 2)
    assert_equal(checkpoint_slots_occupied(), 1)
    hooks.run_thread_rest_hooks()
    assert_equal(checkpoint_slots_occupied(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
