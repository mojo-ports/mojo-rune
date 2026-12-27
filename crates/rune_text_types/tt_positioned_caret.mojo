# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/selection.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Byte-based caret and line-edge queries over externally positioned text."""
from rune_text_types.tt_positioned import PositionedRect, PositionedText, _is_visual
from rune_text_types.tt_positioned_a11y import _blank_line_rect, char_is_rtl
from rune_unicode.utf8 import floor_boundary


def _floor_byte(text: PositionedText, byte: UInt) -> Int:
    return floor_boundary(text.text().as_bytes(), Int(min(byte, UInt(len(text)))))


def _line_index_for_byte(text: PositionedText, byte: Int) -> Int:
    ref lines = text._inner[].lines
    var start = 0
    var end = len(lines)
    while start < end:
        var mid = start + (end - start) // 2
        if Int(lines[mid].byte_end) <= byte:
            start = mid + 1
        else:
            end = mid
    return min(start, len(lines) - 1)


def _char_at_byte(text: PositionedText, byte: Int) -> Int:
    ref bytes = text._inner[].char_bytes
    var start = 0
    var end = len(bytes)
    while start < end:
        var mid = start + (end - start) // 2
        if Int(bytes[mid]) < byte:
            start = mid + 1
        else:
            end = mid
    return start


def _char_caret(text: PositionedText, line_idx: Int, ci: Int, leading: Bool) -> PositionedRect:
    var rect = text._inner[].rects[ci]
    var rtl = char_is_rtl(text, line_idx, ci)
    var x = rect[0] + rect[2] if rtl == leading else rect[0]
    return PositionedRect(x, rect[1], 0.0, rect[3])


def caret(text: PositionedText, byte: UInt) -> Optional[PositionedRect]:
    """Returns the caret bar in source coordinates at the floored UTF-8 byte offset."""
    ref geometry = text._inner[]
    if len(geometry.y_order) == 0 or len(geometry.lines) == 0:
        return None
    var at = _floor_byte(text, byte)
    var line_idx = _line_index_for_byte(text, at)
    var line = geometry.lines[line_idx]
    if line.visual_count == 0:
        return _blank_line_rect(Span(geometry.lines), line_idx)
    var ci = _char_at_byte(text, at)
    var first = Int(line.first_visual)
    var last = Int(line.last_visual)
    if ci <= first:
        return _char_caret(text, line_idx, first, True)
    if ci > last:
        return _char_caret(text, line_idx, last, False)
    if _is_visual(geometry.rects[ci]):
        return _char_caret(text, line_idx, ci, True)
    for prior in range(ci - 1, first - 1, -1):
        if _is_visual(geometry.rects[prior]):
            return _char_caret(text, line_idx, prior, False)
    return _char_caret(text, line_idx, first, True)


def line_edge(text: PositionedText, byte: UInt, end: Bool) -> UInt:
    """Returns the first byte or the end of the line excluding its line break."""
    if text.line_count() == 0:
        return 0
    var line = text._inner[].lines[_line_index_for_byte(text, _floor_byte(text, byte))]
    return UInt(line.vis_byte_end if end else line.byte_start)
