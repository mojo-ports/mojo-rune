# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/flex_wrap_rounding.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Floating-point rounding tolerance in `FlexWrap` line breaking (upstream flex_wrap_rounding.rs, 2 tests).

Both upstream tests are ported here. The inputs are chosen so that f32 addition is not associative; the build
flag `--fp-mode contract=off` keeps the arithmetic unfused so the ULP-level cases match Rust.
"""
from std.testing import assert_true, TestSuite
from rune_layout.types import FlexDirection, FlexWrap
from rune_layout.style import LayoutStyle
from rune_layout.store import LayoutStore, SlotId
from rune_layout.testkit import approx, px, add_node, add_leaf, kids, layout_max


def item_style(is_row: Bool, main: Float32, cross: Float32) -> LayoutStyle:
    var s = LayoutStyle.rune_base(FlexDirection.Row)
    if is_row:
        s.set_size(px(main), px(cross))
    else:
        s.set_size(px(cross), px(main))
    return s^


def all_directions() -> List[FlexDirection]:
    var out = List[FlexDirection]()
    out.append(FlexDirection.Row)
    out.append(FlexDirection.RowReverse)
    out.append(FlexDirection.Column)
    out.append(FlexDirection.ColumnReverse)
    return out^


def test_wrap_at_max_content_keeps_single_line_across_directions_and_padding() raises:
    # Concrete f32 pair where (a + b) + gap < a + (b + gap) by 1 ULP, plus a padded case where
    # (outer + inset) - inset also loses 1 ULP.
    var a_main: Float32 = 107.923294
    var b_main: Float32 = 124.194603
    var gap: Float32 = 8.0
    var exact_inner = (a_main + b_main) + gap
    assert_true(
        a_main + (b_main + gap) > exact_inner,
        "test inputs must exercise f32 non-associativity",
    )

    for dir in all_directions():
        var is_row = dir.is_row()
        for wi in range(2):
            var wrap = FlexWrap.Wrap if wi == 0 else FlexWrap.WrapReverse
            for pi in range(2):
                var pad: Float32 = 0.0 if pi == 0 else 10.0
                var st = LayoutStore()
                st.begin_commit()
                var a = add_leaf(st, 2, item_style(is_row, a_main, 20.0))
                var b = add_leaf(st, 3, item_style(is_row, b_main, 20.0))
                var inner_s = LayoutStyle.rune_base(dir)
                inner_s.set_flex_wrap(wrap)
                if is_row:
                    inner_s.set_gap(gap, 4.0)
                else:
                    inner_s.set_gap(4.0, gap)
                if pad > 0.0:
                    inner_s.set_padding_all(pad)
                # The wrapping container gets its own exact max-content outer size (as an outer flex
                # parent lays out a shrink-to-fit wrapping child).
                var outer_main = exact_inner + pad * 2.0
                if is_row:
                    inner_s.set_width(px(outer_main))
                else:
                    inner_s.set_height(px(outer_main))
                var root = add_node(st, 1, inner_s^, kids(a, b))
                layout_max(st, root)
                var la = st.box_layout(a)
                var lb = st.box_layout(b)
                if is_row:
                    assert_true(la.y == lb.y, "row direction must stay on one line")
                else:
                    assert_true(la.x == lb.x, "column direction must stay on one line")

    # Inset addition/subtraction round-trip loss where (sum + pad*2) - pad*2 < sum.
    var a_pad: Float32 = 107.92328
    var b_pad: Float32 = 124.194595
    var pad: Float32 = 10.0
    var exact_pad_inner = (a_pad + b_pad) + gap
    var outer_pad = exact_pad_inner + pad * 2.0
    assert_true(
        outer_pad - pad * 2.0 < exact_pad_inner,
        "test inputs must exercise f32 inset round-trip loss",
    )
    var st = LayoutStore()
    st.begin_commit()
    var a = add_leaf(st, 2, item_style(True, a_pad, 20.0))
    var b = add_leaf(st, 3, item_style(True, b_pad, 20.0))
    var rs = LayoutStyle.rune_base(FlexDirection.Row)
    rs.set_flex_wrap(FlexWrap.Wrap)
    rs.set_gap(gap, 4.0)
    rs.set_padding_all(pad)
    rs.set_width(px(outer_pad))
    var root = add_node(st, 1, rs^, kids(a, b))
    layout_max(st, root)
    assert_true(
        st.box_layout(a).y == st.box_layout(b).y,
        "padded row at max-content must stay on one line",
    )


def test_wrap_still_breaks_when_narrower_by_visible_amount() raises:
    var a_main: Float32 = 107.923294
    var b_main: Float32 = 124.194603
    var gap: Float32 = 8.0
    var exact_inner = (a_main + b_main) + gap

    var deficits = List[Float32]()
    deficits.append(0.05)
    deficits.append(0.5)
    deficits.append(1.0)
    for deficit in deficits:
        var st = LayoutStore()
        st.begin_commit()
        var a = add_leaf(st, 2, item_style(True, a_main, 20.0))
        var b = add_leaf(st, 3, item_style(True, b_main, 20.0))
        var rs = LayoutStyle.rune_base(FlexDirection.Row)
        rs.set_flex_wrap(FlexWrap.Wrap)
        rs.set_gap(gap, 4.0)
        rs.set_width(px(exact_inner - deficit))
        var root = add_node(st, 1, rs^, kids(a, b))
        layout_max(st, root)
        var la = st.box_layout(a)
        var lb = st.box_layout(b)
        assert_true(
            lb.y > la.y,
            String("deficit ", deficit, " pt must wrap second item"),
        )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
