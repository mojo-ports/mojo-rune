# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Ports `a_jpeg_turns_upright_by_its_exif_orientation` (tests.rs).

Deviation: the Rust test encodes its 16x8 red/blue JPEG with the test fixture encoder
(`jpeg_encode`, step 74). That encoder is not ported, so the same bytes are embedded here as hex: the
output of `rune_image::encode_jpeg_rgb8(16, 8, rgb, 90)` (feature `jpeg-encode`) from the scratch Rust crate
`golden71_transform`. The APP1 Exif segment (Orientation 6) is inserted here exactly as in the Rust test.
Decoding goes through `decode_still_raster` (no-resize still path); the golden driver
`golden/golden_decode_jpeg_step71.mojo` checks the decoded pixels against Rust.
Run with `pixi run mojo run --Werror --fp-mode contract=off -I crates -I port` on this file."""

from std.testing import TestSuite
from rune_image.decode.raster import decode_still_raster
from rune_image.limits import limits_new

comptime JPEG_HEX: String = (
    "ffd8ffe000104a46494600010100000100010000ffdb0043000302020302020303030304030304050805050404050a07" 
    "0706080c0a0c0c0b0a0b0b0d0e12100d0e110e0b0b1016101113141515150c0f171816141812141514ffdb0043010304" 
    "0405040509050509140d0b0d141414141414141414141414141414141414141414141414141414141414141414141414" 
    "1414141414141414141414141414ffc00011080008001003011100021101031101ffc4001f0000010501010101010100" 
    "000000000000000102030405060708090a0bffc400b5100002010303020403050504040000017d010203000411051221" 
    "31410613516107227114328191a1082342b1c11552d1f02433627282090a161718191a25262728292a3435363738393a" 
    "434445464748494a535455565758595a636465666768696a737475767778797a838485868788898a9293949596979899" 
    "9aa2a3a4a5a6a7a8a9aab2b3b4b5b6b7b8b9bac2c3c4c5c6c7c8c9cad2d3d4d5d6d7d8d9dae1e2e3e4e5e6e7e8e9eaf1" 
    "f2f3f4f5f6f7f8f9faffc4001f0100030101010101010101010000000000000102030405060708090a0bffc400b51100" 
    "020102040403040705040400010277000102031104052131061241510761711322328108144291a1b1c109233352f015" 
    "6272d10a162434e125f11718191a262728292a35363738393a434445464748494a535455565758595a63646566676869" 
    "6a737475767778797a82838485868788898a92939495969798999aa2a3a4a5a6a7a8a9aab2b3b4b5b6b7b8b9bac2c3c4" 
    "c5c6c7c8c9cad2d3d4d5d6d7d8d9dae2e3e4e5e6e7e8e9eaf2f3f4f5f6f7f8f9faffda000c03010002110311003f00f9" 
    "d6bf0c3fd543c06bfdc73fc743ffd9"
)


def check(cond: Bool, msg: String) raises:
    if not cond:
        raise Error("jpeg decode check failed: " + msg)


def hex_nibble(c: UInt8) raises -> UInt8:
    if c >= 48 and c <= 57:
        return c - 48
    if c >= 97 and c <= 102:
        return c - 87
    raise Error("bad hex digit")


def jpeg_fixture() raises -> List[UInt8]:
    var s = JPEG_HEX.as_bytes()
    var out = List[UInt8]()
    var i = 0
    while i + 1 < len(s):
        out.append(hex_nibble(s[i]) * 16 + hex_nibble(s[i + 1]))
        i += 2
    return out^


def app1_exif_orientation_6() -> List[UInt8]:
    """APP1 segment body for a little-endian TIFF with one Orientation (0x0112) = 6 IFD entry."""
    var out = List[UInt8]()
    out.append(0xFF)
    out.append(0xE1)
    var body = List[UInt8]()
    for b in [69, 120, 105, 102, 0, 0]:
        body.append(UInt8(b))
    for b in [73, 73, 42, 0, 8, 0, 0, 0, 1, 0, 0x12, 0x01, 3, 0, 1, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0]:
        body.append(UInt8(b))
    var seg = len(body) + 2
    out.append(UInt8(seg >> 8))
    out.append(UInt8(seg & 0xFF))
    for b in body:
        out.append(b)
    return out^


def rotated_fixture() raises -> List[UInt8]:
    var jpg = jpeg_fixture()
    var app1 = app1_exif_orientation_6()
    var out = List[UInt8]()
    out.append(jpg[0])
    out.append(jpg[1])
    for b in app1:
        out.append(b)
    for i in range(2, len(jpg)):
        out.append(jpg[i])
    return out^


def test_a_jpeg_turns_upright_by_its_exif_orientation() raises:
    var plain = decode_still_raster(jpeg_fixture(), limits_new())
    check(plain.width == 16 and plain.height == 8, "plain size")

    var upright = decode_still_raster(rotated_fixture(), limits_new())
    check(upright.width == 8 and upright.height == 16, "turned a quarter")
    var tw = upright.width
    # at(x, y) reads the first three channels of pixel (x, y).
    var p = (2 * tw + 4) * 4
    check(upright.rgba[p] > 200 and upright.rgba[p + 2] < 60, "the left (red) half is now on top")
    var q = (13 * tw + 4) * 4
    check(upright.rgba[q + 2] > 200 and upright.rgba[q] < 60, "the right (blue) half below")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
