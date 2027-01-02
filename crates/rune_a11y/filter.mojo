# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/filter.rs (the
# `FilterResult` enum, `common_filter_base`, `common_filter_without_parent_checks`,
# `is_clipped_by_scroll_parent`, `has_document_ancestor`, `common_filter` and
# `common_filter_with_root_exception`). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Filter outcome for exposing a node in a platform accessibility tree (part 84.3, A2).

Ported: `FilterResult`, the base and parent-free filters, the scroll-parent clip test, the
document-ancestor test, `common_filter` and `common_filter_with_root_exception`.

Deviations from filter.rs:
- The filter is a function argument (`def(NodeRef) thin -> FilterResult`), not `&impl Fn`.
- The filtered parent and the first filtered sibling are found here by a plain walk over
  `NodeRef` queries. Rust uses `tree/iter.rs`. That module imports `FilterResult` from this file,
  so importing it back would be a cycle.
- The first-sibling test needs only the first item of the Rust sibling iterator, so only that item
  is computed.
- Not ported: `visible_clip_rect` (its only callers are the Windows UIA and Linux AT-SPI adapters,
  which are not in this crate yet) and the Windows-only bare-group rule.
"""
from std.collections import Optional

from rune_a11y.geometry import Point, Rect
from rune_a11y.roles import Role
from rune_a11y.tree.node_ref import NodeRef


enum FilterResult(Copyable, ImplicitlyCopyable, Equatable):
    case Include
    case ExcludeNode
    case ExcludeSubtree


comptime MAX_ANCESTOR_DEPTH = 4096


def _common_filter_base(node: NodeRef) -> Optional[FilterResult]:
    if node.is_focused():
        return Optional[FilterResult](FilterResult.Include)
    if node.is_hidden():
        return Optional[FilterResult](FilterResult.ExcludeSubtree)
    if node.is_graft():
        return Optional[FilterResult](FilterResult.ExcludeNode)
    var role = node.role()
    if role == Role.GenericContainer or role == Role.TextRun:
        return Optional[FilterResult](FilterResult.ExcludeNode)
    return None


def common_filter_without_parent_checks(node: NodeRef) -> FilterResult:
    var base = _common_filter_base(node)
    if base:
        return base.value()
    return FilterResult.Include


def _filtered_parent(node: NodeRef, filter: def(NodeRef) thin -> FilterResult) -> Optional[NodeRef]:
    """`NodeRef::filtered_parent`: the nearest ancestor that is included. An excluded node is
    skipped, and an excluded subtree stops the walk."""
    var cur = node.parent_ref()
    while cur:
        var p = cur.value()
        var r = filter(p)
        if r == FilterResult.Include:
            return Optional[NodeRef](p)
        if r == FilterResult.ExcludeSubtree:
            return None
        cur = p.parent_ref()
    return None


def _first_in_subtree(
    node: NodeRef, forward: Bool, filter: def(NodeRef) thin -> FilterResult
) -> Optional[NodeRef]:
    """First included node in the subtree of `node` (excluding `node`), in the given direction."""
    var kids = node.children()
    var n = len(kids)
    for k in range(n):
        var c = kids[k] if forward else kids[n - 1 - k]
        var r = filter(c)
        if r == FilterResult.Include:
            return Optional[NodeRef](c)
        if r == FilterResult.ExcludeNode:
            var found = _first_in_subtree(c, forward, filter)
            if found:
                return found
    return None


def _first_filtered_sibling(
    node: NodeRef, forward: Bool, filter: def(NodeRef) thin -> FilterResult
) -> Optional[NodeRef]:
    """The first included sibling of `node` after it (`forward`) or before it. Excluded nodes
    descend into their children, excluded subtrees are skipped."""
    var pa = node.parent_and_index()
    if not pa:
        return None
    var parent = pa.value()[0]
    var kids = parent.children()
    var n = len(kids)
    var pos = -1
    for i in range(n):
        if kids[i].id().value == node.id().value:
            pos = i
            break
    if pos < 0:
        return None
    var k = pos + 1 if forward else pos - 1
    while (k < n) if forward else (k >= 0):
        var c = kids[k]
        var r = filter(c)
        if r == FilterResult.Include:
            return Optional[NodeRef](c)
        if r == FilterResult.ExcludeNode:
            var found = _first_in_subtree(c, forward, filter)
            if found:
                return found
        k = k + 1 if forward else k - 1
    return None


def _is_first_sibling_in_parent_bbox(first: Optional[NodeRef], parent_bbox: Rect) -> Bool:
    if not first:
        return False
    var bbox = first.value().bounding_box()
    if not bbox:
        return False
    return not bbox.value().intersect(parent_bbox).is_empty()


def is_clipped_by_scroll_parent(
    node: NodeRef, base_filter: def(NodeRef) thin -> FilterResult
) -> Bool:
    """True when `node` is clipped by its filtered parent, which clips children, and neither
    the next nor the previous filtered sibling overlaps the parent's box."""
    var parent = _filtered_parent(node, base_filter)
    if not parent:
        return False
    var p = parent.value()
    if not p.clips_children():
        return False
    var bbox = node.bounding_box()
    if not bbox:
        return False
    var parent_bbox_opt = p.bounding_box()
    if not parent_bbox_opt:
        return False
    var parent_bbox = parent_bbox_opt.value()
    if not bbox.value().intersect(parent_bbox).is_empty():
        return False
    var first_after = _first_filtered_sibling(node, True, base_filter)
    var first_before = _first_filtered_sibling(node, False, base_filter)
    if _is_first_sibling_in_parent_bbox(first_after, parent_bbox):
        return False
    if _is_first_sibling_in_parent_bbox(first_before, parent_bbox):
        return False
    return True


def _has_document_ancestor(node: NodeRef, clip_parent: NodeRef) -> Bool:
    """True when `node` lies inside a Document or Feed subtree, or is clipped directly by a
    RootWebArea. A Terminal node, or a Terminal ancestor, gives False. Capped against cycles."""
    if node.role() == Role.Terminal:
        return False
    if clip_parent.role() == Role.RootWebArea:
        return True
    var cur = node.parent_ref()
    for _ in range(MAX_ANCESTOR_DEPTH):
        if not cur:
            return False
        var a = cur.value()
        var ar = a.role()
        if ar == Role.Terminal or ar == Role.RootWebArea:
            return False
        if ar == Role.Document or ar == Role.Feed:
            return True
        cur = a.parent_ref()
    return False


def common_filter(node: NodeRef) -> FilterResult:
    """The standard filter: hidden subtrees, GenericContainer and TextRun wrappers, and clipped
    items beyond the one-item scroll buffer are excluded. Clipped items under a clipping
    RootWebArea, or inside Document / Feed subtrees, stay included."""
    var base = _common_filter_base(node)
    if base:
        return base.value()

    var parent = _filtered_parent(node, common_filter_without_parent_checks)
    if parent:
        var p = parent.value()
        if common_filter(p) == FilterResult.ExcludeSubtree:
            return FilterResult.ExcludeSubtree
        if is_clipped_by_scroll_parent(node, common_filter_without_parent_checks) and not (
            _has_document_ancestor(node, p)
        ):
            return FilterResult.ExcludeSubtree

    return FilterResult.Include


def common_filter_with_root_exception(node: NodeRef) -> FilterResult:
    """Same as `common_filter`, always keeping the tree root included."""
    if node.is_root():
        return FilterResult.Include
    return common_filter(node)


def hit_test(
    node: NodeRef, point: Point, filter: def(NodeRef) thin -> FilterResult
) -> Optional[Tuple[NodeRef, Point]]:
    """`NodeRef::hit_test` (upstream tree/node_ref.rs). It lives here because node_ref.mojo cannot
    import `FilterResult` (this file imports node_ref.mojo). Iterative, so cycles terminate: a child
    is visited only through its canonical parent edge."""
    if not point.is_finite():
        return None
    # Entries are (is_test, node, point). The stack pops the last pushed first.
    var stack = List[Tuple[Bool, NodeRef, Point]]()
    stack.append((False, node, point))
    while len(stack) > 0:
        var frame = stack.pop()
        var cur = frame[1]
        var pt = frame[2]
        if frame[0]:
            var rb = cur.raw_bounds()
            if rb and rb.value().contains(pt):
                return Optional[Tuple[NodeRef, Point]]((cur, pt))
            continue
        var res = filter(cur)
        if res == FilterResult.ExcludeSubtree:
            continue
        if cur.clips_children():
            var rb2 = cur.raw_bounds()
            if rb2 and not rb2.value().contains(pt):
                continue
        if res == FilterResult.Include:
            stack.append((True, cur, pt))
        var kids = cur.children()
        for i in range(len(kids)):
            var child = kids[i]
            var cpt = child.direct_transform().inverse() * pt
            if cpt.is_finite():
                stack.append((False, child, cpt))
    return None


def node_at_point(
    node: NodeRef, point: Point, filter: def(NodeRef) thin -> FilterResult
) -> Optional[NodeRef]:
    """`NodeRef::node_at_point`."""
    var hit = hit_test(node, point, filter)
    if hit:
        return Optional[NodeRef](hit.value()[0])
    return None
