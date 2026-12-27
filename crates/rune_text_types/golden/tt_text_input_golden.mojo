# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/spec.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.engine_types import BaseDirection, ByteTag, Feature
from rune_core.tok import TextStyle
from rune_text_types.tt_block import Block
from rune_text_types.tt_boxes import InlineBox, InlineBoxRun, LineWidgetRun, SpanBox, SpanBoxRun
from rune_text_types.tt_direction import Flow, TextDir
from rune_text_types.tt_locale import language_parse
from rune_text_types.tt_pill import PillChip
from rune_text_types.tt_span import LineHeightMode, Span as TextSpan, SpanStyle
from rune_text_types.tt_spec import HangingIndent, LineLayout
from rune_text_types.tt_text_input import ByteRange, MonoTabColumns, TextInput


def _flow(f: Flow) -> Int:
    return Int(f == Flow.Rtl)


def _direction(dir: TextDir) -> Int:
    match dir:
        case TextDir.Auto():
            return 0
        case TextDir.Fixed(f):
            return 1 + _flow(f)
        case TextDir.Plaintext(f):
            return 4 + _flow(f.value()) if f else 3
        case TextDir.ByteOrder():
            return 6


def _format(t: TextInput[Int]) -> String:
    var base = t.base()
    var pf = t.paragraphs_flow()
    var derived = 0 if base == BaseDirection.Auto else 1 if base == BaseDirection.Ltr else 2
    var value = String(t.content.byte_length()) + "|" + String(_direction(t.dir))
    value += "|" + String(derived) + "|" + String(_flow(t.plaintext_flow()))
    value += "|" + String(_flow(pf.value()) if pf else -1) + "|" + String(Int(t.is_byte_order()))
    value += "|" + String(t.mono_tab_columns.get()) + "|" + String(t.shape_key.or_else(0))
    value += "|" + String(Int(t.pretty)) + String(Int(t.total_fit)) + String(Int(t.wrap_anywhere))
    value += String(Int(t.redacted)) + String(Int(t.masked_display)) + String(Int(t.by_line)) + String(Int(t.by_paragraph))
    value += "|" + String(len(t.spans)) + String(len(t.blocks)) + String(len(t.pills)) + String(len(t.span_boxes))
    value += String(len(t.inline_boxes)) + String(len(t.line_widgets)) + String(len(t.no_wrap_ranges))
    value += String(len(t.span_styles)) + String(len(t.element_features)) + String(len(t.line_layouts))
    value += "|" + String(t.code_block.digits_override) + "|" + String(Int(t.line_height_mode == LineHeightMode.Absolute))
    value += "|" + String(Int(t.text_indent)) + "|" + String(Int(t.style.weight))
    if len(t.inline_boxes) > 0:
        value += "|" + String(t.inline_boxes[0].child)
    if len(t.line_widgets) > 0:
        value += "|" + String(t.line_widgets[0].child)
    if len(t.no_wrap_ranges) > 0:
        value += "|" + String(t.no_wrap_ranges[0][1])
    if t.language:
        value += "|" + t.language.value().as_str()
    return value^


def main():
    var texts: List[String] = ["", "123", "abc", "אב", "١٢٣", "\nא", "\u2068א\u2069a", "باب x", "é🙂", "🙂א", "\u2067א"]
    var directions = [
        TextDir.Auto(), TextDir.Fixed(Flow.Ltr), TextDir.Fixed(Flow.Rtl),
        TextDir.Plaintext(None), TextDir.Plaintext(Flow.Ltr), TextDir.Plaintext(Flow.Rtl), TextDir.ByteOrder(),
    ]
    for i in range(4096):
        var text = texts[i % len(texts)].copy()
        var cut_text = texts[(i * 3 + 2) % len(texts)].copy()
        var input = TextInput[Int].plain(text^, [], TextStyle(12, Float32(100 + i % 7 * 100)))
        var defaults = _format(input)
        input.dir = directions[(i // len(texts)) % len(directions)]
        input.pretty = i & 1 != 0
        input.total_fit = i & 2 != 0
        input.wrap_anywhere = i & 4 != 0
        input.redacted = i & 8 != 0
        input.masked_display = i & 16 != 0
        input.by_line = i & 32 != 0
        input.by_paragraph = i & 64 != 0
        if i & 128 != 0:
            input.line_height_mode = LineHeightMode.Absolute
            input.mono_tab_columns = MonoTabColumns.new(UInt8(i % 255 + 1)).value()
            input.text_indent = Float32(i % 37)
            input.hanging_indent = HangingIndent.Chars(3)
        if i & 256 != 0:
            input.blocks.append(Block.Code())
            input.code_block = input.code_block.with_digits(4)
            input.line_widgets.append(LineWidgetRun(2, 5, 17, False))
            input.element_features.append(Feature(ByteTag(116, 110, 117, 109), 1))
            input.line_layouts.append(LineLayout(1, 2, True))
        if i & 512 != 0:
            input.language = language_parse("en-US")
            input.shape_key = UInt64(i * 5)
        input.spans.append(TextSpan(0, 2))
        input.pills.append(PillChip[Int](0, 2))
        var configured = _format(input)
        var ranges: List[ByteRange] = [(UInt32(0), UInt32(3))]
        var cut = (input^).cut(cut_text^, [TextSpan(0, 1)], [], [SpanBoxRun(0, 2, SpanBox())],
                               [InlineBoxRun(1, InlineBox(2, 3), 23)], ranges^, [SpanStyle(0, 2)])
        print(i, defaults, configured, _format(cut))
