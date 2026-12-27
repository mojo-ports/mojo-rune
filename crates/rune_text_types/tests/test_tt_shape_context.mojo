# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/hash.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_core.color import Color
from rune_text_types.tt_boxes import InlineBox, InlineBoxRun, LineWidgetRun, SpanBox, SpanBoxRun
from rune_text_types.tt_shape_context import mix_family_features_hash, mix_inline_boxes, mix_language, mix_line_height_mode, mix_line_widgets, mix_mono_tab_columns, mix_no_wrap_ranges, mix_span_boxes, mix_span_styles
from rune_text_types.tt_span import LineHeightMode, SpanStyle
from rune_text_types.tt_text_input import ByteRange, MonoTabColumns


def test_empty_and_paint_only_context_is_not_mixed() raises:
    var key = UInt64(44)
    var boxes: List[SpanBoxRun] = [SpanBoxRun(1, 2, SpanBox().bg(Color(0, 0, 0, 1)).vpad(4))]
    var styles: List[SpanStyle] = [SpanStyle(3, 3).baseline_offset(2)]
    assert_equal(mix_span_boxes(key, Span(boxes)), key)
    assert_equal(mix_span_styles(key, Span(styles)), key)
    assert_equal(mix_line_height_mode(key, LineHeightMode.Relative), key)
    assert_equal(mix_mono_tab_columns(key, MonoTabColumns()), key)
    assert_equal(mix_language(key, None), key)
    assert_equal(mix_family_features_hash(key, 0), key)


def test_geometry_keys_ignore_child_and_widget_mode() raises:
    var slots: List[InlineBoxRun] = [InlineBoxRun(2, InlineBox(3, 4), 17)]
    var original = mix_inline_boxes(44, Span(slots))
    slots[0].child = 99
    assert_equal(mix_inline_boxes(44, Span(slots)), original)
    slots[0].slot = slots[0].slot.baseline(0)
    assert_true(mix_inline_boxes(44, Span(slots)) != original)
    var widgets: List[LineWidgetRun] = [LineWidgetRun(2, 3, 55, True)]
    var widget_key = mix_line_widgets(44, Span(widgets))
    widgets[0].child = 72
    widgets[0].auto = False
    assert_equal(mix_line_widgets(44, Span(widgets)), widget_key)


def test_nonempty_invalid_range_table_keeps_its_salt() raises:
    var ranges: List[ByteRange] = [(UInt32(4), UInt32(1)), (UInt32(2), UInt32(2))]
    var original = mix_no_wrap_ranges(44, Span(ranges))
    assert_true(original != 44)
    ranges.append((UInt32(1), UInt32(2)))
    assert_true(mix_no_wrap_ranges(44, Span(ranges)) != original)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
