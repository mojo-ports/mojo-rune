# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/partial.rs (scope and remap)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Partial-commit scope and remap helpers over `LayoutStore`.

Only the pure parts of upstream `partial.rs` are here: reading the scoped slot list and rewriting it through a
compaction remap table. The begin, finish and abort methods are on `LayoutStore` (store/mod.mojo). The undo
journal, unwinding and the cache and GPU paths are not ported.
"""
comptime _NO_SLOT: UInt32 = 0xFFFFFFFF


def partial_scope_slots(scope: List[UInt32]) -> List[UInt32]:
    """Copy of the slots scoped into the active partial commit (upstream `partial_scope_slots`)."""
    return scope.copy()


def remap_partial_scope(scope: List[UInt32], table: List[UInt32]) -> List[UInt32]:
    """Rewrites each scoped slot through `table` (old slot to new slot). Slots outside the table, or mapped to
    `NO_SLOT`, are dropped, as compaction removed them."""
    var out = List[UInt32]()
    for s in scope:
        var i = Int(s)
        if i < 0 or i >= len(table):
            continue
        var n = table[i]
        if n == _NO_SLOT:
            continue
        out.append(n)
    return out^
