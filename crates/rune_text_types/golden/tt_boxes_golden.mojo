# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/boxes.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from rune_core.color import Color
from rune_text_types.tt_boxes import CornerRadii, INLINE_BOX, SPAN_BOX, InlineAlign, InlineBox, LineWidgetHeight, SpanBox


def _next(mut state: UInt32) -> Float32:
    state = state * 1664525 + 1013904223
    return bitcast[DType.float32](state)


def _bits(value: Float32) -> UInt32:
    return bitcast[DType.uint32](value)


def main():
    print(SPAN_BOX, INLINE_BOX)
    var all_alignments = [InlineAlign.Baseline, InlineAlign.TextCenter, InlineAlign.Middle,
                          InlineAlign.TextTop, InlineAlign.TextBottom]
    var state = UInt32(44)
    for i in range(4096):
        var a = _next(state)
        var b = _next(state)
        var c = _next(state)
        var d = _next(state)
        var mode = i % 5
        var first = i % 2 == 0
        var second = i % 3 == 0
        var color = Color(a, b, c, d)
        var slot = InlineBox.new(a, b).align(all_alignments[mode]).keep_with_prev(first).keep_with_next(second)
        if first:
            slot = slot.baseline(c)
        var actual_mode = -1
        for j in range(len(all_alignments)):
            if slot.alignment() == all_alignments[j]:
                actual_mode = j
        var style = SpanBox.new().with_open_edges(first, second).with_open_edges(second, False)
        if mode == 0:
            style = style.pad(a).radius(b)
        elif mode == 1:
            style = style.pad_x(a, b).pad_y(c, d)
        elif mode == 2:
            style = style.vpad(a).corners(CornerRadii(a, b, c, d))
        if first:
            style = style.bg(color)
        style = style.border(Color(1.0, 0.0, 1.0, 1.0), 1.0).border(color, d)
        var corn = style.corner_radii()
        var bg = style.bg_color()
        var border = style.border_ring()
        print(i, _bits(slot.width()), _bits(slot.height()), actual_mode,
              Int(Bool(slot.baseline_offset())), _bits(slot.baseline_offset().or_else(0.0)),
              Int(slot.keeps_with_prev()), Int(slot.keeps_with_next()), Int(slot == slot),
              _bits(style.pad_left()), _bits(style.pad_right()), _bits(style.pad_top()), _bits(style.pad_bottom()),
              _bits(corn[0]), _bits(corn[1]), _bits(corn[2]), _bits(corn[3]),
              Int(Bool(bg)), _bits(bg.or_else(Color()).b),
              Int(Bool(border)), _bits(border.or_else((Color(), Float32(0.0)))[1]),
              Int(style.is_open_start()), Int(style.is_open_end()),
              Int(style.has_padding()), Int(style.is_painted()), Int(style.has_effect()), Int(style == style),
              Int(LineWidgetHeight.Fixed(a) == LineWidgetHeight.Fixed(a)))
