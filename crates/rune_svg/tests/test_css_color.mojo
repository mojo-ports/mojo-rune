# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/css/color_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ported as an invariant: front_coded_stream_round_trips_all_entries_and_block_headers becomes
# test_named_table_is_sorted_unique_and_complete (148 entries, strictly sorted, every entry resolves).
# Not ported (the Mojo port keeps the named-color table as a plain list, not the Rust front-coded
# suffix stream, so these internals do not exist): shared_prefix_len_clamps_to_four_bits,
# pack_and_decode_exercise_escape_byte_and_shared_prefix_clamp.
from std.testing import TestSuite, assert_equal, assert_true

from rune_svg.css_color import _named_table, _parse_named_color, parse_color


def _rgb(c: Optional[Tuple[UInt8, UInt8, UInt8]]) -> List[Int]:
    if not c:
        return List[Int]()
    var v = c.value()
    return [Int(v[0]), Int(v[1]), Int(v[2])]


def _rgba(c: Optional[SIMD[DType.uint8, 4]]) -> List[Int]:
    if not c:
        return List[Int]()
    var v = c.value()
    return [Int(v[0]), Int(v[1]), Int(v[2]), Int(v[3])]


def _expect_rgb(got: Optional[Tuple[UInt8, UInt8, UInt8]], r: Int, g: Int, b: Int) raises:
    assert_true(Bool(got))
    var v = _rgb(got)
    assert_equal(v[0], r)
    assert_equal(v[1], g)
    assert_equal(v[2], b)


def _expect_rgba(got: Optional[SIMD[DType.uint8, 4]], r: Int, g: Int, b: Int, a: Int) raises:
    assert_true(Bool(got))
    var v = _rgba(got)
    assert_equal(v[0], r)
    assert_equal(v[1], g)
    assert_equal(v[2], b)
    assert_equal(v[3], a)


def test_parse_named_color_matches_every_entry_and_case_variants() raises:
    var table = _named_table()
    for entry in table:
        _expect_rgb(_parse_named_color(entry.name), Int(entry.r), Int(entry.g), Int(entry.b))
        _expect_rgb(_parse_named_color(entry.name.upper()), Int(entry.r), Int(entry.g), Int(entry.b))
        var mixed_bytes = List[UInt8]()
        var idx = 0
        for b in entry.name.as_bytes():
            var c = b
            if idx % 2 == 0 and c >= 97 and c <= 122:
                c = c - 32
            mixed_bytes.append(c)
            idx += 1
        var mixed = String(unsafe_from_utf8=mixed_bytes)
        _expect_rgb(_parse_named_color(mixed), Int(entry.r), Int(entry.g), Int(entry.b))


def test_parse_named_color_handles_boundaries_and_near_misses() raises:
    var table = _named_table()
    var boundary: List[Int] = [0, 1, 31, 32, 33, 63, 64, 65, 95, 96, 97, 127, 128, 129, 146, 147]
    for idx in boundary:
        var e = table[idx].copy()
        _expect_rgb(_parse_named_color(e.name), Int(e.r), Int(e.g), Int(e.b))

    _expect_rgb(_parse_named_color("lightgoldenrodyellow"), 250, 250, 210)
    _expect_rgb(_parse_named_color("lightslategray"), 119, 136, 153)
    _expect_rgb(_parse_named_color("lightslategrey"), 119, 136, 153)

    var invalid: List[String] = [
        "", "a", "aliceblud", "alicebluf", "aliceblu", "alicebluee", "darkrec", "darkree",
        "lavenderblusg", "lavenderblusi", "midnightblud", "midnightbluf", "sienmz", "siennb",
        "z", "yellowgreenx", "yellowgree", "lightgoldenrodyello", "lightgoldenrodyellowx",
        "lightslategraz", "lightslategrez", "mediumspringgree", "mediumspringgreenx",
        "transparent", "currentcolor", "rebeccapurpl", "red ", " red", "re\u00e9",
        "caf\u00e9", "123456", "#ff0000", "rgb(0,0,0)", "xxxxxxxxxxxxxxxxxxxxx",
    ]
    for bad in invalid:
        assert_true(not _parse_named_color(bad), "expected None for " + bad)

    for entry in table:
        var name = entry.name
        var shorter = String(unsafe_from_utf8=name.as_bytes()[: name.byte_length() - 1])
        var shorter_is_entry = False
        var longer = name + "a"
        var longer_is_entry = False
        for other in table:
            if other.name == shorter:
                shorter_is_entry = True
            if other.name == longer:
                longer_is_entry = True
        if not shorter_is_entry:
            assert_true(not _parse_named_color(shorter), "truncated " + shorter)
        if not longer_is_entry:
            assert_true(not _parse_named_color(longer), "extended " + longer)

    var cc = SIMD[DType.uint8, 4](1, 2, 3, 4)
    _expect_rgba(parse_color("  LIGHTGOLDENRODYELLOW  ", cc), 250, 250, 210, 255)
    _expect_rgba(parse_color("aliceblue", cc), 240, 248, 255, 255)
    _expect_rgba(parse_color("yellowgreen", cc), 154, 205, 50, 255)
    _expect_rgba(parse_color("transparent", cc), 0, 0, 0, 0)
    _expect_rgba(parse_color("currentColor", cc), 1, 2, 3, 4)


def test_named_table_is_sorted_unique_and_complete() raises:
    var t = _named_table()
    assert_equal(len(t), 148)
    for i in range(1, len(t)):
        assert_true(t[i - 1].name < t[i].name)
        assert_true(_parse_named_color(t[i].name)[] == (t[i].r, t[i].g, t[i].b))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
