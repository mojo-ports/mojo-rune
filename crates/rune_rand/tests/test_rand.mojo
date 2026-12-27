# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-rand/tests/rand.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, assert_not_equal, assert_raises, TestSuite
from rune_rand.rand_error import EntropyError, UuidError
from rune_rand.rand_os import fill_os_random, os_u32, os_u64
from rune_rand.rand_rng import *
from rune_rand.rand_uuid import Uuid, HYPHENATED_LEN


def take_four[R: RngCore](mut rng: R) -> List[UInt64]:
    var a = rng.next_u64()
    var b = rng.next_u64()
    var c = rng.next_u64()
    var d = rng.next_u64()
    return [a, b, c, d]


def all_zero(b: List[UInt8], start: Int, end: Int) -> Bool:
    for i in range(start, end):
        if b[i] != 0:
            return False
    return True


def test_empty_buffer_succeeds() raises:
    var e = List[UInt8]()
    fill_os_random(e)


def test_fills_nonzero_distinct_buffers_and_scalars() raises:
    var a = List[UInt8](length=32, fill=0)
    var b = List[UInt8](length=32, fill=0)
    fill_os_random(a)
    fill_os_random(b)
    assert_false(all_zero(a, 0, 32))
    assert_false(all_zero(b, 0, 32))
    assert_true(a != b)
    _ = os_u32()
    assert_true(os_u64() != os_u64())


def test_fills_large_buffers() raises:
    var buf = List[UInt8](length=1024, fill=0)
    fill_os_random(buf)
    for i in range(4):
        assert_false(all_zero(buf, i * 256, i * 256 + 256))
    var odd = List[UInt8](length=777, fill=0)
    fill_os_random(odd)
    assert_false(all_zero(odd, 0, 256))
    assert_false(all_zero(odd, 256, 512))
    assert_false(all_zero(odd, 512, 768))


def test_prngs_seed_from_os_entropy() raises:
    _ = SplitMix64.from_os_entropy()
    _ = WyRand.from_os_entropy()
    _ = Xoshiro256StarStar.from_os_entropy()


def test_uuid_v4_nibbles_and_round_trips() raises:
    var prev = Uuid.nil()
    for n in range(32):
        var u = Uuid.new_v4()
        assert_equal(u.version_num(), 4)
        assert_equal(u.byte(6) >> 4, 4)
        assert_true(u.is_rfc9562_variant())
        var text = u.encode_hyphenated()
        assert_equal(text.byte_length(), HYPHENATED_LEN)
        for b in text.as_bytes():
            assert_true((b >= 48 and b <= 57) or (b >= 97 and b <= 102) or b == 45)
        assert_true(Uuid.parse_str(text) == u)
        assert_equal(String(u), text)
        if n > 0:
            assert_true(prev != u)
        prev = u.copy()


def test_splitmix64_vectors() raises:
    var a = SplitMix64(0)
    var b = SplitMix64(0)
    var expected: List[UInt64] = [
        0xE220A8397B1DCDAF, 0x6E789E6AA1B965F4, 0x06C45D188009454F, 0xF88BB8A8724C81EC,
    ]
    assert_true(take_four(a) == expected)
    assert_true(take_four(b) == expected)
    var o = SplitMix64(1)
    assert_true(o.next_u64() != expected[0])


def test_wyrand_vectors() raises:
    var a = WyRand(0)
    var b = a.copy()
    var expected: List[UInt64] = [
        0x111CB3A78F59A58E, 0xCEABD938FF4E856D, 0x61FB51318F47D2A4, 0x78BD03C491909760,
    ]
    assert_true(take_four(a) == expected)
    assert_true(take_four(b) == expected)
    var o = WyRand(1)
    assert_true(o.next_u64() != expected[0])
    var c = WyRand(0)
    assert_equal(c.next_u32(), UInt32(expected[0] >> 32))


def test_xoshiro_vectors_and_zero_state_guard() raises:
    var a = Xoshiro256StarStar(0)
    var expected: List[UInt64] = [
        0x99EC5F36CB75F2B4, 0xBF6E1F784956452A, 0x1A5F849D4933E6E0, 0x6AA594F1262D2D2C,
    ]
    assert_true(take_four(a) == expected)
    var zeroed = Xoshiro256StarStar.from_state(0, 0, 0, 0)
    assert_true(zeroed == Xoshiro256StarStar(0))
    assert_true(take_four(zeroed) == expected)
    var custom = Xoshiro256StarStar.from_state(1, 2, 3, 4)
    assert_true(take_four(custom) != expected)


def test_fill_bytes_matches_little_endian_words() raises:
    var lens: List[Int] = [0, 1, 7, 8, 9, 13, 16, 19]
    for length in lens:
        var words_rng = WyRand(99)
        var expected = List[UInt8]()
        while len(expected) < length:
            var w = words_rng.next_u64()
            for k in range(8):
                expected.append(UInt8((w >> UInt64(8 * k)) & 0xFF))
        expected.shrink(length)
        var bytes_rng = WyRand(99)
        var actual = List[UInt8](length=length, fill=0xCC)
        bytes_rng.fill_bytes(actual)
        assert_true(actual == expected)


def test_range_bounds_floats_and_bools() raises:
    var wy = WyRand(7)
    var xo = Xoshiro256StarStar(7)
    assert_equal(wy.gen_below_u64(1), 0)
    assert_equal(wy.gen_below_usize(1), 0)
    assert_equal(wy.gen_range_u64_excl(42, 43), 42)
    assert_equal(wy.gen_range_u64_incl(42, 42), 42)
    assert_equal(xo.gen_range_usize_excl(9, 10), 9)
    var seen_true = False
    var seen_false = False
    var buckets: List[Int] = [0, 0, 0]
    for _ in range(3000):
        var v = wy.gen_range_u64_excl(10, 20)
        assert_true(v >= 10 and v < 20)
        var inc = xo.gen_range_u64_incl(10, 20)
        assert_true(inc >= 10 and inc <= 20)
        var hi = wy.gen_range_u64_incl(UInt64.max - 3, UInt64.max)
        assert_true(hi >= UInt64.max - 3)
        var u = xo.gen_range_usize_excl(5, 12)
        assert_true(u >= 5 and u < 12)
        var small = wy.gen_range_usize(BoundKind.Unbounded, 0, BoundKind.Included, 3)
        assert_true(small <= 3)
        buckets[Int(wy.gen_range_usize_excl(0, 3))] += 1
        var f32_val = wy.gen_f32()
        assert_true(f32_val >= 0.0 and f32_val < 1.0)
        var f64_val = xo.gen_f64()
        assert_true(f64_val >= 0.0 and f64_val < 1.0)
        if xo.gen_bool():
            seen_true = True
        else:
            seen_false = True
    assert_true(seen_true and seen_false)
    for c in buckets:
        assert_true(c > 800 and c < 1200)
    var full_a = wy.gen_range_u64_incl(0, UInt64.max)
    var full_b = wy.gen_range_u64(BoundKind.Unbounded, 0, BoundKind.Unbounded, 0)
    assert_true(full_a != full_b)


def test_empty_u64_range_raises() raises:
    var rng = WyRand(1)
    with assert_raises(contains="empty range"):
        _ = rng.gen_range_u64_excl(5, 5)


def test_zero_excluded_end_raises() raises:
    var rng = WyRand(1)
    with assert_raises(contains="empty range"):
        _ = rng.gen_range_u64_excl(0, 0)


def test_excluded_max_start_raises() raises:
    var rng = WyRand(1)
    with assert_raises(contains="overflowed"):
        _ = rng.gen_range_u64(BoundKind.Excluded, UInt64.max, BoundKind.Unbounded, 0)


def test_zero_bound_raises() raises:
    var rng = WyRand(1)
    with assert_raises(contains="upper bound"):
        _ = rng.gen_below_u64(0)


def test_inverted_usize_range_raises() raises:
    var rng = Xoshiro256StarStar(1)
    with assert_raises(contains="empty range"):
        _ = rng.gen_range_usize(BoundKind.Included, 3, BoundKind.Excluded, 2)


def test_shuffle_preserves_elements_and_is_deterministic() raises:
    var empty = List[Int32]()
    var r_empty = WyRand(1)
    r_empty.shuffle(empty)
    var single: List[Int32] = [42]
    var r_single = WyRand(1)
    r_single.shuffle(single)
    assert_equal(single[0], 42)
    var ordered = List[UInt32]()
    for i in range(32):
        ordered.append(UInt32(i))
    var s1 = ordered.copy()
    var s2 = ordered.copy()
    var r_s1 = WyRand(123)
    r_s1.shuffle(s1)
    var r_s2 = WyRand(123)
    r_s2.shuffle(s2)
    assert_true(s1 == s2)
    assert_true(s1 != ordered)
    sort(s1)
    assert_true(s1 == ordered)
    var x1 = ordered.copy()
    var r_x1 = Xoshiro256StarStar(456)
    r_x1.shuffle(x1)
    assert_true(x1 != ordered)
    sort(x1)
    assert_true(x1 == ordered)


def test_uuid_from_random_bytes_masks() raises:
    var lo = Uuid.from_random_bytes_v4(List[UInt8](length=16, fill=0))
    assert_equal(lo.byte(6), 0x40)
    assert_equal(lo.byte(8), 0x80)
    assert_equal(lo.byte(0), 0)
    assert_equal(lo.byte(15), 0)
    assert_equal(lo.version_num(), 4)
    assert_true(lo.is_rfc9562_variant())
    var hi = Uuid.from_random_bytes_v4(List[UInt8](length=16, fill=0xFF))
    assert_equal(hi.byte(6), 0x4F)
    assert_equal(hi.byte(8), 0xBF)
    assert_equal(hi.byte(0), 0xFF)
    assert_equal(hi.byte(15), 0xFF)


def test_uuid_format_and_parse_round_trip() raises:
    var bytes: List[UInt8] = [
        0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF, 0xFE, 0xDC, 0xBA, 0x98, 0x76, 0x54, 0x32, 0x10,
    ]
    var uuid = Uuid.from_bytes(bytes)
    assert_true(uuid.into_bytes() == bytes)
    assert_true(Uuid.from_u128(uuid.as_u128()) == uuid)
    assert_false(uuid.is_nil())
    assert_equal(uuid.encode_hyphenated(), "01234567-89ab-cdef-fedc-ba9876543210")
    assert_equal(String(uuid), "01234567-89ab-cdef-fedc-ba9876543210")
    assert_equal(repr(uuid), "Uuid(\"01234567-89ab-cdef-fedc-ba9876543210\")")
    assert_true(Uuid.parse_str("01234567-89ab-cdef-fedc-ba9876543210") == uuid)
    assert_true(Uuid.parse_str("01234567-89AB-CDEF-FEDC-BA9876543210") == uuid)
    assert_true(Uuid.nil().is_nil())
    assert_equal(Uuid.nil().encode_hyphenated(), "00000000-0000-0000-0000-000000000000")


def parse_err(s: String) -> UuidError:
    try:
        _ = Uuid.parse_str(s)
    except e:
        return e^
    return UuidError.invalid_length(-1)


def test_uuid_parse_rejects_malformed() raises:
    assert_true(parse_err("") == UuidError.invalid_length(0))
    assert_true(parse_err("01234567-89ab-cdef-fedc-ba987654321") == UuidError.invalid_length(35))
    assert_true(parse_err("01234567-89ab-cdef-fedc-ba98765432100") == UuidError.invalid_length(37))
    assert_true(parse_err("0123456789abcdeffedcba9876543210") == UuidError.invalid_length(32))
    assert_true(parse_err("01234567_89ab-cdef-fedc-ba9876543210") == UuidError.invalid_hyphen(8))
    assert_true(parse_err("01234567-89ab-cdef-fedc-ba987654321g") == UuidError.invalid_hex_byte(35))
    var accented = String("")
    for _ in range(18):
        accented += "\u00e9"
    assert_equal(accented.byte_length(), 36)
    assert_true(parse_err(accented) == UuidError.invalid_hex_byte(0))
    assert_true(parse_err("01234567-89ab-cdef-fedc-ba98765432\u00e9") == UuidError.invalid_hex_byte(34))
    assert_true(parse_err("01234567-89ab-cdef-fedc-ba9876543\u20ac") == UuidError.invalid_hex_byte(33))
    assert_true(parse_err("01234567-89ab-cdef-fedc-ba987654\U0001F600") == UuidError.invalid_hex_byte(32))
    assert_true(parse_err("0123456\u00e989ab-cdef-fedc-ba9876543210") == UuidError.invalid_hex_byte(7))
    assert_true(parse_err("01234567\u00e99ab-cdef-fedc-ba9876543210") == UuidError.invalid_hyphen(8))


def test_error_display() raises:
    assert_true(EntropyError.unsupported().message().byte_length() > 0)
    assert_equal(EntropyError.os(0).message(), "OS entropy source reported failure")
    assert_equal(EntropyError.os(22).message(), "OS entropy call failed with error code 22")
    assert_true(EntropyError.unavailable().message().byte_length() > 0)
    assert_equal(UuidError.invalid_length(3).message(), "invalid UUID byte length: expected 36, found 3")
    assert_true(UuidError.invalid_hex_byte(0).message().byte_length() > 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
