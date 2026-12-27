# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Accessibility chunks over externally positioned text."""
from std.math import inf, isfinite
from rune_text_types.tt_direction import Direction, first_strong_char
from rune_text_types.tt_positioned import PositionedRect, PositionedText, _PositionedLine, _is_visual, same_visual_row

comptime A11Y_MAX_CHARS = 255
comptime _Neighbor = Tuple[Float32, Float32]


@fieldwise_init
struct PositionedA11yChunk(Copyable):
    var line_idx: Int
    var range: Tuple[Int, Int]
    var rect: PositionedRect
    var lengths: List[UInt8]
    var positions: List[Float32]
    var widths: List[Float32]
    var rtl: Bool
    var continues_line: Bool


def _neighbor(
    boxes: Span[PositionedRect, _], anchor: PositionedRect, mid: Float32,
    start: Int, end: Int, step: Int,
) -> Optional[_Neighbor]:
    var hi = anchor[0] + anchor[2]
    for i in range(start, end, step):
        var rect = boxes[i]
        if not _is_visual(rect):
            continue
        if not same_visual_row(anchor, rect):
            break
        var next_mid = rect[0] + rect[2] * 0.5
        if abs(next_mid - mid) > 0.01:
            var gap = max(max(rect[0] - hi, anchor[0] - (rect[0] + rect[2])), 0.0)
            return (gap, next_mid)
    return None


def char_is_rtl(text: PositionedText, line_idx: Int, ci: Int) -> Bool:
    var line = text._inner[].lines[line_idx]
    var start = Int(line.char_start)
    var end = Int(line.vis_char_end)
    if ci < start or ci >= end:
        return line.rtl
    var boxes = Span(text._inner[].rects)
    var rect = boxes[ci]
    if not _is_visual(rect):
        return line.rtl
    var mid = rect[0] + rect[2] * 0.5
    var prev = _neighbor(boxes, rect, mid, ci - 1, start - 1, -1)
    var next = _neighbor(boxes, rect, mid, ci + 1, end, 1)
    if next and (not prev or next.value()[0] <= prev.value()[0] + 1e-4):
        return next.value()[1] < mid
    if prev:
        return prev.value()[1] > mid
    var bytes = text._inner[].text.as_bytes()
    var a = Int(text._inner[].char_bytes[ci])
    var b = Int(text._inner[].char_bytes[ci + 1])
    var direction = first_strong_char(String(unsafe_from_utf8=bytes[a:b]), False)
    return direction.value() == Direction.Rtl if direction else line.rtl


def _blank_line_rect(lines: Span[_PositionedLine, _], index: Int) -> PositionedRect:
    var prev = Optional[_PositionedLine]()
    var next = Optional[_PositionedLine]()
    for i in range(index - 1, -1, -1):
        if lines[i].visual_count > 0:
            prev = lines[i]
            break
    for i in range(index + 1, len(lines)):
        if lines[i].visual_count > 0:
            next = lines[i]
            break
    if prev:
        var p = prev.value()
        var x = p.x1 if p.rtl else p.x0
        var h = max(p.y1 - p.y0, 1.0)
        if next and next.value().y0 > p.y1:
            h = max(min(next.value().y0 - p.y1, h), 1.0)
        return PositionedRect(x, p.y1, 0.0, h)
    if next:
        var n = next.value()
        var x = n.x1 if n.rtl else n.x0
        var h = max(n.y1 - n.y0, 1.0)
        return PositionedRect(x, max(n.y0 - h, 0.0), 0.0, h)
    return PositionedRect(0.0)


def _chunk_rect(text: PositionedText, line_idx: Int, start: Int, end: Int) -> PositionedRect:
    var limit = inf[DType.float32]()
    var x0 = limit
    var y0 = limit
    var x1 = -limit
    var y1 = -limit
    for i in range(start, end):
        var rect = text._inner[].rects[i]
        if _is_visual(rect):
            x0 = min(x0, rect[0])
            y0 = min(y0, rect[1])
            x1 = max(x1, rect[0] + rect[2])
            y1 = max(y1, rect[1] + rect[3])
    if isfinite(x0):
        return PositionedRect(x0, y0, max(x1 - x0, 0.0), max(y1 - y0, 0.0))
    return _blank_line_rect(Span(text._inner[].lines), line_idx)


def _run_end(
    text: PositionedText, line_idx: Int, start: Int, end: Int,
) -> Tuple[Int, Optional[Bool]]:
    var anchor = Optional[PositionedRect]()
    var rtl = Optional[Bool]()
    var ltr_edge = -inf[DType.float32]()
    var rtl_edge = inf[DType.float32]()
    var cursor = start
    while cursor < end:
        var rect = text._inner[].rects[cursor]
        if _is_visual(rect):
            if anchor and not same_visual_row(anchor.value(), rect):
                break
            var char_rtl = char_is_rtl(text, line_idx, cursor)
            if not rtl:
                anchor = rect
                rtl = char_rtl
                ltr_edge = rect[0] + rect[2]
                rtl_edge = rect[0]
            elif rtl.value() != char_rtl:
                break
            elif char_rtl:
                if rect[0] + rect[2] - 1e-3 > rtl_edge:
                    break
                rtl_edge = min(rtl_edge, rect[0])
            else:
                if rect[0] + 1e-3 < ltr_edge:
                    break
                ltr_edge = max(ltr_edge, rect[0] + rect[2])
        cursor += 1
    return (cursor, rtl)


struct PositionedA11yLines(Movable):
    var _text: PositionedText
    var _line_idx: Int
    var _char_cursor: Int
    var _continued: Bool

    def __init__(out self, text: PositionedText):
        self._text = text.copy()
        self._line_idx = 0
        self._char_cursor = 0
        self._continued = False

    def next(mut self) -> Optional[PositionedA11yChunk]:
        var line_idx = self._line_idx
        if line_idx >= self._text.line_count():
            return None
        ref inner = self._text._inner[]
        var line = inner.lines[line_idx]
        var vis_end = Int(line.vis_char_end)
        var break_bytes = Int(line.byte_end - line.vis_byte_end)
        var continues_line = self._continued
        var start = self._char_cursor
        var scan_limit = min(start + A11Y_MAX_CHARS + 1, vis_end)
        var scan = _run_end(self._text, line_idx, start, scan_limit)
        var rtl = scan[1].or_else(line.rtl)
        var rem_run = max(scan[0] - start, 0)
        var trailing_break = break_bytes > 0 and scan[0] == vis_end
        var take_vis = A11Y_MAX_CHARS
        if rem_run + Int(trailing_break) <= A11Y_MAX_CHARS:
            take_vis = rem_run
        elif rem_run == A11Y_MAX_CHARS and trailing_break:
            take_vis -= 1
        var end = start + take_vis
        var include_break = trailing_break and end == vis_end
        var byte_start = Int(inner.char_bytes[start])
        var byte_end = Int(line.byte_end if include_break else inner.char_bytes[end])
        var capacity = take_vis + Int(include_break)
        var lengths = List[UInt8](capacity=capacity)
        var positions = List[Float32](capacity=capacity)
        var widths = List[Float32](capacity=capacity)
        var rect = _chunk_rect(self._text, line_idx, start, end)
        var last_end = Float32(0.0)
        for ci in range(start, end):
            lengths.append(UInt8(inner.char_bytes[ci + 1] - inner.char_bytes[ci]))
            var r = inner.rects[ci]
            if _is_visual(r):
                var raw = rect[0] + rect[2] - (r[0] + r[2]) if rtl else r[0] - rect[0]
                var last_pos = positions[len(positions) - 1] if len(positions) != 0 else Float32(0.0)
                var pos = max(max(raw, 0.0), last_pos)
                positions.append(pos)
                widths.append(r[2])
                last_end = max(last_end, pos + r[2])
            else:
                positions.append(last_end)
                widths.append(0.0)
        if include_break:
            lengths.append(UInt8(break_bytes))
            positions.append(max(rect[2], last_end))
            widths.append(0.0)
        if end < vis_end:
            self._char_cursor = end
            self._continued = True
        else:
            self._line_idx += 1
            self._char_cursor = Int(inner.lines[self._line_idx].char_start) if self._line_idx < len(inner.lines) else 0
            self._continued = False
        return PositionedA11yChunk(line_idx, (byte_start, byte_end), rect, lengths^, positions^, widths^, rtl, continues_line)


def a11y_lines(text: PositionedText) -> PositionedA11yLines:
    return PositionedA11yLines(text)
