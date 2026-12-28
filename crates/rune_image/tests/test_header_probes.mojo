# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/header/{ktx2_probe,exr_probe,jxl_probe}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Header probes for KTX2, OpenEXR and JPEG XL. Expected values are the Rust outputs of
`probe_raster` on the same synthetic bytes (scratch golden, 11 cases, zero diffs)."""

from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_image.limits import limits_new
from rune_image.probe import probe_raster, RasterInfo


def ktx2_header(w: Int, h: Int, vk: Int, levels: Int) -> List[UInt8]:
    """KTX2 header (80 bytes) with 1 face, typeSize 1, no supercompression."""
    var out: List[UInt8] = [0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A]
    var fields: List[Int] = [vk, 1, w, h, 0, 0, 1, levels, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
    for f in fields:
        for shift in range(4):
            out.append(UInt8((f >> (8 * shift)) & 0xFF))
    return out^


def expect_error(bytes: List[UInt8], needle: String) raises:
    var caught = False
    try:
        _ = probe_raster(bytes, limits_new())
    except e:
        caught = True
        assert_true(needle in String(e))
    assert_true(caught)


def test_ktx2_ok() raises:
    var bytes = ktx2_header(64, 32, 145, 3)
    var info = probe_raster(bytes, limits_new())
    assert_equal(info.encoded_w, 64)
    assert_equal(info.encoded_h, 32)
    assert_false_upright(info)


def assert_false_upright(info: RasterInfo) raises:
    assert_true(not info.has_upright)


def test_ktx2_rejects_format_and_levels() raises:
    expect_error(ktx2_header(64, 32, 1, 1), "unsupported KTX2 vkFormat 1")
    expect_error(ktx2_header(8, 8, 145, 9), "levelCount 9 exceeds maximum 4 for 8x8")
    expect_error(ktx2_header(0, 32, 145, 1), "zero dimension")


def test_jxl_codestream_sizes() raises:
    var a: List[UInt8] = [0xFF, 0x0A, 0x40, 0x00, 0x00, 0x00]
    var info = probe_raster(a, limits_new())
    assert_equal(info.encoded_w, 1)
    assert_equal(info.encoded_h, 9)
    assert_true(not info.has_upright)
    var c: List[UInt8] = [0xFF, 0x0A, 0x0B, 0x00, 0x00, 0x00]
    var ic = probe_raster(c, limits_new())
    assert_equal(ic.encoded_w, 8)
    assert_equal(ic.encoded_h, 48)


def exr_attr(name: String, kind: String, val: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8]()
    for b in name.as_bytes():
        out.append(b)
    out.append(0)
    for b in kind.as_bytes():
        out.append(b)
    out.append(0)
    var n = len(val)
    for shift in range(4):
        out.append(UInt8((n >> (8 * shift)) & 0xFF))
    for b in val:
        out.append(b)
    return out^


def box2i(x0: Int, y0: Int, x1: Int, y1: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for v in [x0, y0, x1, y1]:
        for shift in range(4):
            out.append(UInt8((v >> (8 * shift)) & 0xFF))
    return out^


def chlist_rgb() -> List[UInt8]:
    var out = List[UInt8]()
    for name in ["R", "G", "B"]:
        for b in name.as_bytes():
            out.append(b)
        out.append(0)
        # pixel type 2 (HALF), pLinear 0, reserved 3 bytes, xSampling 1, ySampling 1
        out.extend([2, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0])
    out.append(0)
    return out^


def test_exr_display_window() raises:
    var bytes = List[UInt8]()
    bytes.extend([0x76, 0x2F, 0x31, 0x01, 2, 0, 0, 0])
    bytes.extend(exr_attr("displayWindow", "box2i", box2i(0, 0, 31, 15)))
    bytes.extend(exr_attr("dataWindow", "box2i", box2i(0, 0, 31, 15)))
    bytes.extend(exr_attr("channels", "chlist", chlist_rgb()))
    bytes.append(0)
    var info = probe_raster(bytes, limits_new())
    assert_equal(info.encoded_w, 32)
    assert_equal(info.encoded_h, 16)
    assert_true(info.has_upright)
    assert_equal(info.upright_w, 32)


def test_exr_inverted_window_rejected() raises:
    var bytes = List[UInt8]()
    bytes.extend([0x76, 0x2F, 0x31, 0x01, 2, 0, 0, 0])
    bytes.extend(exr_attr("displayWindow", "box2i", box2i(5, 0, 1, 15)))
    bytes.extend(exr_attr("dataWindow", "box2i", box2i(0, 0, 31, 15)))
    bytes.extend(exr_attr("channels", "chlist", chlist_rgb()))
    bytes.append(0)
    expect_error(bytes, "inverted box2i bounds")


def test_exr_bad_version_rejected() raises:
    var bytes: List[UInt8] = [0x76, 0x2F, 0x31, 0x01, 3, 0, 0, 0, 0]
    expect_error(bytes, "unsupported OpenEXR version")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
