# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/fast_cull_hardening.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fast row/col sizing ignores min/max under content size and keeps inherent size.

Step 60.3 (upstream fast_cull_hardening.rs, 5 tests). Ported: 1 of 5
(fast_row_and_fast_col_ignore_min_max_under_content_size_and_keep_inherent), for both row and column
directions. The upstream closures (set_main, set_cross, set_min_main, set_max_main, main_len) become
plain defs taking the direction flag. Each leaf and container uses a fixed size, so the measure is
unused (leaves are added with measure 0).
Not ported: culled_row_cache_clear_scopes_uniform_grid_overflow, scroll_cull_sorts_and_deduplicates_pinned_children
(measure closures with per-context values), scroll_cull_matches_fast_col_sizing_and_overflow_contribution
(BoxLayout bit-equality and scroll-cull targets) and non_finite_and_negative_insets_bail_out_of_cull_fast_row_and_fast_col
(fn-pointer case tables with closure values and bit-equality).
"""
from std.testing import TestSuite
from rune_layout.types import FlexDirection
from rune_layout.length import Len
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId
from rune_layout.testkit import approx, px, fixed_style, add_node, add_leaf, kids, layout_max


def _set_main(mut s: LayoutStyle, is_row: Bool, v: Len):
    if is_row:
        s.set_width(v)
    else:
        s.set_height(v)


def _set_cross(mut s: LayoutStyle, is_row: Bool, v: Len):
    if is_row:
        s.set_height(v)
    else:
        s.set_width(v)


def _set_min_main(mut s: LayoutStyle, is_row: Bool, v: Len):
    if is_row:
        s.set_min_width(v)
    else:
        s.set_min_height(v)


def _set_max_main(mut s: LayoutStyle, is_row: Bool, v: Len):
    if is_row:
        s.set_max_width(v)
    else:
        s.set_max_height(v)


def _leaf_style(is_row: Bool, main: Float32, cross: Float32) -> LayoutStyle:
    if is_row:
        return fixed_style(main, cross)
    return fixed_style(cross, main)


def _main_len(st: LayoutStore, id: SlotId, is_row: Bool) -> Float32:
    var b = st.box_layout(id)
    if is_row:
        return b.w
    return b.h


def _check_direction(is_row: Bool) raises:
    var dir = FlexDirection.Row if is_row else FlexDirection.Column

    # ContentSize ignores `min_*`: flex basis is 40 (not 200), so 360 free splits 180/180 -> 220/280.
    var st = LayoutStore()
    st.begin_commit()
    var leaf = add_leaf(st, 4, _leaf_style(is_row, 40.0, 20.0))
    var inner_s = LayoutStyle.rune_base(dir)
    _set_cross(inner_s, is_row, px(20))
    _set_min_main(inner_s, is_row, px(200))
    inner_s.set_flex_grow(1.0)
    var inner = add_node(st, 2, inner_s^, kids(leaf))
    var sib_s = LayoutStyle.rune_base(dir)
    _set_main(sib_s, is_row, px(100))
    _set_cross(sib_s, is_row, px(20))
    sib_s.set_flex_grow(1.0)
    var sib = add_node(st, 3, sib_s^, List[SlotId]())
    var root_s = LayoutStyle.rune_base(dir)
    _set_main(root_s, is_row, px(500))
    _set_cross(root_s, is_row, px(20))
    var root = add_node(st, 1, root_s^, kids(inner, sib))
    layout_max(st, root)
    approx(_main_len(st, inner, is_row), 220.0)
    approx(_main_len(st, sib, is_row), 280.0)

    # ContentSize ignores `max_*`: flex basis is 200 (not 80), so equal shrink in 100 yields 50/50.
    var st_sh = LayoutStore()
    st_sh.begin_commit()
    var leaf_sh = add_leaf(st_sh, 4, _leaf_style(is_row, 200.0, 20.0))
    var in_sh = LayoutStyle.rune_base(dir)
    _set_cross(in_sh, is_row, px(20))
    _set_min_main(in_sh, is_row, px(0))
    _set_max_main(in_sh, is_row, px(80))
    in_sh.set_flex_shrink(1.0)
    var inner_sh = add_node(st_sh, 2, in_sh^, kids(leaf_sh))
    var sib_sh = LayoutStyle.rune_base(dir)
    _set_main(sib_sh, is_row, px(200))
    _set_cross(sib_sh, is_row, px(20))
    _set_min_main(sib_sh, is_row, px(0))
    sib_sh.set_flex_shrink(1.0)
    var sibling_sh = add_node(st_sh, 3, sib_sh^, List[SlotId]())
    var root_sh = LayoutStyle.rune_base(dir)
    _set_main(root_sh, is_row, px(100))
    _set_cross(root_sh, is_row, px(20))
    var r_sh = add_node(st_sh, 1, root_sh^, kids(inner_sh, sibling_sh))
    layout_max(st_sh, r_sh)
    approx(_main_len(st_sh, inner_sh, is_row), 50.0)
    approx(_main_len(st_sh, sibling_sh, is_row), 50.0)

    # InherentSize still honors `min_*` (200) and `max_*` (25) on standalone auto-main containers.
    _check_inherent(is_row, True, 200.0, 200.0)
    _check_inherent(is_row, False, 25.0, 25.0)


def _check_inherent(is_row: Bool, use_min: Bool, v: Float32, expected: Float32) raises:
    var dir = FlexDirection.Row if is_row else FlexDirection.Column
    var ist = LayoutStore()
    ist.begin_commit()
    var c = add_leaf(ist, 2, _leaf_style(is_row, 40.0, 20.0))
    var rs = LayoutStyle.rune_base(dir)
    _set_cross(rs, is_row, px(20))
    if use_min:
        _set_min_main(rs, is_row, px(v))
    else:
        _set_max_main(rs, is_row, px(v))
    var r = add_node(ist, 1, rs^, kids(c))
    layout_max(ist, r)
    approx(_main_len(ist, r, is_row), expected)


def test_fast_row_and_fast_col_ignore_min_max_under_content_size_and_keep_inherent() raises:
    _check_direction(True)
    _check_direction(False)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
