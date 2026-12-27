# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/span/map_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.sys.info import size_of
from std.testing import TestSuite, assert_equal, assert_true
from rune_text_types.tt_span_map import SpanMap, SpanMapEntry

comptime Entry = SpanMapEntry[Int]
@fieldwise_init
struct Piece(Copyable):
    var start: UInt
    var end: UInt
    var value: Int


def _collect(mut pieces: List[Piece], a: UInt, b: UInt, value: Optional[Int]):
    pieces.append(Piece(a, b, value.or_else(-1)))


def _disjoint() -> List[Entry]:
    return [Entry(2, 5, 10), Entry(8, 12, 20), Entry(12, 15, 30)]


def _overlapping() -> List[Entry]:
    return [Entry(10, 20, 1), Entry(0, 15, 2), Entry(5, 12, 3), Entry(8, 8, 99), Entry(12, 18, 4)]


def test_sorted_disjoint_get_and_backwards_seek() raises:
    var map = SpanMap[Int].new(_disjoint())
    var points: List[UInt] = [0, 1, 2, 4, 5, 7, 8, 11, 12, 15, 10, 3, 6, 14, 0]
    var expected: List[Int] = [-1, -1, 10, 10, -1, -1, 20, 20, 30, -1, 20, 10, -1, 30, -1]
    for i in range(len(points)):
        assert_equal(map.get(points[i]).or_else(-1), expected[i])


def test_overlapping_and_unsorted_preserve_later_wins_precedence() raises:
    var input = _overlapping()
    var map = SpanMap[Int].new(input)
    for direction in [1, -1]:
        for index in range(24):
            var at = UInt(index if direction == 1 else 23 - index)
            var expected = -1
            for entry in input:
                if entry.start <= at < entry.end:
                    expected = entry.value
            assert_equal(map.get(at).or_else(-1), expected)


def test_overlaps_matches_brute_force() raises:
    for input in [_disjoint(), _overlapping()]:
        var map = SpanMap[Int].new(input)
        for a in range(24):
            for b in range(24):
                var expected = False
                for entry in input:
                    if a < b and entry.start < entry.end and entry.start < UInt(b) and UInt(a) < entry.end:
                        expected = True
                assert_equal(map.overlaps(UInt(a), UInt(b)), expected)


def test_monotonic_queries_advance_cursor() raises:
    var raw = List[Entry]()
    for i in range(4000):
        raw.append(Entry(UInt(i * 2), UInt(i * 2 + 2), i))
    var map = SpanMap[Int].new(raw)
    for i in range(len(raw)):
        assert_equal(map.get(UInt(i * 2)).or_else(-1), i)
        assert_equal(map._cursor, i)


def _assert_pieces(mut map: SpanMap[Int], a: UInt, b: UInt, expected: List[Piece]) raises:
    var actual = List[Piece]()
    map.for_each_in(a, b, actual, _collect)
    assert_equal(len(actual), len(expected))
    for i in range(len(expected)):
        assert_equal(actual[i].start, expected[i].start)
        assert_equal(actual[i].end, expected[i].end)
        assert_equal(actual[i].value, expected[i].value)


def test_for_each_in_splits_ranges_across_entries_and_gaps() raises:
    var map = SpanMap[Int].new(_disjoint())
    _assert_pieces(map, 0, 10, [Piece(0, 2, -1), Piece(2, 5, 10), Piece(5, 8, -1), Piece(8, 10, 20)])
    _assert_pieces(map, 10, 16, [Piece(10, 12, 20), Piece(12, 15, 30), Piece(15, 16, -1)])
    _assert_pieces(map, 3, 9, [Piece(3, 5, 10), Piece(5, 8, -1), Piece(8, 9, 20)])
    _assert_pieces(map, 5, 5, [])
    _assert_pieces(map, 20, 25, [Piece(20, 25, -1)])


def test_empty_map_and_unsigned_offsets() raises:
    var empty = SpanMap[Int].empty()
    assert_true(empty.is_empty())
    _assert_pieces(empty, 0, 4, [Piece(0, 4, -1)])
    var high = UInt(1) << UInt(8 * size_of[UInt]() - 1)
    var raw: List[Entry] = [
        Entry(high + 4, high + 6, 1), Entry(1, high + 5, 2), Entry(high, high + 1, 3)
    ]
    var map = SpanMap[Int].new(raw)
    _assert_pieces(map, high - 1, high + 6, [
        Piece(high - 1, high, 2), Piece(high, high + 1, 3), Piece(high + 1, high + 5, 2), Piece(high + 5, high + 6, 1)
    ])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
