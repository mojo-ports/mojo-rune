# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/layout_solver_parity.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Solver parity tests (upstream layout_solver_parity.rs, 6 tests; step 60.6).

Ported: 1 of 6: frame_stacks_fit_content_row_and_pending_fast_row_resume (the measure closure is a pure
function of the available width, passed as an erased LeafMeasure).

Not ported (reason): the other 5 tests count measure probes with Cell captured by closures (Mojo 1.3 has no
capturing closures), or build trees through closures, or need the store's nested uniform-grid dirty API
(60.11, 60.12, 60.15).
"""
from std.testing import assert_true, TestSuite
from rune_layout.geom import ASz, AvailableSpace, Sz, asz_max_content
from rune_layout.types import FlexDirection
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId, MeasureArgs, LeafMeasure
from rune_layout.solver import compute_layout
from rune_layout.testkit import approx, px, add_node, kids


def fixed_dir(dir: FlexDirection, w: Float32, h: Float32) -> LayoutStyle:
    var s = LayoutStyle.rune_base(dir)
    s.set_size(px(w), px(h))
    return s^


def measure_frame_leaf(a: MeasureArgs) -> Sz:
    """Leaves with ctx 1: MinContent -> 60, MaxContent -> 180, Definite(dw) -> clamp(dw, 60, 180); height 20."""
    var w: Float32 = 180.0
    if a.avail.width.is_min_content():
        w = 60.0
    elif a.avail.width.is_definite():
        w = min(max(a.avail.width.v, 60.0), 180.0)
    return Sz(w, 20.0)


def test_frame_stacks_fit_content_row_and_pending_fast_row_resume() raises:
    # 1. FlexFitMin -> FlexFitClamp on a NoWrap auto-width row overflowing avail.width.
    var st = LayoutStore()
    st.begin_commit()
    var leaf_s = LayoutStyle.rune_base(FlexDirection.Row)
    leaf_s.set_flex_shrink(1.0)
    leaf_s.set_min_width(px(0.0))
    var l0 = add_node(st, 4, leaf_s.copy(), List[SlotId](), 1)
    var l1 = add_node(st, 5, leaf_s.copy(), List[SlotId](), 1)
    var wrap_s = LayoutStyle.rune_base(FlexDirection.Column)
    wrap_s.set_flex_shrink(1.0)
    wrap_s.set_min_width(px(0.0))
    var w0 = add_node(st, 2, wrap_s.copy(), kids(l0), 0)
    var w1 = add_node(st, 3, wrap_s.copy(), kids(l1), 0)
    var root = add_node(st, 1, LayoutStyle.rune_base(FlexDirection.Row), kids(w0, w1), 0)
    st.finish_flatten()
    st.set_leaf_measure(LeafMeasure(measure_frame_leaf))
    compute_layout(st, root, ASz(AvailableSpace.definite(200.0), AvailableSpace.max_content()))
    approx(st.box_layout(root).w, 200.0)
    approx(st.box_layout(w0).w, 100.0)
    approx(st.box_layout(w1).w, 100.0)

    # 2. fast_row PendingFastChild resume and box_written_slots tracking.
    var st2 = LayoutStore()
    st2.begin_commit()
    var a = add_node(st2, 4, fixed_dir(FlexDirection.Row, 50.0, 10.0), List[SlotId](), 1)
    var b = add_node(st2, 5, fixed_dir(FlexDirection.Row, 50.0, 10.0), List[SlotId](), 1)
    var c0 = add_node(st2, 2, fixed_dir(FlexDirection.Column, 100.0, 20.0), kids(a), 0)
    var c1 = add_node(st2, 3, fixed_dir(FlexDirection.Column, 100.0, 20.0), kids(b), 0)
    var row_s = fixed_dir(FlexDirection.Row, 210.0, 30.0)
    row_s.set_gap(10.0, 0.0)
    var r2 = add_node(st2, 1, row_s^, kids(c0, c1), 0)
    st2.finish_flatten()
    compute_layout(st2, r2, asz_max_content())
    approx(st2.box_layout(c0).x, 0.0)
    approx(st2.box_layout(c1).x, 110.0)
    assert_true(st2.is_box_written(c0) and st2.is_box_written(c1))
    st2.clear_box_written()
    assert_true(not st2.has_any_box_written())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
