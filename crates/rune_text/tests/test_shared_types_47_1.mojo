# Shared declaration checks for rune-text plan step 47.1.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.sys import size_of
from std.testing import TestSuite, assert_equal, assert_true
from rune_text import shared_types_47_1 as shared
from rune_core.tok import OpticalSize, TextStyle
from rune_core.text import Affinity
from rune_text.engine.breaker.mod import BrokenParagraph, LineRecord
from rune_text.engine.shaped.mod import ShapedParagraph
from rune_text_types.tt_boxes import SpanBox, SpanBoxRun
from rune_text_types.tt_span import Span
from rune_text_types.tt_pill import PillChip
from rune_text_types.engine_types import BreakReason
from rune_text_types.tt_edit_hint_records import (
    DisplaySplice,
    EditHintRecord,
    EditSplice,
)


def test_keep_and_line_end_variants() raises:
    assert_true(shared.Keep.Cached != shared.Keep.Owned)
    assert_true(shared.Keep.Owned != shared.Keep.Secret)
    assert_true(shared.LineEnd.SoftWrap != shared.LineEnd.HardBreak)
    assert_true(shared.LineEnd.HardBreak != shared.LineEnd.EndOfText)
    assert_true(shared.CaretSide.Upstream != shared.CaretSide.Downstream)


def test_inside_requires_nonempty_pill_contained_by_piece() raises:
    var pill = PillChip[Int](3, 7)
    assert_true(shared.inside(pill, 3, 7))
    assert_true(shared.inside(pill, 2, 8))
    assert_true(not shared.inside(pill, 4, 8))
    assert_true(not shared.inside(pill, 2, 6))
    var empty = PillChip[Int](5, 5)
    assert_true(not shared.inside(empty, 0, 10))


def test_verified_edit_bounds_for_direct_chained_and_invalid_edits() raises:
    var direct_edit = EditSplice(1, 2, 10, 20, 6, 0, 6)
    var direct = EditHintRecord(
        0,
        0,
        9,
        2,
        20,
        Optional[DisplaySplice](),
        Optional[UInt64](),
        Optional[EditSplice](),
        Optional[EditSplice](direct_edit),
    )
    var direct_bounds = shared.verified_edit_bounds(
        1, 10, 11, direct, 17, "hello brave world"
    )
    assert_true(Bool(direct_bounds))
    assert_equal(direct_bounds.value(), (6, 5))

    var first = EditSplice(1, 2, 10, 20, 1, 1, 2)
    var second = EditSplice(2, 3, 20, 30, 8, 1, 1)
    var chained = EditHintRecord(
        0,
        0,
        9,
        3,
        30,
        Optional[DisplaySplice](),
        Optional[UInt64](),
        Optional[EditSplice](first),
        Optional[EditSplice](second),
    )
    var chained_bounds = shared.verified_edit_bounds(
        1, 10, 10, chained, 11, "abcdefghijk"
    )
    assert_true(Bool(chained_bounds))
    assert_equal(chained_bounds.value(), (1, 2))

    var bad_hash = EditHintRecord(
        0,
        0,
        9,
        2,
        21,
        Optional[DisplaySplice](),
        Optional[UInt64](),
        Optional[EditSplice](),
        Optional[EditSplice](direct_edit),
    )
    assert_true(
        not shared.verified_edit_bounds(
            1, 10, 11, bad_hash, 17, "hello brave world"
        )
    )

    var split_utf8_edit = EditSplice(1, 2, 10, 20, 1, 1, 1)
    var split_utf8 = EditHintRecord(
        0,
        0,
        9,
        2,
        20,
        Optional[DisplaySplice](),
        Optional[UInt64](),
        Optional[EditSplice](),
        Optional[EditSplice](split_utf8_edit),
    )
    assert_true(not shared.verified_edit_bounds(1, 10, 2, split_utf8, 2, "é"))


def test_line_for_cursor_respects_soft_wrap_affinity() raises:
    var layout = BrokenParagraph.empty()
    var first = LineRecord.new(
        0, 1, BreakReason.Regular, 0.0, 8.0, 14.0, 16.0
    ).with_byte_range(0, 3)
    var second = LineRecord.new(
        1, 2, BreakReason.NoBreak, 16.0, 24.0, 30.0, 16.0
    ).with_byte_range(3, 6)
    layout.lines.append(first)
    layout.lines.append(second)
    var upstream = shared.line_for_cursor(layout, 3, Affinity.Upstream)
    var downstream = shared.line_for_cursor(layout, 3, Affinity.Downstream)
    assert_true(Bool(upstream))
    assert_true(Bool(downstream))
    assert_equal(upstream.value()[0], 0)
    assert_equal(downstream.value()[0], 1)

    var explicit_layout = BrokenParagraph.empty()
    var explicit = LineRecord.new(
        0, 1, BreakReason.Explicit, 0.0, 8.0, 14.0, 16.0
    ).with_byte_range(0, 3)
    var trailing = LineRecord.new(
        1, 2, BreakReason.NoBreak, 16.0, 24.0, 30.0, 16.0
    ).with_byte_range(3, 6)
    explicit_layout.lines.append(explicit)
    explicit_layout.lines.append(trailing)
    var after_newline = shared.line_for_cursor(
        explicit_layout, 3, Affinity.Upstream
    )
    assert_true(Bool(after_newline))
    assert_equal(after_newline.value()[0], 1)


def test_layout_heap_bytes_includes_stage_one_when_present() raises:
    var layout = BrokenParagraph.empty()
    assert_equal(
        shared.layout_heap_bytes(layout),
        layout.heap_bytes() + 2 * size_of[UInt](),
    )
    var shaped = ShapedParagraph.empty()
    shaped.text_len = 3
    layout.shaped = shaped^
    assert_equal(
        shared.layout_heap_bytes(layout),
        layout.heap_bytes()
        + 2 * size_of[UInt]()
        + layout.shaped.heap_bytes()
        + 2 * size_of[UInt](),
    )


def test_plain_hit_l0_matches_exact_text_style_and_key_bits() raises:
    var style = TextStyle(12.0, 400.0)
    style.line_height = 15.0
    style.tracking = -0.0
    style.optical_size = OpticalSize.Fixed(10.0)
    style.features = "liga=0"
    var hit = shared.PlainHitL0.from_keys(
        "abc", style, 2.0, Optional[Float32](80.0), 17, 23, 29, 31
    )
    assert_true(
        hit.matches("abc", style.copy(), 2.0, Optional[Float32](80.0), 17)
    )
    assert_true(
        not hit.matches("abd", style.copy(), 2.0, Optional[Float32](80.0), 17)
    )
    assert_true(
        not hit.matches("abc", style.copy(), 2.0, Optional[Float32](81.0), 17)
    )
    assert_true(
        not hit.matches("abc", style.copy(), 2.0, Optional[Float32](80.0), 18)
    )
    var other_style = style.copy()
    other_style.tracking = 0.0
    assert_true(
        not hit.matches("abc", other_style, 2.0, Optional[Float32](80.0), 17)
    )
    hit.update("xy", style.copy(), 1.0, Optional[Float32](), 5, 7, 11, 13)
    assert_true(hit.matches("xy", style.copy(), 1.0, Optional[Float32](), 5))
    assert_equal(hit.raw_sk, UInt64(7))
    assert_equal(hit.shape_key, UInt64(11))
    assert_equal(hit.layout_key, UInt64(13))


def test_paragraph_ranges_are_clipped_and_shifted_for_isolates() raises:
    var isolates = List[Tuple[UInt32, UInt32]]()
    isolates.append((UInt32(2), UInt32(4)))

    var no_wrap = List[Tuple[UInt32, UInt32]]()
    no_wrap.append((UInt32(0), UInt32(6)))
    no_wrap.append((UInt32(7), UInt32(9)))
    var clipped_no_wrap = shared.no_wrap_ranges_in(no_wrap, 1, 6, isolates)
    assert_equal(len(clipped_no_wrap), 1)
    assert_equal(clipped_no_wrap[0], (UInt32(0), UInt32(11)))

    var spans = List[Span]()
    spans.append(Span(1, 5).with_italic())
    spans.append(Span(7, 9))
    var clipped_spans = shared.spans_in(spans, 2, 6, isolates, False)
    assert_equal(len(clipped_spans), 1)
    assert_equal(clipped_spans[0].start, UInt32(0))
    assert_equal(clipped_spans[0].end, UInt32(6))
    assert_true(clipped_spans[0].italic)

    var pills = List[PillChip[Int]]()
    pills.append(PillChip[Int](2, 4))
    pills.append(PillChip[Int](1, 7))
    var clipped_pills = shared.pills_in(pills, 0, 6, isolates)
    assert_equal(len(clipped_pills), 1)
    assert_equal(clipped_pills[0].start, UInt32(5))
    assert_equal(clipped_pills[0].end, UInt32(7))

    var boxes = List[SpanBoxRun]()
    boxes.append(SpanBoxRun(0, 5, SpanBox.new().pad_x(2.0, 3.0)))
    var clipped_boxes = shared.span_boxes_in(
        boxes, 1, 4, List[Tuple[UInt32, UInt32]]()
    )
    assert_equal(len(clipped_boxes), 1)
    assert_equal(clipped_boxes[0].start, UInt32(0))
    assert_equal(clipped_boxes[0].end, UInt32(3))
    assert_equal(clipped_boxes[0].style.pad_left(), 0.0)
    assert_equal(clipped_boxes[0].style.pad_right(), 0.0)
    assert_true(clipped_boxes[0].style.is_open_start())
    assert_true(clipped_boxes[0].style.is_open_end())


def test_top_two_width_tracks_strict_second_and_max_count() raises:
    var widths = shared.Top2Width.default()
    widths.push(3.0)
    widths.push(7.0)
    widths.push(5.0)
    widths.push(7.0)
    assert_equal(widths.max, 7.0)
    assert_equal(widths.second, 5.0)
    assert_equal(widths.max_count, 2)


def test_measured_text_bounds_ignore_negative_and_nonfinite_values() raises:
    var measured = shared.MeasuredText()
    var empty_line = shared.MeasuredLine(
        shared.ByteRange(0, 0),
        shared.LineEnd.EndOfText,
        2.0,
        4.0,
        5.0,
        -1.0,
        7.0,
        List[shared.VisualCluster](),
        List[shared.CaretStop](),
    )
    measured.lines.append(empty_line^)
    assert_true(not measured.is_empty())
    assert_equal(measured.width(), 0.0)
    assert_equal(measured.full_width(), 7.0)
    assert_equal(measured.height(), 6.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
