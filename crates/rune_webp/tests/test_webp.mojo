# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/tests/conformance.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ported: real_libwebp_lossless_vectors_are_bit_exact, real_libwebp_lossy_vp8_and_alpha_match_reference,
plus container/limit error checks. Run: `pixi run mojo run --Werror -I webp webp/test_webp.mojo`.
The other upstream tests build streams with a BitWriter and are covered instead by the Rust-vs-Mojo golden diff."""

from std.testing import TestSuite, assert_equal, assert_true
from rune_webp.webp import (
    decode_info,
    decode_premul_rgba8,
    decode_premul_rgba8_into,
    decode_rgb8,
    decode_rgb8_into,
    decode_rgba8,
)
from rune_webp.webp_core import premultiply_channel
from rune_webp.webp_error import DecodeLimits
from rune_webp.webp_riff import KIND_EXTENDED, KIND_LOSSLESS, KIND_LOSSY
from rune_webp.webp_vectors import (
    ref_yuv_grad_odd,
    ref_yuv_solid,
    ref_yuv_tex,
    ref_yuv_tex_hiq,
    vec_vp8_alpha,
    vec_vp8_grad_odd,
    vec_vp8_solid,
    vec_vp8_tex,
    vec_vp8_tex_hiq,
    vec_vp8l_pal12,
    vec_vp8l_pal2,
    vec_vp8l_pal4,
    vec_vp8l_tex,
)


def px4(mut v: List[UInt8], r: Int, g: Int, b: Int, a: Int):
    v.append(UInt8(r & 0xFF))
    v.append(UInt8(g & 0xFF))
    v.append(UInt8(b & 0xFF))
    v.append(UInt8(a & 0xFF))


def test_lossless_vectors_bit_exact() raises:
    var limits = DecodeLimits.default()
    var exp_tex = List[UInt8]()
    for y in range(29):
        for x in range(33):
            var v = ((x * 37) ^ (y * 53) ^ ((x * y) * 11)) & 255
            var r = v if (x // 4 + y // 4) % 2 == 0 else 255 - v
            var g = (x * 7 + y * 13) + (v >> 2)
            var b = x * 11 - y * 5
            px4(exp_tex, r, g, b, 255)
    var dec = decode_rgba8(vec_vp8l_tex(), limits)
    assert_equal(dec.info.width, 33)
    assert_equal(dec.info.height, 29)
    assert_equal(dec.info.kind, KIND_LOSSLESS)
    assert_true(dec.pixels == exp_tex)

    var exp2 = List[UInt8]()
    for y in range(5):
        for x in range(17):
            if (x + y) % 2 == 0:
                px4(exp2, 10, 20, 30, 255)
            else:
                px4(exp2, 240, 200, 50, 128)
    var d2 = decode_rgba8(vec_vp8l_pal2(), limits)
    assert_true(d2.info.has_alpha)
    assert_true(d2.pixels == exp2)

    var p2 = decode_premul_rgba8(vec_vp8l_pal2(), limits)
    for i in range(len(exp2) // 4):
        var a = Int(d2.pixels[i * 4 + 3])
        assert_equal(Int(p2.pixels[i * 4 + 3]), a)
        for c in range(3):
            assert_equal(Int(p2.pixels[i * 4 + c]), premultiply_channel(Int(d2.pixels[i * 4 + c]), a))
    var into = List[UInt8](length=len(exp2), fill=0)
    _ = decode_premul_rgba8_into(vec_vp8l_pal2(), into, limits)
    assert_true(into == p2.pixels)
    var rgb = decode_rgb8(vec_vp8l_pal2(), limits)
    assert_equal(len(rgb.pixels), 17 * 5 * 3)
    assert_equal(Int(rgb.pixels[0]), 10)
    assert_equal(Int(rgb.pixels[1]), 20)
    assert_equal(Int(rgb.pixels[2]), 30)

    var pal4: List[Int] = [10, 20, 30, 255, 200, 10, 50, 200, 30, 220, 40, 100, 0, 0, 0, 0]
    var exp4 = List[UInt8]()
    for y in range(5):
        for x in range(13):
            var k = ((x * 3 + y) % 4) * 4
            px4(exp4, pal4[k], pal4[k + 1], pal4[k + 2], pal4[k + 3])
    assert_true(decode_rgba8(vec_vp8l_pal4(), limits).pixels == exp4)

    var exp12 = List[UInt8]()
    for y in range(5):
        for x in range(11):
            var i = (x + y * 5) % 12
            if i == 0:
                px4(exp12, 0, 0, 0, 0)
            else:
                px4(exp12, i * 21, 255 - i * 19, i * 37 + 13, i * 23)
    assert_true(decode_rgba8(vec_vp8l_pal12(), limits).pixels == exp12)


def yuv_to_rgba(w: Int, h: Int, yuv: List[UInt8]) -> List[UInt8]:
    var uw = (w + 1) // 2
    var uh = (h + 1) // 2
    var out = List[UInt8]()
    for y in range(h):
        for x in range(w):
            var luma = (Int(yuv[y * w + x]) - 16) * 19077
            var u = Int(yuv[w * h + (y >> 1) * uw + (x >> 1)]) - 128
            var v = Int(yuv[w * h + uw * uh + (y >> 1) * uw + (x >> 1)]) - 128
            out.append(UInt8(clamp((luma + 26149 * v + 8192) >> 14)))
            out.append(UInt8(clamp((luma - 6419 * u - 13320 * v + 8192) >> 14)))
            out.append(UInt8(clamp((luma + 33050 * u + 8192) >> 14)))
            out.append(255)
    return out^


def clamp(v: Int) -> Int:
    if v < 0:
        return 0
    if v > 255:
        return 255
    return v


def check_lossy(name: String, bytes: List[UInt8], yuv: List[UInt8], w: Int, h: Int) raises:
    var limits = DecodeLimits.default()
    var info = decode_info(bytes, limits)
    assert_equal(info.width, w)
    assert_equal(info.height, h)
    assert_equal(info.kind, KIND_LOSSY)
    assert_true(not info.has_alpha)
    assert_true(not info.is_animated)
    assert_equal(info.num_frames, 1)
    var rgba = decode_rgba8(bytes, limits)
    assert_equal(len(rgba.pixels), w * h * 4)
    var rgb = List[UInt8](length=w * h * 3, fill=0)
    _ = decode_rgb8_into(bytes, rgb, limits)
    for i in range(w * h):
        assert_equal(Int(rgba.pixels[i * 4 + 3]), 255)
        for c in range(3):
            assert_equal(Int(rgba.pixels[i * 4 + c]), Int(rgb[i * 3 + c]))
    assert_true(rgba.pixels == yuv_to_rgba(w, h, yuv))


def test_lossy_vectors_match_reference() raises:
    check_lossy("vp8_solid", vec_vp8_solid(), ref_yuv_solid(), 16, 16)
    check_lossy("vp8_grad_odd", vec_vp8_grad_odd(), ref_yuv_grad_odd(), 17, 13)
    check_lossy("vp8_tex", vec_vp8_tex(), ref_yuv_tex(), 33, 29)
    check_lossy("vp8_tex_hiq", vec_vp8_tex_hiq(), ref_yuv_tex_hiq(), 16, 16)

    var limits = DecodeLimits.default()
    var va = decode_rgba8(vec_vp8_alpha(), limits)
    assert_equal(va.info.kind, KIND_EXTENDED)
    assert_true(va.info.has_alpha)
    for y in range(16):
        for x in range(16):
            var o = (y * 16 + x) * 4
            var exp_a = (x * 16 + y) & 0xFF
            assert_equal(Int(va.pixels[o + 3]), exp_a)
            if exp_a > 16:
                var dr = Int(va.pixels[o]) - x * 16
                var db = Int(va.pixels[o + 2]) - y * 16
                assert_true(dr <= 28 and dr >= -28)
                assert_true(db <= 28 and db >= -28)


def expect_err(bytes: List[UInt8], limits: DecodeLimits, msg: String) raises:
    try:
        _ = decode_rgba8(bytes, limits)
    except e:
        assert_equal(String(e), msg)
        return
    raise Error("expected error " + msg)


def test_container_errors_and_limits() raises:
    var lim = DecodeLimits.default()
    expect_err(List[UInt8](), lim, "UnexpectedEof")
    var junk: List[UInt8] = [1, 2, 3]
    expect_err(junk, lim, "InvalidSignature")
    var riff: List[UInt8] = [82, 73, 70, 70]
    expect_err(riff, lim, "UnexpectedEof")
    var v = vec_vp8l_pal2()
    var cut = List[UInt8]()
    for i in range(len(v) - 3):
        cut.append(v[i])
    expect_err(cut, lim, "UnexpectedEof")
    expect_err(v, DecodeLimits.new(4, 4, 100, 1000), "DimensionsExceeded { width: 17, height: 5 }")
    expect_err(v, DecodeLimits.new(100, 100, 50, 1000), "PixelsExceeded { pixels: 85, max: 50 }")
    expect_err(
        v, DecodeLimits.new(100, 100, 1000, 100), "MemoryLimitExceeded { needed: Some(340), max: 100 }"
    )
    var dst = List[UInt8](length=5, fill=0)
    try:
        _ = decode_rgb8_into(v, dst, lim)
        raise Error("expected error")
    except e:
        assert_equal(String(e), "InvalidBufferLength { expected: 255, actual: 5 }")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
