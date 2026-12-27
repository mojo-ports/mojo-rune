# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-exr/src/compress_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Parity and boundary tests for fused OpenEXR reorder+predictor encode and 2-chain SWAR decode."""

from std.testing import assert_equal, assert_true, TestSuite
from rune_exr.exr_compress import (
    DecodeScratch,
    compress_chunk,
    decompress_chunk,
    interleave,
    predictor,
    reconstruct,
    reconstruct_interleave,
    reorder_into,
    reorder_predict,
    sum_even_end,
    swar_add_u8,
    swar_prefix_sum_u8,
)
from rune_exr.exr_types import Compression, Channel

comptime SENTINEL: UInt8 = 0xA5


def _boundaries() -> List[UInt8]:
    return [0x00, 0x01, 0x7E, 0x7F, 0x80, 0xFE, 0xFF]


def _large_lens() -> List[Int]:
    return [127, 128, 129, 255, 256, 257, 1023, 1024, 1025]


def next_u64(mut state: UInt64) -> UInt64:
    state = state * 6_364_136_223_846_793_005 + 1_442_695_040_888_963_407
    return state


def prng_bytes(mut state: UInt64, n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for _ in range(n):
        out.append(UInt8(next_u64(state) >> 56))
    return out^


def pack_lanes(lanes: List[UInt8]) -> UInt64:
    """Little-endian lane packing: lanes[k] lands in bits 8k..8k+7."""
    var w = UInt64(0)
    for k in range(8):
        w |= UInt64(lanes[k]) << UInt64(8 * k)
    return w


def unpack_lanes(w: UInt64) -> List[UInt8]:
    var out = List[UInt8]()
    for k in range(8):
        out.append(UInt8((w >> UInt64(8 * k)) & 0xFF))
    return out^


def ref_reorder_predict(raw: List[UInt8]) -> List[UInt8]:
    var n = len(raw)
    var half = (n + 1) // 2
    var out = List[UInt8](length=n, fill=0)
    for j in range(half):
        out[j] = raw[2 * j]
    for j in range(n - half):
        out[half + j] = raw[2 * j + 1]
    if n > 1:
        var prev = out[0]
        for i in range(1, n):
            var cur = out[i]
            out[i] = UInt8((Int(cur) - Int(prev) + 128) & 0xFF)
            prev = cur
    return out^


def ref_reconstruct_interleave(src: List[UInt8]) -> List[UInt8]:
    var n = len(src)
    var unpred = src.copy()
    if n > 1:
        var prev = unpred[0]
        for i in range(1, n):
            var cur = UInt8((Int(prev) + Int(unpred[i]) - 128) & 0xFF)
            unpred[i] = cur
            prev = cur
    var half = (n + 1) // 2
    var out = List[UInt8](length=n, fill=0)
    for j in range(half):
        out[2 * j] = unpred[j]
    for j in range(n - half):
        out[2 * j + 1] = unpred[half + j]
    return out^


def assert_fused_parity(raw: List[UInt8], arbitrary_encoded: List[UInt8]) raises:
    var n = len(raw)
    var expected_enc = ref_reorder_predict(raw)
    var helper_enc = List[UInt8](length=n + 7, fill=SENTINEL)
    reorder_into(raw, helper_enc)
    predictor(helper_enc)
    assert_equal(len(helper_enc), n)
    for i in range(n):
        assert_equal(helper_enc[i], expected_enc[i])

    var fused_enc = List[UInt8](length=n, fill=SENTINEL)
    reorder_predict(raw, fused_enc)
    assert_equal(len(fused_enc), n, "encode length")
    for i in range(n):
        assert_equal(fused_enc[i], expected_enc[i], "encode mismatch")

    var roundtrip = List[UInt8](length=n, fill=SENTINEL)
    reconstruct_interleave(fused_enc, roundtrip, n)
    for i in range(n):
        assert_equal(roundtrip[i], raw[i], "round-trip mismatch")

    var m = len(arbitrary_encoded)
    var expected_dec = ref_reconstruct_interleave(arbitrary_encoded)
    var helper_tmp = arbitrary_encoded.copy()
    reconstruct(helper_tmp)
    var helper_dec = List[UInt8](length=m, fill=SENTINEL)
    interleave(helper_tmp, helper_dec)
    for i in range(m):
        assert_equal(helper_dec[i], expected_dec[i])

    var fused_dec = List[UInt8](length=m, fill=SENTINEL)
    reconstruct_interleave(arbitrary_encoded, fused_dec, m)
    for i in range(m):
        assert_equal(fused_dec[i], expected_dec[i], "decode mismatch")


def test_swar_add_u8_has_zero_cross_lane_carry() raises:
    var bounds = _boundaries()
    for lane in range(8):
        for ai in range(len(bounds)):
            for bi in range(len(bounds)):
                # Fill every neighbor lane with 0xFF so any stray carry is exposed immediately.
                var a_lanes = List[UInt8](length=8, fill=0xFF)
                var b_lanes = List[UInt8](length=8, fill=0xFF)
                a_lanes[lane] = bounds[ai]
                b_lanes[lane] = bounds[bi]
                var got = unpack_lanes(swar_add_u8(pack_lanes(a_lanes), pack_lanes(b_lanes)))
                for k in range(8):
                    var want = UInt8(0xFE)
                    if k == lane:
                        want = bounds[ai] + bounds[bi]
                    assert_equal(got[k], want, "lane mismatch")

    var seed = UInt64(0x1357_9BDF_2468_ACE0)
    for _ in range(512):
        var a = next_u64(seed)
        var b = next_u64(seed)
        var got = unpack_lanes(swar_add_u8(a, b))
        var ab = unpack_lanes(a)
        var bb = unpack_lanes(b)
        for i in range(8):
            assert_equal(got[i], ab[i] + bb[i])


def test_swar_prefix_sum_u8_matches_scalar_boundaries_and_prng() raises:
    var cases = List[List[UInt8]]()
    cases.append(List[UInt8](length=8, fill=0x00))
    cases.append(List[UInt8](length=8, fill=0xFF))
    cases.append(List[UInt8](length=8, fill=0x80))
    cases.append(List[UInt8](length=8, fill=0x7F))
    cases.append(List[UInt8](length=8, fill=0x01))
    cases.append([0x7F, 0x01, 0x80, 0xFF, 0x7F, 0x80, 0x01, 0xFF])
    cases.append([0xFF, 0x00, 0xFF, 0x00, 0xFF, 0x00, 0xFF, 0x00])
    for ci in range(len(cases)):
        var lanes = cases[ci].copy()
        var got = unpack_lanes(swar_prefix_sum_u8(pack_lanes(lanes)))
        var acc = UInt8(0)
        for i in range(8):
            acc = UInt8((Int(acc) + Int(lanes[i])) & 0xFF)
            assert_equal(got[i], acc)

    var seed = UInt64(0x9E37_79B9_7F4A_7C15)
    for _ in range(1024):
        var w = next_u64(seed)
        var got = unpack_lanes(swar_prefix_sum_u8(w))
        var lanes = unpack_lanes(w)
        var acc = UInt8(0)
        for i in range(8):
            acc = UInt8((Int(acc) + Int(lanes[i])) & 0xFF)
            assert_equal(got[i], acc)


def test_sum_even_end_matches_reconstruct_across_lengths() raises:
    var seed = UInt64(0xA076_1D64_78BD_642F)
    var lens = List[Int]()
    for n in range(1, 66):
        lens.append(n)
    for n in _large_lens():
        lens.append(n)
    for n in lens:
        var lo = prng_bytes(seed, n)
        var unpred = lo.copy()
        reconstruct(unpred)
        assert_equal(sum_even_end(lo, n), unpred[n - 1], "len " + String(n))

    var fills: List[UInt8] = [0x00, 0x7F, 0x80, 0xFF]
    var small: List[Int] = [1, 2, 7, 8, 9, 15, 16, 17, 31, 32, 33]
    for fill in fills:
        for n in small:
            var lo = List[UInt8](length=n, fill=fill)
            var unpred = lo.copy()
            reconstruct(unpred)
            assert_equal(sum_even_end(lo, n), unpred[n - 1], "fill len " + String(n))


def test_fused_encode_and_decode_match_reference_all_small_and_large_lengths() raises:
    var seed = UInt64(0xD1B5_4A32_D192_ED03)
    var lens = List[Int]()
    for n in range(65):
        lens.append(n)
    for n in _large_lens():
        lens.append(n)
    for n in lens:
        var raw = prng_bytes(seed, n)
        var enc = prng_bytes(seed, n)
        assert_fused_parity(raw, enc)


def test_fused_encode_and_decode_match_reference_on_adversarial_patterns() raises:
    var lens: List[Int] = [0, 1, 2, 3, 4, 15, 16, 17, 31, 32, 33, 255, 256, 257]
    var fills: List[UInt8] = [0x00, 0x7F, 0x80, 0xFF]
    var alt_a: List[UInt8] = [0x00, 0xFF, 0x7F, 0x80]
    var alt_b: List[UInt8] = [0xFF, 0x00, 0x80, 0x7F]
    for n in lens:
        for fill in fills:
            var buf = List[UInt8](length=n, fill=fill)
            assert_fused_parity(buf, buf)
        for p in range(4):
            var alt = List[UInt8]()
            for i in range(n):
                alt.append(alt_a[p] if i % 2 == 0 else alt_b[p])
            assert_fused_parity(alt, alt)
        var asc = List[UInt8]()
        var desc = List[UInt8]()
        for i in range(n):
            asc.append(UInt8(i & 0xFF))
            desc.append(UInt8((~i) & 0xFF))
        assert_fused_parity(asc, desc)


def test_compress_and_decompress_chunk_round_trip_with_reused_scratch() raises:
    var lens: List[Int] = [256, 65, 513, 17, 1, 0, 257]
    var comps: List[Compression] = [Compression.Rle, Compression.Zips, Compression.Zip]
    var no_channels = List[Channel]()
    for compression in comps:
        var tmp = List[UInt8]()
        var compressed = List[UInt8]()
        var scratch = DecodeScratch()
        for n in lens:
            # Constant-stride even/odd ramps wrap past 0x7F/0x80/0xFF while collapsing under RLE
            # and zlib so larger chunks exercise the compressed fused decode path.
            var raw = List[UInt8]()
            for i in range(n):
                if i % 2 == 0:
                    raw.append(UInt8((i // 2) & 0xFF))
                else:
                    raw.append(UInt8(((i // 2) * 3) & 0xFF))
            var shrunk = compress_chunk(compression, 6, raw, tmp, compressed)
            if n >= 256:
                assert_true(shrunk, "expected compression to shrink len " + String(n))
            var packed = compressed.copy() if shrunk else raw.copy()
            decompress_chunk(compression, packed, n, n, 1, no_channels, n, scratch)
            for i in range(n):
                assert_equal(scratch.raw[i], raw[i], "len " + String(n) + " at " + String(i))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
