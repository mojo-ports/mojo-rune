# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/selection.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Page-level hit testing with a vertical index over positioned text."""
from std.math import inf, isfinite
from rune_text_types.tt_positioned import PositionedText, _PositionedLine, _YLineEntry, _is_visual
from rune_text_types.tt_positioned_a11y import char_is_rtl
from rune_text_types.tt_positioned_move import PositionedHit, _Rank, _better, _distance, _glyph_mid, _rank, hit_on_line


def _y_start_limit(order: Span[_YLineEntry, _], y: Float32) -> Int:
    var lo = 0
    var hi = len(order)
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        if order[mid].y0 <= y:
            lo = mid + 1
        else:
            hi = mid
    return lo


def _y_end_limit(order: Span[_YLineEntry, _], upper: Int, y: Float32) -> Int:
    var lo = 0
    var hi = upper
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        if order[mid].max_y1 < y:
            lo = mid + 1
        else:
            hi = mid
    return lo


@no_inline
def _square(value: Float32) -> Float32:
    # The Rust ranking uses two rounded squares before adding them.
    return value * value


def _exact_char(
    text: PositionedText, lo: Int, hi: Int, x: Float32, y: Float32,
) -> Optional[PositionedHit]:
    ref inner = text._inner[]
    var best = Optional[_Rank]()
    var best_char = -1
    for j in range(lo, hi):
        var entry = inner.y_order[j]
        if entry.y1 < y:
            continue
        var li = Int(entry.line_idx)
        var line = inner.lines[li]
        if x < line.x0 or x > line.x1:
            continue
        for ci in range(Int(line.first_visual), Int(line.last_visual) + 1):
            var r = inner.rects[ci]
            if not _is_visual(r) or not (r[0] <= x <= r[0] + r[2] and r[1] <= y <= r[1] + r[3]):
                continue
            var candidate = _rank(abs(y - _glyph_mid(r[1], r[3])), abs(x - _glyph_mid(r[0], r[2])), 0.0, li)
            if not best or _better(candidate, best.value()) or (candidate == best.value() and ci < best_char):
                best = candidate
                best_char = ci
    if best_char < 0:
        return None
    var r = inner.rects[best_char]
    var mid = _glyph_mid(r[0], r[2])
    var leading = x >= mid if char_is_rtl(text, best.value()[2], best_char) else x <= mid
    var start = UInt(inner.char_bytes[best_char])
    var end = UInt(inner.char_bytes[best_char + 1])
    return (start if leading else end, Optional[UInt](start))


def _min_character_distance(text: PositionedText, line: _PositionedLine, x: Float32, y: Float32) -> Float32:
    var best = inf[DType.float32]()
    for ci in range(Int(line.first_visual), Int(line.last_visual) + 1):
        var r = text._inner[].rects[ci]
        if _is_visual(r):
            var dx = _distance(r[0], r[0] + r[2], x)
            var dy = _distance(r[1], r[1] + r[3], y)
            best = min(best, _square(dx) + _square(dy))
    return best


def _line_in_y_band(
    text: PositionedText, lo: Int, hi: Int, x: Float32, y: Float32,
) -> Tuple[Optional[Int], Optional[Int]]:
    ref inner = text._inner[]
    var exact = Optional[_Rank]()
    var nearby = Optional[_Rank]()
    for j in range(lo, hi):
        var entry = inner.y_order[j]
        if entry.y1 < y:
            continue
        var li = Int(entry.line_idx)
        var line = inner.lines[li]
        if line.x0 <= x <= line.x1:
            var candidate = _rank(_min_character_distance(text, line, x, y), 0.0, 0.0, li)
            if not exact or _better(candidate, exact.value()):
                exact = candidate
        else:
            var candidate = _rank(
                _distance(line.x0, line.x1, x), abs(y - (line.y0 + line.y1) * 0.5), 0.0, li,
            )
            if not nearby or _better(candidate, nearby.value()):
                nearby = candidate
    var exact_line = Optional[Int](exact.value()[2]) if exact else Optional[Int]()
    var nearby_line = Optional[Int](nearby.value()[2]) if nearby else Optional[Int]()
    return (exact_line, nearby_line)


def _column_match(
    text: PositionedText, band_idx: Int, lo: Int, hi: Int, x: Float32, y: Float32,
) -> Int:
    ref inner = text._inner[]
    var order = Span(inner.y_order)
    var band = inner.lines[band_idx]
    var band_dx = _distance(band.x0, band.x1, x)
    var ref_height = min(max(band.y1 - band.y0, 10.0), 32.0)
    var search_y = max(ref_height * 4.0, 48.0)
    var search_hi = _y_start_limit(order, y + search_y)
    var search_lo = _y_end_limit(order, search_hi, y - search_y)
    var best = Optional[_Rank]()
    for j in range(search_lo, search_hi):
        var entry = order[j]
        if entry.y1 < y - search_y:
            continue
        var li = Int(entry.line_idx)
        var line = inner.lines[li]
        if x < line.x0 or x > line.x1 or (line.x0 < band.x1 and band.x0 < line.x1):
            continue
        var dy = _distance(line.y0, line.y1, y)
        if dy > search_y or (dy > band_dx and dy > ref_height * 2.5):
            continue
        var candidate = _rank(dy, abs(x - (line.x0 + line.x1) * 0.5), 0.0, li)
        if not best or _better(candidate, best.value()):
            best = candidate
    if not best:
        return band_idx
    var column_idx = best.value()[2]
    var column = inner.lines[column_idx]
    var same_column = Optional[_Rank]()
    for j in range(lo, hi):
        var entry = order[j]
        if entry.y1 < y:
            continue
        var li = Int(entry.line_idx)
        var line = inner.lines[li]
        if line.x0 < column.x1 and column.x0 < line.x1:
            var candidate = _rank(_distance(line.x0, line.x1, x), 0.0, 0.0, li)
            if not same_column or _better(candidate, same_column.value()):
                same_column = candidate
    return same_column.value()[2] if same_column else column_idx


def _consider_nearest(
    lines: Span[_PositionedLine, _], li: Int, dy: Float32, x: Float32,
    mut best: _Rank, mut best_distance: Float32,
):
    var line = lines[li]
    var dx = _distance(line.x0, line.x1, x)
    var d2 = _square(dx) + _square(dy)
    var candidate = _rank(d2, dy, dx, li)
    if _better(candidate, best):
        best = candidate
        best_distance = d2


def _nearest_visual_line(text: PositionedText, hi: Int, x: Float32, y: Float32) -> Int:
    ref inner = text._inner[]
    var order = Span(inner.y_order)
    var lines = Span(inner.lines)
    var best_distance = inf[DType.float32]()
    var best = _rank(best_distance, best_distance, best_distance, Int(order[0].line_idx))
    for j in range(hi, len(order)):
        var entry = order[j]
        var dy = max(entry.y0 - y, 0.0)
        if dy * dy > best_distance:
            break
        _consider_nearest(lines, Int(entry.line_idx), dy, x, best, best_distance)
    for j in range(hi - 1, -1, -1):
        var entry = order[j]
        var min_dy = max(y - entry.max_y1, 0.0)
        if min_dy * min_dy > best_distance:
            break
        var dy = max(y - entry.y1, 0.0)
        if dy * dy <= best_distance:
            _consider_nearest(lines, Int(entry.line_idx), dy, x, best, best_distance)
    return best[2]


def hit(text: PositionedText, x: Float32, y: Float32) -> PositionedHit:
    """Finds a caret byte and an optional visual cluster at a source-space point."""
    var order = Span(text._inner[].y_order)
    if len(order) == 0 or not isfinite(x) or not isfinite(y):
        return (UInt(0), None)
    var hi = _y_start_limit(order, y)
    var lo = _y_end_limit(order, hi, y)
    var exact = _exact_char(text, lo, hi, x, y)
    if exact:
        return exact.value()
    var lines = _line_in_y_band(text, lo, hi, x, y)
    if lines[0]:
        return hit_on_line(text, lines[0].value(), x, y)
    if lines[1]:
        var picked = _column_match(text, lines[1].value(), lo, hi, x, y)
        return hit_on_line(text, picked, x, y)
    return hit_on_line(text, _nearest_visual_line(text, hi, x, y), x, y)
