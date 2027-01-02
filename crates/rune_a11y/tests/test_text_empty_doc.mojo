# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/text_empty_doc_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for text/mod.mojo, text/node.mojo and text/range.mojo on empty documents (part 84.6).

Ported (3 of 3 upstream tests):
- empty_document_supports_text_ranges_without_leaking_siblings
- empty_document_anchor_round_trips_through_clamped_upgrade_and_text_selection
- empty_root_web_area_supports_text_ranges_and_anchor_upgrade
"""
from std.collections import Optional
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_a11y.geometry import Point, Rect
from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind
from rune_a11y.model.props import (
    new_node,
    set_bounds,
    set_character_lengths,
    set_children,
    set_text_direction,
    set_text_selection,
    set_value,
)
from rune_a11y.roles import Role, TextDirection, TextPosition as WeakPosition, TextSelection
from rune_a11y.text.mod import InnerPosition
from rune_a11y.text.node import (
    document_end,
    document_range,
    document_start,
    line_range_from_index,
    supports_text_ranges,
    text_position_at_point,
    text_selection,
    text_selection_anchor,
    text_selection_focus,
)
from rune_a11y.tree.node_ref import node_by_id
from rune_a11y.tree.store import A11yTree


def mk_tree(var nodes: List[Tuple[NodeId, Node]]) raises -> A11yTree:
    return A11yTree.new(
        TreeUpdate(nodes^, Optional[TreeInfo](TreeInfo.new(NodeId(0))), TreeId.root(), NodeId(0), UpdateKind.Full),
        True,
    )


def text_run(value: String) -> Node:
    var run = new_node(Role.TextRun)
    set_value(run, value)
    var lens = List[UInt8]()
    for cp in value.codepoints():
        lens.append(UInt8(cp.utf8_byte_length()))
    set_character_lengths(run, lens)
    return run^


def test_empty_document_supports_text_ranges_without_leaking_siblings() raises:
    var root = new_node(Role.Window)
    set_children(root, [NodeId(1), NodeId(2), NodeId(3), NodeId(4)])
    var doc = new_node(Role.Document)
    set_bounds(doc, Rect(0.0, 0.0, 100.0, 20.0))
    set_text_direction(doc, TextDirection.LeftToRight)
    var sib = new_node(Role.Label)
    set_children(sib, [NodeId(5)])
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), root^))
    nodes.append((NodeId(1), doc^))
    nodes.append((NodeId(2), new_node(Role.TextInput)))
    nodes.append((NodeId(3), new_node(Role.Label)))
    nodes.append((NodeId(4), sib^))
    nodes.append((NodeId(5), text_run("out")))
    var tree = mk_tree(nodes^)
    var d = node_by_id(tree, NodeId(1)).value()
    assert_true(supports_text_ranges(d))
    assert_false(supports_text_ranges(node_by_id(tree, NodeId(2)).value()))
    assert_false(supports_text_ranges(node_by_id(tree, NodeId(3)).value()))
    var r = document_range(d)
    assert_true(r.is_degenerate() and r.text().byte_length() == 0 and len(r.bounding_boxes()) == 0)
    assert_true(document_start(d).is_document_start() and document_start(d).is_document_end())
    assert_true(document_start(d).forward_to_character_start() == document_end(d))
    assert_true(document_start(d).backward_to_character_start() == document_start(d))
    assert_true(text_position_at_point(d, Point(50.0, 10.0)) == document_end(d))
    var l0 = line_range_from_index(d, 0)
    assert_true(Bool(l0) and l0.value().is_degenerate())
    assert_false(Bool(line_range_from_index(d, 1)))
    var weak = r.downgrade()
    assert_true(Bool(weak.upgrade(tree)))
    var root2 = new_node(Role.Window)
    set_children(root2, [NodeId(1)])
    var doc2 = new_node(Role.Document)
    set_children(doc2, [NodeId(6)])
    var n2 = List[Tuple[NodeId, Node]]()
    n2.append((NodeId(0), root2^))
    n2.append((NodeId(1), doc2^))
    n2.append((NodeId(6), text_run("hi")))
    var populated = mk_tree(n2^)
    assert_false(Bool(weak.upgrade(populated)))
    assert_equal(tree.node_count(), 6)


def test_empty_document_anchor_round_trips_through_clamped_upgrade_and_text_selection() raises:
    var anchor = WeakPosition(NodeId(1), 0)
    var root = new_node(Role.Window)
    set_children(root, [NodeId(1)])
    var doc = new_node(Role.Document)
    set_text_direction(doc, TextDirection.LeftToRight)
    set_text_selection(doc, TextSelection(anchor, anchor))
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), root^))
    nodes.append((NodeId(1), doc^))
    var tree = mk_tree(nodes^)

    var d = node_by_id(tree, NodeId(1)).value()
    var view = d.tree
    var upgraded = InnerPosition.clamped_upgrade(view, NodeId(1), anchor)
    assert_true(Bool(upgraded), "empty document anchor at index 0 must upgrade")
    assert_true(upgraded.value().node.id() == NodeId(1) and upgraded.value().character_index == 0)
    assert_false(
        Bool(InnerPosition.clamped_upgrade(view, NodeId(1), WeakPosition(NodeId(1), 1))),
        "non-zero index on empty document anchor must be rejected like upgrade()",
    )
    assert_false(Bool(InnerPosition.clamped_upgrade(view, NodeId(0), anchor)))

    var sel = text_selection(d)
    assert_true(Bool(sel), "empty document selection must round-trip")
    assert_true(sel.value().is_degenerate())
    assert_equal(sel.value().text().byte_length(), 0)
    assert_true(sel.value().start_position() == document_start(d))
    assert_true(sel.value().end_position() == document_end(d))
    var sa = text_selection_anchor(d)
    assert_true(Bool(sa) and sa.value() == document_start(d))
    var sf = text_selection_focus(d)
    assert_true(Bool(sf) and sf.value() == document_end(d))

    # Once a TextRun is inserted, the empty-document root anchor is invalidated.
    var root2 = new_node(Role.Window)
    set_children(root2, [NodeId(1)])
    var doc2 = new_node(Role.Document)
    set_children(doc2, [NodeId(2)])
    set_text_selection(doc2, TextSelection(anchor, anchor))
    var n2 = List[Tuple[NodeId, Node]]()
    n2.append((NodeId(0), root2^))
    n2.append((NodeId(1), doc2^))
    n2.append((NodeId(2), text_run("hi")))
    var populated = mk_tree(n2^)
    var pd = node_by_id(populated, NodeId(1)).value()
    assert_false(Bool(InnerPosition.clamped_upgrade(pd.tree, NodeId(1), anchor)))
    assert_false(Bool(text_selection(pd)))
    assert_equal(populated.node_count(), 3)
    # NodeRef holds an untracked pointer to the tree: keep the tree alive past the last NodeRef use.
    assert_equal(tree.node_count(), 2)


def test_empty_root_web_area_supports_text_ranges_and_anchor_upgrade() raises:
    var root = new_node(Role.Window)
    set_children(root, [NodeId(1)])
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), root^))
    nodes.append((NodeId(1), new_node(Role.RootWebArea)))
    var tree = mk_tree(nodes^)
    var node = node_by_id(tree, NodeId(1)).value()
    assert_true(supports_text_ranges(node))
    var r = document_range(node)
    assert_true(r.is_degenerate() and r.text().byte_length() == 0)
    var weak = r.downgrade()
    assert_true(Bool(weak.upgrade(tree)))

    var root2 = new_node(Role.Window)
    set_children(root2, [NodeId(1)])
    var web2 = new_node(Role.RootWebArea)
    set_children(web2, [NodeId(2)])
    var n2 = List[Tuple[NodeId, Node]]()
    n2.append((NodeId(0), root2^))
    n2.append((NodeId(1), web2^))
    n2.append((NodeId(2), text_run("hi")))
    var populated = mk_tree(n2^)
    assert_false(Bool(weak.upgrade(populated)))
    assert_equal(tree.node_count(), 2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
