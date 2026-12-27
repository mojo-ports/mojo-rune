# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/engine_types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.engine_types import (
    Alignment,
    AlignmentBaseline,
    AlignmentOptions,
    BaseDirection,
    BidiLevel,
    BoundingBox,
    BreakReason,
    ByteTag,
    Feature,
    FontMetrics,
    InlineBox,
    InlineBoxKind,
    LineHeight,
    Variation,
    VerticalAlign,
)


def test_defaults_and_embedding_levels() raises:
    assert_true(Alignment.default() == Alignment.Start)
    assert_true(BaseDirection.default() == BaseDirection.Auto)
    var options = AlignmentOptions.default()
    assert_false(options.align_when_overflowing)
    assert_false(Bool(options.last_line_alignment))
    assert_equal(BidiLevel.MAX().to_u8(), 125)
    assert_true(BidiLevel.default().is_ltr())
    assert_true(BidiLevel.new(125).is_rtl())
    assert_false(BidiLevel.new(2).is_rtl())


def test_break_reasons_mask_upper_bits() raises:
    assert_true(BreakReason.default() == BreakReason.NoBreak)
    assert_true(BreakReason.from_bits(252) == BreakReason.NoBreak)
    assert_true(BreakReason.from_bits(253) == BreakReason.Regular)
    assert_true(BreakReason.from_bits(254) == BreakReason.Explicit)
    assert_true(BreakReason.from_bits(255) == BreakReason.Emergency)


def test_bounds_and_opentype_values() raises:
    var bbox = BoundingBox.new(-1.25, 2.25, 9.75, 7.0)
    assert_equal(bbox.width(), 11.0)
    assert_equal(bbox.height(), 4.75)
    var liga = ByteTag(108, 105, 103, 97)
    var wght = ByteTag(119, 103, 104, 116)
    var feature = Feature.new(liga, 1)
    var variation = Variation.new(wght, 550.0)
    assert_true(feature.tag == liga)
    assert_equal(feature.value, 1)
    assert_true(variation.tag == wght)
    assert_equal(variation.value, 550.0)


def test_line_height_rounds_each_metric_away_from_zero() raises:
    var metrics = FontMetrics.fallback(20.0)
    assert_equal(metrics.ascent, 16.0)
    assert_equal(metrics.descent, 4.0)
    assert_false(Bool(metrics.cap_height))
    assert_false(Bool(metrics.x_height))
    metrics.ascent = 8.5
    metrics.descent = -2.5
    metrics.leading = 0.25
    assert_equal(LineHeight.default().resolve(20.0, metrics, False), 6.25)
    assert_equal(LineHeight.MetricsRelative(2.0).resolve(20.0, metrics, True), 12.0)
    assert_equal(LineHeight.FontSizeRelative(1.25).resolve(20.0, metrics, True), 25.0)
    assert_equal(LineHeight.Absolute(6.5).resolve(20.0, metrics, True), 6.5)


def test_inline_box_and_vertical_alignment() raises:
    var box = InlineBox.new(17, 3, 0.0, 10.0)
    assert_equal(box.id, 17)
    assert_equal(box.index, 3)
    assert_false(Bool(box.baseline))
    assert_true(box.vertical_align.alignment == AlignmentBaseline.Baseline)
    assert_false(box.vertical_align.is_line_relative())
    assert_false(box.keep_with_prev)
    assert_false(box.keep_with_next)
    assert_false(box.is_transparent_overlay())
    box.transparent_break = True
    box.keep_with_next = True
    assert_true(box.is_transparent_overlay())
    box.width = 1.0
    assert_false(box.is_transparent_overlay())
    box.width = 0.0
    box.kind = InlineBoxKind.OutOfFlow
    assert_false(box.is_transparent_overlay())
    assert_true(VerticalAlign.top().is_line_relative())
    assert_true(VerticalAlign.bottom().is_line_relative())
    assert_false(VerticalAlign.length(4.0).is_line_relative())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
