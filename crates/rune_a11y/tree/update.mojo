# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/tree.rs
# (`apply_focus_only`, `apply_update`, `apply_update_inner`, `apply_full_notify`).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Applies a `TreeUpdate` to an `A11yTree` (part 84.3).

Like `transact` in tree/tx/mod.mojo, this returns a `TxResult` (the changes in dispatch order, then
the focus change) in place of calling a `BridgeChangeHandler`. The old node is not carried in the
result. The full-update path copies the old tree before the swap to diff against it (Rust moves the
old maps out with `mem::take`).

It lives in its own file because tree/store.mojo cannot import tree/tx/mod.mojo (which imports it).
"""
from std.collections import Optional

from rune_a11y.model.mod import Node, NodeId, TreeUpdate, UpdateKind
from rune_a11y.model.props import role
from rune_a11y.roles import Role
from rune_a11y.tree.store import A11yTree, ChangeFlags
from rune_a11y.tree.tx.mod import (
    DetachMode,
    TreeTx,
    TreeTxBody,
    TxChange,
    TxResult,
    diff_node,
    transact,
)


struct _UpsertAll(TreeTxBody, Copyable, Movable):
    var items: List[Tuple[NodeId, Node]]

    def __init__(out self, var items: List[Tuple[NodeId, Node]]):
        self.items = items^

    def run(mut self, mut tx: TreeTx) raises:
        for i in range(len(self.items)):
            _ = tx.upsert(self.items[i][0], self.items[i][1].copy(), 0, 0, False)


def _resolved_focus_of(tree: A11yTree) -> Optional[NodeId]:
    var f = tree.resolved_focus_id()
    if f and tree.contains_node(f.value()):
        return f
    return None


def _emit_focus(
    mut result: TxResult,
    old_tree: A11yTree,
    new_tree: A11yTree,
    updated_ids: List[UInt64],
):
    var old_id = _resolved_focus_of(old_tree)
    var new_id = _resolved_focus_of(new_tree)
    if old_id.__bool__() == new_id.__bool__() and (
        not old_id or old_id.value().value == new_id.value().value
    ):
        return
    for cand in [old_id, new_id]:
        if not cand:
            continue
        var cid = cand.value()
        var emitted = (
            (cid.value not in old_tree.nodes)
            or (cid.value not in new_tree.nodes)
            or (cid.value in updated_ids)
        )
        if not emitted:
            result.changes.append(TxChange(TxChange.UPDATED, cid, ChangeFlags(ChangeFlags.SELECTION_OR_STATE)))
    result.focus_moved = True
    result.focus_old = old_id
    result.focus_new = new_id


def _diff_entry(old_tree: A11yTree, new_tree: A11yTree, id: UInt64) -> ChangeFlags:
    var oe = old_tree.nodes.get(id).value().copy()
    var ne = new_tree.nodes.get(id).value().copy()
    var f = diff_node(oe.node, ne.node)
    var op = oe.parent()
    var np = ne.parent()
    var differ = op.__bool__() != np.__bool__()
    if not differ and op:
        differ = op.value()[0].value != np.value()[0].value
    if differ:
        return f.union(ChangeFlags(ChangeFlags.RELATIONS_OR_META))
    return f


def apply_focus_only(mut tree: A11yTree, focus: NodeId) raises -> TxResult:
    """`A11yTree::apply_focus_only`: swaps the focus id and reports the focus change."""
    var result = TxResult()
    if tree.focus_id.value == focus.value:
        return result^
    var old_tree = tree.copy()
    tree.focus_id = focus
    _emit_focus(result, old_tree, tree, List[UInt64]())
    return result^


def apply_update(mut tree: A11yTree, var update: TreeUpdate) raises -> TxResult:
    """`A11yTree::apply_update`: applies `update` in place and returns the delivered changes."""
    if update.tree:
        var old_tree = tree.copy()
        var prints = List[Tuple[NodeId, Node, UInt64]]()
        for item in update.nodes:
            prints.append((item[0], item[1].copy(), UInt64(0)))
        tree.reset_full_with_prints(update.tree.value().copy(), update.tree_id, update.focus, 0, prints^)
        var result = TxResult()
        var updated_ids = List[UInt64]()
        for key in tree.nodes.keys():
            if key not in old_tree.nodes:
                result.changes.append(TxChange(TxChange.ADDED, NodeId(key), ChangeFlags()))
            elif role(tree.nodes.get(key).value().node) == Role.TextRun:
                var fl = _diff_entry(old_tree, tree, key)
                if not fl.is_empty():
                    updated_ids.append(key)
                    result.changes.append(TxChange(TxChange.UPDATED, NodeId(key), fl))
        for key in old_tree.nodes.keys():
            if key not in tree.nodes:
                result.changes.append(TxChange(TxChange.REMOVED, NodeId(key), ChangeFlags()))
        for key in tree.nodes.keys():
            if role(tree.nodes.get(key).value().node) != Role.TextRun and key in old_tree.nodes:
                var fl = _diff_entry(old_tree, tree, key)
                if not fl.is_empty():
                    updated_ids.append(key)
                    result.changes.append(TxChange(TxChange.UPDATED, NodeId(key), fl))
        _emit_focus(result, old_tree, tree, updated_ids)
        return result^
    var kind = update.kind
    var focus = update.focus
    if kind == UpdateKind.FocusOnly or len(update.nodes) == 0:
        return apply_focus_only(tree, focus)
    var body = _UpsertAll(update.nodes.copy())
    return transact(tree, kind, DetachMode(DetachMode.AUTO), focus, body)
