# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/block_latch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unhiding a hidden Block container lays out its children as blocks.

The process-wide hook latch (`USED_BLOCK_LAYOUT`) has no Mojo counterpart, so it is not checked."""
from std.testing import assert_true, TestSuite
from rune_layout.types import Display
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore
from rune_layout.testkit import approx, auto_, px, add_node, add_leaf, kids, layout_max


def test_hidden_block_unhide_lazily_registers_hook() raises:
    var a = LayoutStyle()
    a.set_display(Display.Block)
    a.set_size(px(80), px(30))

    var b = LayoutStyle()
    b.set_display(Display.Block)
    b.set_size(px(100), px(40))

    var rs = LayoutStyle()
    rs.set_display(Display.Block)
    rs.set_size(px(200), auto_())
    rs.set_hidden(True)
    assert_true(rs.is_hidden())
    rs.set_hidden(False)
    assert_true(rs.display() == Display.Block)

    var st = LayoutStore()
    st.begin_commit()
    var ca = add_leaf(st, 2, a^)
    var cb = add_leaf(st, 3, b^)
    var root = add_node(st, 1, rs^, kids(ca, cb))
    layout_max(st, root)
    approx(st.box_layout(ca).y, 0)
    approx(st.box_layout(cb).y, 30)
    approx(st.box_layout(root).h, 70)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
