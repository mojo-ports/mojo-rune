# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/hidden_grid_hook.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Initially hidden grid becomes a laid-out grid on unhide.

Step 60.5 (upstream hidden_grid_hook.rs, 1 test). Ported: 1 of 1, the observable part (after unhide the grid
resolves its two fixed tracks to widths 80 and 120).
Not ported (reason: the upstream test checks that `LayoutStyle::from_style` registers the process-global
`CSS_GRID_HOOK` in a fresh process, a Rust feature-registration detail with no Mojo counterpart; the Mojo solver
always includes grid, and `LayoutStyle` has no `from_style` constructor from a raw `Style`).
"""
from std.testing import assert_equal, TestSuite
from rune_layout.length import Len, GridTrack
from rune_layout.types import FlexDirection, Display
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore
from rune_layout.testkit import approx, add_node, add_leaf, kids, layout_max


def test_initially_hidden_grid_unhide_resolves_tracks() raises:
    var gs = LayoutStyle.rune_base(FlexDirection.Row)
    gs.set_size(Len.length(200), Len.length(60))
    var cols = List[Tuple[Float32, Float32]]()
    cols.append((Float32(80), Float32(0)))
    cols.append((Float32(120), Float32(0)))
    gs.set_grid_columns(cols)
    gs.set_hidden(True)
    assert_equal(gs.is_hidden(), True)

    gs.set_hidden(False)
    assert_equal(gs.display() == Display.Grid, True)

    var st = LayoutStore()
    st.begin_commit()
    var c0 = add_leaf(st, 2, LayoutStyle.rune_base(FlexDirection.Row))
    var c1 = add_leaf(st, 3, LayoutStyle.rune_base(FlexDirection.Row))
    var root = add_node(st, 1, gs^, kids(c0, c1))
    layout_max(st, root)
    approx(st.box_layout(c0).w, 80)
    approx(st.box_layout(c1).w, 120)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
