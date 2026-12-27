# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/map.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.sys.info import size_of
from rune_text_types.tt_span_map import SpanMap, SpanMapEntry

comptime Entry = SpanMapEntry[Int]


def _visit(mut pieces: Int, a: UInt, b: UInt, value: Optional[Int]):
    print("piece", a, b, value.or_else(-1))
    pieces += 1


def _next(mut state: UInt64, limit: UInt64) -> UInt:
    state = (state * 1664525 + 1013904223) & 0xFFFFFFFF
    return UInt((state >> 8) % limit)


def main():
    var state = UInt64(90210)
    var high = UInt(1) << UInt(8 * size_of[UInt]() - 1)
    for case_id in range(1024):
        var input = List[Entry]()
        var base = high if case_id % 4 == 0 else UInt(0)
        for index in range(Int(_next(state, 129))):
            var start = _next(state, 96)
            var end = _next(state, 96)
            if case_id % 4 == 1:
                start = UInt(2 * index)
                end = start + 1
            input.append(Entry(base + start, base + end, index % 7))
        var map = SpanMap[Int].new(input)
        print("case", case_id, Int(map.is_empty()))
        for query in range(96):
            var a = base + _next(state, 128)
            var b = base + _next(state, 128)
            if query % 3 == 0:
                a = base + UInt(query)
            print("query", a, b, map.get(a).or_else(-1), Int(map.overlaps(a, b)))
            if query % 4 == 0:
                var pieces = 0
                map.for_each_in(a, b, pieces, _visit)
                print("count", pieces)
