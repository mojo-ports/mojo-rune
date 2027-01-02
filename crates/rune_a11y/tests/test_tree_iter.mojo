# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/tree/iter_tests.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the filtered sibling traversal in tree/iter.mojo (part 84.3, A2).

Ported (2 of 2 upstream tests in tree/iter_tests.rs):
- following_and_preceding_siblings_interleave_next_and_next_back
- boundary_siblings_are_empty_in_both_directions

Deviation: the Rust tests call `.next()` / `.next_back()` on an iterator that owns the filter.
Here the filter is passed to `FilteredSiblingsCore.next_front(filter)` / `next_back(filter)`.

Ported from tree/iter_fast_tests.rs (4 of 7 tests), written against `FilteredChildrenCore` and
`FilteredSiblingsCore`:
- empty_and_excluded_parents_leave_children_stacks_empty (without the `spill.capacity()` checks)
- nested_exclude_levels_one_through_six_preserve_order_and_inline_cap (without the capacity checks)
- all_interleaved_schedules_for_zero_through_seven_items
- dag_shared_child_and_duplicate_edges_are_rejected

Not ported from tree/iter_fast_tests.rs (3 tests): inline_frames_push_pop_last_mut_and_reverse_across_boundaries
and inline_frames_spill_back_to_inline_and_clear test the Rust `InlineFrames` storage type, which
is a plain `List` here; detached_and_stale_parent_indices_stop_safely builds a `TreeView::Delta`
over the transaction overlay maps, and `TreeView` is not ported (see tree/store.mojo).
"""
from std.testing import TestSuite, assert_equal, assert_true

from rune_a11y.filter import FilterResult
from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind
from rune_a11y.model.props import author_id, new_node, set_author_id, set_children
from rune_a11y.roles import Role
from rune_a11y.tree.iter import FilteredChildrenCore, FilteredSiblingsCore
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


def role_filter(node: NodeRef) -> FilterResult:
    var role = node.role()
    if role == Role.GenericContainer:
        return FilterResult.ExcludeNode
    if role == Role.Group:
        return FilterResult.ExcludeSubtree
    return FilterResult.Include


def mk(role: Role, kids: List[UInt64]) -> Node:
    var n = new_node(role)
    var ids = List[NodeId]()
    for k in kids:
        ids.append(NodeId(k))
    set_children(n, ids)
    return n^


def ul(*v: UInt64) -> List[UInt64]:
    var out = List[UInt64]()
    for x in v:
        out.append(x)
    return out^


def build(var nodes: List[Tuple[NodeId, Node]]) raises -> A11yTree:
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


def add(mut nodes: List[Tuple[NodeId, Node]], id: UInt64, var n: Node):
    nodes.append((NodeId(id), n^))


def collect_children(mut tree: A11yTree, id: UInt64, reverse: Bool) raises -> List[UInt64]:
    var core = FilteredChildrenCore(node_by_id(tree, NodeId(id)).value())
    var out = List[UInt64]()
    while True:
        var item = core.next_back(role_filter) if reverse else core.next_front(role_filter)
        if not item:
            break
        out.append(item.value().id().value)
    return out^


def collect_sibs(mut tree: A11yTree, id: UInt64, forward: Bool, reverse: Bool) raises -> List[UInt64]:
    var core = FilteredSiblingsCore(node_by_id(tree, NodeId(id)).value(), forward, role_filter)
    var out = List[UInt64]()
    while True:
        var item = core.next_back(role_filter) if reverse else core.next_front(role_filter)
        if not item:
            break
        out.append(item.value().id().value)
    return out^


def assert_list(got: List[UInt64], want: List[UInt64]) raises:
    assert_equal(len(got), len(want))
    for i in range(len(got)):
        assert_equal(got[i], want[i])


def reversed_list(v: List[UInt64]) -> List[UInt64]:
    var out = List[UInt64]()
    for i in range(len(v) - 1, -1, -1):
        out.append(v[i])
    return out^


def drain_children(mut tree: A11yTree, id: UInt64, n: Int, mask: Int) raises -> List[UInt64]:
    var core = FilteredChildrenCore(node_by_id(tree, NodeId(id)).value())
    var out = List[UInt64]()
    for step in range(n):
        var item = core.next_back(role_filter) if (mask >> step) & 1 == 1 else core.next_front(role_filter)
        if item:
            out.append(item.value().id().value)
    assert_true(not core.next_front(role_filter))
    assert_true(not core.next_back(role_filter))
    return out^


def drain_sibs(mut tree: A11yTree, id: UInt64, forward: Bool, n: Int, mask: Int) raises -> List[UInt64]:
    var core = FilteredSiblingsCore(node_by_id(tree, NodeId(id)).value(), forward, role_filter)
    var out = List[UInt64]()
    for step in range(n):
        var item = core.next_back(role_filter) if (mask >> step) & 1 == 1 else core.next_front(role_filter)
        if item:
            out.append(item.value().id().value)
    assert_true(not core.next_front(role_filter))
    assert_true(not core.next_back(role_filter))
    return out^


def expected_schedule(expected: List[UInt64], mask: Int) -> List[UInt64]:
    var lo = 0
    var hi = len(expected)
    var out = List[UInt64]()
    for step in range(len(expected)):
        if (mask >> step) & 1 == 1:
            hi -= 1
            out.append(expected[hi])
        else:
            out.append(expected[lo])
            lo += 1
    return out^


def test_empty_and_excluded_parents_leave_children_stacks_empty() raises:
    var n0 = List[Tuple[NodeId, Node]]()
    add(n0, 0, new_node(Role.Window))
    var empty_tree = build(n0^)
    var core = FilteredChildrenCore(node_by_id(empty_tree, NodeId(0)).value())
    assert_equal(len(core.front), 0)
    assert_equal(len(core.back), 0)
    assert_true(not core.next_front(role_filter))
    assert_true(not core.next_back(role_filter))

    var n1 = List[Tuple[NodeId, Node]]()
    add(n1, 0, mk(Role.Window, ul(1, 2, 4)))
    add(n1, 1, new_node(Role.GenericContainer))
    add(n1, 2, mk(Role.Group, ul(3)))
    add(n1, 3, new_node(Role.Button))
    add(n1, 4, mk(Role.GenericContainer, ul(5)))
    add(n1, 5, new_node(Role.GenericContainer))
    var tree = build(n1^)
    assert_equal(len(collect_children(tree, 0, True)), 0)
    assert_equal(len(collect_children(tree, 0, False)), 0)
    var it = FilteredChildrenCore(node_by_id(tree, NodeId(0)).value())
    assert_true(not it.next_back(role_filter))
    assert_true(not it.next_front(role_filter))
    # NodeRef holds an untracked pointer to the tree: keep the trees alive past the last use.
    assert_equal(empty_tree.node_count(), 1)
    assert_equal(tree.node_count(), 6)


def test_nested_exclude_levels_one_through_six_preserve_order() raises:
    for depth in range(1, 7):
        var nodes = List[Tuple[NodeId, Node]]()
        add(nodes, 0, mk(Role.Window, ul(1)))
        add(nodes, 300, new_node(Role.Button))
        for level in range(1, depth + 1):
            var lv = UInt64(level)
            var inner = lv + 1 if level < depth else UInt64(300)
            add(nodes, lv, mk(Role.GenericContainer, ul(100 + lv, 400 + lv, inner, 200 + lv)))
            add(nodes, 100 + lv, new_node(Role.Button))
            add(nodes, 200 + lv, new_node(Role.Button))
            add(nodes, 400 + lv, mk(Role.Group, ul(500 + lv)))
            add(nodes, 500 + lv, new_node(Role.Button))
        var tree = build(nodes^)
        var left = List[UInt64]()
        for k in range(1, depth + 1):
            left.append(UInt64(100 + k))
        var right = List[UInt64]()
        for k in range(depth, 0, -1):
            right.append(UInt64(200 + k))
        var expected = left.copy()
        expected.append(300)
        for r in right:
            expected.append(r)
        assert_list(collect_children(tree, 0, False), expected)
        assert_list(collect_children(tree, 0, True), reversed_list(expected))
        assert_list(collect_sibs(tree, 300, True, False), right)
        assert_list(collect_sibs(tree, 300, True, True), reversed_list(right))
        assert_list(collect_sibs(tree, 300, False, False), reversed_list(left))
        assert_list(collect_sibs(tree, 300, False, True), left)
        assert_true(tree.node_count() > 0)


def build_interleave_tree(ids: List[UInt64], before: Optional[UInt64], after: Optional[UInt64]) raises -> A11yTree:
    var n = len(ids)
    var nodes = List[Tuple[NodeId, Node]]()
    add(nodes, 50, mk(Role.Group, ul(51)))
    add(nodes, 51, new_node(Role.Button))
    add(nodes, 60, new_node(Role.GenericContainer))
    for id in ids:
        add(nodes, id, new_node(Role.Button))
    if before:
        add(nodes, before.value(), new_node(Role.Button))
        var w3 = ul(before.value())
        for i in range(min(1, n)):
            w3.append(ids[i])
        var w2 = ul(13)
        for i in range(min(1, n), min(2, n)):
            w2.append(ids[i])
        var w1 = ul(12)
        for i in range(min(2, n), min(3, n)):
            w1.append(ids[i])
        var w0 = ul(11, 60)
        for i in range(min(3, n), n):
            w0.append(ids[i])
        add(nodes, 13, mk(Role.GenericContainer, w3))
        add(nodes, 12, mk(Role.GenericContainer, w2))
        add(nodes, 11, mk(Role.GenericContainer, w1))
        add(nodes, 10, mk(Role.GenericContainer, w0))
        add(nodes, 0, mk(Role.Window, ul(10, 50)))
    elif after:
        add(nodes, after.value(), new_node(Role.Button))
        var w3 = List[UInt64]()
        for i in range(max(n - 1, 0), n):
            w3.append(ids[i])
        w3.append(after.value())
        var w2 = List[UInt64]()
        for i in range(max(n - 2, 0), max(n - 1, 0)):
            w2.append(ids[i])
        w2.append(13)
        var w1 = List[UInt64]()
        for i in range(max(n - 3, 0), max(n - 2, 0)):
            w1.append(ids[i])
        w1.append(12)
        var w0 = List[UInt64]()
        for i in range(max(n - 3, 0)):
            w0.append(ids[i])
        w0.append(60)
        w0.append(11)
        add(nodes, 13, mk(Role.GenericContainer, w3))
        add(nodes, 12, mk(Role.GenericContainer, w2))
        add(nodes, 11, mk(Role.GenericContainer, w1))
        add(nodes, 10, mk(Role.GenericContainer, w0))
        add(nodes, 0, mk(Role.Window, ul(50, 10)))
    else:
        var a = n // 3
        var b = (2 * n) // 3
        var w2 = List[UInt64]()
        for i in range(a):
            w2.append(ids[i])
        var w1 = ul(12)
        for i in range(a, b):
            w1.append(ids[i])
        var w0 = ul(11, 60)
        for i in range(b, n):
            w0.append(ids[i])
        add(nodes, 12, mk(Role.GenericContainer, w2))
        add(nodes, 11, mk(Role.GenericContainer, w1))
        add(nodes, 10, mk(Role.GenericContainer, w0))
        add(nodes, 0, mk(Role.Window, ul(10, 50)))
    return build(nodes^)


def test_all_interleaved_schedules_for_zero_through_seven_items() raises:
    for n in range(8):
        var ids = List[UInt64]()
        for i in range(n):
            ids.append(UInt64(100 + i))
        var rev_ids = reversed_list(ids)
        var child_tree = build_interleave_tree(ids, None, None)
        var fwd_tree = build_interleave_tree(ids, Optional[UInt64](90), None)
        var prev_tree = build_interleave_tree(ids, None, Optional[UInt64](91))
        for mask in range(1 << n):
            var want = expected_schedule(ids, mask)
            var want_prev = expected_schedule(rev_ids, mask)
            assert_list(drain_children(child_tree, 0, n, mask), want)
            assert_list(drain_sibs(fwd_tree, 90, True, n, mask), want)
            assert_list(drain_sibs(prev_tree, 91, False, n, mask), want_prev)
        assert_true(child_tree.node_count() > 0 and fwd_tree.node_count() > 0)
        assert_true(prev_tree.node_count() > 0)


def test_dag_shared_child_and_duplicate_edges_are_rejected() raises:
    var nodes = List[Tuple[NodeId, Node]]()
    add(nodes, 0, mk(Role.Window, ul(99, 1, 1, 2, 0)))
    add(nodes, 1, mk(Role.GenericContainer, ul(10, 20)))
    add(nodes, 2, mk(Role.GenericContainer, ul(20, 30)))
    add(nodes, 10, new_node(Role.Button))
    add(nodes, 20, new_node(Role.Button))
    add(nodes, 30, new_node(Role.Button))
    var tree = build(nodes^)
    assert_equal(node_by_id(tree, NodeId(20)).value().parent_id().value().value, UInt64(2))
    var expected = ul(10, 20, 30)
    for mask in range(8):
        assert_list(drain_children(tree, 0, 3, mask), expected_schedule(expected, mask))
    assert_list(collect_children(tree, 1, False), ul(10))
    assert_list(collect_children(tree, 1, True), ul(10))
    assert_list(collect_children(tree, 2, False), ul(20, 30))
    assert_list(collect_sibs(tree, 10, True, False), ul(20, 30))
    assert_list(collect_sibs(tree, 30, False, False), ul(20, 10))
    assert_true(tree.node_count() > 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
