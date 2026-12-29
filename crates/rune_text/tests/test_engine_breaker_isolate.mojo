# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/breaker/isolate_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_true
from rune_text.engine.breaker.align import IsolateCursor, apply_line_l1, slice_advance
from rune_text.engine.breaker.mod import BreakParams, BreakReason, BreakerScratch, BrokenParagraph, LineConstraint, PendingItem
from rune_text.engine.shaped.mod import ShapedCluster, ShapedParagraph, ShapedRare, ShapedRun
from rune_text.engine.spans import SpanStyleMetrics
from rune_text.engine.unicode import Whitespace
from rune_text.engine.breaker.step import break_lines
from rune_text_types.engine_types import BidiLevel


def test_line_l1_resets_trailing_whitespace_and_preserves_unclosed_isolate() raises:
    var shaped = ShapedParagraph(2, BidiLevel(0), False)
    shaped.clusters.append(
        ShapedCluster.new(0, 1, 2.0, 0, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(1, 1, 1.0, 1, 1, True, Whitespace.Space, False, False, False, True)
    )
    var pending: List[PendingItem] = [PendingItem.Text(0, 0, 2, BidiLevel(1))]
    var cursor = IsolateCursor()
    assert_true(apply_line_l1(shaped, pending, BidiLevel(0), False, cursor))
    assert_equal(len(pending), 2)
    match pending[0]:
        case PendingItem.Text(_, start, end, level):
            assert_equal(start, 0)
            assert_equal(end, 1)
            assert_true(level == BidiLevel(1))
        case _:
            assert_true(False, "expected leading RTL text")
    match pending[1]:
        case PendingItem.Text(_, start, end, level):
            assert_equal(start, 1)
            assert_equal(end, 2)
            assert_true(level == BidiLevel(0))
        case _:
            assert_true(False, "expected reset trailing whitespace")

    shaped.isolate_events.append((UInt32(1), Int8(1)))
    var unclosed: List[PendingItem] = [PendingItem.Text(0, 0, 2, BidiLevel(1))]
    assert_true(apply_line_l1(shaped, unclosed, BidiLevel(0), True, cursor))
    assert_equal(len(unclosed), 1)
    match unclosed[0]:
        case PendingItem.Text(_, _, _, level):
            assert_true(level == BidiLevel(1))
        case _:
            assert_true(False, "expected unchanged text inside an unclosed isolate")


def test_explicit_newlines_keep_fractional_advances_and_trailing_empty_line() raises:
    var shaped = ShapedParagraph(4, BidiLevel(0), False)
    shaped.clusters.append(
        ShapedCluster.new(0, 1, 0.1, 0, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(1, 1, 0.2, 1, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(2, 1, 0.25, 2, 0, False, Whitespace.Newline, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(3, 1, 0.0, 3, 0, False, Whitespace.Newline, False, False, False, True)
    )
    shaped.runs.append(
        ShapedRun(0, 4, 0, 4, 0, 4, 0, 0, 12.0, 0.55, 0.0, 0, 0, 0, BidiLevel(0), False, 0)
    )
    shaped.run_style_indices.append(0)
    var scratch = BreakerScratch()
    var sink = break_lines(shaped, BreakParams.default(), scratch)
    assert_equal(len(sink.lines), 3)
    assert_true(sink.lines[0].break_reason() == BreakReason.Explicit)
    assert_true(sink.lines[1].break_reason() == BreakReason.Explicit)
    assert_true(sink.lines[2].break_reason() == BreakReason.NoBreak)
    assert_equal(sink.lines[0].advance.to_bits(), Float32(0.1 + 0.2).to_bits())
    assert_equal(sink.items[0].advance.to_bits(), Float32(0.1 + 0.2 + 0.25).to_bits())
    assert_equal(sink.lines[1].advance.to_bits(), Float32(0.0).to_bits())
    assert_equal(sink.lines[2].advance.to_bits(), Float32(0.0).to_bits())


def test_slice_advance_uses_intact_ligature_advance_and_cluster_fallback() raises:
    var shaped = ShapedParagraph(3, BidiLevel(0), False)
    shaped.clusters.append(
        ShapedCluster.new(0, 1, 5.5, 0, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(1, 1, 6.0, 1, 1, True, Whitespace.None_, False, False, True, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(2, 1, 4.1, 2, 1, True, Whitespace.None_, False, False, False, True)
    )
    var rare = ShapedRare()
    rare.ligature_advances.append((UInt32(0), Float32(12.25)))
    shaped.rare = Optional[ShapedRare](rare^)
    assert_equal(slice_advance(shaped, 0, 2), 12.25)
    assert_equal(slice_advance(shaped, 2, 3), 4.1)


def test_empty_paragraph_break_has_one_no_break_line() raises:
    var broken = BrokenParagraph.empty()
    var scratch = BreakerScratch()
    broken.rebreak_into(ShapedParagraph.empty(), BreakParams.default(), scratch)
    assert_equal(len(broken.lines), 1)
    assert_true(broken.lines[0].break_reason() == BreakReason.NoBreak)
    assert_equal(broken.lines[0].advance, 0.0)


def test_emergency_wrap_keeps_final_line_reason_and_advance() raises:
    var shaped = ShapedParagraph(4, BidiLevel(0), False)
    for byte in range(4):
        shaped.clusters.append(
            ShapedCluster.new(
                UInt32(byte), 1, 1.0, UInt32(byte), 1, True, Whitespace.None_,
                False, False, False, True,
            )
        )
    shaped.runs.append(
        ShapedRun(0, 4, 0, 4, 0, 4, 0, 0, 12.0, 4.0, 0.0, 0, 0, 0, BidiLevel(0), False, 0)
    )
    shaped.run_style_indices.append(0)
    var params = BreakParams.default()
    params.max_width = Optional[Float32](2.0)
    params.wrap_anywhere = True
    var scratch = BreakerScratch()
    var sink = break_lines(shaped, params, scratch)
    assert_equal(len(sink.lines), 2)
    assert_true(sink.lines[0].break_reason() == BreakReason.Emergency)
    assert_true(sink.lines[1].break_reason() == BreakReason.NoBreak)
    assert_equal(sink.lines[0].advance, 2.0)
    assert_equal(sink.lines[1].advance, 2.0)


def test_isolate_visits_are_linear_across_wrapped_lines() raises:
    var shaped = ShapedParagraph(128, BidiLevel(0), False)
    for byte in range(128):
        shaped.clusters.append(
            ShapedCluster.new(
                UInt32(byte), 1, 1.0, UInt32(byte), 1, True, Whitespace.None_,
                byte > 0, False, False, True,
            )
        )
    for idx in range(64):
        shaped.isolate_events.append((UInt32(idx * 2), Int8(1)))
        shaped.isolate_events.append((UInt32(idx * 2 + 1), Int8(-1)))
    shaped.runs.append(
        ShapedRun(0, 128, 0, 128, 0, 128, 0, 0, 12.0, 128.0, 0.0, 0, 0, 0, BidiLevel(0), False, 0)
    )
    shaped.run_style_indices.append(0)
    var params = BreakParams.default()
    params.max_width = Optional[Float32](16.0)
    var scratch = BreakerScratch()
    var sink = break_lines(shaped, params, scratch)
    assert_true(len(sink.lines) > 1)
    assert_true(sink.isolate_cursor.visits > 0)
    assert_true(sink.isolate_cursor.visits <= len(shaped.isolate_events))


def test_isolate_cursor_non_monotonic_backward_and_empty_queries() raises:
    var events: List[Tuple[UInt32, Int8]] = [
        (UInt32(1), Int8(-1)),
        (UInt32(2), Int8(-1)),
        (UInt32(4), Int8(1)),
        (UInt32(7), Int8(1)),
        (UInt32(10), Int8(-1)),
        (UInt32(14), Int8(-1)),
        (UInt32(18), Int8(1)),
    ]
    var cursor = IsolateCursor()
    var probe = List[PendingItem]()
    probe.append(PendingItem.Text(0, 0, 10, BidiLevel(0)))
    assert_true(not cursor.has_unclosed(List[Tuple[UInt32, Int8]](), probe))
    assert_equal(cursor.visits, 0)

    var ends: List[Int] = [3, 5, 7, 8, 15, 12, 11, 2, 19, 4]
    var expected: List[Bool] = [False, True, True, True, False, True, True, False, True, False]
    for step in range(len(ends)):
        if step == 2:
            var saved_next = cursor.next_event
            var saved_depth = cursor.depth
            var saved_visits = cursor.visits
            var empty_items = List[PendingItem]()
            var box_items = List[PendingItem]()
            box_items.append(PendingItem.Box(0, 0, BidiLevel(0), 24.0))
            assert_true(not cursor.has_unclosed(events, empty_items))
            assert_true(not cursor.has_unclosed(events, box_items))
            assert_equal(cursor.next_event, saved_next)
            assert_equal(cursor.depth, saved_depth)
            assert_equal(cursor.visits, saved_visits)
        var items = List[PendingItem]()
        items.append(PendingItem.Text(0, 0, UInt32(ends[step]), BidiLevel(0)))
        assert_equal(cursor.has_unclosed(events, items), expected[step])


def test_nested_unclosed_isolate_and_mixed_direction_line_reset() raises:
    var shaped = ShapedParagraph(4, BidiLevel(0), False)
    shaped.clusters.append(
        ShapedCluster.new(0, 1, 1.0, 0, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(1, 1, 1.0, 1, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(2, 1, 1.0, 2, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(3, 1, 1.0, 3, 1, True, Whitespace.Space, False, False, False, True)
    )
    shaped.runs.append(
        ShapedRun(0, 2, 0, 2, 0, 2, 0, 0, 12.0, 2.0, 0.0, 0, 0, 0, BidiLevel(0), False, 0)
    )
    shaped.runs.append(
        ShapedRun(2, 4, 2, 4, 2, 4, 0, 0, 12.0, 2.0, 0.0, 0, 0, 0, BidiLevel(1), False, 0)
    )
    shaped.run_style_indices.append(0)
    shaped.run_style_indices.append(0)
    shaped.isolate_events.append((UInt32(0), Int8(-1)))
    shaped.isolate_events.append((UInt32(1), Int8(1)))
    shaped.isolate_events.append((UInt32(2), Int8(1)))
    shaped.isolate_events.append((UInt32(3), Int8(-1)))

    var cursor = IsolateCursor()
    var wrapped: List[PendingItem] = [
        PendingItem.Text(0, 0, 2, BidiLevel(0)),
        PendingItem.Text(1, 2, 4, BidiLevel(1)),
    ]
    assert_true(apply_line_l1(shaped, wrapped, BidiLevel(0), True, cursor))
    assert_equal(len(wrapped), 2)
    match wrapped[1]:
        case PendingItem.Text(_, _, _, level):
            assert_true(level == BidiLevel(1))
        case _:
            assert_true(False, "expected RTL text to remain inside the nested unclosed isolate")

    # Explicit line ends apply L1 even when the isolate remains open; only its trailing space resets.
    var explicit: List[PendingItem] = [
        PendingItem.Text(0, 0, 2, BidiLevel(0)),
        PendingItem.Text(1, 2, 4, BidiLevel(1)),
    ]
    assert_true(apply_line_l1(shaped, explicit, BidiLevel(0), False, cursor))
    assert_equal(len(explicit), 3)
    match explicit[1]:
        case PendingItem.Text(_, start, end, level):
            assert_equal(start, 2)
            assert_equal(end, 3)
            assert_true(level == BidiLevel(1))
        case _:
            assert_true(False, "expected RTL content before trailing whitespace")
    match explicit[2]:
        case PendingItem.Text(_, start, end, level):
            assert_equal(start, 3)
            assert_equal(end, 4)
            assert_true(level == BidiLevel(0))
        case _:
            assert_true(False, "expected trailing whitespace reset to paragraph level")


def test_multi_span_run_emits_ordered_style_slices() raises:
    var shaped = ShapedParagraph(4, BidiLevel(0), False)
    for idx in range(4):
        shaped.clusters.append(
            ShapedCluster.new(
                UInt32(idx), 1, 1.0, UInt32(idx), 1, True, Whitespace.None_,
                False, False, False, True,
            )
        )
    shaped.runs.append(
        ShapedRun(0, 4, 0, 4, 0, 4, 0, 0, 12.0, 4.0, 0.0, 0, 0, 0, BidiLevel(0), False, 1)
    )
    shaped.run_style_indices.append(0)
    shaped.span_metrics.append(SpanStyleMetrics.default())
    shaped.span_metrics.append(SpanStyleMetrics.default())
    var rare = ShapedRare()
    rare.cluster_style_indices.append(0)
    rare.cluster_style_indices.append(1)
    rare.cluster_style_indices.append(1)
    rare.cluster_style_indices.append(0)
    shaped.rare = Optional[ShapedRare](rare^)

    var broken = BrokenParagraph.empty()
    var scratch = BreakerScratch()
    broken.rebreak_into(shaped^, BreakParams.default(), scratch)
    assert_equal(len(broken.lines), 1)
    assert_equal(len(broken.items), 3)
    assert_equal(len(broken.glyph_slices), 3)
    assert_equal(broken.glyph_slices[0].cluster_start, UInt32(0))
    assert_equal(broken.glyph_slices[0].cluster_end, UInt32(1))
    assert_equal(broken.glyph_slices[1].cluster_start, UInt32(1))
    assert_equal(broken.glyph_slices[1].cluster_end, UInt32(3))
    assert_equal(broken.glyph_slices[2].cluster_start, UInt32(3))
    assert_equal(broken.glyph_slices[2].cluster_end, UInt32(4))
    assert_equal(broken.items[0].advance, 1.0)
    assert_equal(broken.items[1].advance, 2.0)
    assert_equal(broken.items[2].advance, 1.0)
    assert_equal(broken.items[0].kind_and_meta & 0x00FF_FFFF, UInt32(0))
    assert_equal(broken.items[1].kind_and_meta & 0x00FF_FFFF, UInt32(1))
    assert_equal(broken.items[2].kind_and_meta & 0x00FF_FFFF, UInt32(0))


def test_char_cap_keeps_intact_ligature_atom_advance() raises:
    var shaped = ShapedParagraph(3, BidiLevel(0), False)
    shaped.clusters.append(
        ShapedCluster.new(0, 1, 5.5, 0, 1, True, Whitespace.None_, False, False, False, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(1, 1, 6.0, 1, 1, True, Whitespace.None_, False, False, True, True)
    )
    shaped.clusters.append(
        ShapedCluster.new(2, 1, 4.1, 2, 1, True, Whitespace.None_, False, False, False, True)
    )
    var rare = ShapedRare()
    rare.ligature_advances.append((UInt32(0), Float32(12.25)))
    shaped.rare = Optional[ShapedRare](rare^)
    shaped.runs.append(
        ShapedRun(0, 3, 0, 3, 0, 3, 0, 0, 12.0, 16.35, 0.0, 0, 0, 0, BidiLevel(0), False, 0)
    )
    shaped.run_style_indices.append(0)
    var params = BreakParams.default()
    var first = LineConstraint.default()
    first.char_cap = Optional[UInt32](2)
    params.line_constraints.append((0, 0, first))
    var second = LineConstraint.default()
    second.char_cap = Optional[UInt32](1)
    params.line_constraints.append((0, 1, second))
    var scratch = BreakerScratch()
    var sink = break_lines(shaped, params, scratch)
    assert_equal(len(sink.lines), 2)
    assert_equal(sink.lines[0].advance, 12.25)
    assert_equal(sink.lines[1].advance, 4.1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
