# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/sized_by_style_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream `sized_by_style_tests.rs` test `is_leaf_sized_by_style_checks_definite_bounds_and_baseline`.

Ported: the `LayoutStyle::is_leaf_sized_by_style` predicate (added to style.mojo) and its case table.
Ported: `sized_by_style_leaf_reruns_perform_layout_with_unchanged_box`. The leaf's measure hash changes
between two commits; the leaf-observer counts PerformLayout calls per measured leaf, which must rise
on each re-run, while the resolved 60x20 box stays unchanged.
"""
from std.memory import ArcPointer
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_layout.geom import Opt, asz_max_content
from rune_layout.length import Len
from rune_layout.types import AlignItems, AlignItemsKeyword, FlexDirection, Overflow, RunMode
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, LeafCall, LeafObserver
from rune_layout.solver import compute_layout


def _fixed_leaf_style(w: Float32, h: Float32) -> LayoutStyle:
    var s = LayoutStyle.rune_base(FlexDirection.Row)
    s.set_size(Len.length(w), Len.length(h))
    s.set_min_width(Len.length(0.0))
    s.set_min_height(Len.length(0.0))
    return s^


def test_is_leaf_sized_by_style_checks_definite_bounds_and_baseline() raises:
    var ok = _fixed_leaf_style(80.0, 24.0)
    assert_true(ok.is_leaf_sized_by_style())

    var clipped_auto_min = LayoutStyle.rune_base(FlexDirection.Row)
    clipped_auto_min.set_size(Len.length(80.0), Len.length(24.0))
    clipped_auto_min.set_min_width(Len.auto())
    clipped_auto_min.set_min_height(Len.auto())
    clipped_auto_min.set_overflow(Overflow.Hidden, Overflow.Hidden)
    assert_true(clipped_auto_min.is_leaf_sized_by_style())

    var visible_auto_min = clipped_auto_min.copy()
    visible_auto_min.set_overflow(Overflow.Visible, Overflow.Visible)
    assert_false(visible_auto_min.is_leaf_sized_by_style())

    var pct = ok.copy()
    pct.set_width(Len.percent(1.0))
    assert_false(pct.is_leaf_sized_by_style())

    var zero = ok.copy()
    zero.set_height(Len.length(0.0))
    assert_false(zero.is_leaf_sized_by_style())

    var aspect = ok.copy()
    aspect.set_aspect_ratio(Opt.of(1.5))
    assert_false(aspect.is_leaf_sized_by_style())

    var baseline = ok.copy()
    baseline.set_align_self(AlignItems.new(AlignItemsKeyword.Baseline))
    assert_false(baseline.is_leaf_sized_by_style())

    var content_basis = ok.copy()
    content_basis.set_flex_basis(Len.content())
    assert_false(content_basis.is_leaf_sized_by_style())


struct _PerformCell(Movable):
    var performs: Int

    def __init__(out self):
        self.performs = 0


def test_sized_by_style_leaf_reruns_perform_layout_with_unchanged_box() raises:
    var st = LayoutStore()
    st.set_measure_size(1, 10.0, 10.0)
    st.set_measure_size(2, 45.0, 12.0)
    var cell = ArcPointer(_PerformCell())

    def observe(c: LeafCall) {var cell} -> Bool:
        if c.has_ctx and c.run_mode == RunMode.PerformLayout:
            cell[].performs += 1
        return True

    st.set_leaf_observer(LeafObserver(observe))

    var row_style = LayoutStyle.rune_base(FlexDirection.Row)
    row_style.set_size(Len.length(200.0), Len.length(40.0))

    st.begin_commit()
    var cm = st.begin_children()
    var leaf_r = st.sync_node(2, 1, _fixed_leaf_style(60.0, 20.0), True, 1, False, cm, False)
    var pm = st.begin_children()
    st.push_child(leaf_r.slot)
    var root_r = st.sync_node(1, 0, row_style.copy(), False, 0, False, pm, leaf_r.changed)
    st.finish_flatten()

    compute_layout(st, root_r.slot, asz_max_content())
    assert_equal(cell[].performs, 1)

    # Change only the leaf's measure hash: PerformLayout must still run so text-layout side
    # effects refresh, while the resolved outer box stays 60x20.
    st.begin_commit()
    var cm2 = st.begin_children()
    var leaf_r2 = st.sync_node(2, 1, _fixed_leaf_style(60.0, 20.0), True, 2, False, cm2, False)
    var pm2 = st.begin_children()
    st.push_child(leaf_r2.slot)
    var root_r2 = st.sync_node(1, 0, row_style.copy(), False, 0, False, pm2, leaf_r2.changed)
    st.finish_flatten()
    assert_equal(leaf_r2.slot.idx(), leaf_r.slot.idx())
    assert_equal(root_r2.slot.idx(), root_r.slot.idx())

    compute_layout(st, root_r2.slot, asz_max_content())
    assert_equal(cell[].performs, 2)
    var b = st.box_layout(leaf_r2.slot)
    assert_equal(b.w, 60.0)
    assert_equal(b.h, 20.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
