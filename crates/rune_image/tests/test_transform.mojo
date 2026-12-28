# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/transform_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports `all_eight_exif_orientations_upright_and_crop_in_upright_space` and the PNG/matte part of
`to_png_and_matte_flattening_and_formats`.

Deviations: Rust `decode_rgba_scaled(bytes, max_side, limits)` is the scaled decode (`scaled.rs`, not
ported yet); these tests use the no-resize `decode_still_raster`, which gives the same pixels because
every image here is within `max_side`. The WebP and JPEG encode branches of the matte test are not
ported (WebP VP8L and JPEG encoders are step 73). `decode_scaled_and_crop_and_encode_respect_max_side_and_limits`
uses a sync `decode_rgba_scaled` built from `validate_common_inputs` and `raster_rgba_contain`, which is
the Rust body. Its JPEG-encode rejects use the Mojo `EncodeFormat` quality check, not a JPEG encoder.
The remaining transform tests need the cache/runtime or the native pool and are not ported.
Run with `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port` on this file."""

from std.testing import TestSuite
from std.memory import bitcast
from rune_image.limits import ImageLimits, limits_new, with_max_side, with_max_source_side, with_max_encoded_bytes
from rune_image.decode.orient import Orientation, orientation_from_exif, apply_rgba
from rune_image.decode.raster import decode_still_raster
from rune_image.png_encode import encode_png_rgba8
from rune_image.contain import raster_rgba_contain
from rune_image.transform import (
    CropRect,
    EncodeFormat,
    EncodeKind,
    crop_and_encode,
    encode_format_png,
    encode_format_jpeg,
    flatten_rgba_to_rgb,
    to_png,
    validate_common_inputs,
)


def check(cond: Bool, msg: String) raises:
    if not cond:
        raise Error("transform check failed: " + msg)


def bstr(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def cat(a: List[UInt8], b: List[UInt8]) -> List[UInt8]:
    var out = a.copy()
    for x in b:
        out.append(x)
    return out^


def be32(v: Int) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(UInt8((v >> 24) & 0xFF))
    out.append(UInt8((v >> 16) & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8(v & 0xFF))
    return out^


def le16(v: Int) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(UInt8(v & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))
    return out^


def le32(v: Int) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(UInt8(v & 0xFF))
    out.append(UInt8((v >> 8) & 0xFF))
    out.append(UInt8((v >> 16) & 0xFF))
    out.append(UInt8((v >> 24) & 0xFF))
    return out^


def crc32(kind: List[UInt8], data: List[UInt8]) -> UInt32:
    var crc = UInt32(0xFFFFFFFF)
    var all = cat(kind, data)
    for b in all:
        crc = crc ^ UInt32(Int(b))
        for _ in range(8):
            if crc & UInt32(1) != UInt32(0):
                crc = (crc >> UInt32(1)) ^ UInt32(0xEDB88320)
            else:
                crc = crc >> UInt32(1)
    return ~crc


def be_u32(v: UInt32) -> List[UInt8]:
    var out = List[UInt8]()
    out.append(UInt8((v >> UInt32(24)) & UInt32(0xFF)))
    out.append(UInt8((v >> UInt32(16)) & UInt32(0xFF)))
    out.append(UInt8((v >> UInt32(8)) & UInt32(0xFF)))
    out.append(UInt8(v & UInt32(0xFF)))
    return out^


def tiff_exif_orientation(orient: Int) -> List[UInt8]:
    var out = bstr("II")
    out = cat(out, le16(42))
    out = cat(out, le32(8))
    out = cat(out, le16(1))
    out = cat(out, le16(0x0112))  # Orientation
    out = cat(out, le16(3))  # SHORT
    out = cat(out, le32(1))  # count
    out = cat(out, le16(orient))
    out = cat(out, le16(0))
    out = cat(out, le32(0))  # next IFD
    return out^


def inject_exif_after_ihdr(png: List[UInt8], exif: List[UInt8]) -> List[UInt8]:
    """8-byte PNG signature + 4-byte length + 4-byte "IHDR" + 13-byte data + 4-byte CRC = 33 bytes."""
    var out = List[UInt8]()
    for i in range(33):
        out.append(png[i])
    out = cat(out, be32(len(exif)))
    out = cat(out, bstr("eXIf"))
    out = cat(out, exif)
    out = cat(out, be_u32(crc32(bstr("eXIf"), exif)))
    for i in range(33, len(png)):
        out.append(png[i])
    return out^


def distinct_rgba(w: Int, h: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for y in range(h):
        for x in range(w):
            out.append(UInt8((x * 53 + 17) & 0xFF))
            out.append(UInt8((y * 97 + 31) & 0xFF))
            out.append(UInt8((((x + y * 4) * 29) + 7) & 0xFF))
            out.append(UInt8(255))
    return out^


def test_all_eight_exif_orientations_upright_and_crop_in_upright_space() raises:
    var w = 4
    var h = 2
    var raw = distinct_rgba(w, h)
    var base_png = encode_png_rgba8(w, h, raw.copy())

    for code in range(1, 9):
        var png = inject_exif_after_ihdr(base_png, tiff_exif_orientation(code))
        var o = orientation_from_exif(code)
        check(Bool(o), "orientation " + String(code) + " exists")
        var exp = apply_rgba(o.value(), w, h, raw.copy())
        var exp_w = exp[0]
        var exp_h = exp[1]
        var exp_rgba = exp[2].copy()

        var got = decode_still_raster(png.copy(), limits_new())
        check(got.width == exp_w and got.height == exp_h, "orient " + String(code) + " upright size")
        check(got.rgba == exp_rgba, "orient " + String(code) + " upright pixels")

        # Crop a 1x1 pixel at the bottom-right corner of the upright image and round-trip via PNG.
        var rect = CropRect(exp_w - 1, exp_h - 1, 1, 1)
        var cropped_png = crop_and_encode(png.copy(), Optional[CropRect](rect), 16, encode_format_png(), limits_new())
        var redec = decode_still_raster(cropped_png, limits_new())
        check(redec.width == 1 and redec.height == 1, "orient " + String(code) + " cropped size")
        var base = ((exp_h - 1) * exp_w + (exp_w - 1)) * 4
        var ok = True
        for c in range(4):
            if redec.rgba[c] != exp_rgba[base + c]:
                ok = False
        check(ok, "orient " + String(code) + " cropped pixel")


def test_to_png_and_matte_flattening_and_formats() raises:
    var rgba: List[UInt8] = [200, 100, 50, 255, 0, 0, 0, 0, 100, 200, 0, 128, 10, 20, 30, 255]
    var png = to_png(2, 2, rgba.copy())
    var back = decode_still_raster(png.copy(), limits_new())
    check(back.width == 2 and back.height == 2, "to_png roundtrip size")
    check(back.rgba == rgba, "to_png roundtrip pixels")

    # Invalid to_png inputs rejected without panic.
    var raised = False
    try:
        _ = to_png(0, 2, List[UInt8]())
    except:
        raised = True
    check(raised, "to_png zero width rejected")
    raised = False
    try:
        var short: List[UInt8] = [0, 0, 0, 0]
        _ = to_png(2, 2, short^)
    except:
        raised = True
    check(raised, "to_png short buffer rejected")
    raised = False
    try:
        _ = to_png(4294967295, 4294967295, List[UInt8]())
    except:
        raised = True
    check(raised, "to_png u32 max rejected")

    # Straight-alpha matte flattening (opaque, transparent, ~50% alpha).
    var white = SIMD[DType.uint8, 4](255, 255, 255, 0)
    var flat = flatten_rgba_to_rgb(2, 2, back.rgba.copy(), white)
    check(flat[0] == 200 and flat[1] == 100 and flat[2] == 50, "opaque pixel kept")
    check(flat[3] == 255 and flat[4] == 255 and flat[5] == 255, "transparent pixel becomes matte")
    check(flat[6] == 177 and flat[7] == 227 and flat[8] == 127, "half alpha blended on white")
    check(flat[9] == 10 and flat[10] == 20 and flat[11] == 30, "opaque pixel kept (last)")

    var jq = encode_format_jpeg(85)
    check(jq.kind == EncodeKind.Jpeg and jq.quality == 85, "EncodeFormat::jpeg(85)")
    check(jq.matte[0] == 255 and jq.matte[1] == 255 and jq.matte[2] == 255, "jpeg default matte is white")


def decode_rgba_scaled(bytes: List[UInt8], max_side: Int, limits: ImageLimits) raises -> Tuple[Int, Int, List[UInt8]]:
    """Sync body of Rust `decode_rgba_scaled` (transform.rs): common input checks, then contain."""
    validate_common_inputs(bytes, max_side, limits)
    return raster_rgba_contain(bytes, max_side, max_side, limits)


def expect_raise_crop(bytes: List[UInt8], rect: Optional[CropRect], max_side: Int, format: EncodeFormat, limits: ImageLimits) raises -> Bool:
    try:
        _ = crop_and_encode(bytes, rect, max_side, format, limits)
    except:
        return True
    return False


def test_decode_scaled_and_crop_and_encode_respect_max_side_and_limits() raises:
    var rgba = List[UInt8]()
    for _ in range(16 * 8):
        rgba.append(120)
        rgba.append(60)
        rgba.append(200)
        rgba.append(255)
    var png = encode_png_rgba8(16, 8, rgba.copy())

    # Downscales 16x8 -> 8x4 without upscaling.
    var a = decode_rgba_scaled(png.copy(), 8, limits_new())
    check(a[0] == 8 and a[1] == 4, "scaled 8x4")
    check(len(a[2]) == 8 * 4 * 4, "scaled byte length")

    # No upscale when max_side > longest side.
    var b = decode_rgba_scaled(png.copy(), 64, limits_new())
    check(b[0] == 16 and b[1] == 8, "no upscale")

    # Source exceeds limits -> rejected.
    var tiny_src = with_max_source_side(with_max_side(limits_new(), 4), 4)
    var raised = False
    try:
        _ = decode_rgba_scaled(png.copy(), 2, tiny_src)
    except:
        raised = True
    check(raised, "tiny source rejected")

    # Source allowed via max_source_side, crop + scale fits smaller output max_side.
    var split = with_max_source_side(with_max_side(limits_new(), 4), 16)
    var cropped = crop_and_encode(png.copy(), Optional[CropRect](CropRect(4, 0, 8, 8)), 4, encode_format_png(), split)
    var c = decode_rgba_scaled(cropped.copy(), 16, limits_new())
    check(c[0] == 4 and c[1] == 4, "split source/output limits")

    # Cropped output exceeding output limit is rejected.
    check(expect_raise_crop(png.copy(), Optional[CropRect](CropRect(0, 0, 8, 8)), 8, encode_format_png(), split), "output over limit rejected")

    # Encoded byte cap enforced before decode.
    var small_bytes = with_max_encoded_bytes(limits_new(), 8)
    raised = False
    try:
        _ = decode_rgba_scaled(png.copy(), 16, small_bytes)
    except:
        raised = True
    check(raised, "encoded byte cap on decode")
    check(expect_raise_crop(png.copy(), Optional[CropRect](), 16, encode_format_png(), small_bytes), "encoded byte cap on crop")

    # Invalid inputs: zero max_side, empty bytes, bad crops, bad JPEG quality, SVG.
    raised = False
    try:
        _ = decode_rgba_scaled(png.copy(), 0, limits_new())
    except:
        raised = True
    check(raised, "zero max_side rejected")
    raised = False
    try:
        _ = decode_rgba_scaled(List[UInt8](), 16, limits_new())
    except:
        raised = True
    check(raised, "empty bytes rejected")
    raised = False
    try:
        _ = decode_rgba_scaled(bstr("<svg/>"), 16, limits_new())
    except:
        raised = True
    check(raised, "svg rejected by decode_rgba_scaled")

    var bad_rects = List[CropRect]()
    bad_rects.append(CropRect(0, 0, 0, 4))
    bad_rects.append(CropRect(0, 0, 4, 0))
    bad_rects.append(CropRect(10, 0, 8, 4))
    bad_rects.append(CropRect(0, 6, 4, 4))
    bad_rects.append(CropRect(4294967295, 0, 2, 1))
    bad_rects.append(CropRect(0, 4294967295, 1, 2))
    for i in range(len(bad_rects)):
        check(expect_raise_crop(png.copy(), Optional[CropRect](bad_rects[i]), 16, encode_format_png(), limits_new()), "bad crop rect " + String(i))

    check(expect_raise_crop(png.copy(), Optional[CropRect](), 16, encode_format_jpeg(0), limits_new()), "jpeg quality 0 rejected")
    check(expect_raise_crop(png.copy(), Optional[CropRect](), 16, encode_format_jpeg(101), limits_new()), "jpeg quality 101 rejected")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
