# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/selection.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Selection rectangles over externally positioned text."""
from std.builtin.swap import swap
from rune_text_types.tt_positioned import PositionedRect, PositionedText, _is_visual
from rune_text_types.tt_positioned_caret import _char_at_byte, _floor_byte, _line_index_for_byte
from rune_unicode.utf8 import ceil_boundary


struct _LineBoxes:
    var first: Optional[PositionedRect]
    var extra: List[PositionedRect]

    def __init__(out self):
        self.first = None
        self.extra = List[PositionedRect]()

    def count(self) -> Int:
        return Int(Bool(self.first)) + len(self.extra)

    def clear(mut self):
        self.first = None
        self.extra.clear()

    def push(mut self, rect: PositionedRect):
        if self.first:
            self.extra.append(rect)
        else:
            self.first = rect

    def get(self, index: Int) -> PositionedRect:
        return self.first.value() if index == 0 else self.extra[index - 1]

    def set(mut self, index: Int, rect: PositionedRect):
        if index == 0:
            self.first = rect
        else:
            self.extra[index - 1] = rect


def _extent(value: Float64) -> Float32:
    return Float32(min(max(value, 0.0), Float64(Float32.max_finite)))


def _coordinate(value: Float64) -> Float32:
    var limit = Float64(Float32.max_finite)
    return Float32(min(max(value, -limit), limit))


def _span_box(edges: PositionedRect) -> PositionedRect:
    return PositionedRect(
        edges[0], edges[1],
        _extent(Float64(edges[2]) - Float64(edges[0])),
        _extent(Float64(edges[3]) - Float64(edges[1])),
    )


def _clamp_pair(mut prev: PositionedRect, mut curr: PositionedRect):
    var px0 = Float64(prev[0])
    var py0 = Float64(prev[1])
    var px1 = px0 + Float64(prev[2])
    var py1 = py0 + Float64(prev[3])
    var cx0 = Float64(curr[0])
    var cy0 = Float64(curr[1])
    var cx1 = cx0 + Float64(curr[2])
    var cy1 = cy0 + Float64(curr[3])
    if not (px0 < cx1 and px1 > cx0):
        return
    if py0 < cy0 and py1 > cy0:
        var split = 0.5 * (min(py1, cy1) + cy0)
        prev[3] = _extent(split - py0)
        curr[1] = _coordinate(split)
        curr[3] = _extent(cy1 - split)
    elif cy0 < py0 and cy1 > py0:
        var split = 0.5 * (min(cy1, py1) + py0)
        curr[3] = _extent(split - cy0)
        prev[1] = _coordinate(split)
        prev[3] = _extent(py1 - split)


def _clamp_line_boxes(mut prev: _LineBoxes, mut curr: _LineBoxes):
    for i in range(prev.count()):
        var p = prev.get(i)
        if not _is_visual(p):
            continue
        for j in range(curr.count()):
            if p[3] <= 0.0:
                break
            var c = curr.get(j)
            if _is_visual(c):
                _clamp_pair(p, c)
                curr.set(j, c)
        prev.set(i, p)


def _collect_line(
    rects: Span[PositionedRect, _], offsets: Span[UInt32, _],
    start: Int, end: Int, first: Int, last: Int, mut line: _LineBoxes,
):
    var pending = Optional[PositionedRect]()
    for ci in range(first, last):
        var rect = rects[ci]
        if Int(offsets[ci + 1]) <= start or Int(offsets[ci]) >= end or not _is_visual(rect):
            continue
        var incoming = PositionedRect(rect[0], rect[1], rect[0] + rect[2], rect[1] + rect[3])
        if pending:
            var current = pending.value()
            var v_overlap = min(current[3], incoming[3]) > max(current[1], incoming[1])
            var h_gap = max(Float64(incoming[0]) - Float64(current[2]), Float64(current[0]) - Float64(incoming[2]))
            var max_height = max(Float64(current[3]) - Float64(current[1]), Float64(incoming[3]) - Float64(incoming[1]))
            if v_overlap and h_gap <= max_height * 2.0:
                pending = PositionedRect(
                    min(current[0], incoming[0]), min(current[1], incoming[1]),
                    max(current[2], incoming[2]), max(current[3], incoming[3]),
                )
                continue
            line.push(_span_box(current))
        pending = incoming
    if pending:
        line.push(_span_box(pending.value()))


def _visit[S: AnyType](
    boxes: _LineBoxes, mut state: S, visit: def(mut S, PositionedRect) thin -> None,
):
    for i in range(boxes.count()):
        var rect = boxes.get(i)
        if _is_visual(rect):
            visit(state, rect)


def for_each_range_box[S: AnyType](
    text: PositionedText, a: UInt, b: UInt, mut state: S, visit: def(mut S, PositionedRect) thin -> None,
):
    """Visits merged source-space rectangles, rounding partial UTF-8 endpoints outward."""
    ref geometry = text._inner[]
    var start = _floor_byte(text, a)
    var end = ceil_boundary(text.text().as_bytes(), Int(min(b, UInt(len(text)))))
    if start >= end or len(geometry.lines) == 0:
        return
    var first_line = _line_index_for_byte(text, start)
    var prev = _LineBoxes()
    var curr = _LineBoxes()
    var rects = Span(geometry.rects)
    var offsets = Span(geometry.char_bytes)
    for i in range(first_line, len(geometry.lines)):
        var line = geometry.lines[i]
        var line_start = Int(line.byte_start)
        var line_end = Int(line.vis_byte_end)
        if line_start >= end:
            break
        if line.visual_count == 0 or start >= line_end:
            continue
        var first = Int(line.first_visual)
        var last = Int(line.last_visual) + 1
        if start > line_start:
            first = min(max(_char_at_byte(text, start), first), last)
        if end < line_end:
            last = min(_char_at_byte(text, end), last)
        curr.clear()
        _collect_line(rects, offsets, start, end, first, last, curr)
        if curr.count() == 0:
            continue
        if prev.count() != 0:
            _clamp_line_boxes(prev, curr)
            _visit(prev, state, visit)
        swap(prev, curr)
    _visit(prev, state, visit)


def _append_box(mut boxes: List[PositionedRect], rect: PositionedRect):
    boxes.append(rect)


def range_boxes(text: PositionedText, start: UInt, end: UInt) -> List[PositionedRect]:
    var boxes = List[PositionedRect]()
    for_each_range_box(text, start, end, boxes, _append_box)
    return boxes^
