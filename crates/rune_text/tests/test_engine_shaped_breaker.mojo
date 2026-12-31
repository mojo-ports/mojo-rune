# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaped_tests.rs (BrokenParagraph parity slices)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_true
from rune_text.engine.breaker.mod import (
    BreakParams,
    BreakReason,
    BreakerScratch,
    BrokenParagraph,
)
from rune_text.engine.shaped.mod import (
    RUN_FLAG_HAS_MULTI_SPAN,
    ShapedCluster,
    ShapedParagraph,
    ShapedParagraphBuilder,
    ShapedRun,
)
from rune_text.engine.spans import SpanStyleMetrics
from rune_text.engine.unicode import Whitespace
from rune_text_types.engine_types import BidiLevel, InlineBox


def _shape(
    advances: Span[Float32, _], spaces: Span[Whitespace, _]
) -> ShapedParagraph:
    var shaped = ShapedParagraph(UInt32(len(advances)), BidiLevel(0), False)
    var total = Float32(0.0)
    var glyph_count = UInt32(0)
    for i in range(len(advances)):
        var inline = spaces[i] != Whitespace.Newline
        var glyph_len = UInt8(1) if inline else UInt8(0)
        shaped.clusters.append(
            ShapedCluster.new(
                UInt32(i),
                UInt16(1),
                advances[i],
                glyph_count,
                glyph_len,
                inline,
                spaces[i],
                False,
                False,
                False,
                True,
            )
        )
        if inline:
            glyph_count += 1
        total += advances[i]
    if len(advances) > 0:
        shaped.runs.append(
            ShapedRun(
                0,
                UInt32(len(advances)),
                0,
                UInt32(len(advances)),
                0,
                glyph_count,
                0,
                0,
                12.0,
                total,
                0.0,
                0,
                0,
                0,
                BidiLevel(0),
                False,
                0,
            )
        )
        shaped.run_style_indices.append(0)
    return shaped^


def _multi_span_shape(slow: Bool) -> ShapedParagraph:
    var builder = ShapedParagraphBuilder(7, BidiLevel(0), False)
    var advances: List[Float32] = [1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0]
    var spaces: List[Whitespace] = [
        Whitespace.None_,
        Whitespace.Space,
        Whitespace.None_,
        Whitespace.Space,
        Whitespace.None_,
        Whitespace.Space,
        Whitespace.None_,
    ]
    for i in range(7):
        builder.clusters.append(
            ShapedCluster.new(
                UInt32(i),
                UInt16(1),
                advances[i],
                UInt32(i),
                UInt8(1),
                True,
                spaces[i],
                False,
                False,
                False,
                True,
            )
        )
        builder.cluster_style_indices.append(
            UInt32(0) if i < 2 or i >= 4 else UInt32(1)
        )
    builder.has_multi_span_cluster = True
    builder.span_metrics.append(SpanStyleMetrics.default())
    builder.span_metrics.append(SpanStyleMetrics.default())
    builder.style_span_ids.append(0)
    builder.style_span_ids.append(1)
    builder.runs.append(
        ShapedRun(
            0,
            4,
            0,
            4,
            0,
            4,
            0,
            0,
            12.0,
            4.0,
            0.0,
            0,
            0,
            0,
            BidiLevel(0),
            False,
            RUN_FLAG_HAS_MULTI_SPAN,
        )
    )
    var second_flags = RUN_FLAG_HAS_MULTI_SPAN if slow else UInt16(0)
    builder.runs.append(
        ShapedRun(
            4,
            7,
            4,
            7,
            4,
            7,
            0,
            1,
            12.0,
            3.0,
            0.0,
            1,
            0,
            0,
            BidiLevel(0),
            False,
            second_flags,
        )
    )
    builder.run_style_indices.append(0)
    builder.run_style_indices.append(1)
    builder.expected_clusters = 7
    var boxes: List[InlineBox] = [
        InlineBox.new(1, 0, 1.0, 1.0),
        InlineBox.new(2, 7, 1.0, 1.0),
    ]
    return builder.finish(boxes)


def test_broken_paragraph_empty_and_synthetic_word_track_retained_heap() raises:
    var scratch = BreakerScratch()
    var broken = BrokenParagraph.empty()
    broken.rebreak_into(ShapedParagraph.empty(), BreakParams.default(), scratch)
    assert_equal(len(broken.lines), 1)
    assert_equal(broken.lines.capacity(), 1)
    assert_true(broken.lines[0].break_reason() == BreakReason.NoBreak)
    assert_equal(len(broken.items), 0)
    assert_equal(len(broken.glyph_slices), 0)
    assert_equal(len(broken.line_extras), 0)
    var retained = broken.heap_bytes()
    assert_true(retained > 0)
    broken.clear()
    assert_equal(len(broken.lines), 0)
    assert_equal(broken.lines.capacity(), 1)
    assert_equal(broken.heap_bytes(), retained)

    var advances: List[Float32] = [1.0, 1.0, 1.0, 1.0, 1.0, 1.0]
    var spaces: List[Whitespace] = [
        Whitespace.None_,
        Whitespace.None_,
        Whitespace.None_,
        Whitespace.None_,
        Whitespace.None_,
        Whitespace.None_,
    ]
    broken.rebreak_into(_shape(advances, spaces), BreakParams.default(), scratch)
    assert_equal(len(broken.lines), 1)
    assert_equal(broken.lines[0].byte_start, UInt32(0))
    assert_equal(broken.lines[0].byte_end, UInt32(6))
    assert_equal(len(broken.items), 1)
    assert_equal(len(broken.glyph_slices), 1)
    assert_true(broken.heap_bytes() > retained)


def test_synthetic_explicit_lines_keep_ranges_and_trailing_empty_line() raises:
    var advances: List[Float32] = [1.0, 0.0, 2.0, 0.0, 3.0]
    var spaces: List[Whitespace] = [
        Whitespace.None_,
        Whitespace.Newline,
        Whitespace.None_,
        Whitespace.Newline,
        Whitespace.None_,
    ]
    var broken = BrokenParagraph.empty()
    var scratch = BreakerScratch()
    broken.rebreak_into(_shape(advances, spaces), BreakParams.default(), scratch)
    assert_equal(len(broken.lines), 3)
    assert_true(broken.lines[0].break_reason() == BreakReason.Explicit)
    assert_true(broken.lines[1].break_reason() == BreakReason.Explicit)
    assert_true(broken.lines[2].break_reason() == BreakReason.NoBreak)
    assert_equal(broken.lines[0].byte_start, UInt32(0))
    assert_equal(broken.lines[0].byte_end, UInt32(2))
    assert_equal(broken.lines[1].byte_start, UInt32(2))
    assert_equal(broken.lines[1].byte_end, UInt32(4))
    assert_equal(broken.lines[2].byte_start, UInt32(4))
    assert_equal(broken.lines[2].byte_end, UInt32(5))
    assert_true(broken.heap_bytes() > 0)


def test_synthetic_multi_span_and_slow_breaker_keep_inline_order() raises:
    for width in [None, Optional[Float32](4.0), Optional[Float32](8.0)]:
        var params = BreakParams.default()
        params.max_width = width
        var fast = BrokenParagraph.empty()
        var slow = BrokenParagraph.empty()
        var fast_scratch = BreakerScratch()
        var slow_scratch = BreakerScratch()
        fast.rebreak_into(_multi_span_shape(False), params, fast_scratch)
        slow.rebreak_into(_multi_span_shape(True), params, slow_scratch)
        assert_equal(len(fast.lines), len(slow.lines))
        assert_equal(len(fast.items), len(slow.items))
        assert_equal(len(fast.glyph_slices), len(slow.glyph_slices))
        assert_equal(fast.shaped.logical_item_count(), slow.shaped.logical_item_count())
        for i in range(len(fast.lines)):
            assert_equal(fast.lines[i].byte_start, slow.lines[i].byte_start)
            assert_equal(fast.lines[i].byte_end, slow.lines[i].byte_end)
            assert_equal(fast.lines[i].advance.to_bits(), slow.lines[i].advance.to_bits())
        for i in range(len(fast.items)):
            assert_equal(fast.items[i].x.to_bits(), slow.items[i].x.to_bits())
            assert_equal(fast.items[i].advance.to_bits(), slow.items[i].advance.to_bits())
        for i in range(len(fast.glyph_slices)):
            assert_equal(fast.glyph_slices[i].cluster_start, slow.glyph_slices[i].cluster_start)
            assert_equal(fast.glyph_slices[i].cluster_end, slow.glyph_slices[i].cluster_end)
        assert_equal(fast.shaped.inline_boxes[0].inline_box.id, 1)
        assert_equal(fast.shaped.inline_boxes[1].inline_box.id, 2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
