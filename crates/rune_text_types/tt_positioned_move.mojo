# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/selection.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Line-local hit testing and vertical caret motion for positioned text."""
from std.math import isfinite
from rune_alloc.alloc_sort import f32_sort_key
from rune_text_types.tt_positioned import PositionedRect, PositionedText, _is_visual, same_visual_row
from rune_text_types.tt_positioned_a11y import char_is_rtl
from rune_text_types.tt_positioned_caret import _floor_byte, _line_index_for_byte, caret

comptime PositionedHit = Tuple[UInt, Optional[UInt]]
comptime _Rank = Tuple[UInt64, UInt32, Int]


def _distance(lo: Float32, hi: Float32, at: Float32) -> Float32:
    return max(max(lo - at, at - hi), 0.0)


def _rank(a: Float32, b: Float32, c: Float32, index: Int) -> _Rank:
    return ((UInt64(f32_sort_key(a)) << 32) | UInt64(f32_sort_key(b)), f32_sort_key(c), index)


def _better(a: _Rank, b: _Rank) -> Bool:
    if a[0] != b[0]:
        return a[0] < b[0]
    if a[1] != b[1]:
        return a[1] < b[1]
    return a[2] < b[2]


@no_inline
def _glyph_mid(origin: Float32, width: Float32) -> Float32:
    # Keep midpoint rounding independent of the following distance subtraction.
    return origin + width * 0.5


@fieldwise_init
struct _VisualRow(Copyable, ImplicitlyCopyable):
    var start: Int
    var end: Int
    var x0: Float32
    var y0: Float32
    var x1: Float32
    var y1: Float32

    @staticmethod
    def from_rect(ci: Int, r: PositionedRect) -> _VisualRow:
        return _VisualRow(ci, ci, r[0], r[1], r[0] + r[2], r[1] + r[3])


def _next_row(rects: Span[PositionedRect, _], mut at: Int, end: Int) -> Optional[_VisualRow]:
    while at <= end and not _is_visual(rects[at]):
        at += 1
    if at > end:
        return None
    var anchor = rects[at]
    var row = _VisualRow.from_rect(at, anchor)
    at += 1
    while at <= end:
        var rect = rects[at]
        if _is_visual(rect):
            if not same_visual_row(anchor, rect):
                break
            row.end = at
            row.x0 = min(row.x0, rect[0])
            row.y0 = min(row.y0, rect[1])
            row.x1 = max(row.x1, rect[0] + rect[2])
            row.y1 = max(row.y1, rect[1] + rect[3])
        at += 1
    return row


def _seed_row(
    rects: Span[PositionedRect, _], first: Int, last: Int, x: Float32, y: Float32,
) -> Optional[_VisualRow]:
    var best = Optional[_Rank]()
    for ci in range(first, last + 1):
        var r = rects[ci]
        if _is_visual(r):
            var candidate = _rank(
                _distance(r[1], r[1] + r[3], y), abs(y - _glyph_mid(r[1], r[3])),
                _distance(r[0], r[0] + r[2], x), ci,
            )
            if not best or _better(candidate, best.value()):
                best = candidate
    if not best:
        return None
    var seed = best.value()[2]
    var at = first
    var row = _next_row(rects, at, last)
    while row:
        if row.value().start <= seed <= row.value().end:
            return row
        row = _next_row(rects, at, last)
    return _VisualRow.from_rect(seed, rects[seed])


def _neighbor_column(
    rects: Span[PositionedRect, _], first: Int, last: Int, seed: _VisualRow, x: Float32, y: Float32,
) -> _VisualRow:
    if seed.x0 <= x <= seed.x1:
        return seed
    var seed_dx = _distance(seed.x0, seed.x1, x)
    var reference_height = min(max(seed.y1 - seed.y0, 10.0), 32.0)
    var search_y = max(reference_height * 4.0, 48.0)
    var at = first
    var next = _next_row(rects, at, last)
    var best = Optional[_Rank]()
    var column = seed
    while next:
        var c = next.value()
        if c.x0 <= x <= c.x1 and not (c.x0 < seed.x1 and seed.x0 < c.x1):
            var dy = _distance(c.y0, c.y1, y)
            if dy <= search_y and (dy <= seed_dx or dy <= reference_height * 2.5):
                var candidate = _rank(dy, abs(x - (c.x0 + c.x1) * 0.5), 0.0, c.start)
                if not best or _better(candidate, best.value()):
                    best = candidate
                    column = c
        next = _next_row(rects, at, last)
    if not best:
        return seed

    var selected = column
    best = None
    at = first
    next = _next_row(rects, at, last)
    while next:
        var c = next.value()
        if c.y0 <= y <= c.y1 and c.x0 < column.x1 and column.x0 < c.x1:
            var candidate = _rank(_distance(c.x0, c.x1, x), 0.0, 0.0, c.start)
            if not best or _better(candidate, best.value()):
                best = candidate
                selected = c
        next = _next_row(rects, at, last)
    return selected


def _edge_char(rects: Span[PositionedRect, _], row: _VisualRow, left_side: Bool) -> Int:
    var seed = rects[row.start]
    var picked = row.start
    var edge = seed[0] if left_side else seed[0] + seed[2]
    for ci in range(row.start + 1, row.end + 1):
        var rect = rects[ci]
        if _is_visual(rect) and same_visual_row(seed, rect):
            var x = rect[0] if left_side else rect[0] + rect[2]
            if (left_side and x < edge) or (not left_side and x > edge):
                edge = x
                picked = ci
    return picked


def _nearest_char(
    rects: Span[PositionedRect, _], row: _VisualRow, x: Float32, y: Float32,
) -> Int:
    var seed = rects[row.start]
    var best = Optional[_Rank]()
    for ci in range(row.start, row.end + 1):
        var rect = rects[ci]
        if _is_visual(rect) and same_visual_row(seed, rect):
            var candidate = _rank(
                _distance(rect[0], rect[0] + rect[2], x),
                _distance(rect[1], rect[1] + rect[3], y),
                abs(x - _glyph_mid(rect[0], rect[2])), ci,
            )
            if not best or _better(candidate, best.value()):
                best = candidate
    return best.value()[2] if best else -1


def hit_on_line(text: PositionedText, line_idx: Int, x: Float32, y: Float32) -> PositionedHit:
    """Hits the nearest visual character within one logical line."""
    ref inner = text._inner[]
    var line = inner.lines[line_idx]
    var first = Int(line.first_visual)
    var last = Int(line.last_visual)
    if line.visual_count == 0:
        return (UInt(line.byte_start), None)
    var rects = Span(inner.rects)
    var seed = _seed_row(rects, first, last, x, y)
    if not seed:
        return (UInt(line.byte_start), None)
    var row = _neighbor_column(rects, first, last, seed.value(), x, y)
    if x <= row.x0 or x >= row.x1:
        var left_side = x <= row.x0
        var ci = _edge_char(rects, row, left_side)
        var rtl = char_is_rtl(text, line_idx, ci)
        var leading = rtl != left_side
        var start = inner.char_bytes[ci]
        var end = inner.char_bytes[ci + 1]
        if leading:
            return (UInt(line.byte_start if ci == first else start), None)
        return (UInt(line.vis_byte_end if ci == last else end), Optional[UInt](UInt(start)))
    var ci = _nearest_char(rects, row, x, y)
    if ci < 0:
        return (UInt(line.byte_start), None)
    var rect = rects[ci]
    var mid = _glyph_mid(rect[0], rect[2])
    var leading = x >= mid if char_is_rtl(text, line_idx, ci) else x <= mid
    var start = UInt(inner.char_bytes[ci])
    var end = UInt(inner.char_bytes[ci + 1])
    return (start if leading else end, Optional[UInt](start))


def move_line_strict(
    text: PositionedText, byte: UInt, down: Bool, goal_x: Optional[Float32],
) -> Optional[Tuple[UInt, Float32]]:
    if text.line_count() == 0:
        return None
    var at = _floor_byte(text, byte)
    var target = _line_index_for_byte(text, at) + (1 if down else -1)
    if target < 0 or target >= text.line_count():
        return None
    var x = Float32(0.0)
    if goal_x and isfinite(goal_x.value()):
        x = goal_x.value()
    else:
        var current = caret(text, UInt(at))
        if current:
            x = current.value()[0]
    var line = text._inner[].lines[target]
    if line.visual_count == 0:
        return (UInt(line.byte_start), x)
    return (hit_on_line(text, target, x, (line.y0 + line.y1) * 0.5)[0], x)


def edge_line_hit(text: PositionedText, x: Float32, first: Bool) -> UInt:
    if text.line_count() == 0:
        return 0
    var index = 0 if first else text.line_count() - 1
    var line = text._inner[].lines[index]
    if line.visual_count == 0 or not isfinite(x):
        return UInt(line.byte_start)
    var anchor = text._inner[].rects[Int(line.first_visual if first else line.last_visual)]
    var y = _glyph_mid(anchor[1], anchor[3]) if _is_visual(anchor) else (line.y0 + line.y1) * 0.5
    return hit_on_line(text, index, x, y)[0]
