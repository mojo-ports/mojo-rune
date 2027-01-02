# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/tree_tests.rs (the
# transaction-level cases) and crates/rune-a11y/src/tree/tx.rs (inline behaviour).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for the transaction engine (part 84.9, P13).

Upstream tests reach the engine through `A11yTree::apply_update`, which is not ported here. The
cases below call `transact` with the same operations, and check the same outcomes.

Ported (15 of 17 upstream tests in tree_tests.rs, plus 2 cases derived from tx.rs and the shared
tree test; 17 test functions):
- reparenting, relink cycles, rect and bounding box guards, is_multiline, and the derived
  explicit-remove and auto-detach cases
- focus_only_and_incremental_updates (the old-view label check is dropped: `TxResult` carries no
  old node)
- scrolled_only_reports_bounds_and_scroll_flags_and_hit_tests_through_transform
- common_filter_keeps_one_offscreen_scroll_buffer_and_root_exception
- active_descendant_resolves_focus_and_emits_focus_moved
- hidden_ancestor_inherits_to_descendants_unless_focused
- relations_change_flag_fires_independently (the `more_ref` allocation check is dropped)
- language_property_inherits_and_marks_relations_or_meta, language_empty_tag_stops_inheritance (the
  `heap_bytes` and `eq_ignoring_geometry` checks are dropped: not ported)
- bottom_up_parent_child_swap_preserves_reparented_ancestor (heap-byte checks dropped)
- cyclic_duplicate_and_dangling_children (reduced: hit-test, live inheritance, explicit detach and
  the DAG hit-test; the iterator and stale-NodeRef checks are dropped)

Blocked (2 of 17, the shared-tree test is covered only by the derived explicit-remove case):
- panicking_transaction_body_rolls_back_nodes_and_clears_scratch: the panic is ported as a raise;
  `transact_guarded` restores the tree and re-raises, and `catch_raise` (rune_thread.isolate)
  catches it. The heap-byte checks are dropped (not ported).
- node_inline_size_stays_within_128_bytes: layout rule, not a behavior.
- shared_tree_transaction_explicit_remove_and_eq_ignoring_geometry: needs `SharedA11yTree`,
  `eq_ignoring_geometry` and heap-byte tracking, none ported.
- The reduced cyclic test omits the `filtered_children` and sibling iterator wrappers on NodeRef
  (not ported).

`apply_update` is `rune_a11y.tree.update.apply_update` (returns a `TxResult`, no handler).
`hit_test` and `node_at_point` are in filter.mojo (node_ref.mojo cannot import `FilterResult`).

Layout rule: `TreeTx` is a handle with pointers and is not sized-checked here.
"""
from std.math import inf as f_inf, nan as f_nan
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind
from rune_a11y.geometry import Affine, Point, Rect, Vec2
from rune_a11y.filter import FilterResult, common_filter, common_filter_with_root_exception, node_at_point
from rune_a11y.model.props import (
    clear_language,
    clear_multiline,
    label,
    language,
    new_node,
    set_active_descendant,
    set_bounds,
    set_children,
    set_clips_children,
    set_hidden,
    set_label,
    set_labelled_by,
    set_language,
    set_live,
    set_multiline,
    set_scroll_y,
    set_transform,
    set_value,
)
from rune_a11y.tree.node_ref import focus, node_by_id, root
from rune_a11y.tree.update import apply_update
from rune_a11y.roles import Live, Role
from rune_a11y.tree.store import A11yTree, ChangeFlags
from rune_a11y.tree.tx.mod import DetachMode, TreeTx, TreeTxBody, TxChange, TxResult, transact, transact_guarded
from rune_thread.isolate import catch_raise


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


struct PanicBody(TreeTxBody, Copyable, Movable):
    """Upserts node 1 and a new node 99, then raises (the port of `panic!` in the body)."""

    def __init__(out self):
        pass

    def run(mut self, mut tx: TreeTx) raises:
        var mutated = new_node(Role.Button)
        set_label(mutated, "Mutated before panic")
        _ = tx.upsert(NodeId(1), mutated^, 42, 2, False)
        var extra = new_node(Role.Label)
        _ = tx.upsert(NodeId(99), extra^, 43, 2, False)
        raise Error("simulated body unwind")


def _panic_transact(ctx: Int) raises:
    var tp = Pointer[A11yTree, MutUntrackedOrigin](unsafe_from_address=ctx)
    var body = PanicBody()
    _ = transact_guarded(tp[], UpdateKind.Incremental, DetachMode(DetachMode.EXPLICIT), NodeId(0), body)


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




def test_rect_and_bounding_box_guard_inverted_nan_and_overflowing_extents() raises:
    var nan = f_nan[DType.float64]()
    var inf = f_inf[DType.float64]()
    var fmax = Float64.max_finite
    assert_true(Point(1.0, -2.0).is_finite())
    assert_false(Point(nan, 0.0).is_finite())
    assert_false(Point(0.0, inf).is_finite())
    assert_false(Point(-inf, 0.0).is_finite())

    var valid = Rect(0.0, 0.0, 10.0, 20.0)
    var rnan = Rect(nan, 0.0, 10.0, 20.0)
    var rinf = Rect(0.0, 0.0, inf, 20.0)
    var wide = Rect(-fmax, 0.0, fmax, 20.0)
    var tall = Rect(0.0, -fmax, 10.0, fmax)
    var inverted = Rect(10.0, 10.0, 5.0, 5.0)

    assert_true((not valid.is_nan()) and valid.is_finite() and (not valid.is_empty()))
    assert_true(rnan.is_nan() and (not rnan.is_finite()) and rnan.is_empty())
    assert_true((not rinf.is_nan()) and (not rinf.is_finite()) and rinf.is_empty())
    assert_true((not wide.is_nan()) and (not wide.is_finite()) and wide.is_empty())
    assert_true((not tall.is_nan()) and (not tall.is_finite()) and tall.is_empty())
    assert_true((not inverted.is_nan()) and inverted.is_finite() and inverted.is_empty())
    assert_true(Rect(10.0, 0.0, 5.0, 10.0).is_empty())
    assert_true(Rect(0.0, 0.0, 0.0, 10.0).is_empty())

    assert_true(rnan.intersect(valid) == Rect.zero())
    assert_true(valid.intersect(rnan) == Rect.zero())
    assert_true(valid.intersect(Rect(5.0, 5.0, 20.0, 25.0)) == Rect(5.0, 5.0, 10.0, 20.0))

    assert_true(Affine(nan, 0.0, 0.0, 1.0, 0.0, 0.0).transform_rect_bbox(valid).is_nan())
    assert_true(Affine.identity().transform_rect_bbox(rnan).is_nan())
    assert_true(Affine.scale(0.0).transform_rect_bbox(rinf).is_nan())

    var rt = new_node(Role.Window)
    set_bounds(rt, Rect(0.0, 0.0, 100.0, 100.0))
    var kids: List[NodeId] = [NodeId(1), NodeId(2), NodeId(3), NodeId(4)]
    set_children(rt, kids)
    var n_wide = new_node(Role.Button)
    set_bounds(n_wide, wide)
    var n_nan = new_node(Role.Button)
    set_bounds(n_nan, rnan)
    var n_scaled = new_node(Role.Button)
    set_bounds(n_scaled, Rect(0.0, 0.0, fmax, 10.0))
    set_transform(n_scaled, Affine.scale(2.0))
    var n_ok = new_node(Role.Button)
    set_bounds(n_ok, Rect(1.0, 2.0, 11.0, 22.0))
    set_transform(n_ok, Affine.translate(Vec2(5.0, 10.0)))

    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), rt^))
    nodes.append((NodeId(1), n_wide^))
    nodes.append((NodeId(2), n_nan^))
    nodes.append((NodeId(3), n_scaled^))
    nodes.append((NodeId(4), n_ok^))
    var tree = _full(NodeId(0), NodeId(0), nodes^)
    var root_ref = root(tree)
    for i in range(1, 4):
        var node = node_by_id(tree, NodeId(UInt64(i))).value()
        assert_false(Bool(node.bounding_box()))
        assert_false(Bool(node.bounding_box_in_coordinate_space(root_ref)))
    var ok = node_by_id(tree, NodeId(4)).value()
    assert_true(ok.bounding_box().value() == Rect(6.0, 12.0, 16.0, 32.0))
    assert_true(ok.bounding_box_in_coordinate_space(root_ref).value() == Rect(6.0, 12.0, 16.0, 32.0))
    assert_equal(tree.node_count(), 5)  # keeps `tree` alive while the NodeRefs point into it


def test_node_ref_is_multiline_honors_flag_and_multiline_role() raises:
    var rt = new_node(Role.Window)
    var kids: List[NodeId] = [NodeId(1), NodeId(2), NodeId(3), NodeId(4), NodeId(5)]
    set_children(rt, kids)
    var plain_combo = new_node(Role.ComboBox)
    var multi_combo = new_node(Role.ComboBox)
    set_multiline(multi_combo)
    var multi_edit_combo = new_node(Role.EditableComboBox)
    set_multiline(multi_edit_combo)
    var cleared = new_node(Role.EditableComboBox)
    set_multiline(cleared)
    clear_multiline(cleared)
    var multi_role = new_node(Role.MultilineTextInput)
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), rt^))
    nodes.append((NodeId(1), plain_combo^))
    nodes.append((NodeId(2), multi_combo^))
    nodes.append((NodeId(3), multi_edit_combo^))
    nodes.append((NodeId(4), cleared^))
    nodes.append((NodeId(5), multi_role^))
    var tree = _full(NodeId(0), NodeId(0), nodes^)
    assert_false(node_by_id(tree, NodeId(1)).value().is_multiline())
    assert_true(node_by_id(tree, NodeId(2)).value().is_multiline())
    assert_true(node_by_id(tree, NodeId(3)).value().is_multiline())
    assert_false(node_by_id(tree, NodeId(4)).value().is_multiline())
    assert_true(node_by_id(tree, NodeId(5)).value().is_multiline())
    assert_equal(tree.node_count(), 6)


def _update(var nodes: List[Tuple[NodeId, Node]], focus: NodeId, kind: UpdateKind) -> TreeUpdate:
    return TreeUpdate(nodes^, None, TreeId.root(), focus, kind)


def _flags_of(changes: List[TxChange], id: UInt64) -> ChangeFlags:
    var out = ChangeFlags()
    for c in changes:
        if c.kind == TxChange.UPDATED and c.id.value == id:
            out = out.union(c.flags)
    return out


def _has_rel(changes: List[TxChange], id: UInt64) -> Bool:
    return _flags_of(changes, id).contains(ChangeFlags(ChangeFlags.RELATIONS_OR_META))


def _count(changes: List[TxChange], kind: Int) -> Int:
    var n = 0
    for c in changes:
        if c.kind == kind:
            n += 1
    return n


def _mk(role: Role, lbl: String, kids: List[UInt64]) -> Node:
    var n = new_node(role)
    if lbl.byte_length() > 0:
        set_label(n, lbl)
    if len(kids) > 0:
        set_children(n, _children(kids))
    return n^


def _ids(*v: UInt64) -> List[UInt64]:
    var out = List[UInt64]()
    for x in v:
        out.append(x)
    return out^


def _focused(mut tree: A11yTree, id: UInt64) -> Bool:
    var n = node_by_id(tree, NodeId(id)).value()
    var r = n.is_focused()
    _ = tree.node_count()
    return r


def _lang(mut tree: A11yTree, id: UInt64) -> Optional[String]:
    var n = node_by_id(tree, NodeId(id)).value()
    var r = n.language()
    _ = tree.node_count()
    return r


def _parent_of(mut tree: A11yTree, id: UInt64) -> Optional[Tuple[UInt64, Int]]:
    var n = node_by_id(tree, NodeId(id))
    if not n:
        return None
    var p = n.value().parent_and_index()
    if not p:
        return None
    return Optional[Tuple[UInt64, Int]]((p.value()[0].id().value, p.value()[1]))


def test_focus_only_and_incremental_updates_report_new_views() raises:
    var root_n = _mk(Role.Window, "", _ids(1, 2))
    var b1 = _mk(Role.Button, "Save", _ids())
    set_bounds(b1, Rect(0.0, 0.0, 80.0, 30.0))
    var b2 = _mk(Role.Button, "Cancel", _ids())
    set_bounds(b2, Rect(90.0, 0.0, 170.0, 30.0))
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), root_n^))
    nodes.append((NodeId(1), b1^))
    nodes.append((NodeId(2), b2^))
    var tree = _full(NodeId(0), NodeId(1), nodes^)
    assert_equal(focus(tree).value().id().value, UInt64(1))

    var r1 = apply_update(tree, _update(List[Tuple[NodeId, Node]](), NodeId(2), UpdateKind.FocusOnly))
    assert_equal(_count(r1.changes, TxChange.ADDED), 0)
    assert_equal(_count(r1.changes, TxChange.REMOVED), 0)
    assert_equal(len(r1.changes), 2)
    assert_equal(r1.changes[0].id.value, UInt64(1))
    assert_equal(r1.changes[1].id.value, UInt64(2))
    assert_true(r1.changes[0].flags == ChangeFlags(ChangeFlags.SELECTION_OR_STATE))
    assert_true(r1.changes[1].flags == ChangeFlags(ChangeFlags.SELECTION_OR_STATE))
    assert_true(r1.focus_moved)
    assert_equal(r1.focus_old.value().value, UInt64(1))
    assert_equal(r1.focus_new.value().value, UInt64(2))
    assert_equal(focus(tree).value().id().value, UInt64(2))

    var root2 = _mk(Role.Window, "", _ids(2))
    var b2_new = _mk(Role.Button, "Close", _ids())
    set_bounds(b2_new, Rect(90.0, 0.0, 170.0, 30.0))
    var nodes2 = List[Tuple[NodeId, Node]]()
    nodes2.append((NodeId(0), root2^))
    nodes2.append((NodeId(2), b2_new^))
    var r2 = apply_update(tree, _update(nodes2^, NodeId(2), UpdateKind.Incremental))
    assert_true(_flags_of(r2.changes, 2).contains(ChangeFlags(ChangeFlags.TEXT_OR_VALUE)))
    assert_equal(label(tree.entry(NodeId(2)).value().node).value(), "Close")
    assert_false(Bool(node_by_id(tree, NodeId(1))))  # detached child must be pruned


def test_scrolled_only_reports_bounds_and_scroll_flags_and_hit_tests_through_transform() raises:
    var rt = new_node(Role.Window)
    set_bounds(rt, Rect(0.0, 0.0, 200.0, 200.0))
    set_children(rt, _children(_ids(1)))
    var scroller = new_node(Role.ScrollView)
    set_clips_children(scroller)
    set_bounds(scroller, Rect(0.0, 0.0, 200.0, 100.0))
    set_transform(scroller, Affine.translate(Vec2(0.0, -40.0)))
    set_scroll_y(scroller, 40.0)
    set_children(scroller, _children(_ids(2)))
    var item = new_node(Role.Button)
    set_bounds(item, Rect(10.0, 50.0, 110.0, 80.0))
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), rt^))
    nodes.append((NodeId(1), scroller.copy()))
    nodes.append((NodeId(2), item^))
    var tree = _full(NodeId(0), NodeId(0), nodes^)
    var hit = node_at_point(root(tree), Point(20.0, 20.0), common_filter)
    assert_true(Bool(hit))
    assert_equal(hit.value().id().value, UInt64(2))

    set_transform(scroller, Affine.translate(Vec2(0.0, -60.0)))
    set_scroll_y(scroller, 60.0)
    var ns = List[Tuple[NodeId, Node]]()
    ns.append((NodeId(1), scroller^))
    var r = apply_update(tree, _update(ns^, NodeId(0), UpdateKind.ScrolledOnly))
    assert_equal(_count(r.changes, TxChange.UPDATED), 1)
    var fl = r.changes[0].flags
    assert_true(fl.contains(ChangeFlags(ChangeFlags.BOUNDS_OR_TRANSFORM)))
    assert_true(fl.contains(ChangeFlags(ChangeFlags.NUMERIC_OR_SCROLL)))


def _button(y0: Float64, y1: Float64) -> Node:
    var n = new_node(Role.Button)
    set_bounds(n, Rect(0.0, y0, 100.0, y1))
    return n^


def test_common_filter_keeps_one_offscreen_scroll_buffer_and_root_exception() raises:
    var rt = _mk(Role.GenericContainer, "", _ids(1))
    var scroll = new_node(Role.ScrollView)
    set_clips_children(scroll)
    set_bounds(scroll, Rect(0.0, 0.0, 100.0, 20.0))
    set_children(scroll, _children(_ids(2, 3, 4, 5, 6)))
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), rt^))
    nodes.append((NodeId(1), scroll^))
    nodes.append((NodeId(2), _button(-40.0, -20.0)))
    nodes.append((NodeId(3), _button(-20.0, 0.0)))
    nodes.append((NodeId(4), _button(0.0, 20.0)))
    nodes.append((NodeId(5), _button(20.0, 40.0)))
    nodes.append((NodeId(6), _button(40.0, 60.0)))
    var tree = A11yTree.new(
        TreeUpdate(nodes^, Optional[TreeInfo](TreeInfo.new(NodeId(0))), TreeId.root(), NodeId(0), UpdateKind.Full),
        False,
    )
    assert_true(common_filter(node_by_id(tree, NodeId(0)).value()) == FilterResult.ExcludeNode)
    assert_true(common_filter_with_root_exception(node_by_id(tree, NodeId(0)).value()) == FilterResult.Include)
    assert_true(common_filter(node_by_id(tree, NodeId(2)).value()) == FilterResult.ExcludeSubtree)
    assert_true(common_filter(node_by_id(tree, NodeId(3)).value()) == FilterResult.Include)
    assert_true(common_filter(node_by_id(tree, NodeId(4)).value()) == FilterResult.Include)
    assert_true(common_filter(node_by_id(tree, NodeId(5)).value()) == FilterResult.Include)
    assert_true(common_filter(node_by_id(tree, NodeId(6)).value()) == FilterResult.ExcludeSubtree)
    assert_equal(tree.node_count(), 7)  # keeps the tree alive while NodeRefs point into it


def test_active_descendant_resolves_focus_and_emits_focus_moved() raises:
    var rt = _mk(Role.Window, "", _ids(1))
    var lst = _mk(Role.ListBox, "", _ids(2, 3))
    set_active_descendant(lst, NodeId(2))
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), rt^))
    nodes.append((NodeId(1), lst.copy()))
    nodes.append((NodeId(2), _mk(Role.ListBoxOption, "Alpha", _ids())))
    nodes.append((NodeId(3), _mk(Role.ListBoxOption, "Beta", _ids())))
    var tree = _full(NodeId(0), NodeId(1), nodes^)
    assert_equal(focus(tree).value().id().value, UInt64(2))
    assert_true(_focused(tree, 2))
    assert_false(_focused(tree, 1))

    set_active_descendant(lst, NodeId(3))
    var ns = List[Tuple[NodeId, Node]]()
    ns.append((NodeId(1), lst^))
    var r = apply_update(tree, _update(ns^, NodeId(1), UpdateKind.Incremental))
    assert_true(r.focus_moved)
    assert_equal(r.focus_old.value().value, UInt64(2))
    assert_equal(r.focus_new.value().value, UInt64(3))
    assert_equal(focus(tree).value().id().value, UInt64(3))
    assert_true(_focused(tree, 3))


def test_hidden_ancestor_inherits_to_descendants_unless_focused() raises:
    var rt = _mk(Role.Window, "", _ids(1))
    var hidden_box = _mk(Role.GenericContainer, "", _ids(2, 3))
    set_hidden(hidden_box)
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), rt^))
    nodes.append((NodeId(1), hidden_box^))
    nodes.append((NodeId(2), _mk(Role.Button, "Hidden", _ids())))
    nodes.append((NodeId(3), _mk(Role.Button, "Focused", _ids())))
    var tree = _full(NodeId(0), NodeId(3), nodes^)
    var hidden_desc = node_by_id(tree, NodeId(2)).value()
    assert_true(hidden_desc.is_hidden())
    assert_true(common_filter(hidden_desc) == FilterResult.ExcludeSubtree)
    var focused_desc = node_by_id(tree, NodeId(3)).value()
    assert_true(focused_desc.is_hidden())
    assert_true(common_filter(focused_desc) == FilterResult.Include)
    assert_equal(tree.node_count(), 4)  # keeps the tree alive while NodeRefs point into it


def test_relations_change_flag_fires_independently() raises:
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), _mk(Role.Window, "", _ids(1, 2))))
    nodes.append((NodeId(1), _mk(Role.Button, "Old", _ids())))
    var lbl = new_node(Role.Label)
    set_value(lbl, "Target")
    nodes.append((NodeId(2), lbl^))
    var tree = _full(NodeId(0), NodeId(0), nodes^)
    var btn2 = _mk(Role.Button, "New", _ids())
    set_labelled_by(btn2, _children(_ids(2)))
    var ns = List[Tuple[NodeId, Node]]()
    ns.append((NodeId(1), btn2^))
    var r = apply_update(tree, _update(ns^, NodeId(0), UpdateKind.Incremental))
    assert_equal(_count(r.changes, TxChange.UPDATED), 1)
    var fl = _flags_of(r.changes, 1)
    assert_true(fl.contains(ChangeFlags(ChangeFlags.TEXT_OR_VALUE)))
    assert_true(fl.contains(ChangeFlags(ChangeFlags.RELATIONS_OR_META)))


def _label_node(lang: String) -> Node:
    var n = new_node(Role.Label)
    set_value(n, "label")
    set_language(n, lang)
    return n^


def test_language_property_inherits_and_marks_relations_or_meta() raises:
    var rt = _mk(Role.Window, "", _ids(1))
    set_language(rt, "ja")
    var plain = new_node(Role.Label)
    set_value(plain, "label")
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), rt^))
    nodes.append((NodeId(1), plain^))
    var tree = _full(NodeId(0), NodeId(0), nodes^)
    assert_equal(_lang(tree, 1).value(), "ja")

    var ns = List[Tuple[NodeId, Node]]()
    ns.append((NodeId(1), _label_node("zh-Hant")))
    var r = apply_update(tree, _update(ns^, NodeId(0), UpdateKind.Incremental))
    assert_true(_has_rel(r.changes, 1))
    assert_equal(_lang(tree, 1).value(), "zh-Hant")

    var cleared = new_node(Role.Label)
    set_language(cleared, "fr")
    assert_true(Bool(language(cleared)))
    clear_language(cleared)
    assert_false(Bool(language(cleared)))


def test_language_empty_tag_stops_inheritance_and_marks_relations_or_meta() raises:
    var rt = _mk(Role.Window, "", _ids(1, 2))
    set_language(rt, "fr")
    var reset = _mk(Role.GenericContainer, "", _ids(3, 4))
    set_language(reset, "")
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), rt^))
    nodes.append((NodeId(1), new_node(Role.Label)))
    nodes.append((NodeId(2), reset^))
    nodes.append((NodeId(3), new_node(Role.Label)))
    var ov = new_node(Role.Label)
    set_language(ov, "de")
    nodes.append((NodeId(4), ov^))
    var tree = _full(NodeId(0), NodeId(0), nodes^)
    assert_equal(_lang(tree, 1).value(), "fr")
    assert_equal(language(tree.entry(NodeId(2)).value().node).value(), "")
    assert_false(Bool(_lang(tree, 2)))
    assert_false(Bool(_lang(tree, 3)))
    assert_equal(_lang(tree, 4).value(), "de")

    var ns = List[Tuple[NodeId, Node]]()
    ns.append((NodeId(1), _label_node("")))
    var r = apply_update(tree, _update(ns^, NodeId(0), UpdateKind.Incremental))
    assert_true(_has_rel(r.changes, 1))
    assert_false(Bool(_lang(tree, 1)))


def _inc(mut tree: A11yTree, var nodes: List[Tuple[NodeId, Node]]) raises -> TxResult:
    return apply_update(tree, _update(nodes^, NodeId(0), UpdateKind.Incremental))


def _pair(id: UInt64, var n: Node) -> Tuple[NodeId, Node]:
    return (NodeId(id), n^)


def _is_pi(mut tree: A11yTree, id: UInt64, parent: UInt64, idx: Int) -> Bool:
    var p = _parent_of(tree, id)
    return Bool(p) and p.value()[0] == parent and p.value()[1] == idx


def test_bottom_up_parent_child_swap_preserves_reparented_ancestor() raises:
    var n0 = List[Tuple[NodeId, Node]]()
    n0.append(_pair(0, _mk(Role.Window, "", _ids(1))))
    n0.append(_pair(1, _mk(Role.Group, "WasParent", _ids(2))))
    n0.append(_pair(2, _mk(Role.Group, "WasChild", _ids())))
    var tree = _full(NodeId(0), NodeId(0), n0^)

    var u = List[Tuple[NodeId, Node]]()
    u.append(_pair(2, _mk(Role.Group, "WasChild", _ids(1))))
    u.append(_pair(1, _mk(Role.Group, "WasParent", _ids())))
    u.append(_pair(0, _mk(Role.Window, "", _ids(2))))
    var log = _inc(tree, u^)
    assert_equal(_count(log.changes, TxChange.REMOVED), 0)
    assert_equal(label(tree.entry(NodeId(1)).value().node).value(), "WasParent")
    assert_true(_is_pi(tree, 1, 2, 0))
    assert_true(_is_pi(tree, 2, 0, 0))
    assert_true(_has_rel(log.changes, 1) and _has_rel(log.changes, 2))

    # Duplicate child entries keep the first slot.
    var u2 = List[Tuple[NodeId, Node]]()
    u2.append(_pair(1, _mk(Role.Group, "WasParent", _ids(3, 3))))
    u2.append(_pair(3, new_node(Role.Button)))
    _ = _inc(tree, u2^)
    assert_true(_is_pi(tree, 3, 1, 0))

    # Retained child (shifted to slot 1) cannot be stolen by an earlier competing parent.
    var u3 = List[Tuple[NodeId, Node]]()
    u3.append(_pair(2, _mk(Role.Group, "WasChild", _ids(1, 3))))
    u3.append(_pair(1, _mk(Role.Group, "WasParent", _ids(4, 3))))
    u3.append(_pair(4, new_node(Role.Button)))
    var log3 = _inc(tree, u3^)
    assert_true(_is_pi(tree, 4, 1, 0))
    assert_true(_is_pi(tree, 3, 1, 1))
    assert_false(_has_rel(log3.changes, 3))

    # Root back-edge and steal attempts while the canonical parent is unchanged are rejected.
    var u4 = List[Tuple[NodeId, Node]]()
    u4.append(_pair(2, _mk(Role.Group, "WasChild", _ids(1, 3, 0))))
    _ = _inc(tree, u4^)
    assert_true(_is_pi(tree, 3, 1, 1))
    assert_false(Bool(_parent_of(tree, 0)))

    # Dropping node 4 prunes only node 4.
    var u5 = List[Tuple[NodeId, Node]]()
    u5.append(_pair(1, _mk(Role.Group, "WasParent", _ids(3))))
    u5.append(_pair(2, _mk(Role.Group, "WasChild", _ids(1))))
    var log5 = _inc(tree, u5^)
    assert_equal(_count(log5.changes, TxChange.REMOVED), 1)
    assert_true(_has_change(log5.changes, TxChange.REMOVED, 4))
    assert_true(tree.contains_node(NodeId(0)) and tree.contains_node(NodeId(3)))
    assert_false(tree.contains_node(NodeId(4)))

    # More than 8 children, duplicate tail and an earlier competitor.
    var wide = List[UInt64]()
    for i in range(10, 19):
        wide.append(UInt64(i))
    wide.append(3)
    wide.append(3)
    var u6 = List[Tuple[NodeId, Node]]()
    u6.append(_pair(2, _mk(Role.Group, "WasChild", _ids(1, 3))))
    u6.append(_pair(1, _mk(Role.Group, "WasParent", wide)))
    for i in range(10, 19):
        u6.append(_pair(UInt64(i), new_node(Role.Button)))
    var log6 = _inc(tree, u6^)
    assert_true(_is_pi(tree, 3, 1, 9))
    assert_false(_has_rel(log6.changes, 3))

    # Detached cycles prune completely in both update orders.
    for swap_order in range(2):
        var c0 = List[Tuple[NodeId, Node]]()
        c0.append(_pair(0, _mk(Role.Window, "", _ids(1))))
        c0.append(_pair(1, _mk(Role.Group, "", _ids(2))))
        c0.append(_pair(2, _mk(Role.Group, "", _ids())))
        var t = _full(NodeId(0), NodeId(0), c0^)
        var cu = List[Tuple[NodeId, Node]]()
        if swap_order == 0:
            cu.append(_pair(2, _mk(Role.Group, "", _ids(1))))
            cu.append(_pair(1, _mk(Role.Group, "", _ids(2, 3))))
        else:
            cu.append(_pair(1, _mk(Role.Group, "", _ids(2, 3))))
            cu.append(_pair(2, _mk(Role.Group, "", _ids(1))))
        cu.append(_pair(0, _mk(Role.Window, "", _ids())))
        cu.append(_pair(3, new_node(Role.Button)))
        _ = _inc(t, cu^)
        assert_equal(t.node_count(), 1)
        assert_true(t.contains_node(NodeId(0)))

    var s0 = List[Tuple[NodeId, Node]]()
    s0.append(_pair(0, _mk(Role.Window, "", _ids(1, 2))))
    s0.append(_pair(1, _mk(Role.Group, "", _ids())))
    s0.append(_pair(2, _mk(Role.Group, "", _ids())))
    var sib = _full(NodeId(0), NodeId(0), s0^)
    var su = List[Tuple[NodeId, Node]]()
    su.append(_pair(2, _mk(Role.Group, "", _ids(1))))
    su.append(_pair(1, _mk(Role.Group, "", _ids(2))))
    su.append(_pair(0, _mk(Role.Window, "", _ids())))
    _ = _inc(sib, su^)
    assert_equal(sib.node_count(), 1)


def test_cyclic_duplicate_and_dangling_children_terminate_in_hit_test_and_live() raises:
    """Reduced port: the iterator assertions (`filtered_children`, sibling iterators) and the stale
    OOB NodeRef check are omitted (the iterator wrappers are not ported)."""
    var rt = _mk(Role.Window, "", _ids(1, 2, 1, 99))
    set_bounds(rt, Rect(0.0, 0.0, 200.0, 200.0))
    set_live(rt, Live.Polite)
    var group = _mk(Role.GenericContainer, "", _ids(3, 0, 1, 98))
    set_bounds(group, Rect(0.0, 0.0, 100.0, 100.0))
    var b2 = new_node(Role.Button)
    set_bounds(b2, Rect(100.0, 0.0, 180.0, 80.0))
    var b3 = _mk(Role.Button, "", _ids(1, 3))
    set_bounds(b3, Rect(10.0, 10.0, 60.0, 60.0))
    var singular = new_node(Role.Button)
    set_bounds(singular, Rect(0.0, 0.0, 200.0, 200.0))
    set_transform(singular, Affine.scale(0.0))
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append(_pair(0, rt^))
    nodes.append(_pair(1, group^))
    nodes.append(_pair(2, b2^))
    nodes.append(_pair(3, b3^))
    nodes.append(_pair(4, singular^))
    var tree = _full(NodeId(0), NodeId(0), nodes^)

    var b2c = _mk(Role.Button, "", _ids(3, 1))
    set_bounds(b2c, Rect(100.0, 0.0, 180.0, 80.0))
    var root2 = _mk(Role.Window, "", _ids(1, 2, 4, 1, 99))
    set_bounds(root2, Rect(0.0, 0.0, 200.0, 200.0))
    set_live(root2, Live.Polite)
    var u = List[Tuple[NodeId, Node]]()
    u.append(_pair(2, b2c^))
    u.append(_pair(0, root2^))
    _ = _inc(tree, u^)

    var rr = root(tree)
    assert_equal(node_at_point(rr, Point(20.0, 20.0), common_filter).value().id().value, UInt64(3))
    assert_equal(node_at_point(rr, Point(120.0, 20.0), common_filter).value().id().value, UInt64(2))
    assert_equal(node_at_point(rr, Point(190.0, 190.0), common_filter).value().id().value, UInt64(0))
    assert_false(Bool(node_at_point(rr, Point(f_nan[DType.float64](), 10.0), common_filter)))
    assert_false(Bool(node_at_point(rr, Point(10.0, f_inf[DType.float64]()), common_filter)))

    var n3 = node_by_id(tree, NodeId(3)).value()
    assert_true(n3.live() == Live.Polite)
    assert_equal(tree.node_count(), 5)

    var pn = List[Tuple[NodeId, Node]]()
    pn.append(_pair(0, new_node(Role.Window)))
    var plain = _full(NodeId(0), NodeId(0), pn^)
    var plain_root = root(plain)
    assert_true(plain_root.live() == Live.Off)
    assert_equal(plain.node_count(), 1)

    # Explicit detach mode with a shrinking child list retains the unremoved child, detached.
    var shrunk = _mk(Role.Window, "", _ids(4))
    var su = List[Tuple[NodeId, Node]]()
    su.append(_pair(0, shrunk^))
    var body = UpsertBody(su^)
    _ = transact(tree, UpdateKind.Incremental, DetachMode(DetachMode.EXPLICIT), NodeId(0), body)
    var detached = node_by_id(tree, NodeId(2))
    assert_true(Bool(detached))
    assert_false(Bool(detached.value().parent_id()))
    assert_true(_is_pi(tree, 4, 0, 0))

    # 32-level diamond DAG terminates and hit-tests to the leaf.
    var dag = List[Tuple[NodeId, Node]]()
    for k in range(32):
        var n = _mk(Role.Window if k == 0 else Role.GenericContainer, "", _ids(UInt64(k + 1), UInt64(k + 1)))
        dag.append(_pair(UInt64(k), n^))
    var leaf = new_node(Role.Button)
    set_bounds(leaf, Rect(0.0, 0.0, 10.0, 10.0))
    dag.append(_pair(32, leaf^))
    var dag_tree = _full(NodeId(0), NodeId(0), dag^)
    var dr = root(dag_tree)
    assert_equal(node_at_point(dr, Point(5.0, 5.0), common_filter).value().id().value, UInt64(32))
    assert_false(Bool(node_at_point(dr, Point(50.0, 50.0), common_filter)))
    assert_equal(dag_tree.node_count(), 33)
    assert_equal(tree.node_count(), 5)  # explicit mode prunes nothing


def test_panicking_transaction_body_rolls_back_nodes_and_clears_scratch() raises:
    var root = new_node(Role.Window)
    var kids = List[UInt64]()
    kids.append(1)
    set_children(root, _children(kids))
    var btn = new_node(Role.Button)
    set_label(btn, "Original")
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((NodeId(0), root^))
    nodes.append((NodeId(1), btn^))
    var tree = _full(NodeId(0), NodeId(1), nodes^)
    var count = tree.node_count()

    var err = catch_raise[_panic_transact](Int(Pointer(to=tree).unsafe_origin_cast[MutUntrackedOrigin]()))
    assert_true(Bool(err))
    assert_true("simulated body unwind" in err.value())

    var kept = tree.entry(NodeId(1))
    assert_true(Bool(kept))
    assert_equal(label(kept.value().node).value(), "Original")
    var pa = kept.value().parent()
    assert_true(Bool(pa))
    assert_equal(pa.value()[0].value, UInt64(0))
    assert_false(Bool(tree.entry(NodeId(99))))
    assert_equal(tree.node_count(), count)
    assert_equal(tree.focus_id.value, UInt64(1))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
