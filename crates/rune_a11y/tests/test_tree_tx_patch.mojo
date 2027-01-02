# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/tree/tx/patch_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for tree/tx/patch.mojo (part 84.10).

Ported (6 of 7 upstream tests, with the checks below dropped):
- patch_geometry_prunes_empty_node_more_and_tracks_stats_and_handler
- patch_geometry_preserves_earliest_override_and_unions_flags
- patch_geometry_stats_match_fresh_tree_across_transform_transitions
- updated_text_runs_partition_before_non_text_runs_without_duplicates
- record_removed_preserves_old_parent_and_skips_fresh_nodes
- updated_preserves_label_before_button_order_with_text_run

Dropped checks (Rust features that are not ported):
- `tracked_node_heap_bytes()` / `exact_node_heap_bytes()` and `tree.heap_bytes()`: heap tracking is
  not ported. The stats check compares `NodeStats` (suppressed and TextRun counts) with a fresh
  tree and with the sum over the nodes.
- The handler's `old` node (old bounds, old transform, old parent): `TxResult` does not carry the old
  node. The changes list gives the id and the flags; the new node is read from the tree.
- `tree.tx.updated_has_text_run`, `tree.tx.non_text_runs`, `shrink_if_oversized`: the scratch is a
  local value of `transact`.
- The `capacity() == 0` check of `partition_text_runs_first` (allocation property).

Not ported: apply_full_with_prints_drops_iterator_before_callbacks (`apply_full_with_prints` and the
borrowing iterator with a drop sentinel have no Mojo form).
"""
from std.collections import Optional
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_a11y.geometry import Affine, Rect, Vec2
from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind
from rune_a11y.model.props import (
    bounds as node_bounds,
    clear_controls,
    clear_description,
    description as node_description,
    new_node,
    set_bounds,
    set_children,
    set_controls,
    set_description,
    set_label,
    set_text_runs_suppressed,
    set_value,
    transform as node_transform,
)
from rune_a11y.roles import Role
from rune_a11y.tree.store import A11yTree, ChangeFlags, NodeStats
from rune_a11y.tree.tx.mod import DetachMode, TreeTx, TreeTxBody, TxChange, TxResult, transact
from rune_a11y.tree.tx.patch import partition_text_runs_first, patch_geometry


struct Op(Copyable, Movable):
    """One step of a transaction body: 0 = patch_geometry, 1 = upsert, 2 = remove_known."""

    var kind: Int
    var id: NodeId
    var node: Node
    var bounds: Optional[Rect]
    var transform: Optional[Affine]
    var print: UInt64
    var pass_no: UInt32

    def __init__(
        out self,
        kind: Int,
        id: NodeId,
        var node: Node,
        bounds: Optional[Rect],
        transform: Optional[Affine],
        print: UInt64,
        pass_no: UInt32,
    ):
        self.kind = kind
        self.id = id
        self.node = node^
        self.bounds = bounds
        self.transform = transform
        self.print = print
        self.pass_no = pass_no


struct OpsBody(TreeTxBody, Movable):
    """Runs `ops` in order. `codes[i]` is the outcome of op i: patch -1 (None), 0 or 1; upsert
    `changed + 2 * inserted`; remove 0 or 1."""

    var ops: List[Op]
    var codes: List[Int]

    def __init__(out self):
        self.ops = List[Op]()
        self.codes = List[Int]()

    def patch(mut self, id: Int, bounds: Optional[Rect], transform: Optional[Affine], print: Int, pass_no: Int):
        self.ops.append(
            Op(0, NodeId(UInt64(id)), new_node(Role.Unknown), bounds, transform, UInt64(print), UInt32(pass_no))
        )

    def upsert(mut self, id: Int, var node: Node, print: Int, pass_no: Int):
        self.ops.append(Op(1, NodeId(UInt64(id)), node^, None, None, UInt64(print), UInt32(pass_no)))

    def remove(mut self, id: Int):
        self.ops.append(Op(2, NodeId(UInt64(id)), new_node(Role.Unknown), None, None, 0, 0))

    def run(mut self, mut tx: TreeTx) raises:
        for i in range(len(self.ops)):
            var op = self.ops[i].copy()
            if op.kind == 0:
                var r = patch_geometry(tx, op.id, op.bounds, op.transform, op.print, op.pass_no)
                if not r:
                    self.codes.append(-1)
                else:
                    self.codes.append(1 if r.value() else 0)
            elif op.kind == 1:
                var out = tx.upsert(op.id, op.node.copy(), op.print, op.pass_no, False)
                self.codes.append((1 if out.changed else 0) + (2 if out.inserted else 0))
            else:
                self.codes.append(1 if tx.remove_known(op.id) else 0)


def nid(i: Int) -> NodeId:
    return NodeId(UInt64(i))


def some(r: Rect) -> Optional[Rect]:
    return Optional[Rect](r)


def some_tf(t: Affine) -> Optional[Affine]:
    return Optional[Affine](t)


def mk(var nodes: List[Tuple[NodeId, Node]]) raises -> A11yTree:
    return A11yTree.new(
        TreeUpdate(nodes^, Optional[TreeInfo](TreeInfo.new(NodeId(1))), TreeId.root(), NodeId(1), UpdateKind.Full),
        True,
    )


def window(kids: List[NodeId]) -> Node:
    var r = new_node(Role.Window)
    set_children(r, kids)
    return r^


def seed_tree() raises -> A11yTree:
    var plain = new_node(Role.GenericContainer)
    set_bounds(plain, Rect(0.0, 0.0, 100.0, 40.0))
    var described = new_node(Role.GenericContainer)
    set_bounds(described, Rect(0.0, 0.0, 100.0, 40.0))
    set_description(described, "keeps NodeMore")
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((nid(1), window([nid(10), nid(11)])))
    nodes.append((nid(10), plain^))
    nodes.append((nid(11), described^))
    var tree = mk(nodes^)
    assert_false(Bool(tree.entry(nid(10)).value().node.more))
    assert_true(Bool(tree.entry(nid(11)).value().node.more))
    return tree^


def run_tx(mut tree: A11yTree, mut body: OpsBody) raises -> TxResult:
    return transact(tree, UpdateKind.Incremental, DetachMode(DetachMode.EXPLICIT), nid(1), body)


def flags_of(result: TxResult, id: Int, kind: Int) -> Optional[UInt32]:
    for c in result.changes:
        if c.kind == kind and c.id == nid(id):
            return Optional[UInt32](c.flags.bits)
    return None


def has_flags(result: TxResult, id: Int, want: UInt32) -> Bool:
    var f = flags_of(result, id, TxChange.UPDATED)
    return Bool(f) and f.value() == want


def updated_ids(result: TxResult) -> List[Int]:
    var out = List[Int]()
    for c in result.changes:
        if c.kind == TxChange.UPDATED:
            out.append(Int(c.id.value))
    return out^


def added_ids(result: TxResult) -> List[Int]:
    var out = List[Int]()
    for c in result.changes:
        if c.kind == TxChange.ADDED:
            out.append(Int(c.id.value))
    return out^


def stats_sum_exact(tree: A11yTree) raises:
    var sum = NodeStats()
    for key in tree.nodes.keys():
        sum.add(NodeStats.of(tree.nodes[key].node))
    assert_equal(tree.stats.suppressed_text_runs, sum.suppressed_text_runs)
    assert_equal(tree.stats.text_runs, sum.text_runs)


def stats_exact(tree: A11yTree) raises:
    stats_sum_exact(tree)
    var cloned = List[Tuple[NodeId, Node]]()
    for key in tree.nodes.keys():
        cloned.append((NodeId(key), tree.nodes[key].node.copy()))
    var fresh = A11yTree.new(
        TreeUpdate(cloned^, Optional[TreeInfo](TreeInfo.new(tree.root_id)), TreeId.root(), tree.root_id, UpdateKind.Full),
        True,
    )
    assert_equal(tree.stats.suppressed_text_runs, fresh.stats.suppressed_text_runs)
    assert_equal(tree.stats.text_runs, fresh.stats.text_runs)


def test_patch_geometry_prunes_empty_node_more_and_tracks_stats_and_handler() raises:
    var tree = seed_tree()
    var r0 = Rect(0.0, 0.0, 100.0, 40.0)
    var r1 = Rect(0.0, 0.0, 120.0, 40.0)
    var tf1 = Affine.translate(Vec2(24.0, 8.0))
    var bt = ChangeFlags.BOUNDS_OR_TRANSFORM

    # None -> Some allocates `NodeMore`, updates stats, and fires BOUNDS_OR_TRANSFORM.
    var b1 = OpsBody()
    b1.patch(999, some(r1), None, 1, 2)
    b1.patch(10, some(r0), None, 5, 2)
    b1.patch(10, some(r1), some_tf(tf1), 11, 2)
    b1.patch(11, some(r1), some_tf(tf1), 12, 2)
    var res1 = run_tx(tree, b1)
    assert_equal(b1.codes[0], -1)
    assert_equal(b1.codes[1], 0)
    assert_equal(b1.codes[2], 1)
    assert_equal(b1.codes[3], 1)
    stats_sum_exact(tree)
    assert_true(Bool(tree.entry(nid(10)).value().node.more))
    assert_equal(tree.entry(nid(10)).value().print, UInt64(11))
    assert_equal(tree.entry(nid(10)).value().pass_no, UInt32(2))
    assert_equal(len(updated_ids(res1)), 2)
    assert_true(has_flags(res1, 10, bt))
    var n10 = tree.entry(nid(10)).value().node.copy()
    assert_true(node_bounds(n10).value() == r1 and node_transform(n10).value() == tf1)

    # Some -> None prunes `NodeMore` back to `None` on plain node, preserves it on described node.
    var b2 = OpsBody()
    b2.patch(10, None, None, 21, 3)
    b2.patch(11, some(r0), None, 22, 3)
    var res2 = run_tx(tree, b2)
    assert_equal(b2.codes[0], 1)
    assert_equal(b2.codes[1], 1)
    stats_sum_exact(tree)
    assert_false(Bool(tree.entry(nid(10)).value().node.more))
    assert_false(Bool(node_bounds(tree.entry(nid(10)).value().node)))
    assert_false(Bool(node_transform(tree.entry(nid(10)).value().node)))
    assert_true(Bool(tree.entry(nid(11)).value().node.more))
    var d11 = node_description(tree.entry(nid(11)).value().node)
    assert_true(Bool(d11) and d11.value() == "keeps NodeMore")
    assert_false(Bool(node_transform(tree.entry(nid(11)).value().node)))
    var bounds_and_flags = bt | ChangeFlags.ROLE_OR_FLAGS
    assert_true(has_flags(res2, 10, bounds_and_flags))
    assert_true(has_flags(res2, 11, bt))

    # None -> Some bounds also flips HAS_BOUNDS and includes ROLE_OR_FLAGS without allocating NodeMore.
    var b3 = OpsBody()
    b3.patch(10, some(r0), None, 31, 4)
    var res3 = run_tx(tree, b3)
    assert_equal(b3.codes[0], 1)
    stats_sum_exact(tree)
    assert_false(Bool(tree.entry(nid(10)).value().node.more))
    var ids3 = updated_ids(res3)
    assert_equal(len(ids3), 1)
    assert_equal(ids3[0], 10)
    assert_true(has_flags(res3, 10, bounds_and_flags))


def test_patch_geometry_preserves_earliest_override_and_unions_flags() raises:
    var tree = seed_tree()
    var r0 = Rect(0.0, 0.0, 100.0, 40.0)
    var r1 = Rect(10.0, 0.0, 110.0, 40.0)
    var r2 = Rect(20.0, 0.0, 120.0, 40.0)
    var body = OpsBody()
    # Double patch in one tx preserves r0 as pre-tx state.
    body.patch(10, some(r1), None, 1, 2)
    body.patch(10, some(r2), None, 2, 2)
    # Upsert label then patch geometry unions TEXT_OR_VALUE | BOUNDS_OR_TRANSFORM.
    var upd = new_node(Role.GenericContainer)
    set_bounds(upd, r0)
    set_description(upd, "keeps NodeMore")
    set_label(upd, "Renamed")
    body.upsert(11, upd^, 3, 2)
    body.patch(11, some(r1), None, 4, 2)
    # Inserted-in-same-tx node stays in `added`, not `updated`.
    body.upsert(12, new_node(Role.Button), 5, 2)
    body.patch(12, some(r2), None, 6, 2)
    var res = run_tx(tree, body)
    assert_equal(body.codes[0], 1)
    assert_equal(body.codes[1], 1)
    assert_equal(body.codes[2], 1)
    assert_equal(body.codes[3], 1)
    assert_equal(body.codes[4], 3)
    assert_equal(body.codes[5], 1)
    stats_sum_exact(tree)
    var added = added_ids(res)
    assert_equal(len(added), 1)
    assert_equal(added[0], 12)
    assert_true(node_bounds(tree.entry(nid(12)).value().node).value() == r2)
    assert_equal(len(updated_ids(res)), 2)
    assert_true(has_flags(res, 10, ChangeFlags.BOUNDS_OR_TRANSFORM))
    assert_true(has_flags(res, 11, ChangeFlags.TEXT_OR_VALUE | ChangeFlags.BOUNDS_OR_TRANSFORM))


def test_patch_geometry_stats_match_fresh_tree_across_transform_transitions() raises:
    var plain = new_node(Role.GenericContainer)
    set_bounds(plain, Rect(0.0, 0.0, 10.0, 10.0))
    var described = new_node(Role.GenericContainer)
    set_description(described, "meta")
    var run = new_node(Role.TextRun)
    set_value(run, "hi")
    var suppressed = new_node(Role.GenericContainer)
    set_text_runs_suppressed(suppressed)
    var empty_more = new_node(Role.GenericContainer)
    set_description(empty_more, "tmp")
    clear_description(empty_more)
    var cleared_rels = new_node(Role.GenericContainer)
    set_controls(cleared_rels, [nid(10), nid(11)])
    clear_controls(cleared_rels)
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((nid(1), window([nid(10), nid(11), nid(12), nid(13), nid(14), nid(15)])))
    nodes.append((nid(10), plain^))
    nodes.append((nid(11), described^))
    nodes.append((nid(12), run^))
    nodes.append((nid(13), suppressed^))
    nodes.append((nid(14), empty_more^))
    nodes.append((nid(15), cleared_rels^))
    var tree = mk(nodes^)
    stats_sum_exact(tree)
    assert_true(tree.entry(nid(14)).value().node.has_empty_more())
    assert_true(tree.entry(nid(15)).value().node.has_empty_more())
    var r1 = Rect(4.0, 8.0, 50.0, 20.0)
    var r2 = Rect(12.0, 16.0, 60.0, 24.0)
    var tf1 = Affine.translate(Vec2(3.0, 5.0))
    var tf2 = Affine.scale(2.0)

    # Pre-existing empty `NodeMore` is reclaimed on `None -> None`.
    var b14 = OpsBody()
    b14.patch(14, some(r1), None, 1, 2)
    _ = run_tx(tree, b14)
    assert_equal(b14.codes[0], 1)
    assert_false(Bool(tree.entry(nid(14)).value().node.more))
    stats_sum_exact(tree)

    var b15 = OpsBody()
    b15.patch(15, some(r1), None, 2, 2)
    _ = run_tx(tree, b15)
    assert_equal(b15.codes[0], 1)
    assert_false(Bool(tree.entry(nid(15)).value().node.more))
    stats_exact(tree)

    var ids: List[Int] = [10, 10, 11, 12, 13, 10, 10, 10, 11, 11, 11]
    var bounds_steps: List[Optional[Rect]] = [
        some(r1), None, some(r1), some(r2), some(r1), some(r1), some(r2), some(r2), some(r2), some(r1), None
    ]
    var tf_steps: List[Optional[Affine]] = [
        None, None, None, None, None, some_tf(tf1), some_tf(tf2), None, some_tf(tf1), some_tf(tf2), None
    ]
    for step in range(len(ids)):
        var b = OpsBody()
        b.patch(ids[step], bounds_steps[step], tf_steps[step], step + 3, 2)
        _ = run_tx(tree, b)
        assert_equal(b.codes[0], 1, "step " + String(step))
        stats_exact(tree)
    assert_false(Bool(tree.entry(nid(10)).value().node.more))
    assert_true(Bool(tree.entry(nid(11)).value().node.more))


def test_updated_text_runs_partition_before_non_text_runs_without_duplicates() raises:
    for length in range(7):
        for bits in range(1 << length):
            var items = List[Tuple[NodeId, ChangeFlags]]()
            var table = List[Bool]()
            for i in range(length):
                items.append((nid(i), ChangeFlags(UInt32(i + 1))))
                table.append(((bits >> i) & 1) == 1)
            var expected = List[Int]()
            for i in range(length):
                if table[i]:
                    expected.append(i)
            for i in range(length):
                if not table[i]:
                    expected.append(i)
            var scratch = List[Tuple[NodeId, ChangeFlags]]()
            var probes = partition_text_runs_first(items, scratch, table)
            assert_equal(probes, length)
            assert_equal(len(items), length)
            for k in range(length):
                assert_equal(Int(items[k][0].value), expected[k])
                assert_equal(items[k][1].bits, UInt32(expected[k] + 1))
            assert_equal(len(scratch), 0)

    var box_node = new_node(Role.GenericContainer)
    set_bounds(box_node, Rect(0.0, 0.0, 10.0, 10.0))
    var input = new_node(Role.TextInput)
    set_children(input, [nid(20), nid(21)])
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((nid(1), window([nid(10), nid(11), nid(12), nid(22)])))
    nodes.append((nid(10), box_node^))
    nodes.append((nid(11), input^))
    nodes.append((nid(12), new_node(Role.Button)))
    nodes.append((nid(20), new_node(Role.TextRun)))
    nodes.append((nid(21), new_node(Role.TextRun)))
    nodes.append((nid(22), new_node(Role.TextRun)))
    var tree = mk(nodes^)
    var r1 = Rect(1.0, 2.0, 30.0, 12.0)
    var r2 = Rect(2.0, 3.0, 40.0, 14.0)

    # No-TextRun update plus brand-new TextRun stays out of `updated`.
    var b1 = OpsBody()
    b1.patch(10, some(r1), None, 1, 2)
    b1.patch(10, some(r2), None, 2, 2)
    b1.patch(12, some(r1), None, 3, 2)
    b1.upsert(30, new_node(Role.TextRun), 4, 2)
    b1.patch(30, some(r1), None, 4, 2)
    var res1 = run_tx(tree, b1)
    assert_equal(b1.codes[3], 3)
    assert_equal(b1.codes[4], 1)
    var a1 = added_ids(res1)
    assert_true(len(a1) == 1 and a1[0] == 30)
    var u1 = updated_ids(res1)
    assert_true(len(u1) == 2 and u1[0] == 10 and u1[1] == 12)

    # Mixed: non-TextRun first, duplicate TextRun update, role promotion, demotion, and reparent.
    var b2 = OpsBody()
    var next_box = new_node(Role.GenericContainer)
    set_bounds(next_box, r2)
    set_children(next_box, [nid(21)])
    b2.upsert(10, next_box^, 5, 3)
    var next_run = new_node(Role.TextRun)
    set_label(next_run, "abc")
    b2.upsert(20, next_run^, 6, 3)
    b2.patch(20, some(r1), None, 7, 3)
    var next_input = new_node(Role.TextInput)
    set_children(next_input, [nid(20)])
    b2.upsert(11, next_input^, 8, 3)
    b2.upsert(12, new_node(Role.TextRun), 9, 3)
    b2.patch(12, some(r1), None, 10, 3)
    b2.patch(22, some(r1), None, 11, 3)
    b2.upsert(22, new_node(Role.Button), 12, 3)
    var res2 = run_tx(tree, b2)
    var u2 = updated_ids(res2)
    var want2: List[Int] = [20, 12, 21, 10, 11, 22]
    assert_equal(len(u2), len(want2))
    for k in range(len(want2)):
        assert_equal(u2[k], want2[k])
    var expected20 = ChangeFlags.TEXT_OR_VALUE | ChangeFlags.BOUNDS_OR_TRANSFORM | ChangeFlags.ROLE_OR_FLAGS
    assert_true(has_flags(res2, 20, expected20))
    assert_true(has_flags(res2, 21, ChangeFlags.RELATIONS_OR_META))

    # All-TextRun update emits each once.
    var b3 = OpsBody()
    b3.patch(20, some(r2), None, 13, 4)
    b3.patch(21, some(r2), None, 14, 4)
    var res3 = run_tx(tree, b3)
    var u3 = updated_ids(res3)
    assert_true(len(u3) == 2 and u3[0] == 20 and u3[1] == 21)

    # Non-TextRun updated, removed, and reinserted as TextRun in the same tx must still partition.
    var b4 = OpsBody()
    b4.patch(10, some(r1), None, 15, 5)
    b4.patch(22, some(r1), None, 16, 5)
    b4.remove(22)
    b4.upsert(22, new_node(Role.TextRun), 17, 5)
    var res4 = run_tx(tree, b4)
    assert_equal(b4.codes[2], 1)
    assert_equal(b4.codes[3], 3)
    var u4 = updated_ids(res4)
    assert_true(len(u4) == 2 and u4[0] == 22 and u4[1] == 10)


def test_record_removed_preserves_old_parent_and_skips_fresh_nodes() raises:
    var tree = seed_tree()
    var body = OpsBody()
    body.upsert(1, window([nid(11)]), 1, 2)
    body.upsert(99, new_node(Role.Button), 2, 2)
    body.remove(99)
    body.patch(11, None, None, 3, 2)
    body.remove(11)
    var res = transact(tree, UpdateKind.Incremental, DetachMode(DetachMode.AUTO), nid(1), body)
    assert_equal(body.codes[0], 1)
    assert_equal(body.codes[1], 3)
    assert_equal(body.codes[2], 1)
    assert_equal(body.codes[3], 1)
    assert_equal(body.codes[4], 1)
    var removed = List[Int]()
    for c in res.changes:
        if c.kind == TxChange.REMOVED:
            removed.append(Int(c.id.value))
    var has10 = False
    var has11 = False
    var has99 = False
    for r in removed:
        if r == 10:
            has10 = True
        if r == 11:
            has11 = True
        if r == 99:
            has99 = True
    assert_true(has10)
    assert_true(has11)
    assert_false(has99)
    stats_exact(tree)


def test_updated_preserves_label_before_button_order_with_text_run() raises:
    var button = new_node(Role.Button)
    set_children(button, [nid(11)])
    set_bounds(button, Rect(0.0, 0.0, 40.0, 20.0))
    var label = new_node(Role.Label)
    set_label(label, "Old")
    var run = new_node(Role.TextRun)
    set_value(run, "Run")
    var nodes = List[Tuple[NodeId, Node]]()
    nodes.append((nid(1), window([nid(10), nid(20)])))
    nodes.append((nid(10), button^))
    nodes.append((nid(11), label^))
    nodes.append((nid(20), run^))
    var tree = mk(nodes^)
    var body = OpsBody()
    var next_label = new_node(Role.Label)
    set_label(next_label, "New")
    body.upsert(11, next_label^, 1, 2)
    body.patch(10, some(Rect(10.0, 0.0, 50.0, 20.0)), None, 2, 2)
    var next_run = new_node(Role.TextRun)
    set_value(next_run, "Run2")
    body.upsert(20, next_run^, 3, 2)
    var res = run_tx(tree, body)
    assert_equal(body.codes[0], 1)
    assert_equal(body.codes[1], 1)
    assert_equal(body.codes[2], 1)
    var ids = updated_ids(res)
    var want: List[Int] = [20, 11, 10]
    assert_equal(len(ids), len(want))
    for k in range(len(want)):
        assert_equal(ids[k], want[k])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
