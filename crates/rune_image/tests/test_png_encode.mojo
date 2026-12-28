# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/png_encode_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports `png_encode_tests.rs`: PNG framing (IHDR, sRGB before IDAT, IEND at EOF), straight-alpha
RGBA8 round trips through `rune_codecs` decode, `probe_raster_with_format`, `raster_rgba_contain` and
`raster_rgba_cover`, and the dimension, length and MAX_ALLOC rejections.

Not ported (runtime, step 72): the `ImageCache` half of `assert_roundtrip` (`cache.load`, `cache.rgba`,
`to_rgba` on loaded images). The Rust `png_rgba8` wrapper is not in the Mojo crate yet; the round trip
calls `rune_codecs` decode directly, which is what that wrapper does.
Run with `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port` on this file."""

from std.testing import TestSuite
from rune_codecs.codecs_error import DecodeLimits
from rune_codecs.codecs_png_decode import decode_rgba8
from rune_codecs.codecs_png_types import BitDepth, ColorType, SrgbIntent
from rune_image.contain import raster_rgba_contain
from rune_image.cover import raster_rgba_cover
from rune_image.limits import limits_new
from rune_image.lib import MAX_ALLOC
from rune_image.png_encode import encode_png_rgba8, validate_png_rgba8_dims
from rune_image.probe import probe_raster_with_format
from rune_image.lib import RasterFormat


def check(cond: Bool, msg: String) raises:
    if not cond:
        raise Error("png_encode check failed: " + msg)


def same(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def be32(b: List[UInt8], off: Int) -> Int:
    return (Int(b[off]) << 24) | (Int(b[off + 1]) << 16) | (Int(b[off + 2]) << 8) | Int(b[off + 3])


def is_kind(b: List[UInt8], off: Int, kind: String) -> Bool:
    var k = kind.as_bytes()
    for i in range(4):
        if b[off + i] != k[i]:
            return False
    return True


def assert_png_framing(encoded: List[UInt8], w: Int, h: Int) raises:
    var sig: List[UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    var head = List[UInt8]()
    for i in range(8):
        head.append(encoded[i])
    check(len(encoded) >= 8 and same(head, sig), "PNG signature")
    var pos = 8
    var chunk_idx = 0
    var saw_srgb_before_idat = False
    var saw_idat = False
    var saw_iend = False
    while pos + 12 <= len(encoded):
        var length = be32(encoded, pos)
        var data_start = pos + 8
        var data_end = data_start + length
        var next = data_end + 4
        check(next <= len(encoded), "truncated PNG chunk")
        if chunk_idx == 0:
            check(is_kind(encoded, pos + 4, "IHDR"), "first PNG chunk must be IHDR")
            check(length == 13, "IHDR payload must be 13 bytes")
            check(be32(encoded, data_start) == w, "IHDR width")
            check(be32(encoded, data_start + 4) == h, "IHDR height")
            check(encoded[data_start + 8] == 8, "expected 8-bit PNG depth")
            check(encoded[data_start + 9] == 6, "expected RGBA PNG colour type (6)")
            check(encoded[data_start + 10] == 0 and encoded[data_start + 11] == 0 and encoded[data_start + 12] == 0, "expected standard PNG header flags")
        elif is_kind(encoded, pos + 4, "sRGB"):
            check(not saw_idat, "sRGB chunk must precede IDAT")
            check(length == 1 and encoded[data_start] == 0, "expected Perceptual (0) sRGB rendering intent")
            saw_srgb_before_idat = True
        elif is_kind(encoded, pos + 4, "IDAT"):
            saw_idat = True
        elif is_kind(encoded, pos + 4, "IEND"):
            check(length == 0, "IEND chunk must have zero length")
            check(next == len(encoded), "IEND must terminate the PNG stream")
            saw_iend = True
        pos = next
        chunk_idx += 1
    check(pos == len(encoded), "expected exact PNG chunk walk to EOF")
    check(saw_srgb_before_idat, "expected sRGB chunk before IDAT")
    check(saw_idat, "expected IDAT chunk")
    check(saw_iend, "expected IEND chunk")


def assert_roundtrip(w: Int, h: Int, rgba: List[UInt8]) raises:
    var encoded = encode_png_rgba8(w, h, rgba)
    assert_png_framing(encoded, w, h)

    var probed = probe_raster_with_format(encoded, limits_new())
    check(probed[1] == RasterFormat.Png, "probe format is PNG")
    check(probed[0].encoded_w == w and probed[0].encoded_h == h, "encoded size")
    check(probed[0].has_upright and probed[0].upright_w == w and probed[0].upright_h == h, "upright size")

    var raw_dec = decode_rgba8(encoded, DecodeLimits.default())
    check(raw_dec.info.width == w and raw_dec.info.height == h, "decoded dims")
    check(raw_dec.info.color_type == ColorType.Rgba, "decoded colour type")
    check(raw_dec.info.bit_depth == BitDepth.Eight, "decoded bit depth")
    check(raw_dec.info.srgb == Optional[SrgbIntent](SrgbIntent.Perceptual), "decoded sRGB intent")
    check(same(raw_dec.pixels, rgba), "rune_codecs must round-trip straight-alpha RGBA bit-exactly")

    var contain = raster_rgba_contain(encoded, w + 4, h + 4, limits_new())
    check(contain[0] == w and contain[1] == h, "contain dims")
    check(same(contain[2], rgba), "raster_rgba_contain must preserve straight-alpha RGBA bit-exactly")

    var side = min(w, h)
    var x0 = (w - side) // 2
    var y0 = (h - side) // 2
    var expected_cover = List[UInt8]()
    for y in range(side):
        var start = (y0 + y) * w * 4 + x0 * 4
        for k in range(side * 4):
            expected_cover.append(rgba[start + k])
    var cover = raster_rgba_cover(encoded, side, limits_new())
    check(same(cover, expected_cover), "raster_rgba_cover must match straight-alpha crop bit-exactly")


def make_rgba_pattern(w: Int, h: Int) -> List[UInt8]:
    var alphas: List[UInt8] = [255, 1, 128, 254, 0, 0]
    var count = w * h
    var rgba = List[UInt8]()
    for i in range(count):
        var a = alphas[i % 6]
        var r: UInt8
        var g: UInt8
        var b: UInt8
        if a == 0 and i % 6 == 4:
            r = 0
            g = 0
            b = 0
            a = 0
        else:
            r = UInt8((i * 37 + 11) % 256)
            g = UInt8((i * 73 + 53) % 256)
            b = UInt8((i * 113 + 97) % 256)
        rgba.append(r)
        rgba.append(g)
        rgba.append(b)
        rgba.append(a)
    return rgba^


def rejects(w: Int, h: Int, n: Int, needle: String) -> Bool:
    """True when validation fails and the message contains `needle`."""
    try:
        _ = validate_png_rgba8_dims(w, h, n)
        return False
    except e:
        return String(e).find(needle).value() >= 0


def test_encode_png_rgba8_roundtrips_straight_alpha_sizes_and_alphas() raises:
    var singles: List[List[UInt8]] = [
        [255, 128, 32, 255],
        [200, 100, 50, 1],
        [40, 180, 220, 128],
        [15, 240, 90, 254],
        [0, 0, 0, 0],
        [211, 77, 13, 0],
    ]
    for p in singles:
        assert_roundtrip(1, 1, p.copy())
    var sizes: List[Tuple[Int, Int]] = [(3, 2), (4, 4), (17, 9)]
    for s in sizes:
        var w = s[0]
        var h = s[1]
        assert_roundtrip(w, h, make_rgba_pattern(w, h))


def test_encode_png_rgba8_rejects_invalid_dimensions_lengths_and_budget_boundaries() raises:
    var failed = False
    try:
        _ = encode_png_rgba8(0, 0, List[UInt8]())
    except:
        failed = True
    check(failed, "0x0 must fail")
    failed = False
    try:
        _ = encode_png_rgba8(0, 4, List[UInt8]())
    except:
        failed = True
    check(failed, "0x4 must fail")
    failed = False
    try:
        _ = encode_png_rgba8(4, 0, List[UInt8]())
    except:
        failed = True
    check(failed, "4x0 must fail")

    var buf15 = List[UInt8]()
    for _ in range(15):
        buf15.append(0)
    var buf17 = List[UInt8]()
    for _ in range(17):
        buf17.append(0)
    failed = False
    try:
        _ = encode_png_rgba8(2, 2, buf15)
    except:
        failed = True
    check(failed, "2x2 with 15 bytes must fail")
    failed = False
    try:
        _ = encode_png_rgba8(2, 2, buf17)
    except:
        failed = True
    check(failed, "2x2 with 17 bytes must fail")

    # u32::MAX dimensions (4294967295) exceed the IHDR limit.
    check(rejects(4294967295, 4294967295, 0, "2147483647"), "u32::MAX side must fail IHDR limit")
    var over_ihdr = 2147483647 + 1
    check(rejects(over_ihdr, 1, 0, "2147483647"), "width > i32::MAX must fail IHDR limit")
    check(rejects(1, over_ihdr, 0, "2147483647"), "height > i32::MAX must fail IHDR limit")

    check(MAX_ALLOC == 256 * 1024 * 1024, "MAX_ALLOC is 256 MiB")
    validate_png_rgba8_dims(8192, 8192, 8192 * 8192 * 4)
    check(rejects(8192, 8193, 8192 * 8193 * 4, "256 MiB"), "8192x8193 must exceed MAX_ALLOC")
    validate_png_rgba8_dims(65536, 1024, 65536 * 1024 * 4)
    check(rejects(65536, 1025, 65536 * 1025 * 4, "256 MiB"), "65536x1025 must exceed MAX_ALLOC")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
