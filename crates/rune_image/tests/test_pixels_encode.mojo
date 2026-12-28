# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/pixels/encode_tests.rs (owned-frame parts)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports `pixels/encode_tests.rs`: empty handles reject PNG encode, owned straight-alpha frames round-trip
bit-exactly through PNG, and a Display P3 frame encodes as its sRGB readback.

Not ported (runtime frame store, steps 72/73): the released GPU-only lease case, shared `Arc` and GPU-only
round trips, mip-backed frames, the async encode and the missing-feature case.
Run with `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port` on this file."""

from std.testing import TestSuite
from rune_codecs.codecs_png_decode import decode_rgba8
from rune_codecs.codecs_error import DecodeLimits
from rune_codecs.codecs_png_types import ColorType
from rune_image.lib import ColorGamut
from rune_image.pixels.encode import pixels_to_png
from rune_image.pixels.mod import Pixels, pixels_from_rgba, pixels_from_rgba_gamut, to_rgba


def check(cond: Bool, msg: String) raises:
    if not cond:
        raise Error("encode check failed: " + msg)


def same(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def test_empty_pixels_reject_png_encode() raises:
    var failed = False
    try:
        _ = pixels_to_png(Pixels())
    except:
        failed = True
    check(failed, "empty Pixels::to_png must Err")


def test_owned_pixels_roundtrip_straight_alpha() raises:
    var rgba: List[UInt8] = [255, 0, 12, 255, 17, 128, 240, 128, 99, 77, 55, 0, 0, 255, 0, 255]
    var png = pixels_to_png(pixels_from_rgba(2, 2, rgba.copy()))
    var dec = decode_rgba8(png, DecodeLimits.default())
    check(dec.info.width == 2 and dec.info.height == 2, "owned to_png dims")
    check(same(dec.pixels, rgba), "owned to_png must round-trip straight-alpha bytes")


def test_display_p3_pixels_encode_as_srgb_readback() raises:
    var rgba: List[UInt8] = [20, 140, 220, 255, 200, 80, 40, 128]
    var p = pixels_from_rgba_gamut(2, 1, rgba.copy(), ColorGamut.DisplayP3)
    var png = pixels_to_png(p.copy())
    var dec = decode_rgba8(png, DecodeLimits.default())
    var readback = to_rgba(p)
    check(same(dec.pixels, readback.bytes), "P3 to_png must equal the sRGB readback")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
