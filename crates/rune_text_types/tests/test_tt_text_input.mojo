# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/spec.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.engine_types import BaseDirection, ByteTag, Feature
from rune_core.tok import TextStyle
from rune_text_types.tt_block import Block
from rune_text_types.tt_boxes import InlineBox, InlineBoxRun, LineWidgetRun, SpanBox, SpanBoxRun
from rune_text_types.tt_direction import Flow, TextDir
from rune_text_types.tt_pill import PillChip
from rune_text_types.tt_span import LineHeightMode, Span as TextSpan, SpanStyle
from rune_text_types.tt_spec import LineLayout
from rune_text_types.tt_text_input import ByteRange, MonoTabColumns, TextInput


def test_plain_and_nonzero_columns() raises:
    var descriptor = TextInput[Int].plain("test", List[TextSpan](), TextStyle(12, 400))
    assert_equal(descriptor.mono_tab_columns.get(), UInt8(4))
    assert_false(Bool(MonoTabColumns.new(0)))
    assert_equal(MonoTabColumns.new(255).value().get(), UInt8(255))
    assert_true(descriptor.code_block.is_default())
    assert_true(descriptor.line_height_mode == LineHeightMode.Relative)
    assert_true(descriptor.base() == BaseDirection.Auto)
    assert_false(descriptor.redacted or descriptor.masked_display)


def test_cut_replaces_geometry_and_preserves_layout_options() raises:
    var descriptor = TextInput[Int].plain("אa", List[TextSpan](), TextStyle(14, 600))
    descriptor.dir = TextDir.Plaintext(Flow.Ltr)
    descriptor.redacted = True
    descriptor.masked_display = True
    descriptor.pretty = True
    descriptor.shape_key = UInt64(33)
    descriptor.blocks.append(Block.Code())
    descriptor.line_widgets.append(LineWidgetRun(1, 12, 2, True))
    descriptor.line_layouts.append(LineLayout(3, 2, False))
    descriptor.element_features.append(Feature(ByteTag(108, 105, 103, 97), 1))
    var ranges: List[ByteRange] = [(UInt32(0), UInt32(1))]
    var cut = (descriptor^).cut(
        "a", [TextSpan(0, 1)], [PillChip[Int](0, 1)], [SpanBoxRun(0, 1, SpanBox())],
        [InlineBoxRun(0, InlineBox(2, 3), 1)], ranges^, [SpanStyle(0, 1)],
    )
    assert_true(cut.dir == TextDir.Fixed(Flow.Rtl))
    assert_true(cut.redacted and cut.masked_display)
    assert_false(cut.pretty or Bool(cut.shape_key))
    assert_equal(cut.line_widgets[0].child, UInt32(2))
    assert_equal(cut.line_layouts[0].first_line_x, Float32(3))
    assert_equal(len(cut.element_features), 1)
    assert_equal(len(cut.blocks), 1)
    assert_equal(len(cut.spans) + len(cut.pills) + len(cut.span_boxes) + len(cut.inline_boxes) + len(cut.span_styles) + len(cut.no_wrap_ranges), 6)


def test_cut_retains_byte_order_and_plaintext_fallback() raises:
    var descriptor = TextInput[Int].plain("123", List[TextSpan](), TextStyle(12, 400))
    descriptor.dir = TextDir.Plaintext(Flow.Rtl)
    assert_true(descriptor.plaintext_flow() == Flow.Rtl)
    assert_true(descriptor.base() == BaseDirection.Rtl)
    assert_false(Bool(descriptor.paragraphs_flow()))
    descriptor.dir = TextDir.ByteOrder()
    var cut = (descriptor^).cut("א", [], [], [], [], [], [])
    assert_true(cut.is_byte_order())
    assert_true(cut.base() == BaseDirection.Ltr)
    assert_true(cut.paragraphs_flow().value() == Flow.Ltr)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
