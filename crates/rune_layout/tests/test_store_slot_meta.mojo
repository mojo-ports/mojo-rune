# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/src/store/slot.rs `#[cfg(test)]`.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream slot.rs STYLE_SIMPLE_BOX asserts (`default_style_flags_and_bit_budget`).

Ported here: the STYLE_SIMPLE_BOX checks, through `style_simple_box_flag` in
`rune_layout.store.simple_box`.

The per-slot sync check from `style_flags_stay_synced_across_mutations_aborts_and_compaction` is in
`test_store_slot_upstream.mojo` (`LayoutStore.slot_meta_synced`).
"""
from std.testing import assert_equal, assert_true, TestSuite
from rune_layout.store.simple_box import EXTREME_LAYOUT_COORD, style_simple_box_flag
from rune_layout.store.slot import STYLE_SIMPLE_BOX
from rune_layout.style import LayoutStyle
from rune_layout.testkit import pct, px
from rune_layout.types import Display


def test_default_is_simple_box() raises:
    assert_equal(style_simple_box_flag(LayoutStyle()), STYLE_SIMPLE_BOX)


def test_simple_box_margin_sign() raises:
    var pct_w = LayoutStyle()
    pct_w.set_width(pct(0.5))
    pct_w.set_max_width(px(200.0))
    pct_w.set_margin_top(8.0)
    assert_true((style_simple_box_flag(pct_w) & STYLE_SIMPLE_BOX) != 0)
    pct_w.set_margin_top(-1.0)
    assert_equal(style_simple_box_flag(pct_w) & STYLE_SIMPLE_BOX, UInt8(0))


def test_simple_box_hidden_absolute_negative_padding() raises:
    var hidden = LayoutStyle()
    hidden.set_display(Display.None_)
    assert_equal(style_simple_box_flag(hidden) & STYLE_SIMPLE_BOX, UInt8(0))

    var abs_box = LayoutStyle()
    abs_box.set_position_absolute()
    assert_equal(style_simple_box_flag(abs_box) & STYLE_SIMPLE_BOX, UInt8(0))

    var neg_pad = LayoutStyle()
    neg_pad.set_pad_left(-2.0)
    assert_equal(style_simple_box_flag(neg_pad) & STYLE_SIMPLE_BOX, UInt8(0))


def test_simple_box_extreme_margins() raises:
    var extreme_m = LayoutStyle()
    extreme_m.set_margin_left(EXTREME_LAYOUT_COORD)
    extreme_m.set_margin_right(EXTREME_LAYOUT_COORD)
    assert_equal(style_simple_box_flag(extreme_m) & STYLE_SIMPLE_BOX, UInt8(0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
