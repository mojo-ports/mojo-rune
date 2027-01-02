# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/tree/tx/patch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""In-place geometry patching (`TreeTx::patch_geometry`) and the `partition_text_runs_first` helper
(part 84.10).

The `TxScratch` record helpers (`record_old_override`, `record_updated`, `record_removed`) are
methods of `TxBuf` in tree/tx/mod.mojo (part 84.9).

Deviations:
- `TreeTx.patch_geometry` is the free function `patch_geometry(tx, ...)` (a Mojo struct cannot gain
  methods from another module). It returns `Optional[Bool]`.
- `partition_text_runs_first` takes the `is_text_run` predicate as a `List[Bool]` table indexed by
  `NodeId.value` (Mojo 1.3 closures cannot capture here) and returns the number of probes. The
  `non_text_runs` scratch is a parameter. The zero-allocation claim (`capacity() == 0`) is a Rust
  allocation property and is not checked.
- `entry.node.clone()` inside the `record_old_override` closure is a copy made before the mutation.
"""
from std.collections import Optional

from rune_a11y.geometry import Affine, Rect
from rune_a11y.model.mod import NodeId
from rune_a11y.model.props import (
    bounds as node_bounds,
    clear_bounds,
    clear_transform,
    role as node_role,
    set_bounds,
    set_transform,
    transform as node_transform,
)
from rune_a11y.roles import Role
from rune_a11y.tree.store import ChangeFlags, NodeStats
from rune_a11y.tree.tx.mod import TreeTx, _affine_eq, _rect_eq


def partition_text_runs_first(
    mut updated: List[Tuple[NodeId, ChangeFlags]],
    mut non_text_runs: List[Tuple[NodeId, ChangeFlags]],
    is_text_run: List[Bool],
) -> Int:
    """Stably partitions `updated` so every TextRun precedes all non-TextRun entries, keeping the
    relative order in both groups. Returns the number of predicate probes (one per entry)."""
    var length = len(updated)
    var probes = 0
    var write = 0
    while write < length:
        probes += 1
        if not is_text_run[Int(updated[write][0].value)]:
            break
        write += 1
    if write == length:
        return probes
    var read = write + 1
    while read < length:
        probes += 1
        if is_text_run[Int(updated[read][0].value)]:
            break
        read += 1
    if read == length:
        return probes
    non_text_runs.clear()
    for k in range(write, read):
        non_text_runs.append(updated[k])
    updated[write] = updated[read]
    write += 1
    for pos in range(read + 1, length):
        var item = updated[pos]
        probes += 1
        if is_text_run[Int(item[0].value)]:
            updated[write] = item
            write += 1
        else:
            non_text_runs.append(item)
    for k in range(len(non_text_runs)):
        updated[write + k] = non_text_runs[k]
    non_text_runs.clear()
    return probes


def patch_geometry(
    mut tx: TreeTx,
    id: NodeId,
    bounds: Optional[Rect],
    transform: Optional[Affine],
    print: UInt64,
    pass_no: UInt32,
) -> Optional[Bool]:
    """Updates an existing node's `bounds`, `transform`, `print` and `pass` in place.

    Returns `None` when `id` is absent. Otherwise `Some(moved)`, where `moved` is True when `bounds`
    or `transform` changed. A move keeps the earliest pre-transaction entry in `old_overrides` and
    records `BOUNDS_OR_TRANSFORM` (plus `ROLE_OR_FLAGS` when `HAS_BOUNDS` toggles). `stats` is
    updated around the mutation and an empty `NodeMore` is pruned when the old or new transform is
    `Some`, or the node holds an already-empty `NodeMore`."""
    if id.value not in tx.tree[].nodes:
        return None
    var entry = tx.tree[].nodes.get(id.value).value().copy()
    var prev_print = entry.print
    var prev_pass = entry.pass_no
    entry.print = print
    entry.pass_no = pass_no
    var old_bounds = node_bounds(entry.node)
    var old_transform = node_transform(entry.node)
    var had_transform = Bool(old_transform)
    var moved = not _rect_eq(old_bounds, bounds) or not _affine_eq(old_transform, transform)
    if not moved:
        tx.tree[].nodes[id.value] = entry^
        return Optional[Bool](False)
    var prev_parent = entry.parent()
    var was_in_old = tx.buf[].record_old_override(id, prev_print, prev_pass, prev_parent, entry.node)
    if bounds:
        set_bounds(entry.node, bounds.value())
    else:
        clear_bounds(entry.node)
    if had_transform or Bool(transform) or entry.node.has_empty_more():
        tx.tree[].stats.sub(NodeStats.of(entry.node))
        if transform:
            set_transform(entry.node, transform.value())
        else:
            clear_transform(entry.node)
            entry.node.prune_empty_more()
        tx.tree[].stats.add(NodeStats.of(entry.node))
    var flags = ChangeFlags(ChangeFlags.BOUNDS_OR_TRANSFORM)
    if Bool(old_bounds) != Bool(bounds):
        flags = flags.union(ChangeFlags(ChangeFlags.ROLE_OR_FLAGS))
    if was_in_old:
        tx.buf[].record_updated(id, flags, node_role(entry.node) == Role.TextRun)
    tx.tree[].nodes[id.value] = entry^
    return Optional[Bool](True)
