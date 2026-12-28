# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/image.rs and transform.rs (encode path)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_image.lib import ColorGamut
from rune_image.limits import limits_new
from rune_image.image import image_from_bytes
from rune_image.png_encode import encode_png_rgba8
from rune_image.transform import CropRect, crop_and_encode_png, encode_format_jpeg, crop_and_encode, to_png


def opaque_2x2() -> List[UInt8]:
    var px: List[UInt8] = [
        10, 20, 30, 255, 40, 50, 60, 255,
        70, 80, 90, 255, 100, 110, 120, 255,
    ]
    return px^


def test_png_roundtrip_opaque() raises:
    var rgba = opaque_2x2()
    var png = encode_png_rgba8(2, 2, rgba.copy())
    var img = image_from_bytes(png, limits_new())
    assert_equal(img.size().value()[0], 2)
    assert_equal(img.size().value()[1], 2)
    assert_true(img.opaque())
    var back = img.to_rgba().value().copy()
    assert_equal(back[0], 2)
    assert_equal(back[1], 2)
    for i in range(len(rgba)):
        assert_equal(back[2][i], rgba[i])


def test_to_png_matches_encoder() raises:
    var rgba = opaque_2x2()
    var a = to_png(2, 2, rgba.copy())
    var b = encode_png_rgba8(2, 2, rgba.copy())
    assert_equal(len(a), len(b))
    for i in range(len(a)):
        assert_equal(a[i], b[i])


def test_to_png_rejects_bad_length() raises:
    var caught = False
    try:
        _ = to_png(2, 2, List[UInt8](length=5, fill=UInt8(0)))
    except e:
        caught = True
        assert_true("RGBA buffer length" in String(e))
    assert_true(caught)


def test_crop_and_encode_png_size() raises:
    var png = encode_png_rgba8(2, 2, opaque_2x2())
    var cropped = crop_and_encode_png(png, Optional[CropRect](CropRect(1, 0, 1, 2)), 8, limits_new())
    var img = image_from_bytes(cropped, limits_new())
    assert_equal(img.size().value()[0], 1)
    assert_equal(img.size().value()[1], 2)


def test_crop_out_of_bounds_rejected() raises:
    var png = encode_png_rgba8(2, 2, opaque_2x2())
    var caught = False
    try:
        _ = crop_and_encode_png(png, Optional[CropRect](CropRect(0, 0, 3, 1)), 8, limits_new())
    except e:
        caught = True
        assert_true("exceeds upright image bounds" in String(e))
    assert_true(caught)


def test_jpeg_encode_not_ported() raises:
    var png = encode_png_rgba8(2, 2, opaque_2x2())
    var caught = False
    try:
        _ = crop_and_encode(png, Optional[CropRect](), 8, encode_format_jpeg(80), limits_new())
    except e:
        caught = True
        assert_true("NotPorted" in String(e))
    assert_true(caught)


def test_translucent_mip1_deferred() raises:
    var px: List[UInt8] = [10, 20, 30, 128, 40, 50, 60, 255, 70, 80, 90, 0, 100, 110, 120, 255]
    var png = encode_png_rgba8(2, 2, px.copy())
    var img = image_from_bytes(png, limits_new())
    assert_false(img.opaque())
    assert_true(img.decoded.mips.mip1_pending)
    assert_equal(img.mip_count(), 2)
    assert_equal(img.to_rgba().value()[0], 2)
    var caught = False
    try:
        _ = img.with_mip(1)
    except e:
        caught = True
    assert_true(caught)


def test_gamut_default_srgb() raises:
    var png = encode_png_rgba8(2, 2, opaque_2x2())
    var img = image_from_bytes(png, limits_new())
    assert_true(img.gamut() == ColorGamut.Srgb)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
