# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/text_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for text/mod.mojo, text/node.mojo and text/range.mojo (part 84.8).

Ported (10 of 10 upstream tests):
- text_ranges_map_utf16_usv_lines_words_and_hit_testing
- password_input_masks_distinct_text_runs
- line_range_from_index_preserves_trailing_empty_line_after_newline
- character_metrics_guards_empty_and_truncated_normal_runs
- character_metrics_guards_password_runs_and_allows_single_glyph_metrics
- empty_text_run_preserves_bounds_and_overlong_metrics_clamp_to_lengths
- empty_leading_middle_and_trailing_text_runs_terminate_navigation_and_compare_equal
- cyclic_line_links_long_runs_over_255_chars_and_foreign_selections_are_guarded
- nested_editable_roots_cyclic_line_index_and_reversed_degenerate_ranges
- word_starts_filter_unsorted_and_oob_indices_and_clamp_stale_positions

Deviation: Rust struct literals `TextPosition { .. }` / `InnerPosition { .. }` / `TextRange { .. }`
are the Mojo constructors with the same fields.
"""
from std.collections import Optional
from std.math import inf, nan
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_a11y.geometry import Affine, Point, Rect
from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind
from rune_a11y.model.props import (
    new_node,
    set_bounds,
    set_character_lengths,
    set_character_positions,
    set_character_widths,
    set_children,
    set_next_on_line,
    set_previous_on_line,
    set_text_direction,
    set_text_selection,
    set_transform,
    set_value,
    set_word_starts,
)
from rune_a11y.roles import Role, TextDirection, TextPosition as RawPos, TextSelection
from rune_a11y.text.mod import InnerPosition, TextPosition, is_text_run_in_root
from rune_a11y.text.node import (
    character_index_at_point,
    document_end,
    document_range,
    document_start,
    line_range_from_index,
    node_value_string,
    supports_text_ranges,
    text_position_at_point,
    text_position_from_global_usv_index,
    text_position_from_global_utf16_index,
    text_selection,
    text_selection_anchor,
    text_selection_focus,
)
from rune_a11y.text.range import TextRange
from rune_a11y.tree.node_ref import NodeRef, node_by_id
from rune_a11y.tree.store import A11yTree


def mk_tree(var nodes: List[Tuple[NodeId, Node]]) raises -> A11yTree:
    return A11yTree.new(
        TreeUpdate(nodes^, Optional[TreeInfo](TreeInfo.new(NodeId(0))), TreeId.root(), NodeId(1), UpdateKind.Full),
        True,
    )


def n(id: Int) -> NodeId:
    return NodeId(UInt64(id))


def raw(node: Int, idx: Int) -> RawPos:
    return RawPos(n(node), idx)


def is_raw(p: TextPosition, node: Int, idx: Int) -> Bool:
    return p.to_raw() == raw(node, idx)


def window(kids: List[NodeId]) -> Node:
    var r = new_node(Role.Window)
    set_children(r, kids)
    return r^


def text_run(value: String) -> Node:
    var run = new_node(Role.TextRun)
    set_value(run, value)
    var lens = List[UInt8]()
    for cp in value.codepoints():
        lens.append(UInt8(cp.utf8_byte_length()))
    set_character_lengths(run, lens)
    return run^


def empty_run() -> Node:
    var run = new_node(Role.TextRun)
    set_value(run, "")
    return run^


def single_run_tree(role: Role, var run: Node) raises -> A11yTree:
    var input = new_node(role)
    set_children(input, [NodeId(2)])
    set_text_direction(input, TextDirection.LeftToRight)
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), window([NodeId(1)])))
    nodes.append((NodeId(1), input^))
    nodes.append((NodeId(2), run^))
    return mk_tree(nodes^)


def multi_run_tree(var runs: List[Tuple[NodeId, Node]]) raises -> A11yTree:
    var input = new_node(Role.MultilineTextInput)
    set_text_direction(input, TextDirection.LeftToRight)
    var ids = List[NodeId]()
    for r in runs:
        ids.append(r[0])
    set_children(input, ids)
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), window([NodeId(1)])))
    nodes.append((NodeId(1), input^))
    for r in runs:
        nodes.append((r[0], r[1].copy()))
    return mk_tree(nodes^)


def multiline_tree() raises -> A11yTree:
    var input = new_node(Role.MultilineTextInput)
    set_children(input, [NodeId(2), NodeId(3)])
    set_text_direction(input, TextDirection.LeftToRight)
    set_text_selection(input, TextSelection(raw(2, 0), raw(3, 2)))
    var run1 = new_node(Role.TextRun)
    set_value(run1, "hi \U0001F600\n")
    set_character_lengths(run1, [1, 1, 1, 4, 1])
    set_word_starts(run1, [0, 3])
    set_bounds(run1, Rect(0.0, 0.0, 50.0, 20.0))
    set_character_positions(run1, [0.0, 10.0, 20.0, 30.0, 45.0])
    set_character_widths(run1, [10.0, 10.0, 10.0, 15.0, 5.0])
    var run2 = new_node(Role.TextRun)
    set_value(run2, "ok")
    set_character_lengths(run2, [1, 1])
    set_word_starts(run2, [0])
    set_bounds(run2, Rect(0.0, 20.0, 20.0, 40.0))
    set_character_positions(run2, [0.0, 10.0])
    set_character_widths(run2, [10.0, 10.0])
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), window([NodeId(1)])))
    nodes.append((NodeId(1), input^))
    nodes.append((NodeId(2), run1^))
    nodes.append((NodeId(3), run2^))
    return mk_tree(nodes^)


def test_text_ranges_map_utf16_usv_lines_words_and_hit_testing() raises:
    var tree = multiline_tree()
    var input = node_by_id(tree, NodeId(1)).value()
    assert_true(supports_text_ranges(input))
    assert_equal(document_range(input).text(), "hi \U0001F600\nok")
    assert_equal(document_end(input).to_global_utf16_index(), 8)
    assert_equal(document_end(input).to_global_usv_index(), 7)

    var line0 = line_range_from_index(input, 0).value()
    assert_equal(line0.text(), "hi \U0001F600\n")
    var line1 = line_range_from_index(input, 1).value()
    assert_equal(line1.text(), "ok")
    assert_false(Bool(line_range_from_index(input, 2)))

    var p3 = text_position_from_global_utf16_index(input, 3).value()
    var p4 = text_position_from_global_utf16_index(input, 4).value()
    assert_true(is_raw(p3, 2, 3))
    assert_true(is_raw(p4, 2, 3))

    var w1 = document_start(input).forward_to_word_start()
    assert_true(is_raw(w1, 2, 3))
    assert_true(w1.backward_to_word_start() == document_start(input))

    var sel = text_selection(input).value()
    assert_equal(sel.text(), "hi \U0001F600\nok")
    assert_equal(len(sel.bounding_boxes()), 2)

    var hit = text_position_at_point(input, Point(15.0, 25.0))
    assert_true(is_raw(hit, 3, 1))
    assert_equal(tree.node_count(), 4)


def test_password_input_masks_distinct_text_runs() raises:
    var pw = new_node(Role.PasswordInput)
    set_children(pw, [NodeId(2)])
    var run = new_node(Role.TextRun)
    set_value(run, "secret")
    set_character_lengths(run, [1, 1, 1, 1, 1, 1])
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), window([NodeId(1)])))
    nodes.append((NodeId(1), pw^))
    nodes.append((NodeId(2), run^))
    var tree = mk_tree(nodes^)
    var node = node_by_id(tree, NodeId(1)).value()
    var v = node_value_string(node)
    assert_true(Bool(v) and v.value() == "\u2022\u2022\u2022\u2022\u2022\u2022")
    assert_equal(document_range(node).text(), "\u2022\u2022\u2022\u2022\u2022\u2022")
    assert_equal(tree.node_count(), 3)


def test_line_range_from_index_preserves_trailing_empty_line_after_newline() raises:
    var input = new_node(Role.MultilineTextInput)
    set_children(input, [NodeId(2)])
    var run = new_node(Role.TextRun)
    set_value(run, "hi\n")
    set_character_lengths(run, [1, 1, 1])
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), window([NodeId(1)])))
    nodes.append((NodeId(1), input^))
    nodes.append((NodeId(2), run^))
    var tree = mk_tree(nodes^)
    var node = node_by_id(tree, NodeId(1)).value()
    assert_equal(line_range_from_index(node, 0).value().text(), "hi\n")
    var trailing = line_range_from_index(node, 1)
    assert_true(Bool(trailing), "trailing empty line after final newline must exist")
    assert_true(trailing.value().is_degenerate())
    assert_true(trailing.value().start_position() == document_end(node))
    assert_false(Bool(line_range_from_index(node, 2)))
    assert_equal(tree.node_count(), 3)


def metrics_case(positions: List[Float32], widths: List[Float32]) raises:
    var run = new_node(Role.TextRun)
    set_value(run, "abcd")
    set_character_lengths(run, [1, 1, 1, 1])
    set_bounds(run, Rect(0.0, 0.0, 40.0, 20.0))
    set_character_positions(run, positions)
    set_character_widths(run, widths)
    var tree = single_run_tree(Role.TextInput, run^)
    var input = node_by_id(tree, NodeId(1)).value()
    var sub = document_range(input)
    sub.set_start(text_position_from_global_usv_index(input, 1).value())
    sub.set_end(text_position_from_global_usv_index(input, 3).value())
    assert_equal(len(sub.bounding_boxes()), 0)
    assert_equal(len(document_range(input).bounding_boxes()), 0)
    assert_true(is_raw(text_position_at_point(input, Point(15.0, 10.0)), 2, 0))
    assert_equal(tree.node_count(), 3)


def test_character_metrics_guards_empty_and_truncated_normal_runs() raises:
    metrics_case(List[Float32](), List[Float32]())
    metrics_case([0.0, 10.0], [10.0, 10.0, 10.0, 10.0])
    metrics_case([0.0, 10.0, 20.0, 30.0], [10.0])


def password_case(positions: List[Float32], widths: List[Float32]) raises:
    var run = new_node(Role.TextRun)
    set_value(run, "secret")
    set_character_lengths(run, [1, 1, 1, 1, 1, 1])
    set_bounds(run, Rect(0.0, 0.0, 60.0, 20.0))
    set_character_positions(run, positions)
    set_character_widths(run, widths)
    var tree = single_run_tree(Role.PasswordInput, run^)
    var input = node_by_id(tree, NodeId(1)).value()
    var sub = document_range(input)
    sub.set_start(text_position_from_global_usv_index(input, 1).value())
    sub.set_end(text_position_from_global_usv_index(input, 3).value())
    assert_equal(len(sub.bounding_boxes()), 0)
    assert_true(is_raw(text_position_at_point(input, Point(25.0, 10.0)), 2, 0))
    assert_equal(tree.node_count(), 3)


def test_character_metrics_guards_password_runs_and_allows_single_glyph_metrics() raises:
    password_case(List[Float32](), [10.0])
    password_case([0.0], List[Float32]())

    var valid_run = new_node(Role.TextRun)
    set_value(valid_run, "secret")
    set_character_lengths(valid_run, [1, 1, 1, 1, 1, 1])
    set_bounds(valid_run, Rect(0.0, 0.0, 60.0, 20.0))
    set_character_positions(valid_run, [0.0])
    set_character_widths(valid_run, [10.0])
    var tree = single_run_tree(Role.PasswordInput, valid_run^)
    var input = node_by_id(tree, NodeId(1)).value()
    var sub = document_range(input)
    sub.set_start(text_position_from_global_usv_index(input, 1).value())
    sub.set_end(text_position_from_global_usv_index(input, 3).value())
    var boxes = sub.bounding_boxes()
    assert_equal(len(boxes), 1)
    assert_true(boxes[0] == Rect(10.0, 0.0, 30.0, 20.0))
    assert_true(is_raw(text_position_at_point(input, Point(25.0, 10.0)), 2, 2))
    assert_equal(tree.node_count(), 3)


def empty_slices_case(with_empty_slices: Bool) raises:
    var empty_rect = Rect(4.0, 8.0, 14.0, 28.0)
    var empty_run = new_node(Role.TextRun)
    set_value(empty_run, "")
    set_character_lengths(empty_run, List[UInt8]())
    set_bounds(empty_run, empty_rect)
    if with_empty_slices:
        set_character_positions(empty_run, List[Float32]())
        set_character_widths(empty_run, List[Float32]())
    var tree = single_run_tree(Role.TextInput, empty_run^)
    var input = node_by_id(tree, NodeId(1)).value()
    var boxes = document_range(input).bounding_boxes()
    assert_equal(len(boxes), 1)
    assert_true(boxes[0] == empty_rect)
    assert_true(is_raw(text_position_at_point(input, Point(8.0, 15.0)), 2, 0))
    assert_equal(tree.node_count(), 3)


def test_empty_text_run_preserves_bounds_and_overlong_metrics_clamp_to_lengths() raises:
    empty_slices_case(True)
    empty_slices_case(False)

    var run = new_node(Role.TextRun)
    set_value(run, "ab")
    set_character_lengths(run, [1, 1])
    set_bounds(run, Rect(0.0, 0.0, 50.0, 20.0))
    set_character_positions(run, [0.0, 10.0, 20.0, 30.0, 40.0])
    set_character_widths(run, [10.0, 10.0, 10.0, 10.0, 10.0])
    var tree = single_run_tree(Role.TextInput, run^)
    var input = node_by_id(tree, NodeId(1)).value()

    var hit = text_position_at_point(input, Point(35.0, 10.0))
    assert_true(is_raw(hit, 2, 2))
    var sub = document_range(input)
    sub.set_start(text_position_from_global_usv_index(input, 1).value())
    sub.set_end(hit)
    assert_equal(sub.text(), "b")
    var boxes = sub.bounding_boxes()
    assert_equal(len(boxes), 1)
    assert_true(boxes[0] == Rect(10.0, 0.0, 20.0, 20.0))
    assert_equal(tree.node_count(), 3)


def cmp_eq(a: TextPosition, b: TextPosition) -> Bool:
    var c = a.partial_cmp(b)
    return Bool(c) and c.value() == 0


def test_empty_leading_middle_and_trailing_text_runs_terminate_navigation_and_compare_equal() raises:
    var runs = List[Tuple[NodeId, Node]]()
    runs.append((NodeId(2), empty_run()))
    runs.append((NodeId(3), empty_run()))
    runs.append((NodeId(4), text_run("ab\n")))
    runs.append((NodeId(5), empty_run()))
    runs.append((NodeId(6), empty_run()))
    runs.append((NodeId(7), text_run("cd")))
    runs.append((NodeId(8), empty_run()))
    runs.append((NodeId(9), empty_run()))
    var tree = multi_run_tree(runs^)
    var input = node_by_id(tree, NodeId(1)).value()
    var doc_start = document_start(input)
    var doc_end = document_end(input)
    var at_r1_start = text_position_from_global_usv_index(input, 0).value()
    var at_r1_end = text_position_from_global_usv_index(input, 2).value().forward_to_character_end()
    var at_e2 = TextPosition(input, InnerPosition(node_by_id(tree, NodeId(5)).value(), 0))
    var at_r2_start = text_position_from_global_usv_index(input, 3).value()
    var at_r2_end = text_position_from_global_usv_index(input, 4).value().forward_to_character_end()

    assert_true(doc_start.is_document_start())
    assert_true(at_r1_start.is_document_start())
    assert_true(cmp_eq(doc_start, at_r1_start))
    assert_true(is_raw(doc_start.biased_to_start(), 4, 0))
    assert_true(is_raw(at_r1_start.biased_to_end(), 2, 0))

    assert_true(cmp_eq(at_r1_end, at_e2))
    assert_true(cmp_eq(at_e2, at_r2_start))
    assert_true(is_raw(at_e2.biased_to_start(), 7, 0))
    assert_true(is_raw(at_e2.biased_to_end(), 4, 3))

    assert_true(at_r2_end.is_document_end())
    assert_true(doc_end.is_document_end())
    assert_true(cmp_eq(at_r2_end, doc_end))
    assert_true(is_raw(doc_end.biased_to_end(), 7, 2))

    assert_equal(document_range(input).text(), "ab\ncd")
    assert_equal(doc_start.to_line_index(), 0)
    assert_equal(at_r1_start.to_line_index(), 0)
    assert_equal(at_r1_end.to_line_index(), 0)
    assert_equal(at_r2_start.to_line_index(), 1)
    assert_equal(at_r2_end.to_line_index(), 1)
    assert_true(is_raw(doc_start.forward_to_paragraph_end(), 4, 3))
    assert_true(is_raw(doc_start.forward_to_paragraph_start(), 7, 0))
    assert_true(doc_end.forward_to_paragraph_start().is_document_end())
    assert_true(is_raw(at_r2_end.backward_to_paragraph_start(), 7, 0))
    assert_true(is_raw(at_r2_start.backward_to_paragraph_start(), 4, 0))
    assert_true(at_r1_start.backward_to_paragraph_start().is_document_start())
    assert_equal(line_range_from_index(input, 0).value().text(), "ab\n")
    assert_equal(line_range_from_index(input, 1).value().text(), "cd")
    assert_false(Bool(line_range_from_index(input, 2)))

    var pos = doc_start
    var fwd_steps = 0
    while not pos.is_document_end():
        pos = pos.forward_to_character_start()
        fwd_steps += 1
        assert_true(fwd_steps <= 16)
    assert_equal(fwd_steps, 5)

    pos = doc_end
    var bwd_steps = 0
    while not pos.is_document_start():
        pos = pos.backward_to_character_start()
        bwd_steps += 1
        assert_true(bwd_steps <= 16)
    assert_equal(bwd_steps, 5)

    var er = List[Tuple[NodeId, Node]]()
    er.append((NodeId(2), empty_run()))
    er.append((NodeId(3), empty_run()))
    var all_empty = multi_run_tree(er^)
    var ei = node_by_id(all_empty, NodeId(1)).value()
    assert_true(document_start(ei).is_document_end())
    assert_true(document_end(ei).is_document_start())
    assert_true(cmp_eq(document_start(ei), document_end(ei)))
    assert_true(document_range(ei).is_degenerate())
    assert_equal(document_start(ei).to_line_index(), 0)
    assert_true(document_end(ei).forward_to_paragraph_start().is_document_end())
    assert_true(document_start(ei).backward_to_paragraph_start().is_document_start())
    assert_equal(tree.node_count() + all_empty.node_count(), 10 + 4)


def test_cyclic_line_links_long_runs_over_255_chars_and_foreign_selections_are_guarded() raises:
    var input1 = new_node(Role.MultilineTextInput)
    set_text_direction(input1, TextDirection.LeftToRight)
    set_children(input1, [NodeId(2), NodeId(3), NodeId(4), NodeId(5)])
    set_text_selection(input1, TextSelection(raw(2, 0), raw(11, 0)))
    var input2 = new_node(Role.MultilineTextInput)
    set_text_direction(input2, TextDirection.LeftToRight)
    set_children(input2, [NodeId(11)])
    set_text_selection(input2, TextSelection(raw(2, 0), raw(11, 0)))

    var a = text_run("aa")
    set_previous_on_line(a, NodeId(11))
    set_next_on_line(a, NodeId(3))
    var b = text_run("bb")
    set_previous_on_line(b, NodeId(4))
    set_next_on_line(b, NodeId(2))
    var c = text_run("cc")
    set_previous_on_line(c, NodeId(3))
    set_next_on_line(c, NodeId(11))
    var d = text_run("dd")
    set_previous_on_line(d, NodeId(5))
    set_next_on_line(d, NodeId(999))

    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), window([NodeId(1), NodeId(10)])))
    nodes.append((NodeId(1), input1^))
    nodes.append((NodeId(2), a^))
    nodes.append((NodeId(3), b^))
    nodes.append((NodeId(4), c^))
    nodes.append((NodeId(5), d^))
    nodes.append((NodeId(10), input2^))
    nodes.append((NodeId(11), text_run("zz")))
    var tree = mk_tree(nodes^)

    var i1 = node_by_id(tree, NodeId(1)).value()
    var i2 = node_by_id(tree, NodeId(10)).value()
    assert_false(Bool(text_selection(i1)))
    assert_true(Bool(text_selection_anchor(i1)))
    assert_false(Bool(text_selection_focus(i1)))
    assert_false(Bool(text_selection(i2)))
    assert_false(Bool(text_selection_anchor(i2)))
    assert_true(Bool(text_selection_focus(i2)))
    assert_false(is_text_run_in_root(node_by_id(tree, NodeId(2)).value(), NodeId(2)))
    assert_false(is_text_run_in_root(i1, NodeId(0)))

    var p_a = text_position_from_global_usv_index(i1, 0).value()
    var p_b = text_position_from_global_usv_index(i1, 2).value()
    var p_c = text_position_from_global_usv_index(i1, 4).value()
    var p_d = text_position_from_global_usv_index(i1, 6).value()
    assert_equal(p_a.to_line_index(), 0)
    assert_true(is_text_run_in_root(p_a.forward_to_line_end().inner_node(), NodeId(1)))
    assert_true(p_c.forward_to_line_end().inner_node().id() == NodeId(4))
    assert_true(is_raw(p_d.forward_to_line_end(), 5, 2))
    assert_true(is_text_run_in_root(p_b.backward_to_line_start().inner_node(), NodeId(1)))
    assert_true(is_text_run_in_root(p_b.forward_to_paragraph_start().inner_node(), NodeId(1)))
    assert_true(is_text_run_in_root(p_b.forward_to_paragraph_end().inner_node(), NodeId(1)))
    assert_true(is_text_run_in_root(p_b.backward_to_paragraph_start().inner_node(), NodeId(1)))
    assert_true(p_d.to_line_index() <= tree.node_count())

    # Period-2 backward/forward line links also terminate inside the root.
    var r2 = text_run("b")
    set_previous_on_line(r2, NodeId(5))
    var r3 = text_run("c")
    set_next_on_line(r3, NodeId(2))
    var cr = List[Tuple[NodeId, Node]]()
    cr.append((NodeId(2), text_run("a")))
    cr.append((NodeId(3), r2^))
    cr.append((NodeId(4), r3^))
    cr.append((NodeId(5), text_run("d")))
    var cyc_tree = multi_run_tree(cr^)
    var cyc_input = node_by_id(cyc_tree, NodeId(1)).value()
    var cyc_b = text_position_from_global_usv_index(cyc_input, 1).value()
    var cyc_d = text_position_from_global_usv_index(cyc_input, 3).value()
    assert_true(is_text_run_in_root(cyc_b.forward_to_paragraph_start().inner_node(), NodeId(1)))
    assert_true(is_text_run_in_root(cyc_b.forward_to_paragraph_end().inner_node(), NodeId(1)))
    assert_true(is_text_run_in_root(cyc_d.backward_to_paragraph_start().inner_node(), NodeId(1)))
    assert_true(cyc_d.to_line_index() <= cyc_tree.node_count())

    # A WeakRange fails to upgrade after its TextRun moves under another input.
    var src_i1 = new_node(Role.TextInput)
    set_children(src_i1, [NodeId(2)])
    var src_i2 = new_node(Role.TextInput)
    set_children(src_i2, [NodeId(3)])
    var sn = List[Tuple[NodeId, Node]]()
    sn.append((NodeId(0), window([NodeId(1), NodeId(10)])))
    sn.append((NodeId(1), src_i1^))
    sn.append((NodeId(2), text_run("aa")))
    sn.append((NodeId(10), src_i2^))
    sn.append((NodeId(3), text_run("ok")))
    var src_tree = mk_tree(sn^)
    var weak = document_range(node_by_id(src_tree, NodeId(1)).value()).downgrade()
    var dst_i1 = new_node(Role.TextInput)
    set_children(dst_i1, [NodeId(3)])
    var dst_i2 = new_node(Role.TextInput)
    set_children(dst_i2, [NodeId(2)])
    var dn = List[Tuple[NodeId, Node]]()
    dn.append((NodeId(0), window([NodeId(1), NodeId(10)])))
    dn.append((NodeId(1), dst_i1^))
    dn.append((NodeId(3), text_run("ok")))
    dn.append((NodeId(10), dst_i2^))
    dn.append((NodeId(2), text_run("aa")))
    var moved_tree = mk_tree(dn^)
    assert_false(Bool(weak.upgrade(moved_tree)))

    # Runs longer than 255 characters must not wrap u8 word-start indices.
    var long_run = new_node(Role.TextRun)
    set_value(long_run, "a" * 270)
    var lens = List[UInt8]()
    for _ in range(270):
        lens.append(1)
    set_character_lengths(long_run, lens)
    set_word_starts(long_run, [0, 10, 200])
    var tail_run = text_run("end")
    set_word_starts(tail_run, [0])
    var lr = List[Tuple[NodeId, Node]]()
    lr.append((NodeId(2), long_run^))
    lr.append((NodeId(3), tail_run^))
    var long_tree = multi_run_tree(lr^)
    var long_input = node_by_id(long_tree, NodeId(1)).value()
    var p200 = text_position_from_global_usv_index(long_input, 200).value()
    var p256 = text_position_from_global_usv_index(long_input, 256).value()
    var p260 = text_position_from_global_usv_index(long_input, 260).value()
    assert_true(p200.is_word_start())
    assert_true(is_raw(p200.forward_to_word_start(), 3, 0))
    var ps: List[TextPosition] = [p256, p260]
    for p in ps:
        assert_false(p.is_word_start())
        assert_true(is_raw(p.forward_to_word_start(), 3, 0))
        assert_true(is_raw(p.backward_to_word_start(), 2, 200))

    # Non-finite points, metrics, bounds, and transforms are guarded.
    var bad_run = text_run("abc")
    set_bounds(bad_run, Rect(0.0, 0.0, 30.0, 20.0))
    set_character_positions(bad_run, [0.0, nan[DType.float32](), 20.0])
    set_character_widths(bad_run, [10.0, 10.0, -5.0])
    var bad_tree = single_run_tree(Role.TextInput, bad_run^)
    var bad_input = node_by_id(bad_tree, NodeId(1)).value()
    assert_true(text_position_at_point(bad_input, Point(nan[DType.float64](), 5.0)) == document_start(bad_input))
    assert_true(text_position_at_point(bad_input, Point(5.0, inf[DType.float64]())) == document_start(bad_input))
    assert_true(is_raw(text_position_at_point(bad_input, Point(5.0, 10.0)), 2, 0))
    assert_true(is_raw(text_position_at_point(bad_input, Point(15.0, 10.0)), 2, 3))
    assert_true(is_raw(text_position_at_point(bad_input, Point(22.0, 10.0)), 2, 3))
    var bad_node = node_by_id(bad_tree, NodeId(2)).value()
    assert_equal(character_index_at_point(bad_node, bad_input, Point(nan[DType.float64](), 0.0)), 0)
    var sub = document_range(bad_input)
    sub.set_start(text_position_from_global_usv_index(bad_input, 1).value())
    sub.set_end(text_position_from_global_usv_index(bad_input, 2).value())
    assert_equal(len(sub.bounding_boxes()), 0)

    transform_case(Rect(nan[DType.float64](), 0.0, 20.0, 20.0), Affine.identity())
    transform_case(Rect(-Float64.max_finite, 0.0, Float64.max_finite, 20.0), Affine.identity())
    transform_case(Rect(0.0, 0.0, 20.0, 20.0), Affine.scale(inf[DType.float64]()))
    assert_equal(
        moved_tree.node_count() + src_tree.node_count() + long_tree.node_count() + bad_tree.node_count(),
        5 + 5 + 4 + 3,
    )
    assert_equal(cyc_tree.node_count(), 6)


def transform_case(bounds: Rect, transform: Affine) raises:
    var run = text_run("ab")
    set_bounds(run, bounds)
    set_transform(run, transform)
    set_character_positions(run, [0.0, 10.0])
    set_character_widths(run, [10.0, 10.0])
    var t = single_run_tree(Role.TextInput, run^)
    assert_equal(len(document_range(node_by_id(t, NodeId(1)).value()).bounding_boxes()), 0)
    assert_equal(t.node_count(), 3)


def nested_case(outer_role: Role, wrapper_role: Role) raises:
    var outer = new_node(outer_role)
    set_text_direction(outer, TextDirection.LeftToRight)
    set_children(outer, [NodeId(2), NodeId(3), NodeId(10)])
    set_text_selection(outer, TextSelection(raw(2, 0), raw(11, 0)))
    var outer_run = text_run("out")
    set_next_on_line(outer_run, NodeId(11))
    var wrapper = new_node(wrapper_role)
    set_children(wrapper, [NodeId(4)])
    var inner = new_node(Role.TextInput)
    set_text_direction(inner, TextDirection.LeftToRight)
    set_children(inner, [NodeId(11)])
    set_text_selection(inner, TextSelection(raw(11, 0), raw(11, 2)))
    var inner_run = text_run("in")
    set_previous_on_line(inner_run, NodeId(2))

    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), window([NodeId(1)])))
    nodes.append((NodeId(1), outer^))
    nodes.append((NodeId(2), outer_run^))
    nodes.append((NodeId(3), wrapper^))
    nodes.append((NodeId(4), text_run("hdr")))
    nodes.append((NodeId(10), inner^))
    nodes.append((NodeId(11), inner_run^))
    var tree = mk_tree(nodes^)

    var outer_ref = node_by_id(tree, NodeId(1)).value()
    var inner_ref = node_by_id(tree, NodeId(10)).value()
    assert_true(is_text_run_in_root(node_by_id(tree, NodeId(2)).value(), NodeId(1)))
    assert_true(is_text_run_in_root(node_by_id(tree, NodeId(4)).value(), NodeId(1)))
    assert_false(is_text_run_in_root(node_by_id(tree, NodeId(11)).value(), NodeId(1)))
    assert_true(is_text_run_in_root(node_by_id(tree, NodeId(11)).value(), NodeId(10)))
    assert_equal(document_range(outer_ref).text(), "outhdr")
    assert_false(Bool(text_selection(outer_ref)))
    assert_false(Bool(text_selection_focus(outer_ref)))
    assert_equal(text_selection(inner_ref).value().text(), "in")
    assert_true(document_start(outer_ref).forward_to_line_end().inner_node().id() == NodeId(2))
    assert_true(document_start(inner_ref).backward_to_line_start().inner_node().id() == NodeId(11))

    var weak_outer = document_start(outer_ref).to_degenerate_range().downgrade()
    var m_outer = new_node(outer_role)
    set_children(m_outer, [NodeId(4), NodeId(10)])
    var m_inner = new_node(Role.TextInput)
    set_children(m_inner, [NodeId(2)])
    var mn = List[Tuple[NodeId, Node]]()
    mn.append((NodeId(0), window([NodeId(1)])))
    mn.append((NodeId(1), m_outer^))
    mn.append((NodeId(4), text_run("hdr")))
    mn.append((NodeId(10), m_inner^))
    mn.append((NodeId(2), text_run("out")))
    var moved = mk_tree(mn^)
    assert_false(Bool(weak_outer.upgrade(moved)))
    assert_equal(tree.node_count(), 7)


def make_sel_tree(anchor: RawPos, focus: RawPos, r0: Node, r1: Node, r2: Node) raises -> A11yTree:
    var input = new_node(Role.MultilineTextInput)
    set_text_direction(input, TextDirection.LeftToRight)
    set_children(input, [NodeId(2), NodeId(3), NodeId(4)])
    set_text_selection(input, TextSelection(anchor, focus))
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), window([NodeId(1)])))
    nodes.append((NodeId(1), input^))
    nodes.append((NodeId(2), r0.copy()))
    nodes.append((NodeId(3), r1.copy()))
    nodes.append((NodeId(4), r2.copy()))
    return mk_tree(nodes^)


def degenerate_case(anchor: RawPos, focus: RawPos, r0: Node, r1: Node, r2: Node) raises:
    var t = make_sel_tree(anchor, focus, r0, r1, r2)
    var input = node_by_id(t, NodeId(1)).value()
    var sel = text_selection(input).value()
    assert_true(sel.is_degenerate())
    assert_equal(sel.text(), "")
    var boxes = sel.bounding_boxes()
    var other = sel.start_position().to_degenerate_range().bounding_boxes()
    assert_equal(len(boxes), len(other))
    for k in range(len(boxes)):
        assert_true(boxes[k] == other[k])
        assert_true(boxes[k].is_empty())
    assert_equal(t.node_count(), 5)


def test_nested_editable_roots_cyclic_line_index_and_reversed_degenerate_ranges() raises:
    nested_case(Role.MultilineTextInput, Role.Heading)
    nested_case(Role.Document, Role.Label)

    # 2. Cyclic line links terminate and return None for line_range_from_index.
    var c1 = text_run("a")
    set_previous_on_line(c1, NodeId(4))
    var c2 = text_run("b")
    set_previous_on_line(c2, NodeId(5))
    var c3 = text_run("c")
    set_next_on_line(c3, NodeId(2))
    var cr = List[Tuple[NodeId, Node]]()
    cr.append((NodeId(2), c1^))
    cr.append((NodeId(3), c2^))
    cr.append((NodeId(4), c3^))
    cr.append((NodeId(5), text_run("d")))
    var cyc = multi_run_tree(cr^)
    var cyc_input = node_by_id(cyc, NodeId(1)).value()
    assert_equal(line_range_from_index(cyc_input, 0).value().text(), "a")
    assert_equal(line_range_from_index(cyc_input, 1).value().text(), "b")
    assert_false(Bool(line_range_from_index(cyc_input, 2)))
    assert_false(Bool(line_range_from_index(cyc_input, 3)))
    assert_false(Bool(line_range_from_index(cyc_input, 10000)))
    assert_false(Bool(line_range_from_index(cyc_input, Int.max)))

    var adj_b = text_run("b")
    set_next_on_line(adj_b, NodeId(2))
    var ar = List[Tuple[NodeId, Node]]()
    ar.append((NodeId(2), text_run("a")))
    ar.append((NodeId(3), adj_b^))
    var adj = multi_run_tree(ar^)
    var adj_input = node_by_id(adj, NodeId(1)).value()
    assert_equal(line_range_from_index(adj_input, 0).value().text(), "a")
    assert_false(Bool(line_range_from_index(adj_input, 1)))

    # 3. Reversed equivalent endpoints across an empty run stay degenerate without leaking run2.
    var r0 = text_run("a")
    set_bounds(r0, Rect(0.0, 0.0, 10.0, 20.0))
    set_character_positions(r0, [0.0])
    set_character_widths(r0, [10.0])
    var r1 = empty_run()
    var r2 = text_run("xyz")
    set_bounds(r2, Rect(10.0, 0.0, 40.0, 20.0))
    set_character_positions(r2, [0.0, 10.0, 20.0])
    set_character_widths(r2, [10.0, 10.0, 10.0])

    degenerate_case(raw(4, 0), raw(2, 1), r0, r1, r2)
    degenerate_case(raw(2, 1), raw(4, 0), r0, r1, r2)
    degenerate_case(raw(3, 0), raw(2, 1), r0, r1, r2)

    var raw_t = make_sel_tree(raw(4, 0), raw(2, 1), r0, r1, r2)
    var raw_range = TextRange(
        node_by_id(raw_t, NodeId(1)).value(),
        InnerPosition(node_by_id(raw_t, NodeId(4)).value(), 0),
        InnerPosition(node_by_id(raw_t, NodeId(2)).value(), 1),
    )
    assert_true(raw_range.is_degenerate())
    assert_equal(raw_range.text(), "")
    var rb = raw_range.bounding_boxes()
    assert_equal(len(rb), 1)
    assert_true(rb[0] == Rect(10.0, 0.0, 10.0, 20.0))

    var rev_t = make_sel_tree(raw(4, 1), raw(2, 0), r0, r1, r2)
    var rev_sel = text_selection(node_by_id(rev_t, NodeId(1)).value()).value()
    assert_false(rev_sel.is_degenerate())
    assert_equal(rev_sel.text(), "ax")
    assert_equal(cyc.node_count() + adj.node_count() + raw_t.node_count() + rev_t.node_count(), 6 + 4 + 5 + 5)


def test_word_starts_filter_unsorted_and_oob_indices_and_clamp_stale_positions() raises:
    var r1 = text_run("ab cd")
    set_word_starts(r1, [9, 5, 3, 0, 3])
    var r_empty = empty_run()
    set_word_starts(r_empty, [0, 2])
    var r2 = text_run("ef gh")
    set_word_starts(r2, [8, 5, 4, 1])
    var rr = List[Tuple[NodeId, Node]]()
    rr.append((NodeId(2), r1^))
    rr.append((NodeId(3), r_empty^))
    rr.append((NodeId(4), r2^))
    var tree = multi_run_tree(rr^)
    var input = node_by_id(tree, NodeId(1)).value()

    assert_true(pos_at(input, tree, 2, 0).is_word_start())
    assert_false(pos_at(input, tree, 2, 1).is_word_start())
    assert_true(pos_at(input, tree, 2, 3).is_word_start())
    assert_false(pos_at(input, tree, 2, 5).is_word_start())
    assert_false(pos_at(input, tree, 2, 9).is_word_start())
    assert_false(pos_at(input, tree, 3, 0).is_word_start())
    assert_true(pos_at(input, tree, 4, 1).is_word_start())
    assert_true(pos_at(input, tree, 4, 4).is_word_start())
    assert_false(pos_at(input, tree, 4, 5).is_word_start())

    assert_true(is_raw(pos_at(input, tree, 2, 0).forward_to_word_start(), 2, 3))
    assert_true(is_raw(pos_at(input, tree, 2, 3).forward_to_word_start(), 4, 1))
    assert_true(is_raw(pos_at(input, tree, 4, 1).forward_to_word_start(), 4, 4))
    assert_true(pos_at(input, tree, 4, 4).forward_to_word_start() == document_end(input))

    assert_true(is_raw(pos_at(input, tree, 4, 5).backward_to_word_start(), 4, 4))
    assert_true(is_raw(pos_at(input, tree, 4, 4).backward_to_word_start(), 4, 1))
    assert_true(is_raw(pos_at(input, tree, 4, 1).backward_to_word_start(), 2, 3))
    assert_true(is_raw(pos_at(input, tree, 2, 3).backward_to_word_start(), 2, 0))
    assert_true(is_raw(pos_at(input, tree, 2, 50).backward_to_word_start(), 2, 3))

    # Stale/out-of-bounds character_index clamps in global indexing and traverse_text.
    var uni_tree = single_run_tree(Role.TextInput, text_run("ab\U0001F600"))
    var uni_in = node_by_id(uni_tree, NodeId(1)).value()
    var uni_run = node_by_id(uni_tree, NodeId(2)).value()
    var oob = TextPosition(uni_in, InnerPosition(uni_run, 99))
    assert_equal(oob.to_global_usv_index(), 3)
    assert_equal(oob.to_global_utf16_index(), 4)
    var partial = TextRange(uni_in, InnerPosition(uni_run, 1), InnerPosition(uni_run, 99))
    assert_equal(partial.text(), "b\U0001F600")
    var past_end = TextRange(uni_in, InnerPosition(uni_run, 50), InnerPosition(uni_run, 99))
    assert_equal(past_end.text(), "")

    var pwd_tree = single_run_tree(Role.PasswordInput, text_run("abc"))
    var pwd_in = node_by_id(pwd_tree, NodeId(1)).value()
    var pwd_run = node_by_id(pwd_tree, NodeId(2)).value()
    var pwd_oob = TextPosition(pwd_in, InnerPosition(pwd_run, 99))
    assert_equal(pwd_oob.to_global_usv_index(), 3)
    assert_equal(pwd_oob.to_global_utf16_index(), 3)
    var pwd_range = TextRange(pwd_in, InnerPosition(pwd_run, 1), InnerPosition(pwd_run, 99))
    var count = 0
    for _ in pwd_range.text().codepoints():
        count += 1
    assert_equal(count, 2)

    # Cross-root set_start / set_end are ignored instead of panicking or corrupting the range.
    var a = new_node(Role.TextInput)
    set_children(a, [NodeId(3)])
    var b = new_node(Role.TextInput)
    set_children(b, [NodeId(4)])
    var tn = List[Tuple[NodeId, Node]]()
    tn.append((NodeId(0), window([NodeId(1), NodeId(2)])))
    tn.append((NodeId(1), a^))
    tn.append((NodeId(2), b^))
    tn.append((NodeId(3), text_run("abc")))
    tn.append((NodeId(4), text_run("xyz")))
    var two = mk_tree(tn^)
    var in_a = node_by_id(two, NodeId(1)).value()
    var in_b = node_by_id(two, NodeId(2)).value()
    var rng = document_range(in_a)
    var orig_start = rng.start_position()
    var orig_end = rng.end_position()
    rng.set_start(document_start(in_b))
    assert_true(rng.start_position() == orig_start and rng.end_position() == orig_end)
    rng.set_end(document_end(in_b))
    assert_true(rng.start_position() == orig_start and rng.end_position() == orig_end)
    assert_equal(
        tree.node_count() + uni_tree.node_count() + pwd_tree.node_count() + two.node_count(),
        5 + 3 + 3 + 5,
    )


def pos_at(input: NodeRef, mut tree: A11yTree, id: Int, idx: Int) raises -> TextPosition:
    return TextPosition(input, InnerPosition(node_by_id(tree, n(id)).value(), idx))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
