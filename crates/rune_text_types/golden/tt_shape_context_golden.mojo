# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/hash.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from rune_core.color import Color
from rune_text_types.engine_types import ByteTag, Feature
from rune_text_types.tt_boxes import InlineAlign, InlineBox, InlineBoxRun, LineWidgetRun, SpanBox, SpanBoxRun
from rune_text_types.tt_locale import language_parse
from rune_text_types.tt_shape_context import *
from rune_text_types.tt_span import LineHeightMode, SpanFamily, SpanStyle
from rune_text_types.tt_text_input import ByteRange, MonoTabColumns


def _next(mut state: UInt64) -> UInt64:
    state = state * 6364136223846793005 + 1
    return state


def _float(mut state: UInt64) -> Float32:
    return bitcast[DType.float32](UInt32(_next(state) >> 32))


def main():
    var heights = [LineHeightMode.Relative, LineHeightMode.Absolute, LineHeightMode.FontMetrics, LineHeightMode.TopAligned]
    var aligns = [InlineAlign.Baseline, InlineAlign.TextCenter, InlineAlign.Middle, InlineAlign.TextTop, InlineAlign.TextBottom]
    var langs: List[String] = ["en-US", "und", "yue-Hant-419", "pt-br", "fr", "bad-"]
    var state = UInt64(44)
    for i in range(4096):
        var key = _next(state)
        var a = _float(state)
        var b = _float(state)
        var c = _float(state)
        var d = _float(state)
        var mode = heights[i % len(heights)]
        var language = language_parse(langs[i % len(langs)])
        var tag = ByteTag(UInt8(i % 256), UInt8((i // 16) % 256), 255, 0)
        var features = List[Feature]()
        if i & 1 != 0:
            features.append(Feature(tag, UInt16(i)))
            features.append(Feature(ByteTag(108, 105, 103, 97), 0))
        var style = SpanStyle(2, 15 if i % 11 != 0 else 2)
        if i & 2 != 0:
            if i % 3 == 0:
                style = (style^).family(SpanFamily.Named("Noto É"))
            elif i % 3 == 1:
                style = (style^).family(SpanFamily.Mono())
            else:
                style = (style^).family(SpanFamily.SystemMono())
        if i & 4 != 0:
            style = (style^).features(features)
        if i & 8 != 0:
            style = (style^).baseline_offset(a)
        if i & 16 != 0:
            style = (style^).expand_line_height(i & 32 != 0)
        if i & 32 != 0:
            style = (style^).line_height_mode(mode)
        if i & 64 != 0:
            style = (style^).letter_spacing(b)
        if i & 128 != 0:
            style = (style^).lang(langs[i % len(langs)])
        var styles: List[SpanStyle] = [style^, SpanStyle(0, 2)]

        var box = SpanBox().bg(Color(0, 0.5, 1, 1)).vpad(c)
        if i & 256 != 0:
            box = box.pad_x(a, b)
        var boxes: List[SpanBoxRun] = [SpanBoxRun(1, 23, box)]
        var inlines = List[InlineBoxRun]()
        if i & 512 != 0:
            var slot = InlineBox(a, b).align(aligns[i % len(aligns)]).keep_with_prev(i % 3 == 0).keep_with_next(i % 4 == 1)
            if i % 5 == 0:
                slot = slot.baseline(d)
            inlines.append(InlineBoxRun(14, slot, UInt32(i)))
        var widgets = List[LineWidgetRun]()
        if i & 1024 != 0:
            widgets.append(LineWidgetRun(22, d, UInt32(i), i % 3 == 0))
        var ranges = List[ByteRange]()
        if i & 2048 != 0:
            ranges.append((UInt32(4), UInt32(4)))
            if i % 3 == 0:
                ranges.append((UInt32(5), UInt32(12)))
        var columns = MonoTabColumns.new(UInt8(i % 255 + 1)).value()
        print(i, mix_span_boxes(key, Span(boxes)), mix_span_styles(key, Span(styles)),
              mix_element_features(key, Span(features)), mix_family_features_hash(key, UInt64(i)),
              mix_mono_tab_columns(key, columns), mix_line_height_mode(key, mode), mix_language(key, language),
              mix_no_wrap_ranges(key, Span(ranges)), mix_inline_boxes(key, Span(inlines)), mix_line_widgets(key, Span(widgets)))
