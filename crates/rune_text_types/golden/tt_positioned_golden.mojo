# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/positioned/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.memory import bitcast
from rune_text_types.tt_positioned import PositionedRect, PositionedText


def _next(mut state: UInt32, limit: UInt32) -> Int:
    state = state * 1664525 + 1013904223
    return Int((state >> 16) % limit)


def _bits(v: Float32) -> String:
    return String(bitcast[DType.uint32](v))


def _rect(rect: PositionedRect) -> String:
    return _bits(rect[0]) + "," + _bits(rect[1]) + "," + _bits(rect[2]) + "," + _bits(rect[3])


def main():
    var state = UInt32(44)
    var chars: List[String] = ["a", "é", "א", "٣", "🙂", " ", "́", "\n", "\r", "ि", "\u2068", "\u2069"]
    var sources: List[String] = ["", "A", "\r\n", "fi", "אב", "A\r\nB🙂\n", "\n\nאב\n\n", "01", "\u2068א\u2069a"]
    for case_id in range(4096):
        var count = case_id % 57
        var source = String()
        if case_id < len(sources):
            source = sources[case_id].copy()
        else:
            for _ in range(count):
                source += chars[_next(state, UInt32(len(chars)))]
        var rects = List[PositionedRect]()
        var previous = PositionedRect(0.0)
        for _ in range(count + (case_id % 3) - 1):
            var choice = _next(state, 12)
            var a = Float32(_next(state, 100) - 50)
            var b = Float32(_next(state, 60) - 30)
            var w = Float32(_next(state, 20))
            var h = Float32(_next(state, 20))
            var rect = PositionedRect(a, b, w, h)
            if choice < 3:
                rect = previous
            elif choice == 3:
                rect[0] = bitcast[DType.float32](UInt32(0x7F800000))
            elif choice == 4:
                rect[3] = -1
            elif choice == 5:
                rect[0] = -0.0
                rect[1] = -0.0
            elif choice == 6:
                rect[0] = Float32.max_finite
                rect[2] = Float32.max_finite
            rects.append(rect)
            previous = rect
        var page = PositionedText.new(source^, rects^).view_box(Float32(case_id % 6), Float32(case_id % 13))
        var scale = page.scale_for(Float32(case_id % 11), Float32(case_id % 17))
        var row = String(case_id) + " " + String(len(page)) + " " + String(page.char_count()) + " " + String(page.line_count())
        row += " " + _rect(page.bounds()) + " " + _bits(scale[0]) + "," + _bits(scale[1])
        for offset in page._inner[].char_bytes:
            row += "|" + String(offset)
        for rect in page._inner[].rects:
            row += "|" + _rect(rect)
        for line in page._inner[].lines:
            row += "|" + String(line.byte_start) + "," + String(line.byte_end) + "," + String(line.vis_byte_end)
            row += "," + String(line.char_start) + "," + String(line.vis_char_end) + "," + String(Int(line.rtl))
            row += "," + String(line.visual_count) + "," + String(line.first_visual) + "," + String(line.last_visual)
            row += "," + _rect(PositionedRect(line.x0, line.y0, line.x1, line.y1))
        for visual in page._inner[].y_order:
            row += "|" + String(visual.line_idx) + "," + _bits(visual.y0) + "," + _bits(visual.y1) + "," + _bits(visual.max_y1)
        print(row)
