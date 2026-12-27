# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from rune_text_types.tt_positioned import PositionedRect, PositionedText
from rune_text_types.tt_positioned_a11y import a11y_lines


def _next(mut state: UInt32, limit: UInt32) -> Int:
    state = state * 1664525 + 1013904223
    return Int((state >> 16) % limit)


def _bits(value: Float32) -> String:
    return String(bitcast[DType.uint32](value))


def main():
    var state = UInt32(44)
    var glyphs: List[String] = ["a", "é", "א", "ב", "٣", "1", "\u0301", "\r", "\n", "🙂", " "]
    for case_id in range(2048):
        var count = case_id % 121
        if case_id % 9 == 1:
            count = 250 + case_id % 20
        elif case_id % 9 == 2:
            count = 600 + case_id % 40
        var text = String()
        var rects = List[PositionedRect]()
        var previous = PositionedRect(0.0)
        for j in range(count):
            var glyph = _next(state, UInt32(len(glyphs)))
            var kind = _next(state, 10)
            var x = _next(state, 100)
            var y = _next(state, 60)
            var w = _next(state, 20)
            var h = _next(state, 20)
            var rect = PositionedRect(Float32(x), Float32(y), Float32(w), Float32(h))
            if case_id % 9 == 1:
                glyph = 1
                rect = PositionedRect(Float32(j * 5), 10, 5, 12)
            elif case_id % 9 == 2:
                glyph = 2
                rect = PositionedRect(Float32((count - j) * 7), 20, 7, 19)
            elif kind < 2:
                rect = previous
            elif kind < 4:
                rect = PositionedRect(0.0)
            previous = rect
            text += glyphs[glyph]
            rects.append(rect)
        if case_id % 3 != 0:
            text += "\r\n"
        var page = PositionedText.new(text^, rects^)
        var chunks = a11y_lines(page)
        var line = String(case_id)
        var chunk = chunks.next()
        while chunk:
            ref c = chunk.value()
            line += "|" + String(c.line_idx) + "," + String(c.range[0]) + "," + String(c.range[1])
            line += "," + String(Int(c.rtl)) + "," + String(Int(c.continues_line))
            for j in range(4):
                line += "," + _bits(c.rect[j])
            line += ":"
            for j in range(len(c.lengths)):
                line += String(c.lengths[j]) + "," + _bits(c.positions[j]) + "," + _bits(c.widths[j]) + ";"
            chunk = chunks.next()
        print(line)
