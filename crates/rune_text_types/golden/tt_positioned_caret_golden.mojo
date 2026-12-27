# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/selection.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from rune_text_types.tt_positioned import PositionedRect, PositionedText
from rune_text_types.tt_positioned_caret import caret, line_edge


def _next(mut state: UInt32, limit: UInt32) -> Int:
    state = state * 1664525 + 1013904223
    return Int((state >> 16) % limit)


def _append(mut row: String, page: PositionedText, offset: UInt):
    row += "|" + String(line_edge(page, offset, False)) + "," + String(line_edge(page, offset, True))
    var found = caret(page, offset)
    if found:
        var rect = found.value()
        for j in range(4):
            row += "," + String(bitcast[DType.uint32](rect[j]))
    else:
        row += ",-"


def main():
    var state = UInt32(44)
    var chars: List[String] = ["a", "é", "א", "ב", "١", "1", "\u0301", "\r", "\n", "🙂", " ", "\u2068", "\u2069"]
    for i in range(2048):
        var text = String()
        var boxes = List[PositionedRect]()
        for j in range(i % 59):
            text += chars[_next(state, UInt32(len(chars)))]
            var variant = _next(state, 10)
            var x = _next(state, 70) - 35
            var y = _next(state, 40) - 20
            var w = _next(state, 15)
            var h = _next(state, 20)
            var rect = PositionedRect(Float32(x), Float32(y), Float32(w), Float32(h))
            if variant < 2:
                rect = PositionedRect(0)
            elif variant < 4:
                rect = PositionedRect(Float32(j * 5), 10, 5, 12)
            elif variant < 6:
                rect = PositionedRect(Float32(300 - j * 5), 20, 5, 12)
            if i % 3 != 0 or j % 4 != 0:
                boxes.append(rect)
        var page = PositionedText.new(text^, boxes^)
        var row = String(i)
        for j in range(len(page) + 2):
            _append(row, page, UInt(j))
        _append(row, page, UInt.max)
        print(row)
