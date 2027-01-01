# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`LayoutStore::compute_subtree_layout` (store/mod.rs `compute_subtree_layout_dyn`, line 712).

Lays out `subroot` as a root, first stepping the uniform grids inside its subtree and on its
ancestor chain to `Overflow`, then restores the subroot's own `x` / `y`. The hidden-cleared bits are the S15 `HIDDEN_CLEARED_BIT` (store/hidden_cleared.mojo): the ancestors and the
subroot itself drop the bit before the solve. The leaf closure is the store's installed `LeafLayout` /
`LeafMeasure`, as for `compute_layout`.
"""
from rune_layout.geom import ASz
from rune_layout.store import LayoutStore, SlotId
from rune_layout.solver import compute_layout
from rune_layout.store.hidden_cleared import clear_hidden_cleared, clear_hidden_cleared_ancestors


def compute_subtree_layout(mut store: LayoutStore, subroot: SlotId, available_space: ASz):
    clear_hidden_cleared_ancestors(store.meta, store.parents, subroot.id)
    store.overflow_uniform_grids_for_subtree(subroot.id)
    clear_hidden_cleared(store.meta, subroot.idx())
    var orig = store.boxes[subroot.idx()]
    compute_layout(store, subroot, available_space)
    store.boxes[subroot.idx()].x = orig.x
    store.boxes[subroot.idx()].y = orig.y
