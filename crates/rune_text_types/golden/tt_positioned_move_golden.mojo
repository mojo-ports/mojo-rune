# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/selection.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from rune_text_types.tt_positioned import PositionedRect, PositionedText
from rune_text_types.tt_positioned_move import edge_line_hit, hit_on_line, move_line_strict


def _next(mut state: UInt32, limit: UInt32) -> Int:
    state = state * 1664525 + 1013904223
    return Int((state >> 16) % limit)


def main():
    var chars: List[String] = ["A", "é", "א", "ב", "1", "٢", "\u0301", "\r", "\n", "🙂", " "]
    var state = UInt32(44)
    for i in range(2048):
        var text = String()
        var rects = List[PositionedRect]()
        for j in range(i % 71):
            text += chars[_next(state, UInt32(len(chars)))]
            var mode = _next(state, 8)
            var x = Float32(_next(state, 160) - 30)
            var y = Float32(_next(state, 100) - 30)
            var w = Float32(_next(state, 22))
            var h = Float32(_next(state, 19))
            var rect = PositionedRect(x, y, w, h)
            if mode == 0:
                rect = PositionedRect(0)
            elif mode == 1:
                rect = PositionedRect(Float32(j * 3), 10, 3, 12)
            elif mode == 2:
                rect = PositionedRect(Float32(100 - j * 4), 30, 4, 15)
            rects.append(rect)
        var page = PositionedText.new(text^, rects^)
        var row = String(i)
        for _ in range(35):
            var at = UInt(_next(state, UInt32(len(page) + 4)))
            var x = Float32(_next(state, 200) - 45) * 0.5
            var y = Float32(_next(state, 180) - 40)
            var mode = _next(state, 12)
            var goal = Optional[Float32]()
            if mode % 4 == 1:
                goal = x
            elif mode % 4 == 2:
                goal = bitcast[DType.float32](UInt32(0x7F800000))
            elif mode % 4 == 3:
                goal = bitcast[DType.float32](UInt32(0x7FC00000))
            var moved = move_line_strict(page, at, mode % 2 == 0, goal)
            row += "|" + String(edge_line_hit(page, x, mode % 2 == 0)) + ","
            if moved:
                row += String(moved.value()[0]) + "," + String(bitcast[DType.uint32](moved.value()[1]))
            else:
                row += "-"
            if page.line_count() > 0:
                var li = _next(state, UInt32(page.line_count()))
                var hit = hit_on_line(page, li, x, y)
                row += "," + String(hit[0]) + "," + String(hit[1].or_else(UInt.max))
        print(row)
