# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/grid.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Uniform-grid incremental path (upstream grid.rs `uniform_grid_incremental_dirty_only_touches_dirty_cell`).

Ported: 1 test. A 2x2 uniform grid is laid out in full, then only one item's measure context changes.
The cached `PerformLayout` must re-measure that item alone (one leaf call) and update its box.
"""
from std.memory import ArcPointer
from std.testing import assert_equal, TestSuite
from rune_layout.geom import Opt, Sz, asz_max_content
from rune_layout.types import AlignItems, AlignItemsKeyword, FlexDirection, JustifySelf
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, LeafCall, LeafObserver
from rune_layout.solver import compute_layout
from rune_layout.testkit import approx


struct Counter(Movable):
    var n: Int

    def __init__(out self):
        self.n = 0


def _start_leaf_style() -> LayoutStyle:
    var s = LayoutStyle.rune_base(FlexDirection.Row)
    s.set_align_self(AlignItems.new(AlignItemsKeyword.Start))
    s.set_justify_self(AlignItems.new(AlignItemsKeyword.Start))
    return s^


def _build(mut st: LayoutStore, dirty_hash: UInt64, mut kids: List[SlotId]) raises -> SlotId:
    """One commit: four measured leaves (keys 2..5, contexts 1, or `dirty_hash` for leaf 2) under a 2x2 grid."""
    st.begin_commit()
    var any_dirty = False
    var leaves = List[SlotId]()
    for i in range(4):
        var m = st.begin_children()
        var h: UInt64 = dirty_hash if i == 2 else UInt64(1)
        var r = st.sync_node(UInt64(i + 2), UInt32(i + 1), _start_leaf_style(), True, h, False, m, False)
        any_dirty = any_dirty or r.changed
        leaves.append(r.slot)
    var rm = st.begin_children()
    for c in leaves:
        st.push_child(c)
    var gs = LayoutStyle.rune_base(FlexDirection.Row)
    var tc = List[Tuple[Float32, Float32]]()
    tc.append((Float32(100), Float32(0)))
    tc.append((Float32(100), Float32(0)))
    gs.set_grid_columns(tc)
    var tr = List[Tuple[Float32, Float32]]()
    tr.append((Float32(50), Float32(0)))
    tr.append((Float32(50), Float32(0)))
    gs.set_grid_rows(tr)
    var root = st.sync_node(1, 0, gs^, False, 0, False, rm, any_dirty).slot
    st.finish_flatten()
    kids = leaves.copy()
    return root


def _count_leaf_calls(mut st: LayoutStore, root: SlotId) raises -> Int:
    var cell = ArcPointer(Counter())

    def observe(c: LeafCall) {var cell} -> Bool:
        if c.has_ctx:
            cell[].n += 1
        return True

    st.set_leaf_observer(LeafObserver(observe))
    compute_layout(st, root, asz_max_content())
    st.clear_leaf_observer()
    return cell[].n


def test_uniform_grid_incremental_dirty_only_touches_dirty_cell() raises:
    var st = LayoutStore()
    st.set_measure_size(1, 20.0, 10.0)
    st.set_measure_size(2, 30.0, 12.0)
    var kids = List[SlotId]()
    var root = _build(st, UInt64(1), kids)
    assert_equal(_count_leaf_calls(st, root), 4)
    approx(st.box_layout(kids[2]).x, 0)
    approx(st.box_layout(kids[2]).y, 50)

    # Dirty only cell 2: only that item is re-measured.
    root = _build(st, UInt64(2), kids)
    assert_equal(_count_leaf_calls(st, root), 1)
    approx(st.box_layout(kids[2]).w, 30)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
