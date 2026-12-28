# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/hash_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Adversarial and boundary tests for the run cache hasher."""
from std.collections import Set
from std.testing import TestSuite, assert_equal, assert_false, assert_not_equal, assert_true
from rune_core.tok import TextStyle
from rune_text_types.tt_run_hash import KeyHasher, HASH_K0, HASH_K1, HASH_K2, HASH_K3
from rune_text_types.tt_span import Span as TextSpan
from rune_text_types.tt_text_shape_hash import text_hash


def _hash_bytes(bytes: List[UInt8]) -> UInt64:
    var hasher = KeyHasher()
    hasher.write(Span(bytes))
    return hasher.finish()


def _wrap_mul_add(a: UInt64, b: UInt64, c: UInt64) -> UInt64:
    return UInt64(UInt128(a) * UInt128(b) + UInt128(c))


def _wrap_add(a: UInt64, b: UInt64) -> UInt64:
    return UInt64(UInt128(a) + UInt128(b))


def _wrap_sub(a: UInt64, b: UInt64) -> UInt64:
    return UInt64(UInt128(0x10000000000000000) + UInt128(a) - UInt128(b))


def _wrap_neg(value: UInt64) -> UInt64:
    return _wrap_sub(UInt64(0), value)


def _put_u64(mut bytes: List[UInt8], start: Int, value: UInt64):
    for i in range(8):
        bytes[start + i] = UInt8((value >> UInt64(i * 8)) & 0xFF)


def _pack32(a: UInt64, b: UInt64, c: UInt64, d: UInt64) -> List[UInt8]:
    var out = List[UInt8](length=32, fill=0)
    _put_u64(out, 0, a)
    _put_u64(out, 8, b)
    _put_u64(out, 16, c)
    _put_u64(out, 24, d)
    return out^


def _pack16(a: UInt64, b: UInt64) -> List[UInt8]:
    var out = List[UInt8](length=16, fill=0)
    _put_u64(out, 0, a)
    _put_u64(out, 8, b)
    return out^


def _make_bytes(length: Int) -> List[UInt8]:
    var out = List[UInt8](length=length, fill=0)
    for i in range(length):
        out[i] = UInt8((i * 37 + 13) & 0xFF)
    return out^


def test_key_hasher_distinguishes_single_bit_flips_across_block_boundaries() raises:
    var lengths: List[Int] = [
        0, 1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, 23, 24, 31, 32, 33, 47, 48,
        63, 64, 65, 391, 400,
    ]
    for length in lengths:
        var bytes = _make_bytes(length)
        var base = _hash_bytes(bytes)
        assert_equal(base, _hash_bytes(bytes))
        var seen = Set[UInt64]()
        seen.add(base)
        for offset in range(length):
            for bit in range(8):
                var mask = UInt8(1 << bit)
                bytes[offset] = bytes[offset] ^ mask
                var flipped = _hash_bytes(bytes)
                bytes[offset] = bytes[offset] ^ mask
                assert_not_equal(flipped, base)
                assert_false(flipped in seen)
                seen.add(flipped)


def test_key_hasher_frames_zero_lengths_and_write_boundaries() raises:
    var zero_hashes = Set[UInt64]()
    for length in range(65):
        var zeros = List[UInt8](length=length, fill=0)
        var value = _hash_bytes(zeros)
        assert_false(value in zero_hashes)
        zero_hashes.add(value)

    var ab_c = KeyHasher()
    ab_c.write("ab".as_bytes())
    ab_c.write("c".as_bytes())
    var a_bc = KeyHasher()
    a_bc.write("a".as_bytes())
    a_bc.write("bc".as_bytes())
    var empty_abc = KeyHasher()
    empty_abc.write("".as_bytes())
    empty_abc.write("abc".as_bytes())
    var boundary_hashes = Set[UInt64]()
    boundary_hashes.add(_hash_bytes(List[UInt8]("abc".as_bytes())))
    boundary_hashes.add(ab_c.finish())
    boundary_hashes.add(a_bc.finish())
    boundary_hashes.add(empty_abc.finish())
    boundary_hashes.add(_hash_bytes(List[UInt8]()))
    assert_equal(len(boundary_hashes), 5)

    var spans: List[TextSpan] = []
    var style = TextStyle(14.0, 400.0)
    var lengths: List[Int] = [12, 32, 400]
    for length in lengths:
        var base = String("a") * length
        var base_hash = text_hash(base, Span(spans), style, 1.0)
        var positions: List[Int] = [0, length // 2, length - 1]
        for pos in positions:
            var changed = String("a") * pos + "b" + String("a") * (length - pos - 1)
            assert_not_equal(text_hash(changed, Span(spans), style, 1.0), base_hash)


def test_key_hasher_resists_factor_lane_and_zero_trap_collisions() raises:
    var padded_a = List[UInt8](length=48, fill=UInt8(32))
    var padded_b = List[UInt8](length=48, fill=UInt8(32))
    var label = String("Line 244:").as_bytes()
    for i in range(9):
        padded_a[i] = label[i]
        padded_b[i] = label[i]
    var tail_a = String("dAPdAaPpdAPdAaPp").as_bytes()
    var tail_b = String("X5596463X5596463").as_bytes()
    for i in range(16):
        padded_a[32 + i] = tail_a[i]
        padded_b[32 + i] = tail_b[i]
    var samples = Set[UInt64]()
    samples.add(_hash_bytes(padded_a))
    samples.add(_hash_bytes(padded_b))
    samples.add(_hash_bytes(List[UInt8](String("dAPdAaPpdAPdAaPp0123456789abcdef").as_bytes())))
    samples.add(_hash_bytes(List[UInt8](String("X5596463X55964630123456789abcdef").as_bytes())))
    assert_equal(len(samples), 4)

    for i in range(64):
        var idx = UInt64(i)
        var w0 = _wrap_mul_add(idx, 0x9E3779B97F4A7C15, 7)
        var w1 = _wrap_mul_add(idx, 0xBF58476D1CE4E5B9, 11)
        var w2 = _wrap_mul_add(idx, 0x94D049BB133111EB, 13)
        var w3 = _wrap_mul_add(idx, 0xA0761D6478BD642F, 17)
        var base = _hash_bytes(_pack32(w0, w1, w2, w3))

        var w0_swap = HASH_K0 ^ _wrap_add(w1, HASH_K2)
        var w1_swap = _wrap_sub(HASH_K0 ^ w0, HASH_K2)
        if w0_swap != w0 or w1_swap != w1:
            assert_not_equal(_hash_bytes(_pack32(w0_swap, w1_swap, w2, w3)), base)
        var w2_swap = HASH_K1 ^ _wrap_add(w3, HASH_K3)
        var w3_swap = _wrap_sub(HASH_K1 ^ w2, HASH_K3)
        if w2_swap != w2 or w3_swap != w3:
            assert_not_equal(_hash_bytes(_pack32(w0, w1, w2_swap, w3_swap)), base)
        assert_not_equal(
            _hash_bytes(_pack32(w1 ^ HASH_K0 ^ HASH_K2, w0 ^ HASH_K0 ^ HASH_K2, w2, w3)),
            base,
        )
        assert_not_equal(_hash_bytes(_pack32(w2, w3, w0, w1)), base)

        assert_not_equal(
            _hash_bytes(_pack32(HASH_K0, w1, w2, w3)),
            _hash_bytes(_pack32(HASH_K0, w1 ^ UInt64(1), w2, w3)),
        )
        var neg_k2 = _wrap_neg(HASH_K2)
        assert_not_equal(
            _hash_bytes(_pack32(w0, neg_k2, w2, w3)),
            _hash_bytes(_pack32(w0 ^ UInt64(1), neg_k2, w2, w3)),
        )
        assert_not_equal(
            _hash_bytes(_pack32(w0, HASH_K2, w2, w3)),
            _hash_bytes(_pack32(w0 ^ UInt64(1), HASH_K2, w2, w3)),
        )

        var short = _pack16(HASH_K0, w1)
        var short_alt = _pack16(HASH_K0, w1 ^ UInt64(1))
        assert_not_equal(_hash_bytes(short), _hash_bytes(short_alt))
        short = _pack16(w0, w1)
        short_alt = _pack16(w1 ^ HASH_K1 ^ UInt64(16) ^ HASH_K0, w0 ^ HASH_K0 ^ HASH_K1 ^ UInt64(16))
        assert_not_equal(_hash_bytes(short), _hash_bytes(short_alt))

    var z48_a = List[UInt8](length=48, fill=UInt8(32))
    var z48_b = List[UInt8](length=48, fill=UInt8(32))
    var line_a = String("Line 1523215:").as_bytes()
    var line_b = String("Line 1523217:").as_bytes()
    for i in range(13):
        z48_a[i] = line_a[i]
        z48_b[i] = line_b[i]
    _put_u64(z48_a, 40, HASH_K2)
    _put_u64(z48_b, 40, HASH_K2)
    assert_not_equal(_hash_bytes(z48_a), _hash_bytes(z48_b))

    var z64_a = List[UInt8](length=64, fill=0)
    var z64_b = List[UInt8](length=64, fill=0)
    z64_a[0] = 1
    z64_b[0] = 2
    _put_u64(z64_a, 40, HASH_K2)
    _put_u64(z64_b, 40, HASH_K2)
    _put_u64(z64_a, 56, HASH_K3)
    _put_u64(z64_b, 56, HASH_K3)
    assert_not_equal(_hash_bytes(z64_a), _hash_bytes(z64_b))


def test_key_hasher_additive_lane_mixer_resists_constant_bit_sweeps() raises:
    for i in range(64):
        var bit = UInt64(1) << UInt64(i)
        var idx = UInt64(i)
        var w0 = _wrap_mul_add(idx, 0x9E3779B97F4A7C15, 3)
        var w1 = _wrap_mul_add(idx, 0xBF58476D1CE4E5B9, 5)
        var w2 = _wrap_mul_add(idx, 0x94D049BB133111EB, 7)
        var w3 = _wrap_mul_add(idx, 0xA0761D6478BD642F, 11)
        var w1_traps: List[UInt64] = [HASH_K2, _wrap_neg(HASH_K2)]
        for trap in w1_traps:
            assert_not_equal(_hash_bytes(_pack32(w0, trap, w2, w3)), _hash_bytes(_pack32(w0 ^ bit, trap, w2, w3)))
            var r24_a = List[UInt8](length=24, fill=0)
            var r24_b = List[UInt8](length=24, fill=0)
            _put_u64(r24_a, 0, w0); _put_u64(r24_a, 8, trap); _put_u64(r24_a, 16, w3)
            _put_u64(r24_b, 0, w0 ^ bit); _put_u64(r24_b, 8, trap); _put_u64(r24_b, 16, w3)
            assert_not_equal(_hash_bytes(r24_a), _hash_bytes(r24_b))
        var w3_traps: List[UInt64] = [HASH_K3, _wrap_neg(HASH_K3)]
        for trap in w3_traps:
            assert_not_equal(_hash_bytes(_pack32(w0, w1, w2 ^ bit, trap)), _hash_bytes(_pack32(w0, w1, w2, trap)))
            var r24_a = List[UInt8](length=24, fill=0)
            var r24_b = List[UInt8](length=24, fill=0)
            _put_u64(r24_a, 0, w0); _put_u64(r24_a, 8, w2); _put_u64(r24_a, 16, trap)
            _put_u64(r24_b, 0, w0); _put_u64(r24_b, 8, w2 ^ bit); _put_u64(r24_b, 16, trap)
            assert_not_equal(_hash_bytes(r24_a), _hash_bytes(r24_b))
        var b_traps: List[UInt64] = [HASH_K1, _wrap_neg(HASH_K1), _wrap_sub(UInt64(16), HASH_K1)]
        for trap in b_traps:
            assert_not_equal(_hash_bytes(_pack16(w0, trap)), _hash_bytes(_pack16(w0 ^ bit, trap)))
            var seq_a = KeyHasher()
            seq_a.write(Span(_pack16(w2, trap)))
            var seq_b = KeyHasher()
            seq_b.write(Span(_pack16(w2, trap)))
            seq_a.write(Span(_pack16(w0, trap)))
            seq_b.write(Span(_pack16(w0 ^ bit, trap)))
            assert_not_equal(seq_a.finish(), seq_b.finish())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
