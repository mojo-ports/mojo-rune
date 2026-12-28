# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/mips/halve_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Part 72.5: `mips/halve` tests (3 upstream tests, all 3 ported here).

Ported: `odd_polyphase_matches_reference_and_preserves_prefix`,
`odd_polyphase_sliced_rows_match_whole_and_handle_empty_and_opaque` and
`odd_polyphase_exact_alpha_half_tie_and_zero_dimensions`. The `reference_odd` oracle uses the
`f32` sRGB helpers of `rune_image.mips.srgb` (the same `srgb_decode`/`srgb_encode` that
`rune_core::color` provides upstream, computed in `f32` and summed in `f64` as the Rust oracle does).
Deviations: the oracle's own 1e-12 overlap self-check is omitted, the Rust `assert!`/`assert_eq!`
checks are `assert_*` from `std.testing`, and
`synthetic` uses a 64-bit multiply with a 32-bit wrap (`mul32`) in place of `u32::wrapping_mul`.
Run with `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port` on this file.
"""

from std.math import abs
from std.testing import assert_equal, assert_true, TestSuite
from rune_motion.math import round_away
from rune_image.mips.halve import downsample_mip_rows
from rune_image.mips.srgb import Srgb, srgb_decode, srgb_encode, srgb_table


def mul32(a: Int, b: Int) -> Int:
    """`(a * b) mod 2^32` for `a, b < 2^32`, without overflowing 64-bit `Int`."""
    var lo = a * (b & 0xFFFF)
    var hi = (a * (b >> 16)) & 0xFFFF
    return (lo + (hi << 16)) & 0xFFFFFFFF


def synthetic(w: Int, h: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for y in range(h):
        for x in range(w):
            var n = mul32(mul32(x, 0x9E3779B9) ^ mul32(y, 0x85EBCA6B), 0xC2B2AE35) >> 24
            var k = (x // 7 + y // 5) % 5
            var alpha: Int
            if k == 0:
                alpha = 255
            elif k == 1:
                alpha = 0
            elif k == 2:
                alpha = x * 255 // w
            elif k == 3:
                alpha = n
            else:
                alpha = 1 + y % 3
            out.append(UInt8(x * 255 // w))
            out.append(UInt8(y * 255 // h))
            out.append(UInt8(n))
            out.append(UInt8(alpha))
    return out^


def premultiply(src: List[UInt8], srgb: Srgb) -> List[UInt8]:
    var out = List[UInt8]()
    var i = 0
    while i < len(src):
        var a = Int(src[i + 3])
        if a == 255:
            for c in range(4):
                out.append(src[i + c])
        elif a == 0:
            out.append(UInt8(0))
            out.append(UInt8(0))
            out.append(UInt8(0))
            out.append(UInt8(0))
        else:
            var af = Float32(a) / Float32(255.0)
            for c in range(3):
                out.append(srgb.encode(srgb.decode[Int(src[i + c])] * af, UInt8(a)))
            out.append(UInt8(a))
        i += 4
    return out^


def axis_taps(n: Int, nn: Int, i: Int) -> Tuple[List[Int], List[Int], Int, Int]:
    """Source indices and weights for output `i` along an axis of length `n` (halved to `nn`).

    Returns `(src_indices, weights, tap_count, denominator)`.
    """
    var idx: List[Int] = []
    var wts: List[Int] = []
    if n == 1:
        idx.append(0)
        wts.append(1)
        return (idx^, wts^, 1, 1)
    if n % 2 == 0:
        idx.append(2 * i)
        idx.append(2 * i + 1)
        wts.append(1)
        wts.append(1)
        return (idx^, wts^, 2, 2)
    idx.append(2 * i)
    idx.append(2 * i + 1)
    idx.append(2 * i + 2)
    wts.append(nn - i)
    wts.append(nn)
    wts.append(i + 1)
    return (idx^, wts^, 3, n)


def decode64(v: UInt8) -> Float64:
    """`f64::from(srgb_decode(v as f32 / 255.0))` as the Rust oracle computes it."""
    return Float64(srgb_decode(Float32(Int(v)) / Float32(255.0)))


def reference_odd(w: Int, h: Int, src: List[UInt8], straight: Bool) -> List[UInt8]:
    """Exact rational-alpha, `f64`-linear continuous-area halving reference."""
    var nw = max(w // 2, 1)
    var nh = max(h // 2, 1)
    var out = List[UInt8]()
    for y in range(nh):
        var yt = axis_taps(h, nh, y)
        var yd = yt[3]
        for x in range(nw):
            var xt = axis_taps(w, nw, x)
            var den = xt[3] * yd
            var sum0 = Float64(0.0)
            var sum1 = Float64(0.0)
            var sum2 = Float64(0.0)
            var sum_a = 0
            for jy in range(yt[2]):
                var sy = yt[0][jy]
                var wy = yt[1][jy]
                for jx in range(xt[2]):
                    var sx = xt[0][jx]
                    var wx = xt[1][jx]
                    var p = (sy * w + sx) * 4
                    var wt = wx * wy
                    var pa = Int(src[p + 3])
                    sum_a += pa * wt
                    var scale = Float64(wt)
                    if straight:
                        scale = (Float64(pa) / 255.0) * Float64(wt)
                    sum0 += decode64(src[p]) * scale
                    sum1 += decode64(src[p + 1]) * scale
                    sum2 += decode64(src[p + 2]) * scale
            var a = (sum_a + den // 2) // den
            var cap = Float64(a) / 255.0
            out.append(ref_enc(sum0, den, cap))
            out.append(ref_enc(sum1, den, cap))
            out.append(ref_enc(sum2, den, cap))
            out.append(UInt8(a))
    return out^


def ref_enc(v: Float64, den: Int, cap: Float64) -> UInt8:
    """Reference colour encode: `(srgb_encode(min(v / den, cap)) clamped * 255).round()`."""
    var t = v / Float64(den)
    if t > cap:
        t = cap
    var c = srgb_encode(Float32(t))
    if c < Float32(0.0):
        c = Float32(0.0)
    if c > Float32(1.0):
        c = Float32(1.0)
    return UInt8(Int(round_away(c * Float32(255.0))))


def same_bytes(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def test_odd_polyphase_matches_reference_and_preserves_prefix() raises:
    var srgb = srgb_table()
    var sizes = List[Tuple[Int, Int]]()
    sizes.append((2, 1))
    sizes.append((3, 1))
    sizes.append((1, 2))
    sizes.append((1, 3))
    sizes.append((1, 7))
    sizes.append((5, 5))
    sizes.append((7, 5))
    sizes.append((5, 8))
    sizes.append((8, 5))
    sizes.append((17, 9))
    sizes.append((31, 32))
    sizes.append((32, 31))
    sizes.append((65, 33))
    for s in sizes:
        var w = s[0]
        var h = s[1]
        var straight_src = synthetic(w, h)
        var premul_src = premultiply(straight_src, srgb)
        var nw = max(w // 2, 1)
        var nh = max(h // 2, 1)
        for variant in range(2):
            var straight = variant == 0
            var src = straight_src.copy() if straight else premul_src.copy()
            var got = List[UInt8]()
            got.append(UInt8(0xAA))
            got.append(UInt8(0xBB))
            got.append(UInt8(0xCC))
            downsample_mip_rows(w, h, src, straight, 0, nh, got, srgb)
            assert_equal(Int(got[0]), 0xAA)
            assert_equal(Int(got[1]), 0xBB)
            assert_equal(Int(got[2]), 0xCC)
            assert_equal(len(got) - 3, nw * nh * 4)
            var want = reference_odd(w, h, src, straight)
            var worst = 0
            for i in range(nw * nh * 4):
                var d = abs(Int(got[3 + i]) - Int(want[i]))
                if d > worst:
                    worst = d
            assert_true(worst <= 1)
            var p = 0
            while p < nw * nh:
                var o = 3 + p * 4
                assert_true(Int(got[o + 3]) > 0 or (got[o] == 0 and got[o + 1] == 0 and got[o + 2] == 0))
                p += 1

    # 31x32 pixel (14, 0) has exact rational alpha 93/62 = 1.5, rounding half-away-from-zero to 2.
    var got = List[UInt8]()
    downsample_mip_rows(31, 32, synthetic(31, 32), True, 0, 1, got, srgb)
    assert_equal(Int(got[14 * 4 + 3]), 2)


def test_odd_polyphase_sliced_rows_match_whole_and_handle_empty_and_opaque() raises:
    var srgb = srgb_table()
    var src = synthetic(19, 13)
    var whole = List[UInt8]()
    downsample_mip_rows(19, 13, src, True, 0, 6, whole, srgb)
    var sliced = List[UInt8]()
    for y in range(6):
        downsample_mip_rows(19, 13, src, True, y, y + 1, sliced, srgb)
    assert_true(same_bytes(sliced, whole))

    # Empty row range appends zero bytes.
    var prefix = List[UInt8]()
    prefix.append(UInt8(1))
    prefix.append(UInt8(2))
    prefix.append(UInt8(3))
    prefix.append(UInt8(4))
    downsample_mip_rows(19, 13, src, True, 3, 3, prefix, srgb)
    assert_equal(len(prefix), 4)
    assert_equal(Int(prefix[3]), 4)

    # Constant opaque image stays opaque with colour within 1 LSB.
    var solid = List[UInt8]()
    for _ in range(7 * 5):
        solid.append(UInt8(42))
        solid.append(UInt8(180))
        solid.append(UInt8(99))
        solid.append(UInt8(255))
    var solid_out = List[UInt8]()
    downsample_mip_rows(7, 5, solid, True, 0, 2, solid_out, srgb)
    var p = 0
    while p < len(solid_out) // 4:
        var o = p * 4
        assert_equal(Int(solid_out[o + 3]), 255)
        assert_true(abs(Int(solid_out[o]) - 42) <= 1)
        assert_true(abs(Int(solid_out[o + 1]) - 180) <= 1)
        assert_true(abs(Int(solid_out[o + 2]) - 99) <= 1)
        p += 1

    # Straight-alpha fully transparent pixels with arbitrary RGB emit `[0, 0, 0, 0]`.
    var clear = List[UInt8]()
    for _ in range(5 * 3):
        clear.append(UInt8(255))
        clear.append(UInt8(128))
        clear.append(UInt8(64))
        clear.append(UInt8(0))
    var clear_out = List[UInt8]()
    downsample_mip_rows(5, 3, clear, True, 0, 1, clear_out, srgb)
    for b in clear_out:
        assert_equal(Int(b), 0)


def test_odd_polyphase_exact_alpha_half_tie_and_zero_dimensions() raises:
    var srgb = srgb_table()

    # 25x2 straight-alpha with `[255, 255, 255, 5]` at `(14, 0)` and transparent black elsewhere:
    # output `x = 7` has `wx = 5`, `wy = 1`, `denom = 25 * 2 = 50`, so exact weighted alpha is
    # `25 / 50 = 0.5` (rounds half-away-from-zero to `1`), avoiding `f32` drift that would clamp
    # linear `1 / 510` (sRGB `6`) down to `[0, 0, 0, 0]`.
    var img = List[UInt8]()
    for _ in range(25 * 2):
        img.append(UInt8(0))
        img.append(UInt8(0))
        img.append(UInt8(0))
        img.append(UInt8(0))
    img[14 * 4] = UInt8(255)
    img[14 * 4 + 1] = UInt8(255)
    img[14 * 4 + 2] = UInt8(255)
    img[14 * 4 + 3] = UInt8(5)
    var out = List[UInt8]()
    downsample_mip_rows(25, 2, img, True, 0, 1, out, srgb)
    assert_equal(Int(out[7 * 4]), 6)
    assert_equal(Int(out[7 * 4 + 1]), 6)
    assert_equal(Int(out[7 * 4 + 2]), 6)
    assert_equal(Int(out[7 * 4 + 3]), 1)
    assert_true(same_bytes(out, reference_odd(25, 2, img, True)))

    # Zero width or height with a non-empty row range returns without mutating `out`.
    var empty = List[UInt8]()
    var prefix = List[UInt8]()
    prefix.append(UInt8(9))
    prefix.append(UInt8(8))
    prefix.append(UInt8(7))
    downsample_mip_rows(0, 5, empty, True, 0, 2, prefix, srgb)
    downsample_mip_rows(5, 0, empty, False, 0, 2, prefix, srgb)
    assert_equal(len(prefix), 3)
    assert_equal(Int(prefix[0]), 9)
    assert_equal(Int(prefix[1]), 8)
    assert_equal(Int(prefix[2]), 7)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
