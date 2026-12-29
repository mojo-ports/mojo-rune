# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/tree/node_ref.rs
# (inline tests) and the layout assert of the same part.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the tree store, NodeRef and the change handler (part 84.3, A1).

Ported (1 of 1 upstream test in node_ref.rs):
- children_skips_missing_duplicate_and_non_canonical_edges

Layout rule (value check, not a Rust assert):
- node_inline_size_stays_within_128_bytes: `size_of[NodeRef]()` is at most 128 bytes.

Not ported: none.
"""
from std.sys.info import size_of
from std.testing import TestSuite, assert_equal, assert_true

from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind
from rune_a11y.model.props import new_node, set_children
from rune_a11y.roles import Role
from rune_a11y.tree.handler import BridgeChangeHandler, NoopChangeHandler
from rune_a11y.tree.node_ref import NodeRef, node_by_id, root
from rune_a11y.tree.store import A11yTree, ChangeFlags, NodeStats


def test_children_skips_missing_duplicate_and_non_canonical_edges() raises:
    var root_node = new_node(Role.Window)
    var root_kids = List[NodeId]()
    root_kids.append(NodeId(1))
    root_kids.append(NodeId(99))
    root_kids.append(NodeId(1))
    root_kids.append(NodeId(2))
    root_kids.append(NodeId(0))
    set_children(root_node, root_kids)

    var first = new_node(Role.GenericContainer)
    var first_kids = List[NodeId]()
    first_kids.append(NodeId(2))
    set_children(first, first_kids)

    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), root_node^))
    nodes.append((NodeId(1), first^))
    nodes.append((NodeId(2), new_node(Role.Button)))
    var tree = A11yTree.new(
        TreeUpdate(nodes^, Optional[TreeInfo](TreeInfo.new(NodeId(0))), TreeId.root(), NodeId(0), UpdateKind.Full),
        True,
    )

    var top = root(tree)
    var fwd = List[UInt64]()
    for c in top.children():
        fwd.append(c.id().value)
    var kids = top.children()
    var rev = List[UInt64]()
    var i = len(kids)
    while i > 0:
        i -= 1
        rev.append(kids[i].id().value)
    assert_equal(len(fwd), 2)
    assert_equal(fwd[0], UInt64(1))
    assert_equal(fwd[1], UInt64(2))
    assert_equal(len(rev), 2)
    assert_equal(rev[0], UInt64(2))
    assert_equal(rev[1], UInt64(1))

    var one = node_by_id(tree, NodeId(1))
    assert_true(Bool(one))
    assert_equal(len(one.value().children()), 0)
    # NodeRef holds an untracked pointer to the tree: keep the tree alive past the last NodeRef use.
    assert_equal(tree.node_count(), 3)


def test_node_inline_size_stays_within_128_bytes() raises:
    assert_true(size_of[NodeRef]() <= 128)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
