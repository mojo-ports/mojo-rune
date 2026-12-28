# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/modify_cold_latch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`modify_cold` and `modify_cold_preserve_display` introduce Grid and FlowRoot display modes (step 60.6).

Ported: 2 of 2 (the observable layout results).
Not ported as written: upstream sets the style through a closure (`modify_cold`,
`modify_cold_preserve_display`). Mojo 1.3 has no closures and the Mojo port has no `modify_cold` method, so
the closure bodies are written out as direct field setters on the same style. The process-wide hook latches
(`USED_CSS_GRID`, `USED_BLOCK_LAYOUT`) have no Mojo counterpart, so they are not checked."""
from std.testing import TestSuite
from rune_layout.types import FlexDirection, Display
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore
from rune_layout.testkit import approx, px, auto_, add_node, add_leaf, kids, layout_max


def test_modify_cold_preserve_display_introduces_grid_and_registers_hook() raises:
    var gs = LayoutStyle.rune_base(FlexDirection.Row)
    gs.set_display(Display.Grid)
    gs.set_size(px(180), px(40))
    var cols = List[Tuple[Float32, Float32]]()
    cols.append((Float32(60), Float32(0)))
    cols.append((Float32(120), Float32(0)))
    gs.set_grid_columns(cols)

    var st = LayoutStore()
    st.begin_commit()
    var c0 = add_leaf(st, 2, LayoutStyle.rune_base(FlexDirection.Row))
    var c1 = add_leaf(st, 3, LayoutStyle.rune_base(FlexDirection.Row))
    var root = add_node(st, 1, gs^, kids(c0, c1))
    layout_max(st, root)
    approx(st.box_layout(c0).w, 60)
    approx(st.box_layout(c1).w, 120)


def test_modify_cold_introduces_flow_root_and_registers_hook() raises:
    var bs = LayoutStyle()
    bs.set_display(Display.FlowRoot)
    bs.set_size(px(150), auto_())

    var c = LayoutStyle()
    c.set_size(px(50), px(25))

    var st = LayoutStore()
    st.begin_commit()
    var cc = add_leaf(st, 2, c^)
    var root = add_node(st, 1, bs^, kids(cc))
    layout_max(st, root)
    approx(st.box_layout(root).h, 25)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
