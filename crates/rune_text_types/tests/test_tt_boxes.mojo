# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/boxes.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import inf, nan
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_core.color import Color
from rune_text_types.tt_boxes import CornerRadii, InlineAlign, InlineBox, InlineBoxRun, LineWidgetHeight, LineWidgetRun, SpanBox, SpanBoxRun


def test_inline_slot_dimensions_and_baseline() raises:
    var slot = InlineBox.new(-1.0, inf[DType.float32]())
    assert_equal(slot.width(), Float32(0.0))
    assert_equal(slot.height(), Float32(0.0))
    assert_true(slot.alignment() == InlineAlign.default())
    assert_false(Bool(slot.baseline_offset()))
    var configured = slot.align(InlineAlign.TextCenter).baseline(-3.0).keep_with_next(True)
    assert_true(configured.alignment() == InlineAlign.TextCenter)
    assert_equal(configured.baseline_offset().value(), Float32(0.0))
    assert_true(configured.keeps_with_next())
    assert_false(configured.keeps_with_prev())
    assert_true(InlineBoxRun(5, configured, 19).slot == configured)


def test_span_padding_paint_and_open_edges() raises:
    var color = Color(0.0, 0.5, 1.0, 1.0)
    var initial = SpanBox.default()
    assert_false(initial.has_effect())
    assert_equal(initial.pad_top(), Float32(1.0))
    assert_equal(initial.corner_radii(), CornerRadii(4.0))
    var vertical = initial.vpad(3.0).corners(CornerRadii(-1.0, 2.0, 3.0, nan[DType.float32]()))
    assert_false(vertical.has_effect())
    assert_equal(vertical.corner_radii(), CornerRadii(0.0, 2.0, 3.0, 0.0))
    var styled = vertical.pad_x(-1.0, 7.0).bg(color).border(color, 2.0)
    assert_true(styled.has_padding())
    assert_true(styled.is_painted())
    assert_true(styled.has_effect())
    assert_equal(styled.pad_right(), Float32(7.0))
    assert_equal(styled.bg_color().value(), color)
    assert_equal(styled.border_ring().value()[1], Float32(2.0))
    assert_false(Bool(styled.border(color, -0.0).border_ring()))
    var open = styled.with_open_edges(True, False).with_open_edges(False, True)
    assert_true(open.is_open_start() and open.is_open_end())
    assert_true(SpanBoxRun(2, 5, open).style == open)


def test_line_widget_height_modes() raises:
    assert_true(LineWidgetHeight.Auto() == LineWidgetHeight.Auto())
    assert_false(LineWidgetHeight.Fixed(0.0) == LineWidgetHeight.Auto())
    assert_false(LineWidgetHeight.Fixed(nan[DType.float32]()) == LineWidgetHeight.Fixed(nan[DType.float32]()))
    assert_true(LineWidgetHeight.Fixed(-0.0) == LineWidgetHeight.Fixed(0.0))
    assert_true(LineWidgetRun(2, 3.0, 9, True).auto)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
