# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/query.rs (hidden-cleared helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Set and clear helpers for the S15 `HIDDEN_CLEARED_BIT` (bit 26 of `SlotMeta.len_and_flags`).

The bit is advisory: it marks a slot whose hidden subtree was already cleared, so later walks can skip it.
These helpers take the `meta` and `parents` arrays directly, so this module does not import `LayoutStore`
(store/mod.mojo imports this module). `hidden_cleared_count` is not ported.
"""
from rune_layout.store.slot import SlotMeta, HIDDEN_CLEARED_BIT

comptime _NO_PARENT: UInt32 = 0xFFFFFFFF


def set_hidden_cleared(mut meta: List[SlotMeta], i: Int):
    """Sets the hidden-cleared bit of slot `i`."""
    meta[i].len_and_flags |= HIDDEN_CLEARED_BIT


def clear_hidden_cleared(mut meta: List[SlotMeta], i: Int):
    """Clears the hidden-cleared bit of slot `i` (no-op when it is not set)."""
    meta[i].clear_hidden_cleared()


def clear_hidden_cleared_ancestors(mut meta: List[SlotMeta], parents: List[UInt32], start: UInt32):
    """Clears the hidden-cleared bit on each ancestor of `start` that has it set, walking `parents` up to a root.

    Upstream `clear_hidden_cleared_ancestors` (query.rs line 183) stops at `start`, at a missing parent, and
    at an out-of-range index; the walk is bounded by the slot count, so a cyclic parent link cannot loop.
    """
    var cur = Int(start)
    if cur < 0 or cur >= len(parents):
        return
    var cur_parent = parents[cur]
    for _ in range(len(parents)):
        if cur_parent == _NO_PARENT or cur_parent == start:
            break
        var ci = Int(cur_parent)
        if ci < 0 or ci >= len(meta) or ci >= len(parents):
            break
        if meta[ci].is_hidden_cleared():
            meta[ci].clear_hidden_cleared()
        cur_parent = parents[ci]
