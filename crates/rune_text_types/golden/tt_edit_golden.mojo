# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/edit/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_edit import IsolateRange, content_offset, shaped_offset


def _next(mut state: UInt64, modulus: UInt64) -> UInt32:
    state = state * 6364136223846793005 + 1
    return UInt32((state >> 32) % modulus)


def main():
    var state = UInt64(44)
    for case_id in range(2048):
        var end = UInt32.max - 255 if case_id % 8 == 0 else UInt32(0)
        var base = UInt(end)
        var isolates = List[IsolateRange]()
        var count = case_id % 12
        for _ in range(count):
            var start = end + _next(state, 8)
            end = start + _next(state, 12)
            isolates.append((start, end))
        var ranges = Span(isolates)
        var row = String(case_id)
        for offset in range(Int(UInt(end) - base) + 6 * count + 3):
            var byte = base + UInt(offset)
            row += "|" + String(shaped_offset(ranges, byte)) + "," + String(content_offset(ranges, byte))
        print(row)
