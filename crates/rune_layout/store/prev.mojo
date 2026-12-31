# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/prev.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pre-commit box-written log entries and their lookup (subset of upstream `store/prev.rs`).

Ported: the `(slot, BoxLayout)` log entry, the direct-indexed `PrevBoxIndex` and the lookup that
`LayoutStore.prev_box_layout` and `PrevBoxesCursor` share. The `LayoutStore` methods
(`mark_box_written`, `clear_box_written`, `restore_prev_boxes`, `prev_box_layout`, `retired_box`)
live in `store/mod.mojo`, because Mojo has no split `impl` blocks.
Deviation: upstream fills the index lazily once the log is longer than 16 entries (a `RefCell`
behind `&self`); here the index is written on every push, which needs no interior mutability and
gives the same answers (each slot is logged at most once between two `clear_box_written` calls,
and a stale index entry is rejected by the back-key check, as upstream does).
"""
from rune_layout.types import BoxLayout

comptime PREV_BOX_LINEAR_MAX = 16
"""Upstream threshold for a linear scan of `prev_boxes`; kept for the lookup order."""


@fieldwise_init
struct PrevBox(Copyable, ImplicitlyCopyable):
    """One `prev_boxes` entry: the slot and its box before the first write since `clear_box_written`."""

    var slot: UInt32
    var box: BoxLayout


struct PrevBoxIndex(Copyable):
    """`SlotId.0 -> position in prev_boxes`; entries are never cleared, readers check the back-key."""

    var slots: List[UInt32]

    def __init__(out self):
        self.slots = List[UInt32]()

    def record(mut self, slot: UInt32, pos: Int):
        var s = Int(slot)
        while len(self.slots) <= s:
            self.slots.append(0)
        self.slots[s] = UInt32(pos)

    def release(mut self):
        self.slots = List[UInt32]()


def lookup_prev(prev: List[PrevBox], index: PrevBoxIndex, target: UInt32) -> BoxLayout:
    """`lookup_prev_linear` / `lookup_prev_indexed`: the saved box of `target`, or `BoxLayout::ZERO`."""
    var n = len(prev)
    if n == 0:
        return BoxLayout.zero()
    if n <= PREV_BOX_LINEAR_MAX:
        for i in range(n):
            if prev[i].slot == target:
                return prev[i].box
        return BoxLayout.zero()
    var t = Int(target)
    if t >= len(index.slots):
        return BoxLayout.zero()
    var pos = Int(index.slots[t])
    if pos < n and prev[pos].slot == target:
        return prev[pos].box
    return BoxLayout.zero()
