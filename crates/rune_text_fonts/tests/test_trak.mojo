# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/trak_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from std.math import isfinite
from rune_text_fonts.trak import Trak, Traks, SizeValue


def system() -> Trak:
    var s = List[SizeValue]()
    var raw: List[Float32] = [12, 0, 13, -12, 14, -22, 24, 6, 28, 28, 32, 26, 36, 21]
    for i in range(0, len(raw), 2):
        s.append(SizeValue(raw[i], raw[i + 1]))
    return Trak(s^, 2048.0)


def close(a: Float32, b: Float32) -> Bool:
    return abs(a - b) < 1e-5


def test_spacing_moves_tracking_from_the_pixel_size_to_the_point_size() raises:
    var t = system()
    assert_true(close(t.spacing(28.0, 14.0, True), (-22.0 - 28.0) * 28.0 / 2048.0))
    assert_equal(t.spacing(14.0, 14.0, True), 0.0)
    assert_true(close(t.spacing(14.0, 14.0, False), 22.0 * 14.0 / 2048.0))
    assert_true(close(t.spacing(33.0, 33.0, True), (24.0 - 25.0) * 33.0 / 2048.0))
    # `t.units(56.0).round()`: 56 is beyond the table, so the last value 21.
    assert_true(close(t.spacing(56.0, 14.0, True), (-22.0 - 21.0) * 56.0 / 2048.0))
    assert_equal(t.units(8.0), 0.0)
    assert_equal(t.units(500.0), 21.0)


def be16(mut v: List[UInt8], x: Int):
    v.append(UInt8((x >> 8) & 0xFF))
    v.append(UInt8(x & 0xFF))


def be32(mut v: List[UInt8], x: Int):
    be16(v, (x >> 16) & 0xFFFF)
    be16(v, x & 0xFFFF)


def fixed(v: Float32) -> Int:
    return Int(Int32(v * 65536.0)) & 0xFFFFFFFF


def table(tracks: List[Float32], values: List[List[Int]], sizes: List[Float32]) -> List[UInt8]:
    var size_table = 12 + 8 + len(tracks) * 8
    var vals = size_table + len(sizes) * 4
    var t: List[UInt8] = [0, 1, 0, 0, 0, 0, 0, 12, 0, 0, 0, 0]
    be16(t, len(tracks))
    be16(t, len(sizes))
    be32(t, size_table)
    for i in range(len(tracks)):
        be32(t, fixed(tracks[i]))
        t.append(0)
        t.append(0)
        be16(t, vals + i * len(sizes) * 2)
    for s in sizes:
        be32(t, fixed(s))
    for row in values:
        for v in row:
            be16(t, v & 0xFFFF)
    return t^


def put(mut t: List[UInt8], at: Int, bytes: List[UInt8]):
    for i in range(len(bytes)):
        t[at + i] = bytes[i]


def sane(t: Optional[Trak]) raises -> Float32:
    var sp = Float32(0.0)
    if t:
        sp = t.value().spacing(28.0, 14.0, True) + t.value().spacing(9.0, 9.0, False)
    assert_true(isfinite(sp))
    return sp


def unwrap(var o: Optional[Trak]) -> Trak:
    return o.take()


def sizes_eq(t: Trak, expected: List[Float32]) raises:
    assert_equal(len(t.sizes) * 2, len(expected))
    for i in range(len(t.sizes)):
        assert_equal(t.sizes[i].size, expected[2 * i])
        assert_equal(t.sizes[i].value, expected[2 * i + 1])


def test_parse_reads_track_zero_or_interpolates_around_it() raises:
    var sizes: List[Float32] = [12.0, 24.0]
    var t = unwrap(Trak.parse(table([-1.0, 0.0, 1.0], [[-40, -20], [0, 10], [40, 20]], sizes), 2048))
    sizes_eq(t, [12.0, 0.0, 24.0, 10.0])
    t = unwrap(Trak.parse(table([-1.0, 1.0], [[-40, -20], [40, 60]], sizes), 2048))
    sizes_eq(t, [12.0, 0.0, 24.0, 20.0])
    t = unwrap(Trak.parse(table([0.5], [[8, 16]], sizes), 2048))
    sizes_eq(t, [12.0, 8.0, 24.0, 16.0])


def test_malformed_tables_track_nothing_without_panicking() raises:
    var good = table([-1.0, 0.0, 1.0], [[-40, -20], [0, 10], [40, 20]], [12.0, 24.0])
    assert_false(Bool(Trak.parse(good, 0)))
    for n in range(len(good)):
        _ = sane(Trak.parse(List[UInt8](good[:n]), 2048))
    var ff2: List[UInt8] = [0xFF, 0xFF]
    var ff4: List[UInt8] = [0xFF, 0xFF, 0xFF, 0xFF]
    var huge_offsets = good.copy()
    put(huge_offsets, 6, ff2)
    assert_false(Bool(Trak.parse(huge_offsets, 2048)))
    var huge_size_table = good.copy()
    put(huge_size_table, 16, ff4)
    assert_false(Bool(Trak.parse(huge_size_table, 2048)))
    var huge_counts = good.copy()
    put(huge_counts, 12, ff4)
    assert_false(Bool(Trak.parse(huge_counts, 2048)))
    var bad_values = good.copy()
    put(bad_values, 20 + 8 + 6, ff2)
    sizes_eq(unwrap(Trak.parse(bad_values, 2048)), [12.0, 0.0, 24.0, 0.0])
    var bad_unused = good.copy()
    put(bad_unused, 20 + 6, ff2)
    sizes_eq(unwrap(Trak.parse(bad_unused, 2048)), [12.0, 0.0, 24.0, 10.0])
    for at in range(len(good)):
        var t = good.copy()
        t[at] = 0xFF
        _ = sane(Trak.parse(t, 2048))


def blob(s: String) -> List[UInt8]:
    return List[UInt8](s.as_bytes())


def test_traks_mru_caches_four_faces_keys_by_index_and_clears() raises:
    # Invalid font bytes: every face resolves to no trak, as with upstream's b"font-a" blobs.
    var ids: List[UInt64] = [1, 2, 3, 4, 5]
    var data = blob("font-x")
    var traks = Traks()
    assert_equal(traks.retained_entries(), 0)
    for k in range(4):
        assert_false(traks.has_trak(ids[k], data, 0))
    assert_equal(Int(traks.mru_hits), 0)
    assert_equal(Int(traks.mru_misses), 4)
    assert_true(traks.retained_entries() > 0)
    var order: List[Int] = [0, 2, 1, 3, 0, 1]
    for k in order:
        assert_false(traks.has_trak(ids[k], data, 0))
    assert_equal(Int(traks.mru_hits), 6)
    assert_equal(Int(traks.mru_misses), 4)
    assert_false(traks.has_trak(ids[0], data, 1))
    assert_equal(Int(traks.mru_misses), 5)
    assert_false(traks.has_trak(ids[3], data, 0))
    assert_false(traks.has_trak(ids[0], data, 0))
    assert_false(traks.has_trak(ids[1], data, 0))
    assert_equal(Int(traks.mru_hits), 9)
    assert_equal(Int(traks.mru_misses), 5)
    assert_false(traks.has_trak(ids[4], data, 0))
    assert_equal(Int(traks.mru_misses), 6)
    assert_false(traks.has_trak(ids[0], data, 1))
    assert_equal(Int(traks.mru_hits), 9)
    assert_equal(Int(traks.mru_misses), 7)
    traks.clear()
    assert_equal(traks.retained_entries(), 0)
    assert_false(traks.has_trak(ids[4], data, 0))
    assert_equal(Int(traks.mru_misses), 8)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
