# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/tests.rs (pure parts)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports the pure parts of `tests.rs`: the readback round trips (`to_rgba`), the raw `Pixels` readback,
the PNG decode shape, and the malformed mip-chain inputs.

Deviations: the Rust tests build images through `ImageCache` (runtime: cache, workers, wait/wake,
steps 72/73). Here the same mip-0 construction is done directly with `build_mip0` and
`mip_chain_from_mip0_only` (the cache's `rgba` path builds the same mip 0). Not ported: the cache,
SVG, JPEG (encoder, step 73), WebP (encoder, step 73), AVIF and JPEG XL cases, the ICNS container, and
the `mips`/`downsample` checks (step 72).
Run with `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port` on this file."""

from std.testing import TestSuite
from rune_image.lib import ColorGamut
from rune_image.limits import limits_new
from rune_image.decoded import Decoded, mip_chain_from_mip0_only
from rune_image.image import Image, image_from_bytes
from rune_image.mips.build import build_mip0
from rune_image.png_encode import encode_png_rgba8
from rune_image.pixels.mod import Pixels, pixels_from_rgba, set as pixels_set, to_rgba as pixels_to_rgba


def check(cond: Bool, msg: String) raises:
    if not cond:
        raise Error("readback check failed: " + msg)


def image_from_rgba(width: Int, height: Int, var rgba: List[UInt8]) raises -> Image:
    """`ImageCache::rgba` for a straight sRGB RGBA8 buffer: linear-premultiplied mip 0 with no mip 1."""
    var built = build_mip0(width, height, rgba)
    var chain = mip_chain_from_mip0_only(built[0].copy())
    var d = Decoded(chain^, ColorGamut.Srgb)
    d.opaque = not built[1]
    return Image(d^)


def abs_diff(a: UInt8, b: UInt8) -> Int:
    var x = Int(a)
    var y = Int(b)
    return x - y if x >= y else y - x


def test_to_rgba_roundtrip_error_across_all_256_values_and_alphas() raises:
    var rgba = List[UInt8]()
    for a in range(256):
        for v in range(256):
            rgba.append(UInt8(v))
            rgba.append(UInt8(v))
            rgba.append(UInt8(v))
            rgba.append(UInt8(a))
    var img = image_from_rgba(256, 256, rgba^)
    var got = img.to_rgba()
    check(Bool(got), "readback exists")
    check(got.value()[0] == 256 and got.value()[1] == 256, "size 256x256")
    var out = got.value()[2].copy()

    var max_opaque = 0
    var max_a128 = 0
    var max_a32 = 0
    for a in range(256):
        for v in range(256):
            var idx = (a * 256 + v) * 4
            check(Int(out[idx + 3]) == a, "alpha channel must round-trip exactly")
            if a == 0:
                check(out[idx] == 0 and out[idx + 1] == 0 and out[idx + 2] == 0, "alpha 0 zeroes RGB")
                continue
            var err = abs_diff(out[idx], UInt8(v))
            if a == 255:
                max_opaque = max(max_opaque, err)
            else:
                if a >= 128:
                    max_a128 = max(max_a128, err)
                if a >= 32:
                    max_a32 = max(max_a32, err)
    check(max_opaque == 0, "opaque 8-bit sRGB pixels must round-trip bit-exactly")
    check(max_a128 <= 1, "high-alpha (>=128) quantization error")
    check(max_a32 <= 4, "mid-alpha (>=32) quantization error")


def test_to_rgba_reads_decoded_pixels_back_straight() raises:
    var alphas: List[Int] = [255, 128, 0]
    var src = List[UInt8]()
    for y in range(2):
        for x in range(3):
            src.append(UInt8(x * 100))
            src.append(UInt8(y * 200))
            src.append(UInt8(30))
            src.append(UInt8(alphas[x]))
    var png = encode_png_rgba8(3, 2, src.copy())
    var img = image_from_bytes(png, limits_new())
    var got = img.to_rgba()
    check(Bool(got), "decoded readback exists")
    check(got.value()[0] == 3 and got.value()[1] == 2, "size 3x2")
    var out = got.value()[2].copy()
    for p in range(6):
        var a = Int(src[p * 4 + 3])
        var same = True
        for c in range(4):
            if a == 0:
                if out[p * 4 + c] != 0:
                    same = False
            elif a == 255:
                if out[p * 4 + c] != src[p * 4 + c]:
                    same = False
            else:
                if abs_diff(out[p * 4 + c], src[p * 4 + c]) > 2:
                    same = False
        check(same, "pixel " + String(p) + " readback")


def test_pixels_to_rgba_handles_empty_raw_rgba() raises:
    var empty = Pixels()
    check(not pixels_to_rgba(empty).ok, "empty Pixels has no readback")

    # Raw straight RGBA from Pixels::set round-trips bit-exactly (including partial alpha).
    var raw: List[UInt8] = [10, 20, 30, 255, 40, 50, 60, 77, 1, 2, 3, 0]
    var px = pixels_from_rgba(3, 1, raw.copy())
    var got = pixels_to_rgba(px)
    check(got.ok and got.width == 3 and got.height == 1, "raw readback size")
    check(got.bytes == raw, "raw readback bytes")


def test_png_decode_shape_and_malformed_mip_inputs_fail() raises:
    # 8x4 opaque PNG: decoded size is 8x4 and the mip count reaches 1x1 (four levels).
    var rgba = List[UInt8]()
    for _ in range(8 * 4):
        rgba.append(20)
        rgba.append(40)
        rgba.append(60)
        rgba.append(255)
    var png = encode_png_rgba8(8, 4, rgba.copy())
    var img = image_from_bytes(png, limits_new())
    var size = img.size()
    check(Bool(size), "png size")
    check(size.value()[0] == 8 and size.value()[1] == 4, "png decoded 8x4")
    check(img.mip_count() == 4, "8x4 has four mip levels")

    var raised = False
    try:
        _ = build_mip0(0, 1, List[UInt8]())
    except:
        raised = True
    check(raised, "zero-width mip input rejected")
    raised = False
    try:
        var one: List[UInt8] = [0]
        _ = build_mip0(1, 1, one)
    except:
        raised = True
    check(raised, "short mip input rejected")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
