# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/tree/node_ref.rs
# (the structural queries and the tree accessors that return a NodeRef) and the `NodeRef` /
# `A11yTree::root` / `node_by_id` / `focus` / `focus_in_tree` methods of crates/rune-a11y/src/tree.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Borrowed node view for the accessibility tree (part 84.3, A1).

`NodeRef` is a value type: a pointer to the live `A11yTree`, the node id, and the parent link. The
pointer has no lifetime (`MutUntrackedOrigin`), so the caller must keep the tree alive and unmoved
while a `NodeRef` is in use, as the Rust borrow does. Mojo ends a variable's life at its last use,
so a caller that stops using the tree after taking a `NodeRef` must keep a later use of it (the tests
end with `tree.node_count()`). The node data is read from the tree on each call.

Free functions replace the tree methods that returned a NodeRef, so store.mojo does not import this
file: `root`, `node_by_id`, `focus`, `focus_in_tree`.

Not ported in this part (later parts own them):
- Filtered iteration (`filtered_children`, `following_filtered_siblings`, `preceding_filtered_siblings`,
  `filtered_parent`, `items`, `is_focusable`, `is_clickable`, `is_invocable` and the other filter-based
  queries) are in A2, with `filter.mojo` and `tree/iter.mojo`.
- The property delegations (`is_hidden`, `label`, `value`, `bounds`, `transform`, ...) are one-line
  reads of `model/props.mojo`. They are not needed for the A1 golden.
- Text-range and text-run queries (`supports_text_ranges`, `text_runs`, `document_range`,
  `write_label`, `write_value`) are in the text part (wiki `text/node.rs`).
- `relative_index_path`, `hit_test` and `node_at_point` need `Affine` and `Rect` math and are left
  for the step that ports transforms.
- The `Debug` implementation is not ported.

Layout rule: the Rust assert that `NodeRef` is a small value is checked as `size_of[NodeRef]() <= 128`
in tests/test_tree_node_ref.mojo.
"""
from std.collections import Optional

from rune_a11y.geometry import Affine, Rect
from rune_a11y.model.mod import Node, NodeId, TreeId
from rune_a11y.model.props import (
    bounds as node_bounds,
    children as node_children,
    clips_children as node_clips_children,
    is_hidden as node_is_hidden,
    is_multiline as node_is_multiline,
    language as node_language,
    live as node_live,
    role as node_role,
    transform as node_transform,
    tree_id as node_tree_id,
)
from rune_a11y.roles import Live, Role
from rune_a11y.tree.store import A11yTree


struct NodeRef(Copyable, ImplicitlyCopyable, Movable):
    """Borrowed view of a single node inside a live `A11yTree`."""

    var tree: Pointer[A11yTree, MutUntrackedOrigin]
    var node_id: NodeId
    var parent: Optional[Tuple[NodeId, Int]]

    def __init__(
        out self,
        tree: Pointer[A11yTree, MutUntrackedOrigin],
        node_id: NodeId,
        parent: Optional[Tuple[NodeId, Int]],
    ):
        self.tree = tree
        self.node_id = node_id
        self.parent = parent

    def id(self) -> NodeId:
        return self.node_id

    def locate(self) -> Tuple[NodeId, TreeId]:
        return (self.node_id, self.tree[].tree_id)

    def role(self) -> Role:
        return node_role(self.tree[].nodes.get(self.node_id.value).value().node)

    def is_root(self) -> Bool:
        return self.node_id.value == self.tree[].root_id.value

    def root(self) raises -> NodeRef:
        return root(self.tree[])

    def parent_id(self) -> Optional[NodeId]:
        if self.parent:
            return self.parent.value()[0]
        return None

    def parent_and_index(self) -> Optional[Tuple[NodeRef, Int]]:
        if not self.parent:
            return None
        var p = self.parent.value()
        var parent_ref = node_by_id(self.tree[], p[0])
        if not parent_ref:
            return None
        return (parent_ref.value(), p[1])

    def parent_ref(self) -> Optional[NodeRef]:
        var pa = self.parent_and_index()
        if not pa:
            return None
        return pa.value()[0]

    def children(self) -> List[NodeRef]:
        """Child refs in order. A child is kept only if it is live and its parent link is this node
        at the child's own index in this node's child list (a missing or non-canonical edge is
        skipped). Rust's `children()` returns a DoubleEnded iterator, so reverse order is the
        caller's `reversed` loop over this list."""
        var out = List[NodeRef]()
        var kids = node_children(self.tree[].nodes.get(self.node_id.value).value().node)
        for idx in range(len(kids)):
            var cid = kids[idx]
            if cid.value not in self.tree[].nodes:
                continue
            var entry_parent = self.tree[].nodes.get(cid.value).value().parent()
            if not entry_parent:
                continue
            var pp = entry_parent.value()
            if pp[0].value == self.node_id.value and pp[1] == idx:
                out.append(NodeRef(self.tree, cid, Optional[Tuple[NodeId, Int]]((self.node_id, idx))))
        return out^

    def _node(self) -> Node:
        return self.tree[].nodes.get(self.node_id.value).value().node.copy()

    def is_focused(self) -> Bool:
        """`NodeRef::is_focused`: the resolved focus (host focus applied) is this node."""
        var f = self.tree[].resolved_focus_id()
        if f:
            return f.value().value == self.node_id.value
        return False

    def is_focused_in_tree(self) -> Bool:
        """`NodeRef::is_focused_in_tree`: the resolved focus ignoring host focus is this node."""
        var f = self.tree[].resolved_focus_id_ignoring_host()
        if f:
            return f.value().value == self.node_id.value
        return False

    def is_graft(self) -> Bool:
        """`NodeRef::is_graft`: the node carries a tree id (it is the graft point of a subtree)."""
        var t = node_tree_id(self._node())
        if t:
            return True
        return False

    def is_hidden(self) -> Bool:
        """`NodeRef::is_hidden`: the node or any ancestor has the hidden flag."""
        if node_is_hidden(self._node()):
            return True
        var cur = self.parent_ref()
        while cur:
            var p = cur.value()
            if node_is_hidden(p._node()):
                return True
            cur = p.parent_ref()
        return False

    def clips_children(self) -> Bool:
        return node_clips_children(self._node())

    def raw_bounds(self) -> Optional[Rect]:
        return node_bounds(self._node())

    def direct_transform(self) -> Affine:
        var t = node_transform(self._node())
        if t:
            return t.value()
        return Affine.identity()

    def transform(self) -> Affine:
        """`NodeRef::transform`: the product of the node's transform and every ancestor's."""
        var acc = self.direct_transform()
        var cur = self.parent_ref()
        while cur:
            var p = cur.value()
            acc = p.direct_transform() * acc
            cur = p.parent_ref()
        return acc

    def bounding_box(self) -> Optional[Rect]:
        """`NodeRef::bounding_box`: the raw bounds mapped through `transform()`, or None when the
        node has no bounds or the result is not finite."""
        var raw = self.raw_bounds()
        if not raw:
            return None
        var r = self.transform().transform_rect_bbox(raw.value())
        if not r.is_finite():
            return None
        return Optional[Rect](r)

    def relative_transform(self, stop_at: NodeRef) -> Affine:
        """`NodeRef::relative_transform`: like `transform()` but stops below `stop_at`."""
        var acc = self.direct_transform()
        var cur = self
        while True:
            var po = cur.parent_ref()
            if not po:
                break
            var parent = po.value()
            if parent.id().value == stop_at.id().value:
                break
            acc = parent.direct_transform() * acc
            cur = parent
        return acc

    def bounding_box_in_coordinate_space(self, other: NodeRef) -> Optional[Rect]:
        """`NodeRef::bounding_box_in_coordinate_space`."""
        var raw = self.raw_bounds()
        if not raw:
            return None
        var r = self.relative_transform(other).transform_rect_bbox(raw.value())
        if not r.is_finite():
            return None
        return Optional[Rect](r)

    def is_multiline(self) -> Bool:
        return self.role() == Role.MultilineTextInput or node_is_multiline(self._node())

    def language(self) -> Optional[String]:
        """`NodeRef::language` (upstream text/node.rs): the BCP 47 tag inherited from the nearest
        ancestor that sets one. An explicit empty tag stops inheritance and resolves to None."""
        var cur = Optional[NodeRef](self)
        while cur:
            var n = cur.value()
            var lang = node_language(n._node())
            if lang:
                if lang.value().byte_length() == 0:
                    return None
                return lang
            cur = n.parent_ref()
        return None

    def live(self) -> Live:
        """`NodeRef::live`: the live-region setting inherited from ancestors, `Live.Off` if none."""
        var cur = Optional[NodeRef](self)
        while cur:
            var n = cur.value()
            var lv = node_live(n._node())
            if lv:
                return lv.value()
            cur = n.parent_ref()
        return Live.Off


def _ptr(mut tree: A11yTree) -> Pointer[A11yTree, MutUntrackedOrigin]:
    return Pointer(to=tree).unsafe_origin_cast[MutUntrackedOrigin]()


def node_by_id(mut tree: A11yTree, id: NodeId) -> Optional[NodeRef]:
    """`A11yTree::node_by_id`: the ref to `id`, or None if the node is not live."""
    var entry = tree.entry(id)
    if not entry:
        return None
    return NodeRef(_ptr(tree), id, entry.value().parent())


def root(mut tree: A11yTree) raises -> NodeRef:
    """`A11yTree::root`. Raises if the root node is not live (Rust `expect`)."""
    var rid = tree.root_id
    var r = node_by_id(tree, rid)
    if not r:
        raise Error("root node must exist in A11yTree")
    return r.value()


def focus(mut tree: A11yTree) -> Optional[NodeRef]:
    """`A11yTree::focus`: the resolved focus, or None when the host is not focused."""
    var fid = tree.resolved_focus_id()
    if not fid:
        return None
    return node_by_id(tree, fid.value())


def focus_in_tree(mut tree: A11yTree) raises -> NodeRef:
    """`A11yTree::focus_in_tree`: the resolved focus ignoring host focus, falling back to the root."""
    var fid = tree.resolved_focus_id_ignoring_host()
    if fid:
        var r = node_by_id(tree, fid.value())
        if r:
            return r.value()
    return root(tree)
