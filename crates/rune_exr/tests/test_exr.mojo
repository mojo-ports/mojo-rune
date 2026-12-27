# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-exr/tests/conformance.rs (subset)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_raises, TestSuite
from rune_exr.exr_f16 import f16_to_f32, f32_to_f16, f32_to_bits, f32_from_bits, F16_NAN
from rune_exr.exr_piz import PIZ_TABLE_BYTES
from rune_exr.exr_types import Compression, Box2i
from rune_exr.exr_error import ExrLimits
from rune_exr.exr_encode import encode_rgba_f32, encode_rgba_f16
from rune_exr.exr_decode import decode_rgba_f32, decode_rgba_f16, decode_info
from rune_exr.exr_header import is_exr


def test_f16_exhaustive() raises:
    var nan_count = 0
    for bits in range(65536):
        var exp = (bits >> 10) & 0x1F
        var mant = bits & 0x3FF
        var wide = f16_to_f32(bits)
        if exp == 31 and mant != 0:
            nan_count += 1
            assert_equal(f32_to_bits(wide), UInt32(0x7FC00000))
            assert_equal(f32_to_f16(wide), F16_NAN)
        else:
            assert_equal(f32_to_f16(wide), bits)
    assert_equal(nan_count, 2046)
    assert_equal(f32_to_f16(Float32(65520.0)), 0x7C00)
    assert_equal(f32_to_f16(f32_from_bits(f32_to_bits(Float32(65520.0)) - 1)), 0x7BFF)


def test_roundtrip_compressions() raises:
    var px = List[Float32]()
    for i in range(4 * 7 * 19):
        px.append(Float32(i % 5) * 0.25)
    var comps = [Compression.Uncompressed, Compression.Rle, Compression.Zips, Compression.Zip]
    for ci in range(4):
        var enc = encode_rgba_f32(7, 19, px, comps[ci])
        assert_true(is_exr(enc))
        var d = decode_rgba_f32(enc, ExrLimits.default())
        assert_equal(d.width, 7)
        for i in range(len(px)):
            assert_equal(f32_to_bits(d.pixels[i]), f32_to_bits(px[i]))


def test_f16_roundtrip_and_errors() raises:
    var px = List[UInt16]()
    for i in range(4 * 3 * 3):
        px.append(UInt16(0x3C00 + i))
    var enc = encode_rgba_f16(3, 3, px, Compression.Zip)
    var d = decode_rgba_f16(enc, ExrLimits.default())
    for i in range(len(px)):
        assert_equal(Int(d.pixels[i]), Int(px[i]))
    with assert_raises(contains="UnexpectedEof"):
        _ = decode_info(List[UInt8](), ExrLimits.default())
    var bad = enc.copy()
    bad[0] = 0
    with assert_raises(contains="InvalidSignature"):
        _ = decode_info(bad, ExrLimits.default())
    for n in range(len(enc)):
        var t = List[UInt8]()
        for i in range(n):
            t.append(enc[i])
        try:
            _ = decode_rgba_f16(t, ExrLimits.default())
            assert_true(False)
        except e:
            pass


def test_piz_table_bytes() raises:
    assert_equal(PIZ_TABLE_BYTES, 860168)


def test_box2i() raises:
    var b = Box2i.from_origin_and_size(-5, 3, 10, 2)
    assert_equal(b.x_max, 4)
    with assert_raises(contains="InvalidDimensions"):
        _ = Box2i.from_origin_and_size(2147483647, 0, 2, 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
