# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/tree/tx.rs (lines 1-616,
# the transaction engine: `TreeTx`, `UpsertOutcome`, `DetachMode`, `transact`, relink, prune, focus
# change, `diff_node`) and the `TxScratch` record helpers of tree/tx/patch.rs (`record_old_override`,
# `record_updated`, `record_removed`, `partition_text_runs_first`).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""In-place transaction engine for the accessibility tree (part 84.9, P13).

Deviations from the Rust form (listed so the golden can be read against them):
- No callbacks. Rust passes `&mut dyn BridgeChangeHandler` and `NodeRef`s over the old and new
  views. A Mojo `NodeRef` only reads the live tree, so `transact` returns a `TxResult` instead: the
  added, removed and updated ids with their flags (in dispatch order), and the focus change. The
  caller delivers these to a handler. The old node is not carried in the result.
- The transaction scratch (`TxBuf`) is a local value of `transact`, not a field of `A11yTree`. The
  `TxScratch` in tree/store.mojo holds only the data part and is not used here.
- Rust `catch_unwind` and the rollback guard are not ported. Mojo has no unwinding, so a body that
  fails cannot roll back. Rust's `TxRollbackGuard` is the unwinding case.
- Capacity and allocation tracking (`heap_bytes`, `shrink_if_oversized`, `StructuralRev`) are not
  ported (layout rule).
- `retain_pass` returns its removed ids. Rust's order comes from a hash map and is not reproduced.
  Callers must not depend on the order.
- `patch_geometry` (tree/tx/patch.rs) belongs to part 84.10 (P68).
- The `unlink_stale_children` lookup uses a linear child search in place of Rust's `cur_child_pos`
  map for large child lists. Both return the first matching index.
"""
from std.collections import Dict, Optional

from rune_a11y.geometry import Affine, Rect
from rune_a11y.model.mod import Node, NodeId, UpdateKind
from rune_a11y.model.props import (
    active_descendant,
    aria_current,
    author_id,
    auto_complete,
    bounds,
    children,
    class_name,
    column_count,
    column_index,
    column_span,
    controls,
    custom_actions,
    description,
    has_popup,
    invalid,
    is_expanded,
    is_selected,
    keyboard_shortcut,
    labelled_by,
    language,
    level,
    list_style,
    live,
    max_numeric_value,
    min_numeric_value,
    numeric_value,
    numeric_value_step,
    orientation,
    owns,
    placeholder,
    position_in_set,
    role_description,
    row_count,
    row_index,
    row_span,
    role,
    scroll_x,
    scroll_x_max,
    scroll_x_min,
    scroll_y,
    scroll_y_max,
    scroll_y_min,
    size_of_set,
    sort_direction,
    text_direction,
    text_selection,
    toggled,
    transform,
    tree_id,
    url,
    value,
    label,
)
from rune_a11y.roles import Role
from rune_a11y.tree.store import A11yTree, ChangeFlags, NodeEntry, NodeStats


trait TreeTxBody:
    """Transaction body. `run` mutates the tree through the `TreeTx` handle."""

    def run(mut self, mut tx: TreeTx) raises:
        ...


struct DetachMode(Copyable, ImplicitlyCopyable, Movable, Equatable):
    """How detached child subtrees are pruned during `transact`.

    `AUTO` diffs the children of updated parents and sweeps removed subtrees. `EXPLICIT` leaves
    removal to `TreeTx.remove_known`.
    """

    comptime AUTO: Int = 0
    comptime EXPLICIT: Int = 1

    var mode: Int

    def __init__(out self, mode: Int):
        self.mode = mode

    def __eq__(self, other: DetachMode) -> Bool:
        return self.mode == other.mode

    def __ne__(self, other: DetachMode) -> Bool:
        return self.mode != other.mode


struct UpsertOutcome(Copyable, ImplicitlyCopyable, Movable, Defaultable):
    """Structural and movement flags reported by `TreeTx.upsert`."""

    var inserted: Bool
    var changed: Bool
    var structure_changed: Bool
    var moved: Bool

    def __init__(out self):
        self.inserted = False
        self.changed = False
        self.structure_changed = False
        self.moved = False


struct TxChange(Copyable, ImplicitlyCopyable, Movable):
    """One delivered change. `kind` is 0 for added, 1 for updated and 2 for removed."""

    comptime ADDED: Int = 0
    comptime UPDATED: Int = 1
    comptime REMOVED: Int = 2

    var kind: Int
    var id: NodeId
    var flags: ChangeFlags

    def __init__(out self, kind: Int, id: NodeId, flags: ChangeFlags):
        self.kind = kind
        self.id = id
        self.flags = flags


struct TxResult(Copyable, Movable):
    """What `transact` delivers: the changes in dispatch order, then the focus change."""

    var changes: List[TxChange]
    var focus_moved: Bool
    var focus_old: Optional[NodeId]
    var focus_new: Optional[NodeId]

    def __init__(out self):
        self.changes = List[TxChange]()
        self.focus_moved = False
        self.focus_old = None
        self.focus_new = None


struct TxBuf(Copyable, Movable, Defaultable):
    """Per-transaction scratch and the pre-transaction overlay (Rust `TxScratch`)."""

    var old_overrides: Dict[UInt64, Optional[NodeEntry]]
    var old_parent_overrides: Dict[UInt64, Optional[Tuple[NodeId, Int]]]
    var added: List[NodeId]
    var removed: List[NodeId]
    var updated: List[Tuple[NodeId, ChangeFlags]]
    var updated_idx: Dict[UInt64, Int]
    var updated_has_text_run: Bool
    var relink_parents: List[NodeId]
    var old_children_to_prune: List[Tuple[NodeId, Int, Int]]
    var child_ids: List[NodeId]
    var detach_queue: List[NodeId]

    def __init__(out self):
        self.old_overrides = Dict[UInt64, Optional[NodeEntry]]()
        self.old_parent_overrides = Dict[UInt64, Optional[Tuple[NodeId, Int]]]()
        self.added = List[NodeId]()
        self.removed = List[NodeId]()
        self.updated = List[Tuple[NodeId, ChangeFlags]]()
        self.updated_idx = Dict[UInt64, Int]()
        self.updated_has_text_run = False
        self.relink_parents = List[NodeId]()
        self.old_children_to_prune = List[Tuple[NodeId, Int, Int]]()
        self.child_ids = List[NodeId]()
        self.detach_queue = List[NodeId]()

    def record_old_override(
        mut self, id: NodeId, print: UInt64, pass_no: UInt32, parent: Optional[Tuple[NodeId, Int]], prev: Node
    ) -> Bool:
        """Keeps the earliest pre-transaction snapshot of `id`. Returns whether `id` was live before."""
        if id.value not in self.old_overrides:
            var prev_entry = NodeEntry(prev.copy(), print, pass_no)
            prev_entry.set_parent(parent)
            self.old_overrides[id.value] = Optional[NodeEntry](prev_entry^)
        return _ov_some(self.old_overrides, id)

    def record_updated(mut self, id: NodeId, flags: ChangeFlags, is_text_run: Bool):
        """Unions `flags` into the entry for `id`, and latches `updated_has_text_run`."""
        if is_text_run:
            self.updated_has_text_run = True
        if id.value in self.updated_idx:
            var slot = _idx_get(self.updated_idx, id)
            var old = self.updated[slot]
            self.updated[slot] = (old[0], old[1].union(flags))
        else:
            self.updated_idx[id.value] = len(self.updated)
            self.updated.append((id, flags))

    def record_removed(mut self, id: NodeId, var rem_entry: NodeEntry):
        """Stashes the pre-transaction entry of a removed node, once, and queues its callback."""
        if id.value in self.old_overrides:
            if _ov_some(self.old_overrides, id):
                self.removed.append(id)
            return
        if id.value in self.old_parent_overrides:
            rem_entry.set_parent(_opo_get(self.old_parent_overrides, id))
        self.old_overrides[id.value] = Optional[NodeEntry](rem_entry^)
        self.removed.append(id)


struct TreeTx(Movable):
    """Active in-place mutation handle passed to a transaction body (Rust `TreeTx`)."""

    var tree: Pointer[A11yTree, MutUntrackedOrigin]
    var buf: Pointer[TxBuf, MutUntrackedOrigin]
    var kind: UpdateKind
    var detach_mode: DetachMode

    def __init__(
        out self,
        tree: Pointer[A11yTree, MutUntrackedOrigin],
        buf: Pointer[TxBuf, MutUntrackedOrigin],
        kind: UpdateKind,
        detach_mode: DetachMode,
    ):
        self.tree = tree
        self.buf = buf
        self.kind = kind
        self.detach_mode = detach_mode

    def contains_node(self, id: NodeId) -> Bool:
        return id.value in self.tree[].nodes

    def node_count(self) -> Int:
        return len(self.tree[].nodes)

    def entry(self, id: NodeId) -> Optional[NodeEntry]:
        if id.value not in self.tree[].nodes:
            return None
        return self.tree[].nodes.get(id.value).value().copy()

    def mark_pass(mut self, id: NodeId, pass_no: UInt32) -> Bool:
        """Sets `pass` on an unchanged live node. Returns False if `id` is absent."""
        if id.value not in self.tree[].nodes:
            return False
        var e = self.tree[].nodes.get(id.value).value().copy()
        e.pass_no = pass_no
        self.tree[].nodes[id.value] = e^
        return True

    def set_print(mut self, id: NodeId, print: UInt64) -> Bool:
        if id.value not in self.tree[].nodes:
            return False
        var e = self.tree[].nodes.get(id.value).value().copy()
        e.print = print
        self.tree[].nodes[id.value] = e^
        return True

    def set_print_and_pass(mut self, id: NodeId, print: UInt64, pass_no: UInt32) -> Bool:
        if id.value not in self.tree[].nodes:
            return False
        var e = self.tree[].nodes.get(id.value).value().copy()
        e.print = print
        e.pass_no = pass_no
        self.tree[].nodes[id.value] = e^
        return True

    def upsert(
        mut self, id: NodeId, var node: Node, print: UInt64, pass_no: UInt32, skip_if_equal: Bool
    ) -> UpsertOutcome:
        """Inserts or replaces `id`. With `skip_if_equal`, an equal node only refreshes print and pass."""
        var out = UpsertOutcome()
        if id.value in self.tree[].nodes:
            var entry = self.tree[].nodes.get(id.value).value().copy()
            if skip_if_equal and entry.node == node:
                entry.print = print
                entry.pass_no = pass_no
                self.tree[].nodes[id.value] = entry^
                return out
            self.tree[].stats.sub(NodeStats.of(entry.node))
            self.tree[].stats.add(NodeStats.of(node))
            var prev_node = entry.node.copy()
            var prev_print = entry.print
            var prev_pass = entry.pass_no
            var prev_parent = entry.parent()
            entry.node = node^
            entry.print = print
            entry.pass_no = pass_no

            var kids_changed = not _ids_eq(children(prev_node), children(entry.node))
            var moved = not _rect_eq(bounds(prev_node), bounds(entry.node)) or not _affine_eq(
                transform(prev_node), transform(entry.node)
            )
            if kids_changed:
                self.buf[].relink_parents.append(id)
                if self.detach_mode.mode == DetachMode.AUTO:
                    var start = len(self.buf[].child_ids)
                    for c in children(prev_node):
                        self.buf[].child_ids.append(c)
                    self.buf[].old_children_to_prune.append((id, start, len(self.buf[].child_ids) - start))
            var scrolled_only = self.kind == UpdateKind.ScrolledOnly
            var flags: ChangeFlags
            if (
                scrolled_only
                and not kids_changed
                and role(prev_node) == role(entry.node)
                and _flags_eq(prev_node, entry.node)
                and prev_node.actions == entry.node.actions
                and _label_eq(prev_node, entry.node)
                and _value_eq(prev_node, entry.node)
                and text_direction(prev_node) == text_direction(entry.node)
                and prev_node.text_run == entry.node.text_run
            ):
                flags = ChangeFlags(ChangeFlags.BOUNDS_OR_TRANSFORM | ChangeFlags.NUMERIC_OR_SCROLL)
            else:
                flags = diff_node(prev_node, entry.node)
            var is_text_run_now = role(entry.node) == Role.TextRun
            var was_in_old = self.buf[].record_old_override(id, prev_print, prev_pass, prev_parent, prev_node)
            if was_in_old and not flags.is_empty():
                self.buf[].record_updated(id, flags, is_text_run_now)
            out.changed = True
            out.structure_changed = kids_changed
            out.moved = moved
            self.tree[].nodes[id.value] = entry^
            return out
        var is_text_run = role(node) == Role.TextRun
        self.tree[].stats.add(NodeStats.of(node))
        self.tree[].nodes[id.value] = NodeEntry(node^, print, pass_no)
        if id.value not in self.buf[].old_overrides:
            self.buf[].old_overrides[id.value] = Optional[NodeEntry]()
        if _ov_some(self.buf[].old_overrides, id) and is_text_run:
            self.buf[].updated_has_text_run = True
        self.buf[].added.append(id)
        out.inserted = True
        out.changed = True
        out.structure_changed = True
        return out

    def remove_known(mut self, id: NodeId) raises -> Bool:
        """Removes an unmounted node in O(1), keeping its pre-transaction state for `removed`."""
        if id.value not in self.tree[].nodes:
            return False
        var rem = self.tree[].nodes.pop(id.value)
        self.tree[].stats.sub(NodeStats.of(rem.node))
        self.buf[].record_removed(id, rem^)
        return True

    def retain_pass(mut self, keep_pass: UInt32) raises -> List[NodeId]:
        """Removes every node whose `pass` differs from `keep_pass`. Returns the removed ids, sorted."""
        var doomed = List[NodeId]()
        for key in self.tree[].nodes.keys():
            if self.tree[].nodes[key].pass_no != keep_pass:
                doomed.append(NodeId(key))
        _sort_ids(doomed)
        var out = List[NodeId]()
        for id in doomed:
            if self.remove_known(id):
                out.append(id)
        return out^


def _ov_some(d: Dict[UInt64, Optional[NodeEntry]], id: NodeId) -> Bool:
    """Whether `d[id]` exists and holds a value (the overlay's `Some`)."""
    var g = d.get(id.value)
    if not g:
        return False
    return Bool(g.value())


def _ov_get(d: Dict[UInt64, Optional[NodeEntry]], id: NodeId) -> Optional[NodeEntry]:
    """The overlay value of `id`: None when absent or when the overlay holds `None`."""
    var g = d.get(id.value)
    if not g:
        return None
    return g.value().copy()


def _opo_get(d: Dict[UInt64, Optional[Tuple[NodeId, Int]]], id: NodeId) -> Optional[Tuple[NodeId, Int]]:
    """The parent override of `id`, or None when absent (Rust `copied().unwrap_or(None)`)."""
    var g = d.get(id.value)
    if not g:
        return None
    return g.value()


def _idx_get(d: Dict[UInt64, Int], id: NodeId) -> Int:
    return d.get(id.value).value()


def _rect_eq(a: Optional[Rect], b: Optional[Rect]) -> Bool:
    if a:
        if b:
            return a.value() == b.value()
        return False
    return not b


def _ids_eq(a: List[NodeId], b: List[NodeId]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i].value != b[i].value:
            return False
    return True


def _sort_ids(mut ids: List[NodeId]):
    """Insertion sort by raw id value. Used only where a deterministic order is needed."""
    for i in range(1, len(ids)):
        var j = i
        while j > 0 and ids[j - 1].value > ids[j].value:
            var tmp = ids[j]
            ids[j] = ids[j - 1]
            ids[j - 1] = tmp
            j -= 1


def _affine_eq(a: Optional[Affine], b: Optional[Affine]) -> Bool:
    if a:
        if b:
            var x = a.value()
            var y = b.value()
            return x.a == y.a and x.b == y.b and x.c == y.c and x.d == y.d and x.e == y.e and x.f == y.f
        return False
    return not b


def _flags_eq(a: Node, b: Node) -> Bool:
    return a.flags == b.flags


def _label_eq(a: Node, b: Node) -> Bool:
    return label(a) == label(b)


def _value_eq(a: Node, b: Node) -> Bool:
    return value(a) == value(b)


def diff_node(old: Node, new: Node) -> ChangeFlags:
    """Coarse change flags between two versions of a node (Rust `diff_node`)."""
    var f: UInt32 = 0
    if role(old) != role(new) or old.flags != new.flags or old.actions != new.actions:
        f |= ChangeFlags.ROLE_OR_FLAGS
    if not _ids_eq(children(old), children(new)):
        f |= ChangeFlags.CHILDREN
    if label(old) != label(new) or value(old) != value(new):
        f |= ChangeFlags.TEXT_OR_VALUE
    if not _rect_eq(bounds(old), bounds(new)):
        f |= ChangeFlags.BOUNDS_OR_TRANSFORM
    if is_expanded(old) != is_expanded(new) or is_selected(old) != is_selected(new):
        f |= ChangeFlags.SELECTION_OR_STATE
    if old.text_run != new.text_run:
        f |= ChangeFlags.TEXT_RUN
    if text_direction(old) != text_direction(new):
        f |= ChangeFlags.RELATIONS_OR_META
    if old.more == new.more:
        return ChangeFlags(f)
    if not _affine_eq(transform(old), transform(new)):
        f |= ChangeFlags.BOUNDS_OR_TRANSFORM
    if (
        scroll_x(old) != scroll_x(new)
        or scroll_x_min(old) != scroll_x_min(new)
        or scroll_x_max(old) != scroll_x_max(new)
        or scroll_y(old) != scroll_y(new)
        or scroll_y_min(old) != scroll_y_min(new)
        or scroll_y_max(old) != scroll_y_max(new)
        or numeric_value(old) != numeric_value(new)
        or min_numeric_value(old) != min_numeric_value(new)
        or max_numeric_value(old) != max_numeric_value(new)
        or numeric_value_step(old) != numeric_value_step(new)
    ):
        f |= ChangeFlags.NUMERIC_OR_SCROLL
    if (
        description(old) != description(new)
        or placeholder(old) != placeholder(new)
        or url(old) != url(new)
        or role_description(old) != role_description(new)
    ):
        f |= ChangeFlags.TEXT_OR_VALUE
    if (
        text_selection(old) != text_selection(new)
        or toggled(old) != toggled(new)
        or live(old) != live(new)
        or aria_current(old) != aria_current(new)
        or invalid(old) != invalid(new)
        or sort_direction(old) != sort_direction(new)
        or has_popup(old) != has_popup(new)
        or auto_complete(old) != auto_complete(new)
        or custom_actions(old) != custom_actions(new)
        or row_count(old) != row_count(new)
        or column_count(old) != column_count(new)
        or row_index(old) != row_index(new)
        or column_index(old) != column_index(new)
        or row_span(old) != row_span(new)
        or column_span(old) != column_span(new)
        or level(old) != level(new)
        or size_of_set(old) != size_of_set(new)
        or position_in_set(old) != position_in_set(new)
    ):
        f |= ChangeFlags.SELECTION_OR_STATE
    if (
        controls(old) != controls(new)
        or labelled_by(old) != labelled_by(new)
        or owns(old) != owns(new)
        or active_descendant(old) != active_descendant(new)
        or author_id(old) != author_id(new)
        or class_name(old) != class_name(new)
        or keyboard_shortcut(old) != keyboard_shortcut(new)
        or language(old) != language(new)
        or orientation(old) != orientation(new)
        or list_style(old) != list_style(new)
        or tree_id(old) != tree_id(new)
    ):
        f |= ChangeFlags.RELATIONS_OR_META
    return ChangeFlags(f)


def _view_entry(tree: A11yTree, buf: TxBuf, id: NodeId, old: Bool) -> Optional[NodeEntry]:
    """Node `id` as seen by the old view (`old`) or the live view. The old view overlays `buf`."""
    if old and id.value in buf.old_overrides:
        return _ov_get(buf.old_overrides, id)
    if id.value not in tree.nodes:
        return None
    var e = tree.nodes.get(id.value).value().copy()
    if old and id.value in buf.old_parent_overrides:
        e.set_parent(_opo_get(buf.old_parent_overrides, id))
    return e^


def _resolved_focus(tree: A11yTree, buf: TxBuf, focus: NodeId, host: Bool, old: Bool) -> Optional[NodeId]:
    """`TreeView::resolved_focus_id` over either view: follows active descendants, cycle-safe."""
    if not host:
        return None
    var cur = focus
    var e = _view_entry(tree, buf, cur, old)
    if not e:
        return None
    var cur_node = e.value().node.copy()
    var hops = 0
    while True:
        var desc = active_descendant(cur_node)
        if not desc:
            break
        var d = desc.value()
        if d.value == cur.value or hops >= 32:
            break
        var de = _view_entry(tree, buf, d, old)
        if not de:
            break
        cur = d
        cur_node = de.value().node.copy()
        hops += 1
    return cur


def _would_create_parent_cycle(tree: A11yTree, root_id: NodeId, parent_id: NodeId, child_id: NodeId) -> Bool:
    if child_id.value == root_id.value or child_id.value == parent_id.value:
        return True
    var cur = _parent_of_live(tree, parent_id)
    var steps = 0
    var limit = len(tree.nodes)
    while cur:
        var anc = cur.value()[0]
        if anc.value == child_id.value:
            return True
        steps += 1
        if steps > limit:
            return True
        cur = _parent_of_live(tree, anc)
    return False


def _parent_of_live(tree: A11yTree, id: NodeId) -> Optional[Tuple[NodeId, Int]]:
    if id.value not in tree.nodes:
        return None
    return tree.nodes.get(id.value).value().parent()


def _unlink_stale_children(mut tree: A11yTree, mut buf: TxBuf, count: Int):
    for pi in range(count):
        var parent_id = buf.relink_parents[pi]
        if parent_id.value not in buf.old_overrides:
            continue
        var prev_opt = _ov_get(buf.old_overrides, parent_id)
        if not prev_opt:
            continue
        var prev_children = children(prev_opt.value().node)
        for child_id in prev_children:
            if child_id.value not in tree.nodes:
                continue
            var old_parent_opt = tree.nodes.get(child_id.value).value().parent()
            if not old_parent_opt:
                continue
            var old_parent = old_parent_opt.value()
            if old_parent[0].value != parent_id.value:
                continue
            var new_parent = _index_in_parent(tree, parent_id, child_id)
            if not _parent_pair_eq(old_parent, new_parent):
                var ce = tree.nodes.get(child_id.value).value().copy()
                if child_id.value not in buf.old_overrides:
                    if child_id.value not in buf.old_parent_overrides:
                        buf.old_parent_overrides[child_id.value] = Optional[Tuple[NodeId, Int]](old_parent)
                ce.set_parent(new_parent)
                tree.nodes[child_id.value] = ce^


def _index_in_parent(tree: A11yTree, parent_id: NodeId, child_id: NodeId) -> Optional[Tuple[NodeId, Int]]:
    if parent_id.value not in tree.nodes:
        return None
    var kids = children(tree.nodes.get(parent_id.value).value().node)
    for i in range(len(kids)):
        if kids[i].value == child_id.value:
            return Optional[Tuple[NodeId, Int]]((parent_id, i))
    return None


def _parent_pair_eq(a: Optional[Tuple[NodeId, Int]], b: Optional[Tuple[NodeId, Int]]) -> Bool:
    if a:
        if b:
            return a.value()[0].value == b.value()[0].value and a.value()[1] == b.value()[1]
        return False
    return not b


def _relink_parent(mut tree: A11yTree, mut buf: TxBuf, root_id: NodeId, parent_id: NodeId):
    if parent_id.value not in tree.nodes:
        return
    var kids = children(tree.nodes.get(parent_id.value).value().node)
    if len(kids) == 0:
        return
    for idx in range(len(kids)):
        var child_id = kids[idx]
        if child_id.value not in tree.nodes:
            continue
        var old_parent = tree.nodes.get(child_id.value).value().parent()
        if old_parent:
            var cp = old_parent.value()
            if cp[0].value == parent_id.value:
                continue
            if cp[0].value in tree.nodes:
                var ck = children(tree.nodes.get(cp[0].value).value().node)
                if cp[1] < len(ck) and ck[cp[1]].value == child_id.value:
                    continue
        if _would_create_parent_cycle(tree, root_id, parent_id, child_id):
            continue
        var orig_parent: Optional[Tuple[NodeId, Int]] = None
        var was_in_old = True
        if child_id.value in buf.old_overrides:
            var ov = _ov_get(buf.old_overrides, child_id)
            if ov:
                orig_parent = ov.value().parent()
            else:
                was_in_old = False
        else:
            if child_id.value not in buf.old_parent_overrides:
                buf.old_parent_overrides[child_id.value] = old_parent
            orig_parent = _opo_get(buf.old_parent_overrides, child_id)
        var ce = tree.nodes.get(child_id.value).value().copy()
        ce.set_parent(Optional[Tuple[NodeId, Int]]((parent_id, idx)))
        var changed_parent = True
        if orig_parent:
            changed_parent = orig_parent.value()[0].value != parent_id.value
        var child_is_text_run = role(ce.node) == Role.TextRun
        tree.nodes[child_id.value] = ce^
        if was_in_old and changed_parent:
            buf.record_updated(child_id, ChangeFlags(ChangeFlags.RELATIONS_OR_META), child_is_text_run)


def _prune_detached(mut tree: A11yTree, mut buf: TxBuf, root_id: NodeId) raises:
    for prune in buf.old_children_to_prune:
        var parent_id = prune[0]
        var start = prune[1]
        var end = start + prune[2]
        for k in range(start, end):
            var old_child = buf.child_ids[k]
            if old_child.value == root_id.value:
                continue
            var op = _orig_parent_id(buf, old_child)
            if not op:
                continue
            if op.value().value != parent_id.value:
                continue
            if old_child.value in tree.nodes and not tree.nodes.get(old_child.value).value().parent():
                buf.detach_queue.append(old_child)
    var head = 0
    while head < len(buf.detach_queue):
        var rem_id = buf.detach_queue[head]
        head += 1
        if rem_id.value not in tree.nodes:
            continue
        var rem_entry = tree.nodes.pop(rem_id.value)
        tree.stats.sub(NodeStats.of(rem_entry.node))
        for child_id in children(rem_entry.node):
            if child_id.value in tree.nodes:
                var cp = tree.nodes.get(child_id.value).value().parent()
                if cp and cp.value()[0].value == rem_id.value:
                    buf.detach_queue.append(child_id)
        buf.record_removed(rem_id, rem_entry^)


def _orig_parent_id(buf: TxBuf, id: NodeId) -> Optional[NodeId]:
    """Parent of `id` before the transaction, from the overlays (Rust `orig_parent_id` with no `cur`)."""
    if id.value in buf.old_overrides:
        var ov = _ov_get(buf.old_overrides, id)
        if not ov:
            return None
        var p = ov.value().parent()
        if p:
            return p.value()[0]
        return None
    if id.value in buf.old_parent_overrides:
        var q = _opo_get(buf.old_parent_overrides, id)
        if q:
            return q.value()[0]
        return None
    return None


def _partition_text_runs_first(tree: A11yTree, mut buf: TxBuf):
    """Stably moves every `TextRun` entry of `updated` in front of the others (patch.rs)."""
    var updated = buf.updated.copy()
    var n = len(updated)
    var yes = List[Bool]()
    for i in range(n):
        yes.append(_is_text_run_live(tree, updated[i][0]))
    var front = List[Tuple[NodeId, ChangeFlags]]()
    var back = List[Tuple[NodeId, ChangeFlags]]()
    for i in range(n):
        if yes[i]:
            front.append(updated[i])
        else:
            back.append(updated[i])
    buf.updated = List[Tuple[NodeId, ChangeFlags]]()
    for item in front:
        buf.updated.append(item)
    for item in back:
        buf.updated.append(item)
    buf.updated_idx = Dict[UInt64, Int]()
    for i in range(len(buf.updated)):
        buf.updated_idx[buf.updated[i][0].value] = i


def _is_text_run_live(tree: A11yTree, id: NodeId) -> Bool:
    if id.value not in tree.nodes:
        return False
    return role(tree.nodes.get(id.value).value().node) == Role.TextRun


def transact[B: TreeTxBody](
    mut tree: A11yTree, kind: UpdateKind, detach_mode: DetachMode, focus: NodeId, mut body: B
) raises -> TxResult:
    """Runs `body` against an in-place transaction on `tree` and returns the delivered changes.

    Order of `changes`: added, removed, updated (TextRun entries first), then the focus change, as
    in Rust `transact_inner`. The focus change is reported only when the resolved focus differs.
    """
    var buf = TxBuf()
    var old_root = tree.root_id
    var old_focus_id = tree.focus_id
    var old_host = tree.is_host_focused

    var tp = Pointer(to=tree).unsafe_origin_cast[MutUntrackedOrigin]()
    var bp = Pointer(to=buf).unsafe_origin_cast[MutUntrackedOrigin]()
    var tx = TreeTx(tp, bp, kind, detach_mode)
    body.run(tx)

    var relink_count = len(buf.relink_parents)
    var added_count = len(buf.added)
    _unlink_stale_children(tree, buf, relink_count)
    for i in range(relink_count):
        var rp = buf.relink_parents[i]
        _relink_parent(tree, buf, old_root, rp)
    for i in range(added_count):
        var ad = buf.added[i]
        _relink_parent(tree, buf, old_root, ad)
    if detach_mode.mode == DetachMode.AUTO and len(buf.old_children_to_prune) > 0:
        _prune_detached(tree, buf, old_root)
    if buf.updated_has_text_run and len(buf.updated) > 1:
        _partition_text_runs_first(tree, buf)

    tree.focus_id = focus
    var result = TxResult()
    for id in buf.added:
        if id.value in tree.nodes:
            result.changes.append(TxChange(TxChange.ADDED, id, ChangeFlags()))
    for id in buf.removed:
        if _view_entry(tree, buf, id, True):
            result.changes.append(TxChange(TxChange.REMOVED, id, ChangeFlags()))
    for item in buf.updated:
        var id = item[0]
        if _view_entry(tree, buf, id, True) and _view_entry(tree, buf, id, False):
            result.changes.append(TxChange(TxChange.UPDATED, id, item[1]))

    var old_fid = _resolved_focus(tree, buf, old_focus_id, old_host, True)
    var new_fid = _resolved_focus(tree, buf, focus, tree.is_host_focused, False)
    if old_fid.__bool__() != new_fid.__bool__() or (old_fid and new_fid and old_fid.value().value != new_fid.value().value):
        result.focus_moved = True
        result.focus_old = old_fid
        result.focus_new = new_fid
        for cand in [old_fid, new_fid]:
            if not cand:
                continue
            var cid = cand.value()
            if _already_emitted(tree, buf, cid):
                continue
            if _view_entry(tree, buf, cid, True) and _view_entry(tree, buf, cid, False):
                result.changes.append(TxChange(TxChange.UPDATED, cid, ChangeFlags(ChangeFlags.SELECTION_OR_STATE)))
    return result^


def transact_guarded[B: TreeTxBody](
    mut tree: A11yTree, kind: UpdateKind, detach_mode: DetachMode, focus: NodeId, mut body: B
) raises -> TxResult:
    """`transact` with the Rust drop-guard rollback: if `body` raises (the port of a panic), the
    tree is restored to its state before the call, scratch included, and the error is re-raised.

    Costs one copy of the tree per call, so it is opt-in; `transact` keeps the plain path.
    """
    var saved = tree.copy()
    try:
        return transact(tree, kind, detach_mode, focus, body)
    except e:
        tree = saved^
        raise e^


def _already_emitted(tree: A11yTree, buf: TxBuf, id: NodeId) -> Bool:
    if id.value in buf.updated_idx:
        return True
    if id.value in buf.old_overrides and not _ov_some(buf.old_overrides, id):
        return True
    return id.value not in tree.nodes
