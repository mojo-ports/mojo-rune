# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/tree/iter.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Filtered child and sibling traversal for the accessibility tree (part 84.3, A2).

Ported: the traversal cores `FilteredChildrenCore` and `FilteredSiblingsCore`, with `next_front`
and `next_back` taking the filter as an argument on each call (closures are passed down, not
stored).

Deviations from tree/iter.rs:
- The Rust `FilteredChildren` / `FilteredSiblings` wrappers store the filter closure in a struct.
  Mojo 1.3 does not store closures in structs here, so callers drive the cores directly and pass
  the filter to `next_front(filter)` / `next_back(filter)`.
- `InlineFrames` (two inline slots, then a spill `Vec`) is a plain `List` stack. The Rust version
  is a storage optimisation; the visit order is the same. Its internal-layout tests are not ported.
- A frame holds a copy of its child-id slice (Rust borrows `&[NodeId]`).

Not ported here: the Rust `FilteredChildren`/`FilteredSiblings` iterator types and the
`iter_fast_tests.rs` inline-storage tests (7 tests).
"""
from std.collections import Optional

from rune_a11y.filter import FilterResult
from rune_a11y.model.mod import NodeId
from rune_a11y.model.props import children as node_children
from rune_a11y.tree.node_ref import NodeRef, node_by_id
from rune_a11y.tree.store import A11yTree


struct Frame(Copyable, Movable):
    """One traversal frame: `kids` is a slice copy starting at `base` in the parent's child list,
    `idx` is the next local position."""

    var parent: NodeId
    var kids: List[NodeId]
    var base: Int
    var idx: Int

    def __init__(out self, parent: NodeId, var kids: List[NodeId], base: Int, idx: Int):
        self.parent = parent
        self.kids = kids^
        self.base = base
        self.idx = idx


def _raw_children(tree: Pointer[A11yTree, MutUntrackedOrigin], id: NodeId) -> List[NodeId]:
    return node_children(tree[].nodes.get(id.value).value().node)


def _is_edge(edge: Optional[Tuple[NodeId, Int]], parent: NodeId, idx: Int) -> Bool:
    """True when `edge` is `Some((parent, idx))`."""
    if not edge:
        return False
    var e = edge.value()
    return e[0].value == parent.value and e[1] == idx


def _same_anchor(anchor: Optional[Tuple[NodeId, Int]], parent: NodeId, idx: Int) -> Bool:
    return _is_edge(anchor, parent, idx)


struct FilteredChildrenCore(Movable):
    """Double-ended filtered child iteration over the direct children of one node."""

    var tree: Pointer[A11yTree, MutUntrackedOrigin]
    var front: List[Frame]
    var back: List[Frame]
    var done: Bool
    var front_anchor: Optional[Tuple[NodeId, Int]]
    var back_anchor: Optional[Tuple[NodeId, Int]]

    def __init__(out self, parent: NodeRef):
        var kids = _raw_children(parent.tree, parent.node_id)
        var is_done = len(kids) == 0
        var n = len(kids)
        self.tree = parent.tree
        self.front = List[Frame]()
        self.back = List[Frame]()
        if not is_done:
            self.front.append(Frame(parent.node_id, kids.copy(), 0, 0))
            self.back.append(Frame(parent.node_id, kids^, 0, n))
        self.done = is_done
        self.front_anchor = None
        self.back_anchor = None

    def next_front(mut self, filter: def(NodeRef) thin -> FilterResult) raises -> Optional[NodeRef]:
        if self.done:
            return None
        while len(self.front) > 0:
            var top = len(self.front) - 1
            if self.front[top].idx >= len(self.front[top].kids):
                _ = self.front.pop()
                continue
            var frame_parent = self.front[top].parent
            var slot_idx = self.front[top].idx
            var id = self.front[top].kids[slot_idx]
            self.front[top].idx += 1
            if _same_anchor(self.back_anchor, frame_parent, slot_idx):
                self.done = True
                return None
            var found = node_by_id(self.tree[], id)
            if not found:
                continue
            var node = found.value()
            if not _is_edge(node.parent, frame_parent, slot_idx):
                continue
            var verdict = filter(node)
            if verdict == FilterResult.Include:
                self.front_anchor = Optional[Tuple[NodeId, Int]]((frame_parent, slot_idx))
                return node
            if verdict == FilterResult.ExcludeNode:
                var kids = _raw_children(self.tree, node.id())
                if len(kids) > 0:
                    self.front.append(Frame(node.id(), kids^, 0, 0))
        self.done = True
        return None

    def next_back(mut self, filter: def(NodeRef) thin -> FilterResult) raises -> Optional[NodeRef]:
        if self.done:
            return None
        while len(self.back) > 0:
            var top = len(self.back) - 1
            if self.back[top].idx == 0:
                _ = self.back.pop()
                continue
            self.back[top].idx -= 1
            var frame_parent = self.back[top].parent
            var slot_idx = self.back[top].idx
            var id = self.back[top].kids[slot_idx]
            if _same_anchor(self.front_anchor, frame_parent, slot_idx):
                self.done = True
                return None
            var found = node_by_id(self.tree[], id)
            if not found:
                continue
            var node = found.value()
            if not _is_edge(node.parent, frame_parent, slot_idx):
                continue
            var verdict = filter(node)
            if verdict == FilterResult.Include:
                self.back_anchor = Optional[Tuple[NodeId, Int]]((frame_parent, slot_idx))
                return node
            if verdict == FilterResult.ExcludeNode:
                var kids = _raw_children(self.tree, node.id())
                if len(kids) > 0:
                    var n = len(kids)
                    self.back.append(Frame(node.id(), kids^, 0, n))
        self.done = True
        return None


struct FilteredSiblingsCore(Movable):
    """Filtered sibling traversal after (`forward`) or before a node. Iterating from the back
    collects the remaining items once, then pops from the end."""

    var tree: Pointer[A11yTree, MutUntrackedOrigin]
    var forward: Bool
    var stack: List[Frame]
    var has_collected: Bool
    var collected: List[NodeRef]
    var collected_head: Int

    def __init__(out self, start: NodeRef, forward: Bool, filter: def(NodeRef) thin -> FilterResult) raises:
        self.tree = start.tree
        self.forward = forward
        self.stack = List[Frame]()
        self.has_collected = False
        self.collected = List[NodeRef]()
        self.collected_head = 0
        self.push_parent_slices(start, filter)

    def push_parent_slices(mut self, start: NodeRef, filter: def(NodeRef) thin -> FilterResult) raises:
        var cur = start
        while True:
            var pa = cur.parent_and_index()
            if not pa:
                break
            var parent = pa.value()[0]
            var idx = pa.value()[1]
            var kids = _raw_children(self.tree, parent.id())
            if idx >= len(kids) or kids[idx].value != cur.id().value:
                break
            if self.forward:
                if idx + 1 < len(kids):
                    var tail = List[NodeId]()
                    for j in range(idx + 1, len(kids)):
                        tail.append(kids[j])
                    self.stack.append(Frame(parent.id(), tail^, idx + 1, 0))
            else:
                if idx > 0:
                    var head = List[NodeId]()
                    for j in range(idx):
                        head.append(kids[j])
                    var n = len(head)
                    self.stack.append(Frame(parent.id(), head^, 0, n))
            if filter(parent) == FilterResult.Include:
                break
            cur = parent
        # Rust `stack.reverse()`: the outermost frame ends up at the bottom.
        var lo = 0
        var hi = len(self.stack) - 1
        while lo < hi:
            var tmp = self.stack[lo].copy()
            self.stack[lo] = self.stack[hi].copy()
            self.stack[hi] = tmp^
            lo += 1
            hi -= 1

    def step(mut self, filter: def(NodeRef) thin -> FilterResult) raises -> Optional[NodeRef]:
        while len(self.stack) > 0:
            var top = len(self.stack) - 1
            var local_idx: Int
            if self.forward:
                if self.stack[top].idx >= len(self.stack[top].kids):
                    _ = self.stack.pop()
                    continue
                local_idx = self.stack[top].idx
                self.stack[top].idx += 1
            else:
                if self.stack[top].idx == 0:
                    _ = self.stack.pop()
                    continue
                self.stack[top].idx -= 1
                local_idx = self.stack[top].idx
            var frame_parent = self.stack[top].parent
            var slot_idx = self.stack[top].base + local_idx
            var id = self.stack[top].kids[local_idx]
            var found = node_by_id(self.tree[], id)
            if not found:
                continue
            var node = found.value()
            if not _is_edge(node.parent, frame_parent, slot_idx):
                continue
            var verdict = filter(node)
            if verdict == FilterResult.Include:
                return node
            if verdict == FilterResult.ExcludeNode:
                var kids = _raw_children(self.tree, node.id())
                if len(kids) > 0:
                    var start = 0 if self.forward else len(kids)
                    self.stack.append(Frame(node.id(), kids^, 0, start))
        return None

    def next_front(mut self, filter: def(NodeRef) thin -> FilterResult) raises -> Optional[NodeRef]:
        if self.has_collected:
            if self.collected_head >= len(self.collected):
                return None
            var item = self.collected[self.collected_head].copy()
            self.collected_head += 1
            return item
        return self.step(filter)

    def next_back(mut self, filter: def(NodeRef) thin -> FilterResult) raises -> Optional[NodeRef]:
        if not self.has_collected:
            var rest = List[NodeRef]()
            while True:
                var item = self.step(filter)
                if not item:
                    break
                rest.append(item.value())
            self.collected = rest^
            self.has_collected = True
        if len(self.collected) <= self.collected_head:
            return None
        return self.collected.pop()
