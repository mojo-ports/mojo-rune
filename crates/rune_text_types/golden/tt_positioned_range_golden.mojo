# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/selection.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from rune_text_types.tt_positioned import PositionedRect, PositionedText
from rune_text_types.tt_positioned_range import range_boxes


def _next(mut state: UInt32, limit: UInt32) -> Int:
    state = state * 1664525 + 1013904223
    return Int((state >> 16) % limit)


def main():
    var state = UInt32(44)
    var chars: List[String] = ["a", "é", "א", "ב", "١", "1", "\u0301", "\r", "\n", "🙂", " "]
    for case_id in range(2048):
        var text = String()
        var rects = List[PositionedRect]()
        for i in range(case_id % 77):
            text += chars[_next(state, UInt32(len(chars)))]
            var mode = _next(state, 7)
            var x = _next(state, 180) - 90
            var y = _next(state, 60) - 30
            var w = _next(state, 40)
            var h = _next(state, 20)
            var box = PositionedRect(Float32(x), Float32(y), Float32(w), Float32(h))
            if mode == 0:
                box = PositionedRect(0)
            elif mode == 1:
                box = PositionedRect(Float32(i * 5), 10, 5, 12)
            elif mode == 2:
                box = PositionedRect(Float32(300 - i * 5), 20, 5, 12)
            rects.append(box)
        var page = PositionedText.new(text^, rects^)
        var row = String(case_id)
        var limit = UInt32(len(page) + 4)
        for i in range(33):
            var a = UInt(_next(state, limit))
            var b = UInt(_next(state, limit))
            if i == 0:
                a = 0
                b = UInt.max
            elif i % 3 == 0:
                var lo = min(a, b)
                b = max(a, b)
                a = lo
            row += "|"
            for box in range_boxes(page, a, b):
                for j in range(4):
                    row += String(bitcast[DType.uint32](box[j])) + ","
                row += ";"
        print(row)
