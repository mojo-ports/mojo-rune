# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/selection.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from rune_text_types.tt_positioned import PositionedRect, PositionedText
from rune_text_types.tt_positioned_hit import hit


def _next(mut state: UInt32, limit: UInt32) -> Int:
    state = state * 1664525 + 1013904223
    return Int((state >> 16) % limit)


def main():
    var state = UInt32(44)
    var glyphs: List[String] = ["a", "é", "א", "ب", "1", "٢", "\u0301", "\r", "\n", "🙂", " "]
    for case_id in range(2048):
        var text = String()
        var rects = List[PositionedRect]()
        for ci in range(case_id % 89):
            var cp = _next(state, UInt32(len(glyphs)))
            var variant = _next(state, 9)
            var x = Float32(_next(state, 260) - 80) * 0.375
            var y = Float32(_next(state, 180) - 55) * 0.625
            var w = Float32(_next(state, 50)) * 0.625
            var h = Float32(_next(state, 65)) * 0.375
            var rect = PositionedRect(x, y, w, h)
            if variant == 0:
                rect = PositionedRect(0)
            elif variant == 1:
                rect = PositionedRect(Float32(ci * 3), 10, 3, 12)
            elif variant == 2:
                rect = PositionedRect(Float32(85 - ci * 4), 30, 4, 15)
            text += glyphs[cp]
            rects.append(rect)
        var page = PositionedText.new(text^, rects^)
        var row = String(case_id)
        for query in range(96):
            var x = Float32(_next(state, 450) - 120) * 0.4
            var y = Float32(_next(state, 360) - 120) * 0.55
            if page.char_count() > 0 and query % 4 == 0:
                var rect = page._inner[].rects[_next(state, UInt32(page.char_count()))]
                x = rect[0] + rect[2] * 0.25
                y = rect[1] + rect[3] * 0.5
            if query == 93:
                x = bitcast[DType.float32](UInt32(0x7FC00000))
            elif query == 94:
                y = bitcast[DType.float32](UInt32(0xFF800000))
            elif query == 95:
                x = Float32.max_finite
            var found = hit(page, x, y)
            row += "|" + String(found[0]) + "," + String(found[1].or_else(UInt.max))
        print(row)
