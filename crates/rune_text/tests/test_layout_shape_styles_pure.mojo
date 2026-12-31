# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/layout/shape_styles/spans.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_true
from rune_text.layout.shape_styles.mod import FamilyStack, PillChip, ShapeScratch
from rune_text.layout.shape_styles.spans import (
    ResolvedSpanStyles,
    push_script_stack,
    resized_span_ranges,
)
from rune_text_types.tt_boxes import SpanBox, SpanBoxRun
from rune_text_types.tt_css import FontFamilyName
from rune_text_types.tt_span import LineHeightMode, Span, SpanStyle


def test_family_stack_keeps_explicit_prefix_on_append_and_copy() raises:
    var names = List[FontFamilyName]()
    names.append(FontFamilyName.named("Inter"))
    names.append(FontFamilyName.named("Noto Sans"))
    var stack = FamilyStack.from_slice(names)
    stack.set_explicit_len(1)
    stack.push(FontFamilyName.named("Symbols"))
    assert_equal(stack.len(), 3)
    assert_equal(stack.explicit_len(), 1)
    assert_equal(stack.tail_len(), 2)

    var copied = stack.copy()
    copied.push(FontFamilyName.named("Math"))
    assert_equal(copied.len(), 4)
    assert_equal(copied.explicit_len(), 1)
    assert_equal(stack.len(), 3)
    assert_true(stack.equals(stack.copy()))


def test_resized_span_ranges_require_relative_line_height_and_utf8_edges() raises:
    var text = String("aébc")
    var spans = List[Span]()
    spans.append(Span(0, 1).with_size(15.0))
    spans.append(Span(1, 3).with_size(16.0))
    spans.append(Span(2, 4).with_size(17.0))
    spans.append(Span(3, 99).with_size(18.0))
    spans.append(Span(99, 100).with_size(19.0))

    var no_relative = resized_span_ranges(text, spans, List[SpanStyle]())
    assert_equal(len(no_relative), 0)

    var styles = List[SpanStyle]()
    styles.append(SpanStyle(0, 4).line_height_mode(LineHeightMode.Relative))
    var ranges = resized_span_ranges(text, spans, styles)
    assert_equal(len(ranges), 3)
    assert_equal(ranges[0], (0, 1))
    assert_equal(ranges[1], (1, 3))
    assert_equal(ranges[2], (3, 5))

    var chips = List[PillChip]()
    chips.append(PillChip(0, 1))
    chips.append(PillChip(1, 3))
    chips.append(PillChip(0, 4))
    var boxes = List[SpanBoxRun]()
    boxes.append(SpanBoxRun(0, 3, SpanBox.new().pad_x(1.0, 2.0)))
    var no_wrap = List[Tuple[UInt32, UInt32]]()
    no_wrap.append((UInt32(0), UInt32(3)))
    no_wrap.append((UInt32(1), UInt32(4)))
    no_wrap.append((UInt32(4), UInt32(5)))
    var scratch_text = String("xé\ny")
    var scratch = ShapeScratch()
    scratch.populate_inline_extras(scratch_text, chips, boxes, no_wrap, 14.0, 2.0)
    assert_equal(len(scratch.pills), 2)
    assert_equal(scratch.pills[0].range, (0, 1))
    assert_equal(scratch.pills[1].range, (1, 3))
    assert_equal(len(scratch.padded_boxes), 1)
    assert_equal(scratch.padded_boxes[0][2], UInt32(2))
    assert_equal(scratch.padded_boxes[0][3], UInt32(4))
    assert_equal(len(scratch.no_wrap), 2)
    assert_equal(scratch.no_wrap[0], (0, 4))
    assert_equal(scratch.no_wrap[1], (4, 5))
    scratch.clear_for_reuse()
    assert_equal(len(scratch.pills), 0)
    assert_equal(len(scratch.padded_boxes), 0)
    assert_equal(len(scratch.no_wrap), 0)


def test_script_runs_merge_only_for_adjacent_shared_identity() raises:
    var names = List[FontFamilyName]()
    names.append(FontFamilyName.named("Inter"))
    var shared_a = FamilyStack.from_slice(names)
    shared_a.mark_shared(11)
    var shared_b = shared_a.copy()
    var separate = shared_a.copy()
    separate.mark_shared(12)
    var owned = shared_a.copy()
    owned.mark_shared(0)

    var resolved = ResolvedSpanStyles()
    push_script_stack(resolved, (0, 2), shared_a)
    push_script_stack(resolved, (2, 4), shared_b)
    push_script_stack(resolved, (4, 5), separate)
    push_script_stack(resolved, (5, 6), owned)
    assert_equal(len(resolved.scripts), 3)
    assert_equal(resolved.scripts[0][0], (0, 4))
    assert_equal(resolved.scripts[1][0], (4, 5))
    assert_equal(resolved.scripts[2][0], (5, 6))
    assert_equal(resolved.script_primary_lens[0], 1)

    resolved.clear()
    assert_equal(len(resolved.scripts), 0)
    assert_equal(len(resolved.script_primary_lens), 0)
    assert_true(resolved.total_capacity() <= 512)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
