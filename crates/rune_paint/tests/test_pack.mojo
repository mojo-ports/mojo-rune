# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/{instance/pack_tests,clip_radii_tests,f16_tests}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for fade / clip-radius packing and binary16 conversion."""
from std.testing import assert_equal, assert_true, assert_not_equal, TestSuite
from std.math import inf, nan
from std.memory import bitcast
from rune_paint.f16 import f16_bits_to_f32, f32_to_f16_bits
from rune_paint.pack import STOP_FADE_BIAS, pack_clip_radii, unpack_clip_radii, pack_fade, unpack_fade, pack_u64_f32, unpack_u64_f32, bitcast_u32, bitcast_f32
from rune_paint.types import V4, U4
import rune_paint.shader_consts as sc

comptime INF = inf[DType.float32]()
comptime NAN = nan[DType.float32]()


def _nans() -> List[Float32]:
    return [NAN, bitcast_f32(0xFFC00000), bitcast_f32(0x7F800001), bitcast_f32(0xFF800001)]


def _bits4(v: V4) -> SIMD[DType.uint32, 4]:
    return SIMD[DType.uint32, 4](bitcast_u32(v[0]), bitcast_u32(v[1]), bitcast_u32(v[2]), bitcast_u32(v[3]))


def pack_edge0(w: Float32, origin: Float32, clip: Float32) -> Tuple[UInt32, UInt32]:
    var p = pack_fade(V4(w, 0, 0, 0), V4(origin, 0, 0, 0), V4(clip, 0, 0, 0))
    return (p[0] & 0xFFFF, p[2] & 0xFF)


def assert_edge(w: Float32, o: Float32, c: Float32, half: UInt16, off: UInt32) raises:
    var r = pack_edge0(w, o, c)
    assert_equal(r[0], UInt32(half))
    assert_equal(r[1], off)


def test_f16_known_values() raises:
    assert_equal(f32_to_f16_bits(0.0), 0x0000)
    assert_equal(f32_to_f16_bits(-0.0), 0x8000)
    assert_equal(f32_to_f16_bits(1.0), 0x3C00)
    assert_equal(f32_to_f16_bits(-1.0), 0xBC00)
    assert_equal(f32_to_f16_bits(65504.0), 0x7BFF)
    assert_equal(f32_to_f16_bits(INF), 0x7C00)
    assert_equal(f32_to_f16_bits(-INF), 0xFC00)
    assert_equal(bitcast_u32(f16_bits_to_f32(0x0000)), 0)
    assert_equal(bitcast_u32(f16_bits_to_f32(0x8000)), 0x80000000)
    assert_equal(bitcast_u32(f16_bits_to_f32(0x3C00)), bitcast_u32(Float32(1.0)))
    assert_equal(bitcast_u32(f16_bits_to_f32(0x0001)), 0x33800000)
    assert_equal(bitcast_u32(f16_bits_to_f32(0x7BFF)), bitcast_u32(Float32(65504.0)))
    assert_equal(bitcast_u32(f16_bits_to_f32(0xFC00)), bitcast_u32(-INF))


def test_f16_roundtrip_all_finite_and_matches_native() raises:
    # Every binary16 value decodes exactly (matches the stdlib Float16) and re-encodes to itself.
    for h in range(0x10000):
        var bits = UInt16(h)
        var exp = (h >> 10) & 0x1F
        var native = Float32(bitcast[DType.float16](bits))
        var ours = f16_bits_to_f32(bits)
        if exp == 31 and (h & 0x3FF) != 0:
            assert_true(ours != ours)
            continue
        assert_equal(bitcast_u32(ours), bitcast_u32(native))
        assert_equal(f32_to_f16_bits(ours), bits)


def test_f16_encode_matches_native_round_to_nearest_even() raises:
    var x = UInt32(0x33000000)
    var count = 0
    while x < 0x47800000:
        var f = bitcast_f32(x)
        var native = bitcast[DType.uint16](Float16(f))
        assert_equal(f32_to_f16_bits(f), native)
        assert_equal(f32_to_f16_bits(-f), native | 0x8000)
        x += 4099
        count += 1
    assert_true(count > 1000)


def test_pack_fade_matches_reference() raises:
    var w = V4(0.0, 16.0, -24.0, STOP_FADE_BIAS + 32.0)
    var o = V4(10.0, 20.0, 300.0, 400.0)
    var c = V4(14.0, 30.0, 288.0, 360.0)
    var got = pack_fade(w, o, c)
    # Reference built edge by edge, like upstream's `pack_fade_ref`.
    var halves = List[UInt32](length=4, fill=0)
    var offsets = UInt32(0)
    for e in range(4):
        var is_stops = w[e] > STOP_FADE_BIAS
        var raw = w[e] - STOP_FADE_BIAS if is_stops else w[e]
        halves[e] = UInt32(f32_to_f16_bits(raw))
        var dist = (c[e] - o[e]) if e < 2 else (o[e] - c[e])
        var aw = abs(raw)
        var off = min(max(dist / aw, Float32(0.0)), Float32(1.0)) if aw > 0.0 else Float32(0.0)
        var byte = min(UInt32(off * 127.0 + 0.5), UInt32(127)) | (UInt32(0x80) if is_stops else UInt32(0))
        offsets |= byte << UInt32(e * 8)
    assert_equal(got, U4(halves[0] | (halves[1] << 16), halves[2] | (halves[3] << 16), offsets, 0))
    var back = unpack_fade(got)
    assert_equal(back[0][1], 16.0)
    assert_equal(back[0][2], -24.0)


def test_pack_fade_handles_nan_infinities_non_finite_distance_and_neg_zero() raises:
    var pos_max = f32_to_f16_bits(65504.0)
    var neg_max = f32_to_f16_bits(-65504.0)
    var h16 = f32_to_f16_bits(16.0)
    for nanv in _nans():
        assert_edge(nanv, 0.0, 10.0, 0, 0)
        assert_edge(nanv, 0.0, INF, 0, 0)
        assert_edge(nanv, 0.0, -INF, 0, 0)
        assert_edge(nanv, 0.0, NAN, 0, 0)
    assert_edge(INF, 0.0, 100.0, pos_max, 0)
    assert_edge(INF, 100.0, 0.0, pos_max, 0)
    assert_edge(INF, 0.0, INF, pos_max, 127)
    assert_edge(INF, INF, 0.0, pos_max, 0)
    assert_edge(INF, INF, INF, pos_max, 0)
    assert_edge(INF, 0.0, NAN, pos_max, 0)
    assert_edge(-INF, 0.0, 100.0, neg_max, 0)
    assert_edge(-INF, 0.0, INF, neg_max, 127)
    assert_edge(-INF, INF, 0.0, neg_max, 0)
    assert_edge(-INF, 0.0, NAN, neg_max, 0)
    # Exact STOP_FADE_BIAS is not tagged as explicit stops (strict >).
    assert_edge(STOP_FADE_BIAS, 0.0, 0.0, pos_max, 0)
    assert_edge(16.0, INF, INF, h16, 0)
    assert_edge(16.0, 0.0, NAN, h16, 0)
    assert_edge(16.0, 0.0, INF, h16, 127)
    assert_edge(16.0, INF, 0.0, h16, 0)
    assert_edge(STOP_FADE_BIAS + 16.0, 0.0, NAN, h16, 0x80)
    assert_edge(STOP_FADE_BIAS + 16.0, 0.0, INF, h16, 0xFF)
    assert_edge(STOP_FADE_BIAS + 16.0, INF, 0.0, h16, 0x80)
    assert_edge(-0.0, 0.0, 10.0, 0x8000, 0)
    assert_edge(-0.0, 0.0, INF, 0x8000, 0)
    assert_edge(-0.0, 0.0, NAN, 0x8000, 0)
    assert_edge(0.0, 0.0, 10.0, 0x0000, 0)
    var all_inf = pack_fade(V4(INF), V4(0.0, 0.0, INF, 0.0), V4(INF, 0.0, 0.0, INF))
    var pair = UInt32(pos_max) | (UInt32(pos_max) << 16)
    assert_equal(all_inf[0], pair)
    assert_equal(all_inf[1], pair)
    assert_equal(all_inf[2], UInt32(127) | (UInt32(127) << 16))
    assert_equal(all_inf[3], 0)


def test_pack_fade_zero_fast_path() raises:
    var z = pack_fade(V4(0.0), V4(0.0), V4(0.0))
    assert_equal(z, U4(0))
    # -0.0 keeps its sign bit.
    var n = pack_fade(V4(-0.0), V4(0.0, 10.0, 90.0, 180.0), V4(-12.5, 4.0, 100.0, 200.0))
    assert_equal(n[0], UInt32(0x80008000))
    assert_equal(n[1], UInt32(0x80008000))
    assert_equal(n[2], 0)
    assert_equal(n[3], 0)
    for lane in range(4):
        var neg = V4(0.0)
        neg[lane] = -0.0
        var got = pack_fade(neg, V4(0.0), V4(10.0))
        assert_true(got != U4(0))


def test_pack_clip_radii_collapses_sub_quarter_pixel_mixed_corners_to_zero() raises:
    var clip = V4(0, 0, 40, 40)
    var below = bitcast_f32(bitcast_u32(Float32(0.25)) - 1)
    var cases: List[V4] = [V4(0.1, 0, 0, 0), V4(0, 0.2, 0.1, 0.24), V4(below, 0, 0, 0), V4(0, 0, 0, below), V4(below, 0, below, 0)]
    for r in cases:
        assert_equal(pack_clip_radii(clip, r), 0)
    var neg: List[V4] = [V4(-0.1, 0, 0, 0), V4(0, -0.2, -0.1, -0.24), V4(-below, 0, 0, 0), V4(0, 0, 0, -below)]
    for r in neg:
        assert_equal(pack_clip_radii(clip, r), 0)
    assert_equal(pack_clip_radii(V4(0, 0, 0.4, 0.4), V4(1, 0, 0, 0)), 0)
    var pos = pack_clip_radii(clip, V4(0.25, 0, 0, 0))
    assert_equal(pos, sc.CLIP_RADII_MIXED_TAG | 1)
    assert_equal(unpack_clip_radii(pos), V4(0.5, 0, 0, 0))
    var ng = pack_clip_radii(clip, V4(-0.25, 0, 0, 0))
    assert_equal(ng, sc.CLIP_RADII_MIXED_TAG | sc.CLIP_RADII_CONTINUOUS_BIT | 1)
    assert_equal(unpack_clip_radii(ng), V4(-0.5, 0, 0, 0))
    var last = pack_clip_radii(clip, V4(0, 0, 0, 0.25))
    assert_equal(last, sc.CLIP_RADII_MIXED_TAG | (UInt32(1) << (3 * sc.CLIP_RADII_LANE_BITS)))
    assert_equal(unpack_clip_radii(last), V4(0, 0, 0, 0.5))


def test_pack_clip_radii_maps_nan_and_neg_zero_to_zero() raises:
    var clip = V4(0, 0, 40, 40)
    for nanv in _nans():
        assert_equal(pack_clip_radii(clip, V4(nanv)), 0)
        assert_equal(pack_clip_radii(clip, V4(nanv, 0, 0, 0)), 0)
        assert_equal(pack_clip_radii(clip, V4(0, nanv, 0, nanv)), 0)
    var mixed_pos = unpack_clip_radii(pack_clip_radii(clip, V4(NAN, 8.0, 0.0, 4.5)))
    assert_equal(mixed_pos, V4(0.0, 8.0, 0.0, 4.5))
    assert_equal(bitcast_u32(mixed_pos[0]), 0)
    var mixed_neg = unpack_clip_radii(pack_clip_radii(clip, V4(NAN, -8.0, 0.0, -4.5)))
    assert_equal(mixed_neg, V4(0.0, -8.0, 0.0, -4.5))
    assert_equal(bitcast_u32(mixed_neg[0]), 0)
    assert_equal(bitcast_u32(mixed_neg[2]), 0)
    var big = V4(0, 0, 600, 600)
    assert_equal(unpack_clip_radii(pack_clip_radii(big, V4(NAN, 120.0, 0.0, 80.0))), V4(0.0, 120.0, 0.0, 80.0))
    assert_equal(pack_clip_radii(clip, V4(-0.0)), 0)
    assert_equal(pack_clip_radii(clip, V4(-0.0, 0.0, -0.0, 0.0)), 0)
    assert_equal(unpack_clip_radii(0), V4(0.0))


def test_pack_clip_radii_clamps_infinities_signed_continuous_and_normal_radii() raises:
    var clip = V4(0, 0, 40, 40)
    var uniform_max = bitcast_f32(sc.CLIP_RADII_MIXED_TAG - 1)
    assert_equal(unpack_clip_radii(pack_clip_radii(clip, V4(12.25))), V4(12.25))
    assert_equal(unpack_clip_radii(pack_clip_radii(clip, V4(-12.25))), V4(-12.25))
    assert_equal(pack_clip_radii(clip, V4(25.0)), bitcast_u32(Float32(20.0)))
    assert_equal(pack_clip_radii(clip, V4(-25.0)), bitcast_u32(Float32(-20.0)))
    assert_equal(pack_clip_radii(clip, V4(INF)), bitcast_u32(Float32(20.0)))
    assert_equal(pack_clip_radii(clip, V4(-INF)), bitcast_u32(Float32(-20.0)))
    assert_equal(unpack_clip_radii(pack_clip_radii(clip, V4(INF, 0.0, 8.0, NAN))), V4(20.0, 0.0, 8.0, 0.0))
    assert_equal(unpack_clip_radii(pack_clip_radii(clip, V4(-INF, 0.0, -8.0, NAN))), V4(-20.0, 0.0, -8.0, 0.0))
    var huge = V4(0, 0, 1e35, 1e35)
    var pos_word = pack_clip_radii(huge, V4(INF))
    var neg_word = pack_clip_radii(huge, V4(-INF))
    assert_not_equal(pos_word & sc.CLIP_RADII_MIXED_TAG, sc.CLIP_RADII_MIXED_TAG)
    assert_not_equal(neg_word & sc.CLIP_RADII_MIXED_TAG, sc.CLIP_RADII_MIXED_TAG)
    assert_equal(pos_word, bitcast_u32(uniform_max))
    assert_equal(neg_word, bitcast_u32(-uniform_max))
    assert_equal(unpack_clip_radii(pack_clip_radii(huge, V4(INF, 0.0, 0.0, NAN))), V4(254.0, 0.0, 0.0, 0.0))


def test_pack_clip_radii_handles_non_finite_and_non_positive_clip_extents() raises:
    var clips: List[V4] = [
        V4(NAN, 0, 40, 40), V4(0, NAN, 40, 40), V4(0, 0, NAN, 40), V4(0, 0, 40, NAN), V4(NAN),
        V4(INF, 0, INF, 40), V4(-INF, 0, -INF, 40), V4(INF, 0, 40, 40), V4(0, 0, -INF, 40),
        V4(40, 0, 10, 40), V4(0, 40, 40, 10), V4(10, 0, 10, 40), V4(0, 0, -0.0, 40),
    ]
    var radii: List[V4] = [V4(10.0), V4(-10.0), V4(10.0, 4.0, 0.0, 8.0), V4(INF), V4(NAN)]
    for c in clips:
        for r in radii:
            assert_equal(pack_clip_radii(c, r), 0)
    var uniform_max = bitcast_f32(sc.CLIP_RADII_MIXED_TAG - 1)
    assert_equal(pack_clip_radii(V4(0, 0, INF, 40), V4(30.0)), bitcast_u32(Float32(20.0)))
    assert_equal(pack_clip_radii(V4(0, 0, INF, 40), V4(NAN)), 0)
    assert_equal(pack_clip_radii(V4(0, 0, INF, INF), V4(8.0)), bitcast_u32(Float32(8.0)))
    assert_equal(pack_clip_radii(V4(0, 0, INF, INF), V4(INF)), bitcast_u32(uniform_max))
    assert_equal(pack_clip_radii(V4(-INF, -INF, INF, INF), V4(-INF)), bitcast_u32(-uniform_max))
    assert_equal(pack_clip_radii(V4(0, 0, INF, INF), V4(NAN)), 0)


def test_pack_u64_roundtrip() raises:
    var v = UInt64(0xDEADBEEFCAFE1234)
    assert_equal(unpack_u64_f32(pack_u64_f32(v)), v)
    assert_equal(pack_u64_f32(v)[0], 0x1234)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
