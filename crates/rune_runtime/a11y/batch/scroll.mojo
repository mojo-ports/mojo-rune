# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-runtime/src/a11y/batch/scroll.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Scroll-only accessibility commit batch types and in-place transaction application.

Local stand-ins, because the rune_a11y crate exposes no `AkNode` or `TreeTx` this crate can use:
`AkNode` is `AkNode` below (children, bounds, transform, text selection and the set/list/row
attributes the scroll path copies), `ScrollTree` holds the nodes with their print and pass, and
its `upsert` / `set_print` / `remove_known` mirror `TreeTx` for the scroll path. The rect and
affine are the shared types of part 90.2 (`LocalRect`, `LocalAffine`). `AkId` is `UInt64`.

Differences from the Rust, all behaviour-preserving: `Option<&mut Vec>` out-delta becomes a
`List` plus a `collect` flag; the `SmallVec` scratch buffers and the `OutDeltaIndex` lazy
probe become plain `List` and `Dict` (first occurrence wins, as the Rust index does); the
`BridgeChangeHandler` and the canonical `transact` detach step are left to the caller, which
applies the batch to a `ScrollTree` directly. `A11yCommitBatch::ScrolledOnly` (part 90.15)
wraps `ScrollBatch` and is not defined here.
"""

from rune_runtime.shared_types_90_2 import LocalAffine, LocalRect


comptime AkId = UInt64
comptime SUB_BITS: UInt64 = 16  # Low bits of an id hold the sub-part index (`SUB`, runtime/semantic/hooks.rs).


def _sub_of(id: AkId) -> UInt64:
    """`split_id(id).1` from the Rust: 0 for an element id, nonzero for a sub-part."""
    return id & ((UInt64(1) << SUB_BITS) - 1)


struct LocalSel(Copyable, ImplicitlyCopyable, Movable):
    """Text selection stand-in: anchor and focus byte offsets."""

    var anchor: Int
    var focus: Int

    def __init__(out self, anchor: Int, focus: Int):
        self.anchor = anchor
        self.focus = focus


struct OptRect(Copyable, ImplicitlyCopyable, Movable):
    """`Option<Rect>`: `present` says whether `rect` is set."""

    var present: Bool
    var rect: LocalRect

    def __init__(out self, present: Bool, rect: LocalRect):
        self.present = present
        self.rect = rect


struct OptAffine(Copyable, ImplicitlyCopyable, Movable):
    """`Option<Affine>`: `present` says whether `affine` is set."""

    var present: Bool
    var affine: LocalAffine

    def __init__(out self, present: Bool, affine: LocalAffine):
        self.present = present
        self.affine = affine


struct AkNode(Copyable, Movable, Defaultable):
    """Accessibility node stand-in: the fields the scroll path reads and writes."""

    var children: List[AkId]
    var has_bounds: Bool
    var bounds: LocalRect
    var has_transform: Bool
    var transform: LocalAffine
    var has_sel: Bool
    var sel: LocalSel
    var size_of_set: Optional[Int]
    var position_in_set: Optional[Int]
    var list_style: Optional[Int]
    var row_count: Optional[Int]
    var row_index: Optional[Int]

    def __init__(out self):
        self.children = List[AkId]()
        self.has_bounds = False
        self.bounds = LocalRect(0.0, 0.0, 0.0, 0.0)
        self.has_transform = False
        self.transform = LocalAffine(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)
        self.has_sel = False
        self.sel = LocalSel(0, 0)
        self.size_of_set = None
        self.position_in_set = None
        self.list_style = None
        self.row_count = None
        self.row_index = None

    def set_bounds(mut self, rect: LocalRect):
        self.has_bounds = True
        self.bounds = rect

    def clear_bounds(mut self):
        self.has_bounds = False

    def set_transform(mut self, tf: LocalAffine):
        self.has_transform = True
        self.transform = tf


struct IdNode(Copyable, Movable):
    """An `(AkId, AkNode)` pair, as the Rust tuples are."""

    var id: AkId
    var node: AkNode

    def __init__(out self, id: AkId, var node: AkNode):
        self.id = id
        self.node = node^


struct Changes(Copyable, ImplicitlyCopyable, Movable, Defaultable):
    """Stand-in for `runtime::semantic::hooks::Changes`: structure and geometry flags."""

    var structure: Bool
    var moved: Bool

    def __init__(out self):
        self.structure = False
        self.moved = False


struct UpsertOutcome(Copyable, ImplicitlyCopyable, Movable, Defaultable):
    """What an upsert changed: child structure and bounds or transform."""

    var structure_changed: Bool
    var moved: Bool

    def __init__(out self):
        self.structure_changed = False
        self.moved = False


struct ScrollScroller(Copyable, Movable):
    """Scroll viewport entry extracted on the UI thread for the `ScrolledOnly` batch."""

    var id: AkId
    var node: AkNode
    var lbox: AkId
    var has_sticky_text: Bool
    var sticky_text: List[IdNode]
    var target_print: UInt64

    def __init__(
        out self,
        id: AkId,
        var node: AkNode,
        lbox: AkId,
        has_sticky_text: Bool,
        var sticky_text: List[IdNode],
        target_print: UInt64,
    ):
        self.id = id
        self.node = node^
        self.lbox = lbox
        self.has_sticky_text = has_sticky_text
        self.sticky_text = sticky_text^
        self.target_print = target_print


struct ScrollSticky(Copyable, Movable):
    """Sticky-subtree element entry extracted on the UI thread for the `ScrolledOnly` batch."""

    var id: AkId
    var node: AkNode
    var new_bounds: OptRect
    var new_tf: OptAffine
    var lbox: AkId
    var has_text: Bool
    var origin_changed: Bool
    var has_sticky_text: Bool
    var sticky_text: List[IdNode]
    var target_print: UInt64
    var sync_print: Bool

    def __init__(
        out self,
        id: AkId,
        var node: AkNode,
        new_bounds: OptRect,
        new_tf: OptAffine,
        lbox: AkId,
        has_text: Bool,
        origin_changed: Bool,
        has_sticky_text: Bool,
        var sticky_text: List[IdNode],
        target_print: UInt64,
        sync_print: Bool,
    ):
        self.id = id
        self.node = node^
        self.new_bounds = new_bounds
        self.new_tf = new_tf
        self.lbox = lbox
        self.has_text = has_text
        self.origin_changed = origin_changed
        self.has_sticky_text = has_sticky_text
        self.sticky_text = sticky_text^
        self.target_print = target_print
        self.sync_print = sync_print


struct ScrollLongField(Copyable, Movable):
    """Rebuilt long-field `lines_box_id` entry for the `ScrolledOnly` batch."""

    var box_id: AkId
    var box_print: UInt64
    var nodes: List[IdNode]

    def __init__(out self, box_id: AkId, box_print: UInt64, var nodes: List[IdNode]):
        self.box_id = box_id
        self.box_print = box_print
        self.nodes = nodes^


struct ScrollBatch(Copyable, Movable):
    """Self-contained scroll-only transaction, extracted without locking the canonical tree."""

    var focus: AkId
    var pass_no: UInt32
    var scrollers: List[ScrollScroller]
    var sticky: List[ScrollSticky]
    var long_fields: List[ScrollLongField]

    def __init__(
        out self,
        focus: AkId,
        pass_no: UInt32,
        var scrollers: List[ScrollScroller],
        var sticky: List[ScrollSticky],
        var long_fields: List[ScrollLongField],
    ):
        self.focus = focus
        self.pass_no = pass_no
        self.scrollers = scrollers^
        self.sticky = sticky^
        self.long_fields = long_fields^


struct TreeEntry(Copyable, Movable):
    """A stored node with its print and pass, as `rune_a11y`'s `NodeEntry` holds them."""

    var node: AkNode
    var print: UInt64
    var pass_no: UInt32

    def __init__(out self, var node: AkNode, print: UInt64, pass_no: UInt32):
        self.node = node^
        self.print = print
        self.pass_no = pass_no


struct ScrollTree(Movable, Defaultable):
    """Canonical tree stand-in: the id-keyed nodes a scroll batch is applied to."""

    var nodes: Dict[AkId, TreeEntry]

    def __init__(out self):
        self.nodes = Dict[AkId, TreeEntry]()

    def contains(self, id: AkId) -> Bool:
        return id in self.nodes

    def node_of(self, id: AkId) raises -> AkNode:
        """The stored node for `id`. Call `contains` first."""
        return self.nodes[id].node.copy()

    def pass_of(self, id: AkId) raises -> UInt32:
        """The stored pass for `id`. Call `contains` first."""
        return self.nodes[id].pass_no

    def set_print(mut self, id: AkId, print: UInt64) raises -> Bool:
        if id not in self.nodes:
            return False
        var entry = self.nodes[id].copy()
        entry.print = print
        self.nodes[id] = entry^
        return True

    def upsert(
        mut self, id: AkId, var node: AkNode, print: UInt64, pass_no: UInt32, skip_if_equal: Bool
    ) raises -> UpsertOutcome:
        """Inserts or replaces `id`. With `skip_if_equal`, an equal node only refreshes print and pass."""
        var out = UpsertOutcome()
        if id in self.nodes:
            var entry = self.nodes[id].copy()
            if skip_if_equal and node_eq(entry.node, node):
                entry.print = print
                entry.pass_no = pass_no
                self.nodes[id] = entry^
                return out
            var kids_changed = not _ids_eq(entry.node.children, node.children)
            var moved = not _bounds_eq(entry.node, node) or not _transform_eq(entry.node, node)
            out.moved = moved
            out.structure_changed = kids_changed
            self.nodes[id] = TreeEntry(node^, print, pass_no)
            return out
        self.nodes[id] = TreeEntry(node^, print, pass_no)
        out.structure_changed = True
        return out

    def remove_known(mut self, id: AkId) raises -> Bool:
        if id not in self.nodes:
            return False
        _ = self.nodes.pop(id)
        return True


def _ids_eq(a: List[AkId], b: List[AkId]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def _opt_int_eq(a: Optional[Int], b: Optional[Int]) -> Bool:
    if not Bool(a):
        return not Bool(b)
    if not Bool(b):
        return False
    return a.value() == b.value()


def _rect_eq(a: LocalRect, b: LocalRect) -> Bool:
    return a.x == b.x and a.y == b.y and a.w == b.w and a.h == b.h


def _affine_eq(a: LocalAffine, b: LocalAffine) -> Bool:
    return (
        a.a == b.a and a.b == b.b and a.c == b.c and a.d == b.d and a.e == b.e and a.f == b.f
    )


def _bounds_eq(a: AkNode, b: AkNode) -> Bool:
    """`a.bounds() == b.bounds()` on the `Option<Rect>` the node carries."""
    if a.has_bounds != b.has_bounds:
        return False
    return not a.has_bounds or _rect_eq(a.bounds, b.bounds)


def _transform_eq(a: AkNode, b: AkNode) -> Bool:
    if a.has_transform != b.has_transform:
        return False
    return not a.has_transform or _affine_eq(a.transform, b.transform)


def _opt_rect_matches(node: AkNode, want: OptRect) -> Bool:
    """`node.bounds() == want` for an `Option<Rect>`."""
    if node.has_bounds != want.present:
        return False
    return not want.present or _rect_eq(node.bounds, want.rect)


def _opt_affine_matches(node: AkNode, want: OptAffine) -> Bool:
    """`node.transform() == want` for an `Option<Affine>`."""
    if node.has_transform != want.present:
        return False
    return not want.present or _affine_eq(node.transform, want.affine)


def node_eq(a: AkNode, b: AkNode) -> Bool:
    """Structural equality of two nodes, as the Rust `PartialEq` on `AkNode`."""
    return (
        _ids_eq(a.children, b.children)
        and _bounds_eq(a, b)
        and _transform_eq(a, b)
        and a.has_sel == b.has_sel
        and (not a.has_sel or (a.sel.anchor == b.sel.anchor and a.sel.focus == b.sel.focus))
        and _opt_int_eq(a.size_of_set, b.size_of_set)
        and _opt_int_eq(a.position_in_set, b.position_in_set)
        and _opt_int_eq(a.list_style, b.list_style)
        and _opt_int_eq(a.row_count, b.row_count)
        and _opt_int_eq(a.row_index, b.row_index)
    )


def _apply_scroll_attrs(old: AkNode, mut built: AkNode):
    """Copies the set/list/row attributes and a missing text selection from `old` onto `built`."""
    if Bool(old.size_of_set):
        built.size_of_set = old.size_of_set
    if Bool(old.position_in_set):
        built.position_in_set = old.position_in_set
    if Bool(old.list_style):
        built.list_style = old.list_style
    if Bool(old.row_count):
        built.row_count = old.row_count
    if Bool(old.row_index):
        built.row_index = old.row_index
    if not built.has_sel and old.has_sel:
        built.has_sel = True
        built.sel = old.sel


def _push_out_delta(
    mut out: List[IdNode],
    mut index: Dict[AkId, Int],
    collect: Bool,
    id: AkId,
    node: AkNode,
) raises:
    """Records `(id, node)` into the out-delta; a repeated id overwrites its first slot."""
    if not collect:
        return
    if id in index:
        out[index[id]].node = node.copy()
        return
    index[id] = len(out)
    out.append(IdNode(id, node.copy()))


def _collect_removed_kids(old_kids: List[AkId], new_kids: List[AkId]) raises -> List[AkId]:
    """Old children absent from `new_kids`, in `old_kids` order with multiplicity."""
    var in_new = Dict[AkId, Bool]()
    for k in new_kids:
        in_new[k] = True
    var out = List[AkId]()
    for k in old_kids:
        if k not in in_new:
            out.append(k)
    return out^


struct _StickyTextUpdate(Copyable, Movable):
    var id: AkId
    var parent_template: AkNode
    var set_bounds: Bool
    var new_bounds: OptRect
    var lbox: AkId
    var target_print: UInt64
    var pass_no: UInt32
    var built: List[IdNode]

    def __init__(
        out self,
        id: AkId,
        var parent_template: AkNode,
        set_bounds: Bool,
        new_bounds: OptRect,
        lbox: AkId,
        target_print: UInt64,
        pass_no: UInt32,
        var built: List[IdNode],
    ):
        self.id = id
        self.parent_template = parent_template^
        self.set_bounds = set_bounds
        self.new_bounds = new_bounds
        self.lbox = lbox
        self.target_print = target_print
        self.pass_no = pass_no
        self.built = built^


def _apply_sticky_text(
    mut tree: ScrollTree,
    var update: _StickyTextUpdate,
    mut changes: Changes,
    mut out: List[IdNode],
    mut index: Dict[AkId, Int],
    collect: Bool,
) raises:
    var id = update.id
    if not tree.contains(id):
        return
    var old_pass = tree.pass_of(id)
    var old = tree.node_of(id)
    var lbox = update.lbox

    var elem_kids = List[AkId]()
    var stack = List[AkId]()
    for c in old.children:
        if _sub_of(c) == 0:
            elem_kids.append(c)
        elif c != lbox:
            stack.append(c)
    var remove_ids = List[AkId]()
    while len(stack) > 0:
        var k = stack.pop()
        remove_ids.append(k)
        if tree.contains(k):
            for c in tree.node_of(k).children:
                if _sub_of(c) != 0 and c != lbox:
                    stack.append(c)

    var built_ids = Dict[AkId, Bool]()
    for i in range(1, len(update.built)):
        built_ids[update.built[i].id] = True

    var new_kids = List[AkId]()
    if len(update.built) > 0:
        for c in update.built[0].node.children:
            new_kids.append(c)
    for c in elem_kids:
        new_kids.append(c)
    var new_sel_present = len(update.built) > 0 and update.built[0].node.has_sel
    var new_sel = update.built[0].node.sel if new_sel_present else LocalSel(0, 0)

    var bounds_changed = update.set_bounds and not _opt_rect_matches(old, update.new_bounds)
    var kids_changed = not _ids_eq(old.children, new_kids)
    var sel_changed = new_sel_present and not (old.has_sel and old.sel.anchor == new_sel.anchor and old.sel.focus == new_sel.focus)
    var parent_changed = bounds_changed or kids_changed or sel_changed
    if bounds_changed:
        changes.moved = True
    if kids_changed:
        changes.structure = True
    if parent_changed:
        var parent = update.parent_template.copy()
        if update.set_bounds:
            if update.new_bounds.present:
                parent.set_bounds(update.new_bounds.rect)
            else:
                parent.clear_bounds()
        _apply_scroll_attrs(old, parent)
        parent.children = new_kids.copy()
        if sel_changed:
            parent.has_sel = True
            parent.sel = new_sel
        _push_out_delta(out, index, collect, id, parent)
        var up = tree.upsert(id, parent^, update.target_print, old_pass, False)
        changes.structure = changes.structure or up.structure_changed
        changes.moved = changes.moved or up.moved
    else:
        _ = tree.set_print(id, update.target_print)

    for old_k in remove_ids:
        if old_k not in built_ids and tree.remove_known(old_k):
            changes.structure = True

    for i in range(1, len(update.built)):
        var sub_id = update.built[i].id
        var sub_node = update.built[i].node.copy()
        var will_emit = not tree.contains(sub_id) or not node_eq(tree.node_of(sub_id), sub_node)
        if will_emit:
            _push_out_delta(out, index, collect, sub_id, sub_node)
        var up = tree.upsert(sub_id, sub_node^, update.target_print, update.pass_no, True)
        if not will_emit:
            _ = tree.set_print(sub_id, update.target_print)
        changes.structure = changes.structure or up.structure_changed
        changes.moved = changes.moved or up.moved


def apply_scroll_batch(
    var batch: ScrollBatch,
    mut tree: ScrollTree,
    mut out_delta: List[IdNode],
    collect: Bool,
) raises -> Changes:
    """Applies a scroll-only batch to `tree` in place.

    `out_delta` receives the nodes that changed, in first-touch order, when `collect` is True.
    Ids the batch doesn't mention keep their state. Returns the structure/geometry flags.
    """
    var changes = Changes()
    var pass_no = batch.pass_no
    var index = Dict[AkId, Int]()

    for sc in batch.scrollers:
        if not tree.contains(sc.id):
            continue
        var template = sc.node.copy()
        var built = sc.node.copy()
        var old = tree.node_of(sc.id)
        var old_pass = tree.pass_of(sc.id)
        built.children = old.children.copy()
        _apply_scroll_attrs(old, built)
        var changed = not node_eq(old, built)
        if changed:
            changes.moved = True
            _push_out_delta(out_delta, index, collect, sc.id, built)
            var up = tree.upsert(sc.id, built^, sc.target_print, old_pass, False)
            changes.structure = changes.structure or up.structure_changed
            changes.moved = changes.moved or up.moved
        else:
            _ = tree.set_print(sc.id, sc.target_print)
        if sc.has_sticky_text:
            _apply_sticky_text(
                tree,
                _StickyTextUpdate(
                    sc.id,
                    template^,
                    False,
                    OptRect(False, LocalRect(0.0, 0.0, 0.0, 0.0)),
                    sc.lbox,
                    sc.target_print,
                    pass_no,
                    sc.sticky_text.copy(),
                ),
                changes,
                out_delta,
                index,
                collect,
            )

    for st in batch.sticky:
        if not tree.contains(st.id):
            continue
        var old = tree.node_of(st.id)
        var old_pass = tree.pass_of(st.id)
        var bounds_same = _opt_rect_matches(old, st.new_bounds) and _opt_affine_matches(old, st.new_tf)
        if not st.has_text:
            if not bounds_same:
                var built = st.node.copy()
                if st.new_bounds.present:
                    built.set_bounds(st.new_bounds.rect)
                else:
                    built.clear_bounds()
                var cur = tree.node_of(st.id)
                built.children = cur.children.copy()
                _apply_scroll_attrs(cur, built)
                _push_out_delta(out_delta, index, collect, st.id, built)
                var up = tree.upsert(st.id, built^, st.target_print, old_pass, False)
                changes.structure = changes.structure or up.structure_changed
                changes.moved = True
            elif st.sync_print:
                _ = tree.set_print(st.id, st.target_print)
        elif not bounds_same or st.origin_changed:
            if st.has_sticky_text:
                _apply_sticky_text(
                    tree,
                    _StickyTextUpdate(
                        st.id,
                        st.node.copy(),
                        True,
                        st.new_bounds,
                        st.lbox,
                        st.target_print,
                        pass_no,
                        st.sticky_text.copy(),
                    ),
                    changes,
                    out_delta,
                    index,
                    collect,
                )
            elif st.sync_print:
                _ = tree.set_print(st.id, st.target_print)
        elif st.sync_print:
            _ = tree.set_print(st.id, st.target_print)

    for lf in batch.long_fields:
        var new_kids = List[AkId]()
        if len(lf.nodes) > 0:
            new_kids = lf.nodes[0].node.children.copy()
        if tree.contains(lf.box_id):
            var remove_ids = _collect_removed_kids(tree.node_of(lf.box_id).children, new_kids)
            for rem_id in remove_ids:
                if tree.remove_known(rem_id):
                    changes.structure = True
        for pair in lf.nodes:
            var will_emit = not tree.contains(pair.id) or not node_eq(tree.node_of(pair.id), pair.node)
            if will_emit:
                _push_out_delta(out_delta, index, collect, pair.id, pair.node)
            var up = tree.upsert(pair.id, pair.node.copy(), lf.box_print, pass_no, True)
            if not will_emit:
                _ = tree.set_print(pair.id, lf.box_print)
            changes.structure = changes.structure or up.structure_changed
            changes.moved = changes.moved or up.moved

    return changes
