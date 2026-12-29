# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/fast_col_parity.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fast col/row parity: stretched auto-cross grow child under a max clamp does not panic.

Step 60.3 (upstream fast_col_parity.rs, 13 tests). Ported here: 1 of 13
(grow_stretched_auto_cross_max_clamp_does_not_panic, both directions and both min_main settings).
The upstream `maybe_fallback` (order(1) forces the generic path) becomes a `fallback` flag.
Not ported: the other 12 tests need a width-dependent or ctx-keyed measure closure (wrap_text_measure,
measure probes, check_grow counting ComputeSize calls), which this port does not have (Mojo 1.3 has no
closures and `set_measure_size` is a fixed table).
"""
from std.testing import assert_equal, TestSuite
from rune_layout.geom import asz_max_content
from rune_layout.length import Len
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId
from rune_layout.solver import compute_layout
from rune_layout.testkit import px, add_node, add_leaf, kids
from rune_layout.types import FlexDirection


def _maybe_fallback(var s: LayoutStyle, fallback: Bool) -> LayoutStyle:
    if fallback:
        s.set_order(Int32(1))
    return s^


def _grow_stretched_build(
    mut st: LayoutStore, dir_row: Bool, with_min_zero: Bool, fallback: Bool
) -> List[SlotId]:
    st.begin_commit()
    var cs = LayoutStyle.rune_base(FlexDirection.Row)
    cs.set_grow(1.0)
    cs.set_padding_all(5.0)
    if with_min_zero:
        if dir_row:
            cs.set_min_width(px(0.0))
        else:
            cs.set_min_height(px(0.0))
    var child = add_leaf(st, 2, _maybe_fallback(cs^, fallback))
    var rs: LayoutStyle
    if dir_row:
        rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_width(px(100.0))
        rs.set_max_height(px(5.0))
    else:
        rs = LayoutStyle.rune_base(FlexDirection.Column)
        rs.set_height(px(100.0))
        rs.set_max_width(px(5.0))
    var root = add_node(st, 1, rs^, kids(child))
    return [root, child]


def _assert_tree_parity(
    fast: LayoutStore, slow: LayoutStore, fslots: List[SlotId], sslots: List[SlotId], label: String
) raises:
    assert_equal(len(fslots), len(sslots), msg=label + ": slot len")
    for i in range(len(fslots)):
        var fb = fast.box_layout(fslots[i])
        var sb = slow.box_layout(sslots[i])
        assert_equal(fb.x, sb.x, msg=label + " box.x")
        assert_equal(fb.y, sb.y, msg=label + " box.y")
        assert_equal(fb.w, sb.w, msg=label + " box.w")
        assert_equal(fb.h, sb.h, msg=label + " box.h")
        var fc = fast.content_size(fslots[i])
        var sc = slow.content_size(sslots[i])
        assert_equal(fc.width, sc.width, msg=label + " content.w")
        assert_equal(fc.height, sc.height, msg=label + " content.h")
        var fbl = fast.first_baseline(fslots[i])
        var sbl = slow.first_baseline(sslots[i])
        assert_equal(fbl.s, sbl.s, msg=label + " baseline.s")
        if fbl.s:
            assert_equal(fbl.v, sbl.v, msg=label + " baseline.v")


def test_grow_stretched_auto_cross_max_clamp_does_not_panic() raises:
    for dir_row in [True, False]:
        for with_min_zero in [False, True]:
            var fast = LayoutStore()
            var fs = _grow_stretched_build(fast, dir_row, with_min_zero, False)
            fast.finish_flatten()
            compute_layout(fast, fs[0], asz_max_content())

            var slow = LayoutStore()
            var ss = _grow_stretched_build(slow, dir_row, with_min_zero, True)
            slow.finish_flatten()
            compute_layout(slow, ss[0], asz_max_content())

            _assert_tree_parity(fast, slow, fs, ss, String("max_clamp row=", dir_row, " min0=", with_min_zero))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
