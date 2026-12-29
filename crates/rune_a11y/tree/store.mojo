# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/tree.rs (lines 1-560)
# and crates/rune-a11y/src/tree/tx.rs (`TxScratch`, `link_parents`, and the data half of `clear`).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Canonical accessibility tree store (part 84.3, A1).

Moved from tree.rs and tree/tx.rs to break the import cycle tree.rs -> NodeRef -> TreeTx -> tree.rs.
This file holds the data and the methods that return plain values. Methods that return a NodeRef
are free functions in `tree/node_ref.mojo` (`root`, `node_by_id`, `focus`, `focus_in_tree`).

Deviations:
- `nodes` is `Dict[UInt64, NodeEntry]`, keyed by `NodeId.value` (the model's `NodeId` is not
  `Hashable`, and the model file is owned by another part).
- `TreeView` is not ported here. Its `Delta` variant reads the transaction overlay maps, which
  belong to the transaction (A3). `NodeRef` reads the live tree only in A1.
- `heap_bytes`, `nodes_capacity`, `shrink_nodes_to`, `shrink_scratch_if_oversized` and the
  `exact_node_heap_bytes` check are not ported. They depend on Rust allocation capacities (layout
  rule). `tracked_node_heap_bytes` is not ported for the same reason.
- `StructuralRev` (the `table_cache_key` support) is not ported. Its Rust form is compiled only for
  the native bridges, which are out of scope.
- `SharedA11yTree` (`Arc<RwLock<A11yTree>>`) is not ported here. A4 owns it, as a single-owner
  wrapper (thread rule).
- `apply_*` and `transact` are in A3 and A4.
"""
from std.collections import Dict, Optional

from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate
from rune_a11y.model.props import active_descendant, children, is_text_runs_suppressed, role
from rune_a11y.roles import Role


comptime NO_PARENT_INDEX: Int = -1


struct ChangeFlags(Copyable, ImplicitlyCopyable, Movable, Equatable):
    """Coarse bitmask describing which property groups changed on an updated node."""

    comptime NONE: UInt32 = 0
    comptime ROLE_OR_FLAGS: UInt32 = 1 << 0
    comptime CHILDREN: UInt32 = 1 << 1
    comptime TEXT_OR_VALUE: UInt32 = 1 << 2
    comptime BOUNDS_OR_TRANSFORM: UInt32 = 1 << 3
    comptime NUMERIC_OR_SCROLL: UInt32 = 1 << 4
    comptime SELECTION_OR_STATE: UInt32 = 1 << 5
    comptime TEXT_RUN: UInt32 = 1 << 6
    comptime RELATIONS_OR_META: UInt32 = 1 << 7

    var bits: UInt32

    def __init__(out self):
        self.bits = 0

    def __init__(out self, bits: UInt32):
        self.bits = bits

    def is_empty(self) -> Bool:
        return self.bits == 0

    def contains(self, other: ChangeFlags) -> Bool:
        return (self.bits & other.bits) == other.bits

    def union(self, other: ChangeFlags) -> ChangeFlags:
        return ChangeFlags(self.bits | other.bits)

    def __eq__(self, other: ChangeFlags) -> Bool:
        return self.bits == other.bits

    def __ne__(self, other: ChangeFlags) -> Bool:
        return self.bits != other.bits


trait NodePredicate:
    """Predicate over raw `NodeId` values, used by `A11yTree.count_nodes_matching`."""

    def test(self, id: UInt64) -> Bool:
        ...


struct NodeEntry(Copyable, Movable):
    """Canonical entry stored per live node in `A11yTree`.

    `parent_index` is `-1` when the node has no parent (Rust `u32::MAX`). The 152-byte size assert
    is not ported (layout rule).
    """

    var node: Node
    var parent_id: NodeId
    var print: UInt64
    var parent_index: Int
    var pass_no: UInt32

    def __init__(out self, var node: Node, print: UInt64, pass_no: UInt32):
        self.node = node^
        self.parent_id = NodeId(0)
        self.print = print
        self.parent_index = NO_PARENT_INDEX
        self.pass_no = pass_no

    def parent(self) -> Optional[Tuple[NodeId, Int]]:
        if self.parent_index == NO_PARENT_INDEX:
            return None
        return (self.parent_id, self.parent_index)

    def set_parent(mut self, parent: Optional[Tuple[NodeId, Int]]):
        if parent:
            var p = parent.value()
            self.parent_id = p[0]
            self.parent_index = p[1]
        else:
            self.parent_id = NodeId(0)
            self.parent_index = NO_PARENT_INDEX


struct NodeStats(Copyable, ImplicitlyCopyable, Movable, Defaultable):
    """Running counts kept in step with the node table: text-run-suppressed and TextRun nodes."""

    var suppressed_text_runs: Int
    var text_runs: Int

    def __init__(out self):
        self.suppressed_text_runs = 0
        self.text_runs = 0

    @staticmethod
    def of(node: Node) -> NodeStats:
        var s = NodeStats()
        s.suppressed_text_runs = 1 if is_text_runs_suppressed(node) else 0
        s.text_runs = 1 if role(node) == Role.TextRun else 0
        return s

    def add(mut self, delta: NodeStats):
        self.suppressed_text_runs += delta.suppressed_text_runs
        self.text_runs += delta.text_runs

    def sub(mut self, delta: NodeStats):
        self.suppressed_text_runs -= delta.suppressed_text_runs
        self.text_runs -= delta.text_runs


struct TxScratch(Copyable, Movable, Defaultable):
    """Reusable transaction buffers stored on `A11yTree` (data only; the transaction methods are A3).

    The `old_overrides` and `old_parent_overrides` maps are the pre-update overlay of the Delta view.
    They stay empty until A3 ports the transaction.
    """

    var old_parent_overrides: Dict[UInt64, Optional[Tuple[NodeId, Int]]]
    var added: List[NodeId]
    var removed: List[NodeId]
    var updated_has_text_run: Bool
    var relink_parents: List[NodeId]
    var child_ids: List[NodeId]
    var link_stack: List[NodeId]
    var cur_child_pos: Dict[UInt64, Int]
    var updated_idx: Dict[UInt64, Int]

    def __init__(out self):
        self.old_parent_overrides = Dict[UInt64, Optional[Tuple[NodeId, Int]]]()
        self.added = List[NodeId]()
        self.removed = List[NodeId]()
        self.updated_has_text_run = False
        self.relink_parents = List[NodeId]()
        self.child_ids = List[NodeId]()
        self.link_stack = List[NodeId]()
        self.cur_child_pos = Dict[UInt64, Int]()
        self.updated_idx = Dict[UInt64, Int]()

    def clear(mut self):
        self.old_parent_overrides.clear()
        self.updated_has_text_run = False
        self.updated_idx.clear()
        self.cur_child_pos.clear()
        self.added.clear()
        self.removed.clear()
        self.relink_parents.clear()
        self.child_ids.clear()
        self.link_stack.clear()


def link_parents(mut nodes: Dict[UInt64, NodeEntry], root_id: NodeId, mut tx: TxScratch):
    """Sets `parent` on every node reachable from `root_id` by its first canonical edge.

    A child edge is canonical when it points at a live node, is not the root, and that child has no
    parent yet. A duplicate or missing edge is skipped, as in Rust.
    """
    tx.link_stack.clear()
    tx.child_ids.clear()
    tx.link_stack.append(root_id)
    while len(tx.link_stack) > 0:
        var parent_id = tx.link_stack.pop()
        var start = len(tx.child_ids)
        if parent_id.value not in nodes:
            continue
        var kids = children(nodes.get(parent_id.value).value().node)
        if len(kids) == 0:
            continue
        for k in kids:
            tx.child_ids.append(k)
        var end = len(tx.child_ids)
        for pos in range(start, end):
            var idx = pos - start
            var child_id = tx.child_ids[pos]
            if child_id.value == root_id.value or child_id.value not in nodes:
                continue
            var child_entry = nodes.get(child_id.value).value().copy()
            if child_entry.parent():
                continue
            child_entry.set_parent(Optional[Tuple[NodeId, Int]]((parent_id, idx)))
            nodes[child_id.value] = child_entry^
            tx.link_stack.append(child_id)
        tx.child_ids.shrink(start)


struct A11yTree(Copyable, Movable):
    """Canonical mutable accessibility tree shared by Rune's runtime and the platform bridge."""

    var nodes: Dict[UInt64, NodeEntry]
    var stats: NodeStats
    var root_id: NodeId
    var focus_id: NodeId
    var is_host_focused: Bool
    var tree_info: TreeInfo
    var tree_id: TreeId
    var tx: TxScratch

    def __init__(out self):
        self.nodes = Dict[UInt64, NodeEntry]()
        self.stats = NodeStats()
        self.root_id = NodeId(0)
        self.focus_id = NodeId(0)
        self.is_host_focused = False
        self.tree_info = TreeInfo.new(NodeId(0))
        self.tree_id = TreeId.root()
        self.tx = TxScratch()

    @staticmethod
    def empty() -> A11yTree:
        """Empty placeholder tree prior to the initial full build."""
        return A11yTree()

    @staticmethod
    def new(var update: TreeUpdate, is_host_focused: Bool) raises -> A11yTree:
        """Builds a new tree from an initial full `TreeUpdate`. Raises if it has no `TreeInfo`."""
        if not update.tree:
            raise Error("initial TreeUpdate must include TreeInfo")
        var tree = A11yTree()
        tree.is_host_focused = is_host_focused
        var prints = List[Tuple[NodeId, Node, UInt64]]()
        for item in update.nodes:
            prints.append((item[0], item[1].copy(), UInt64(0)))
        tree.reset_full_with_prints(update.tree.value().copy(), update.tree_id, update.focus, 0, prints^)
        return tree^

    def is_empty(self) -> Bool:
        return len(self.nodes) == 0

    def root_id_value(self) -> NodeId:
        return self.root_id

    def tree_id_value(self) -> TreeId:
        return self.tree_id

    def toolkit_name(self) -> String:
        if self.tree_info.toolkit_name:
            return self.tree_info.toolkit_name.value()
        return String("Rune")

    def toolkit_version(self) -> Optional[String]:
        if not self.tree_info.toolkit_name:
            return None
        return self.tree_info.toolkit_version

    def set_host_focused(mut self, is_focused: Bool):
        self.is_host_focused = is_focused

    def node_count(self) -> Int:
        return len(self.nodes)

    def contains_node(self, id: NodeId) -> Bool:
        return id.value in self.nodes

    def entry(self, id: NodeId) -> Optional[NodeEntry]:
        if id.value not in self.nodes:
            return None
        return self.nodes.get(id.value)

    def has_suppressed_text_runs(self) -> Bool:
        return self.stats.suppressed_text_runs != 0

    def has_text_runs(self) -> Bool:
        return self.stats.text_runs != 0

    def count_nodes_matching[P: NodePredicate](self, pred: P) -> Int:
        """Counts live nodes whose raw `NodeId` satisfies `pred`."""
        var n = 0
        for key in self.nodes.keys():
            if pred.test(key):
                n += 1
        return n

    def locate_node(self, id: NodeId) -> Optional[Tuple[NodeId, TreeId]]:
        if id.value in self.nodes:
            return (id, self.tree_id)
        return None

    def focus_id_value(self) -> NodeId:
        return self.focus_id

    def resolved_focus_id_ignoring_host(self) -> Optional[NodeId]:
        """Follows `active_descendant()` links from `focus_id` (cycle-safe, at most 32 hops)."""
        var cur_id = self.focus_id
        if cur_id.value not in self.nodes:
            return None
        var cur_node = self.nodes.get(cur_id.value).value().node.copy()
        var hops = 0
        while True:
            var desc = active_descendant(cur_node)
            if not desc:
                break
            var desc_id = desc.value()
            if desc_id.value == cur_id.value or hops >= 32:
                break
            if desc_id.value not in self.nodes:
                break
            cur_id = desc_id
            cur_node = self.nodes.get(desc_id.value).value().node.copy()
            hops += 1
        return cur_id

    def resolved_focus_id(self) -> Optional[NodeId]:
        if not self.is_host_focused:
            return None
        return self.resolved_focus_id_ignoring_host()

    def reset_full_with_prints(
        mut self,
        var tree_info: TreeInfo,
        tree_id: TreeId,
        focus: NodeId,
        pass_no: UInt32,
        var nodes: List[Tuple[NodeId, Node, UInt64]],
    ):
        """Replaces the contents with the full set of `(id, node, print)` entries, with no callbacks."""
        self.tx.clear()
        self.nodes = Dict[UInt64, NodeEntry]()
        self.stats = NodeStats()
        self.populate_nodes_with_prints(tree_info^, tree_id, focus, pass_no, nodes^)

    def populate_nodes_with_prints(
        mut self,
        var tree_info: TreeInfo,
        tree_id: TreeId,
        focus: NodeId,
        pass_no: UInt32,
        var nodes: List[Tuple[NodeId, Node, UInt64]],
    ):
        self.root_id = tree_info.root
        self.focus_id = focus
        self.tree_info = tree_info^
        self.tree_id = tree_id
        for item in nodes:
            var id = item[0]
            var node = item[1].copy()
            var print = item[2]
            var delta = NodeStats.of(node)
            if id.value in self.nodes:
                var prev = self.nodes.get(id.value).value().node.copy()
                self.stats.sub(NodeStats.of(prev))
            self.nodes[id.value] = NodeEntry(node^, print, pass_no)
            self.stats.add(delta)
        link_parents(self.nodes, self.root_id, self.tx)

