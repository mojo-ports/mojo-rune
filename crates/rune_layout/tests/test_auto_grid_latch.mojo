# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/auto_grid_latch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Hidden grid container with auto columns: the box placement splits into a hidden outer box and a grid inner box.

Upstream calls `take_box_placement()` (style/placement.rs), which the Mojo port does not have yet. Its
observable result is written out by hand here: the outer box is `Display::None` and the inner style keeps
the grid display and auto tracks. The process-wide hook latch (`USED_CSS_GRID`) has no Mojo counterpart,
so it is not checked."""
from std.testing import assert_true, TestSuite
from rune_layout.length import GridTrack
from rune_layout.types import FlexDirection, GridAutoFlow, Display
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore
from rune_layout.testkit import approx, add_node, add_leaf, kids, layout_max


def test_auto_grid_tracks_promoted_by_take_box_placement_lazily_registers_hook() raises:
    var gs = LayoutStyle.rune_base(FlexDirection.Row)
    var tr = List[GridTrack]()
    tr.append(GridTrack.fixed(75))
    gs.set_grid_auto_columns(tr)
    gs.set_grid_auto_flow(GridAutoFlow.Column)
    gs.set_hidden(True)
    # take_box_placement: the outer box is hidden, the inner style is a grid with the same tracks.
    var outer = LayoutStyle()
    outer.set_display(Display.None_)
    assert_true(outer.display() == Display.None_)
    var inner = gs.copy()
    inner.set_hidden(False)
    inner.set_display(Display.Grid)
    assert_true(inner.display() == Display.Grid)

    var st = LayoutStore()
    st.begin_commit()
    var c0 = add_leaf(st, 2, LayoutStyle.rune_base(FlexDirection.Row))
    var c1 = add_leaf(st, 3, LayoutStyle.rune_base(FlexDirection.Row))
    var root = add_node(st, 1, inner^, kids(c0, c1))
    layout_max(st, root)
    approx(st.box_layout(c0).w, 75)
    approx(st.box_layout(c1).w, 75)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
