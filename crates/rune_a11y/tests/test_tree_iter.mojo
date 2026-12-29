# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/tree/iter_tests.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the filtered sibling traversal in tree/iter.mojo (part 84.3, A2).

Ported (2 of 2 upstream tests in tree/iter_tests.rs):
- following_and_preceding_siblings_interleave_next_and_next_back
- boundary_siblings_are_empty_in_both_directions

Deviation: the Rust tests call `.next()` / `.next_back()` on an iterator that owns the filter.
Here the filter is passed to `FilteredSiblingsCore.next_front(filter)` / `next_back(filter)`.

Not ported: tree/iter_fast_tests.rs (7 tests) check the Rust inline-frame storage layout.
"""
from std.testing import TestSuite, assert_equal, assert_true

from rune_a11y.filter import FilterResult
from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind
from rune_a11y.model.props import author_id, new_node, set_author_id, set_children
from rune_a11y.roles import Role
from rune_a11y.tree.iter import FilteredSiblingsCore
from rune_a11y.tree.node_ref import NodeRef, node_by_id
from rune_a11y.tree.store import A11yTree


def build_tree() raises -> A11yTree:
    var root = new_node(Role.Window)
    var kids0: List[NodeId] = [NodeId(1), NodeId(2), NodeId(3), NodeId(4), NodeId(5)]
    set_children(root, kids0)

    var wrapper = new_node(Role.GenericContainer)
    var kids3: List[NodeId] = [NodeId(30), NodeId(31), NodeId(32)]
    set_children(wrapper, kids3)

    var hidden_sub = new_node(Role.Group)
    var kids40: List[NodeId] = [NodeId(40)]
    set_children(hidden_sub, kids40)

    var b1 = new_node(Role.Button)
    set_author_id(b1, String("skip"))

    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), root^))
    nodes.append((NodeId(1), new_node(Role.Button)))
    nodes.append((NodeId(2), b1^))
    nodes.append((NodeId(3), wrapper^))
    nodes.append((NodeId(30), new_node(Role.Button)))
    nodes.append((NodeId(31), new_node(Role.Button)))
    nodes.append((NodeId(32), new_node(Role.Button)))
    nodes.append((NodeId(4), hidden_sub^))
    nodes.append((NodeId(40), new_node(Role.Button)))
    nodes.append((NodeId(5), new_node(Role.Button)))
    return A11yTree.new(
        TreeUpdate(
            nodes^,
            Optional[TreeInfo](TreeInfo.new(NodeId(0))),
            TreeId.root(),
            NodeId(0),
            UpdateKind.Full,
        ),
        False,
    )


def sibling_filter(node: NodeRef) -> FilterResult:
    var role = node.role()
    if role == Role.GenericContainer:
        return FilterResult.ExcludeNode
    if role == Role.Group:
        return FilterResult.ExcludeSubtree
    var entry = node.tree[].nodes.get(node.id().value).value().copy()
    var author = author_id(entry.node)
    if author:
        if author.value() == "skip":
            return FilterResult.ExcludeNode
    return FilterResult.Include


def id_or_none(item: Optional[NodeRef]) -> Optional[UInt64]:
    if not item:
        return None
    return item.value().id().value


def test_following_and_preceding_siblings_interleave_next_and_next_back() raises:
    var tree = build_tree()
    var first = node_by_id(tree, NodeId(1)).value()

    var fwd = List[UInt64]()
    var fcore = FilteredSiblingsCore(first, True, sibling_filter)
    while True:
        var item = fcore.next_front(sibling_filter)
        if not item:
            break
        fwd.append(item.value().id().value)
    assert_equal(len(fwd), 4)
    assert_equal(fwd[0], UInt64(30))
    assert_equal(fwd[1], UInt64(31))
    assert_equal(fwd[2], UInt64(32))
    assert_equal(fwd[3], UInt64(5))

    var rev = List[UInt64]()
    var rcore = FilteredSiblingsCore(first, True, sibling_filter)
    while True:
        var item = rcore.next_back(sibling_filter)
        if not item:
            break
        rev.append(item.value().id().value)
    assert_equal(len(rev), 4)
    assert_equal(rev[0], UInt64(5))
    assert_equal(rev[1], UInt64(32))
    assert_equal(rev[2], UInt64(31))
    assert_equal(rev[3], UInt64(30))

    var it = FilteredSiblingsCore(first, True, sibling_filter)
    assert_equal(id_or_none(it.next_front(sibling_filter)).value(), UInt64(30))
    assert_equal(id_or_none(it.next_back(sibling_filter)).value(), UInt64(5))
    assert_equal(id_or_none(it.next_front(sibling_filter)).value(), UInt64(31))
    assert_equal(id_or_none(it.next_back(sibling_filter)).value(), UInt64(32))
    assert_true(not id_or_none(it.next_front(sibling_filter)))
    assert_true(not id_or_none(it.next_back(sibling_filter)))

    var last = node_by_id(tree, NodeId(5)).value()
    var prev = FilteredSiblingsCore(last, False, sibling_filter)
    assert_equal(id_or_none(prev.next_back(sibling_filter)).value(), UInt64(1))
    assert_equal(id_or_none(prev.next_front(sibling_filter)).value(), UInt64(32))
    assert_equal(id_or_none(prev.next_front(sibling_filter)).value(), UInt64(31))
    assert_equal(id_or_none(prev.next_back(sibling_filter)).value(), UInt64(30))
    assert_true(not id_or_none(prev.next_front(sibling_filter)))
    assert_true(not id_or_none(prev.next_back(sibling_filter)))
    # NodeRef holds an untracked pointer to the tree: keep the tree alive past the last use.
    assert_equal(tree.node_count(), 10)


def test_boundary_siblings_are_empty_in_both_directions() raises:
    var tree = build_tree()
    var last = node_by_id(tree, NodeId(5)).value()
    var following = FilteredSiblingsCore(last, True, sibling_filter)
    assert_true(not id_or_none(following.next_back(sibling_filter)))
    assert_true(not id_or_none(following.next_front(sibling_filter)))

    var first = node_by_id(tree, NodeId(1)).value()
    var preceding = FilteredSiblingsCore(first, False, sibling_filter)
    assert_true(not id_or_none(preceding.next_back(sibling_filter)))
    assert_true(not id_or_none(preceding.next_front(sibling_filter)))
    assert_equal(tree.node_count(), 10)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
