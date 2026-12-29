# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/tree_tests.rs (the
# transaction-level cases) and crates/rune-a11y/src/tree/tx.rs (inline behaviour).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the transaction engine (part 84.9, P13).

Upstream tests reach the engine through `A11yTree::apply_update`, which is not ported here. The
cases below call `transact` with the same operations, and check the same outcomes.

Ported (4 of 17 upstream tests in tree_tests.rs):
- reparenting_existing_child_into_new_container_keeps_child_and_updates_parent
- incremental_relink_rejects_root_back_edge_and_ancestor_cycles
- explicit_remove_known_stashes_old_entry_and_reports_removed
- auto_detach_prunes_subtree_whose_parent_dropped_it

Not ported (13 of 17), for these reasons:
- panicking_transaction_body_rolls_back_nodes_and_clears_scratch: Mojo has no unwinding.
- The rest use `apply_update`, the hit-test, the filter, the language property inheritance, or the
  rect and node-ref helpers, none of which are in this part.

Layout rule: `TreeTx` is a handle with pointers and is not sized-checked here.
"""
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind
from rune_a11y.model.props import label, new_node, set_children, set_label
from rune_a11y.roles import Role
from rune_a11y.tree.store import A11yTree, ChangeFlags
from rune_a11y.tree.tx.mod import DetachMode, TreeTx, TreeTxBody, TxChange, transact


struct UpsertBody(TreeTxBody, Copyable, Movable):
    """Body that upserts a list of `(id, node)` pairs in order."""

    var items: List[Tuple[NodeId, Node]]

    def __init__(out self, var items: List[Tuple[NodeId, Node]]):
        self.items = items^

    def run(mut self, mut tx: TreeTx) raises:
        for i in range(len(self.items)):
            var item = self.items[i].copy()
            _ = tx.upsert(item[0], item[1].copy(), 0, 0, False)


struct RemoveBody(TreeTxBody, Copyable, Movable):
    var id: NodeId

    def __init__(out self, id: NodeId):
        self.id = id

    def run(mut self, mut tx: TreeTx) raises:
        _ = tx.remove_known(self.id)


struct NoopBody(TreeTxBody, Copyable, Movable):
    def __init__(out self):
        pass

    def run(mut self, mut tx: TreeTx) raises:
        pass


def _children(ids: List[UInt64]) -> List[NodeId]:
    var out = List[NodeId]()
    for v in ids:
        out.append(NodeId(v))
    return out^


def _full(root: NodeId, focus: NodeId, var nodes: List[Tuple[NodeId, Node]]) raises -> A11yTree:
    return A11yTree.new(
        TreeUpdate(nodes^, Optional[TreeInfo](TreeInfo.new(root)), TreeId.root(), focus, UpdateKind.Full),
        True,
    )


def _has_change(changes: List[TxChange], kind: Int, id: UInt64) -> Bool:
    for c in changes:
        if c.kind == kind and c.id.value == id:
            return True
    return False


def test_reparenting_existing_child_into_new_container_keeps_child_and_updates_parent() raises:
    var root = new_node(Role.Window)
    var root_kids = List[UInt64]()
    root_kids.append(1)
    set_children(root, _children(root_kids))
    var leaf = new_node(Role.Button)
    set_label(leaf, "Keep me")
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), root^))
    nodes.append((NodeId(1), leaf^))
    var tree = _full(NodeId(0), NodeId(1), nodes^)

    # Wrap the existing child 1 inside a newly inserted container 2 in one delta.
    var root2 = new_node(Role.Window)
    var root2_kids = List[UInt64]()
    root2_kids.append(2)
    set_children(root2, _children(root2_kids))
    var wrapper = new_node(Role.Group)
    var wrap_kids = List[UInt64]()
    wrap_kids.append(1)
    set_children(wrapper, _children(wrap_kids))
    var items = List[Tuple[NodeId, Node]]()
    items.append((NodeId(0), root2^))
    items.append((NodeId(2), wrapper^))
    var body = UpsertBody(items^)
    var result = transact(tree, UpdateKind.Incremental, DetachMode(DetachMode.AUTO), NodeId(1), body)

    assert_false(_has_change(result.changes, TxChange.REMOVED, 1))
    var relations = False
    for c in result.changes:
        if c.kind == TxChange.UPDATED and c.id.value == 1 and c.flags.contains(ChangeFlags(ChangeFlags.RELATIONS_OR_META)):
            relations = True
    assert_true(relations)
    var kept = tree.entry(NodeId(1))
    assert_true(Bool(kept))
    var pa = kept.value().parent()
    assert_true(Bool(pa))
    assert_equal(pa.value()[0].value, UInt64(2))
    assert_equal(pa.value()[1], 0)
    var lbl = label(kept.value().node)
    assert_equal(lbl.value(), "Keep me")


def test_incremental_relink_rejects_root_back_edge_and_ancestor_cycles() raises:
    var root = new_node(Role.Window)
    var root_kids = List[UInt64]()
    root_kids.append(1)
    set_children(root, _children(root_kids))
    var parent = new_node(Role.Group)
    var parent_kids = List[UInt64]()
    parent_kids.append(2)
    set_children(parent, _children(parent_kids))
    var child = new_node(Role.Group)
    set_label(child, "Leaf")
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), root^))
    nodes.append((NodeId(1), parent^))
    nodes.append((NodeId(2), child^))
    var tree = _full(NodeId(0), NodeId(0), nodes^)

    # The child lists the root (back-edge), its parent (ancestor cycle) and itself (self-loop).
    var bad = new_node(Role.Group)
    set_label(bad, "Leaf")
    var bad_kids = List[UInt64]()
    bad_kids.append(0)
    bad_kids.append(1)
    bad_kids.append(2)
    set_children(bad, _children(bad_kids))
    var items = List[Tuple[NodeId, Node]]()
    items.append((NodeId(2), bad^))
    var body = UpsertBody(items^)
    _ = transact(tree, UpdateKind.Incremental, DetachMode(DetachMode.AUTO), NodeId(0), body)

    # Parent links are read from the entries, not through NodeRef.
    assert_false(Bool(tree.entry(NodeId(0)).value().parent()))
    var p1 = tree.entry(NodeId(1)).value().parent()
    assert_true(Bool(p1))
    assert_equal(p1.value()[0].value, UInt64(0))
    var p2 = tree.entry(NodeId(2)).value().parent()
    assert_true(Bool(p2))
    assert_equal(p2.value()[0].value, UInt64(1))


def test_explicit_remove_known_stashes_old_entry_and_reports_removed() raises:
    var root = new_node(Role.Window)
    var root_kids = List[UInt64]()
    root_kids.append(1)
    set_children(root, _children(root_kids))
    var leaf = new_node(Role.Button)
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), root^))
    nodes.append((NodeId(1), leaf^))
    var tree = _full(NodeId(0), NodeId(0), nodes^)

    var body = RemoveBody(NodeId(1))
    var result = transact(tree, UpdateKind.Incremental, DetachMode(DetachMode.EXPLICIT), NodeId(0), body)
    assert_true(_has_change(result.changes, TxChange.REMOVED, 1))
    assert_false(tree.contains_node(NodeId(1)))
    assert_equal(tree.node_count(), 1)


def test_auto_detach_prunes_subtree_whose_parent_dropped_it() raises:
    var root = new_node(Role.Window)
    var root_kids = List[UInt64]()
    root_kids.append(1)
    set_children(root, _children(root_kids))
    var group = new_node(Role.Group)
    var group_kids = List[UInt64]()
    group_kids.append(2)
    set_children(group, _children(group_kids))
    var leaf = new_node(Role.Button)
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), root^))
    nodes.append((NodeId(1), group^))
    nodes.append((NodeId(2), leaf^))
    var tree = _full(NodeId(0), NodeId(0), nodes^)

    # The root drops group 1, so group 1 and its child 2 are detached and pruned.
    var root2 = new_node(Role.Window)
    var items = List[Tuple[NodeId, Node]]()
    items.append((NodeId(0), root2^))
    var body = UpsertBody(items^)
    var result = transact(tree, UpdateKind.Incremental, DetachMode(DetachMode.AUTO), NodeId(0), body)
    assert_true(_has_change(result.changes, TxChange.REMOVED, 1))
    assert_true(_has_change(result.changes, TxChange.REMOVED, 2))
    assert_false(tree.contains_node(NodeId(1)))
    assert_false(tree.contains_node(NodeId(2)))
    assert_equal(tree.node_count(), 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
