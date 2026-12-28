# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/transform_tests.rs (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden for `decode_scaled_and_crop_and_encode_respect_max_side_and_limits`; prints one line per case.

Mirrors the Rust `golden71_transform` scratch crate line for line (same case labels, same FNV-1a of the
returned pixels or PNG bytes, `err` where the Rust call returns Err).
"""

from rune_image.contain import raster_rgba_contain
from rune_image.limits import ImageLimits, limits_new, with_max_side, with_max_source_side, with_max_encoded_bytes
from rune_image.png_encode import encode_png_rgba8
from rune_image.transform import CropRect, EncodeFormat, crop_and_encode, encode_format_jpeg, encode_format_png, validate_common_inputs


def fnv1a(px: List[UInt8]) -> UInt64:
    var h = UInt64(0xCBF29CE484222325)
    for i in range(len(px)):
        h = h ^ UInt64(px[i])
        h = h * UInt64(0x100000001B3)
    return h


def hex16(v: UInt64) raises -> String:
    var digits = "0123456789abcdef"
    var out = List[UInt8]()
    var x = v
    for _ in range(16):
        var nib = Int(x & UInt64(15))
        out.append(digits.as_bytes()[nib])
        x = x >> UInt64(4)
    var rev = List[UInt8]()
    for i in range(16):
        rev.append(out[15 - i])
    return String(from_utf8=rev)


def bstr(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def decode_scaled(bytes: List[UInt8], max_side: Int, limits: ImageLimits) raises -> Tuple[Int, Int, List[UInt8]]:
    validate_common_inputs(bytes, max_side, limits)
    return raster_rgba_contain(bytes, max_side, max_side, limits)


def show(name: String, bytes: List[UInt8], max_side: Int, limits: ImageLimits) raises:
    try:
        var r = decode_scaled(bytes, max_side, limits)
        print(name, "ok", String(r[0]) + "x" + String(r[1]), hex16(fnv1a(r[2])))
    except:
        print(name, "err")


def unit(name: String, bytes: List[UInt8], rect: Optional[CropRect], max_side: Int, fmt: EncodeFormat, limits: ImageLimits) raises:
    try:
        var b = crop_and_encode(bytes, rect, max_side, fmt, limits)
        print(name, "ok", len(b), hex16(fnv1a(b)))
    except:
        print(name, "err")


def main() raises:
    var rgba = List[UInt8]()
    for _ in range(16 * 8):
        rgba.append(120)
        rgba.append(60)
        rgba.append(200)
        rgba.append(255)
    var png = encode_png_rgba8(16, 8, rgba.copy())

    show("A", png.copy(), 8, limits_new())
    show("B", png.copy(), 64, limits_new())
    var tiny_src = with_max_source_side(with_max_side(limits_new(), 4), 4)
    show("C", png.copy(), 2, tiny_src)
    var split = with_max_source_side(with_max_side(limits_new(), 4), 16)
    var cropped = crop_and_encode(png.copy(), Optional[CropRect](CropRect(4, 0, 8, 8)), 4, encode_format_png(), split)
    print("D ok", len(cropped), hex16(fnv1a(cropped)))
    show("D2", cropped.copy(), 16, limits_new())
    unit("E", png.copy(), Optional[CropRect](CropRect(0, 0, 8, 8)), 8, encode_format_png(), split)
    var small_bytes = with_max_encoded_bytes(limits_new(), 8)
    show("F1", png.copy(), 16, small_bytes)
    unit("F2", png.copy(), Optional[CropRect](), 16, encode_format_png(), small_bytes)
    show("G1", png.copy(), 0, limits_new())
    show("G2", List[UInt8](), 16, limits_new())
    show("G3", bstr("<svg/>"), 16, limits_new())
    var rects = List[CropRect]()
    rects.append(CropRect(0, 0, 0, 4))
    rects.append(CropRect(0, 0, 4, 0))
    rects.append(CropRect(10, 0, 8, 4))
    rects.append(CropRect(0, 6, 4, 4))
    rects.append(CropRect(4294967295, 0, 2, 1))
    rects.append(CropRect(0, 4294967295, 1, 2))
    for i in range(len(rects)):
        unit("R" + String(i), png.copy(), Optional[CropRect](rects[i]), 16, encode_format_png(), limits_new())
    unit("J0", png.copy(), Optional[CropRect](), 16, encode_format_jpeg(0), limits_new())
    unit("J101", png.copy(), Optional[CropRect](), 16, encode_format_jpeg(101), limits_new())
