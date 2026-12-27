# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/png/{decode,filter}.rs (subset)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Run with pixi run mojo run --Werror -I codecs -I raster -I deflate codecs/test_png_decode.mojo."""

from std.testing import TestSuite, assert_equal, assert_true
from raster.png import _chunk, crc32_table, encode_png_rgba, zlib_stored
from rune_codecs.png_decode import decode_png_rgba8


def _png_header(width: UInt8, height: UInt8, color: UInt8) -> List[UInt8]:
    var png: List[UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
    var header: List[UInt8] = [0, 0, 0, width, 0, 0, 0, height, 8, color, 0, 0, 0]
    _chunk(png, "IHDR", header, crc32_table())
    return png^


def _filtered_raw() -> List[UInt8]:
    # Two RGB pixels per row, exercising all five filters in order.
    return [
        0, 250, 40, 30, 10, 70, 90,
        1, 5, 10, 100, 245, 70, 200,
        2, 255, 20, 1, 6, 100, 220,
        3, 100, 5, 240, 10, 30, 150,
        4, 255, 250, 1, 40, 180, 10,
    ]


def _filtered_fixture() -> List[UInt8]:
    var png = _png_header(2, 5, 2)
    var data = zlib_stored(_filtered_raw())
    var head = List[UInt8]()
    var tail = List[UInt8]()
    for i in range(4):
        head.append(data[i])
    for i in range(4, len(data)):
        tail.append(data[i])
    var table = crc32_table()
    _chunk(png, "IDAT", head, table)
    _chunk(png, "IDAT", tail, table)
    _chunk(png, "IEND", List[UInt8](), table)
    return png^


def _assert_pixels(actual: List[UInt8], expected: List[UInt8]) raises:
    assert_equal(len(actual), len(expected))
    for i in range(len(expected)):
        assert_equal(actual[i], expected[i])


def test_rgba_roundtrip_multiple_stored_blocks() raises:
    var rgba = List[UInt8]()
    for i in range(257 * 65 * 4):
        rgba.append(UInt8(i & 255))
    var decoded = decode_png_rgba8(encode_png_rgba(rgba, 257, 65))
    assert_equal(decoded.width, 257)
    assert_equal(decoded.height, 65)
    _assert_pixels(decoded.rgba, rgba)


def _assert_huffman_pixels(data: List[UInt8]) raises:
    var png = _png_header(1, 20, 6)
    var table = crc32_table()
    _chunk(png, "IDAT", data, table)
    _chunk(png, "IEND", List[UInt8](), table)
    var decoded = decode_png_rgba8(png)
    assert_equal(decoded.width, 1)
    assert_equal(decoded.height, 20)
    var expected = List[UInt8]()
    for _ in range(20):
        expected.append(42)
        expected.append(64)
        expected.append(42)
        expected.append(255)
    _assert_pixels(decoded.rgba, expected)


def test_fixed_huffman_with_backreferences() raises:
    # Python zlib Z_FIXED on 20 copies of one unfiltered RGBA scanline.
    _assert_huffman_pixels([120, 1, 99, 208, 114, 208, 250, 207, 64, 91, 2, 0, 14, 220, 31, 125])


def test_dynamic_huffman() raises:
    # Python zlib Z_HUFFMAN_ONLY on the same scanlines.
    _assert_huffman_pixels([
        120, 1, 5, 193, 1, 1, 0, 0, 0, 130, 32, 247, 184, 162, 255, 167, 12, 112,
        134, 51, 156, 225, 12, 103, 56, 195, 25, 206, 112, 134, 51, 156, 225, 12, 103,
        56, 195, 25, 206, 112, 134, 51, 156, 225, 236, 14, 220, 31, 125,
    ])


def test_all_filters_rgb_and_split_idat() raises:
    var decoded = decode_png_rgba8(_filtered_fixture())
    assert_equal(decoded.width, 2)
    assert_equal(decoded.height, 5)
    # Golden pixels from rune_codecs::png::decode_rgba8.
    var expected: List[UInt8] = [
        250, 40, 30, 255, 10, 70, 90, 255,
        5, 10, 100, 255, 250, 80, 44, 255,
        4, 30, 101, 255, 0, 180, 8, 255,
        102, 20, 34, 255, 61, 130, 171, 255,
        101, 14, 35, 255, 101, 54, 181, 255,
    ]
    _assert_pixels(decoded.rgba, expected)


def _expect_error(png: List[UInt8], message: String, max_bytes: Int = 1024) raises:
    try:
        _ = decode_png_rgba8(png, max_bytes)
    except error:
        assert_true(String(error) == message, msg=String(error))
        return
    raise Error("Expected a PNG decoding error")


def test_reject_truncated_and_corrupt_chunks() raises:
    var png = _filtered_fixture()
    _ = png.pop()
    _expect_error(png, "Truncated PNG or missing IEND chunk")
    png[41] ^= 1
    _expect_error(png, "Invalid PNG chunk CRC")


def test_decoded_byte_limit() raises:
    _expect_error(_filtered_fixture(), "PNG exceeds decoded byte limit", 39)
    var decoded = decode_png_rgba8(_filtered_fixture(), 40)
    assert_equal(len(decoded.rgba), 40)


def test_reject_adler_mismatch_even_with_valid_chunk_crc() raises:
    var png = _png_header(2, 5, 2)
    var data = zlib_stored(_filtered_raw())
    data[len(data) - 1] ^= 1
    var table = crc32_table()
    _chunk(png, "IDAT", data, table)
    _chunk(png, "IEND", List[UInt8](), table)
    _expect_error(png, "Invalid PNG Adler-32")


def test_reject_invalid_deflate_and_row_filter() raises:
    var table = crc32_table()
    var raw = _filtered_raw()
    raw[0] = 5
    var png = _png_header(2, 5, 2)
    _chunk(png, "IDAT", zlib_stored(raw), table)
    _chunk(png, "IEND", List[UInt8](), table)
    _expect_error(png, "Invalid PNG row filter")

    png = _png_header(2, 5, 2)
    var data = zlib_stored(_filtered_raw())
    data[2] |= 6
    _chunk(png, "IDAT", data, table)
    _chunk(png, "IEND", List[UInt8](), table)
    _expect_error(png, "Invalid PNG DEFLATE stream")


def test_reject_nonconsecutive_idat() raises:
    var png = _png_header(2, 5, 2)
    var table = crc32_table()
    _chunk(png, "IDAT", zlib_stored(_filtered_raw()), table)
    var text: List[UInt8] = [107, 0, 118]
    _chunk(png, "tEXt", text, table)
    _chunk(png, "IDAT", List[UInt8](), table)
    _chunk(png, "IEND", List[UInt8](), table)
    _expect_error(png, "PNG IDAT chunks must be consecutive")


def test_reject_excess_inflated_scanline_bytes() raises:
    var png = _png_header(2, 5, 2)
    var raw = _filtered_raw()
    raw.append(0)
    var table = crc32_table()
    _chunk(png, "IDAT", zlib_stored(raw), table)
    _chunk(png, "IEND", List[UInt8](), table)
    _expect_error(png, "PNG inflated data exceeds expected size")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
