# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-patch/src/varint.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_patch.varint import encode_u64, decode_u64, zigzag_encode, zigzag_decode


def test_unsigned_round_trip() raises:
    var cases: List[UInt64] = [0, 127, 128, 300, 0xffffffffffffffff]
    for n in cases:
        var bytes = List[UInt8]()
        var count = encode_u64(n, bytes)
        var result = decode_u64(bytes)
        assert_equal(result[0], n)
        assert_equal(result[1], count)
    var wire: List[UInt8] = [0xac, 0x02, 0xff]
    assert_equal(decode_u64(wire)[0], UInt64(300))


def test_zigzag_round_trip() raises:
    assert_equal(zigzag_encode(-1), UInt64(1))
    assert_equal(zigzag_encode(1), UInt64(2))
    assert_equal(zigzag_decode(0xffffffffffffffff), Int64(-9223372036854775807) - 1)


def test_truncated_varint() raises:
    var wire: List[UInt8] = [0x80]
    var rejected = False
    try:
        _ = decode_u64(wire)
    except:
        rejected = True
    assert_true(rejected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
