# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/png_enc.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Upstream has no tests for this file; these check the checksums against published vectors and
# the PNG structure. Byte-for-byte comparison with Rust is in golden/clipboard_macos_uti/.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_transfer.drag_out.png_enc import adler32, crc32, encode_png, encode_png_stored


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    out.extend(s.as_bytes())
    return out^


def _be32(data: List[UInt8], at: Int) -> UInt32:
    return (
        (UInt32(data[at]) << 24)
        | (UInt32(data[at + 1]) << 16)
        | (UInt32(data[at + 2]) << 8)
        | UInt32(data[at + 3])
    )


def test_crc32_matches_check_value() raises:
    assert_equal(crc32(_bytes("123456789")), UInt32(0xCBF43926))
    assert_equal(crc32(List[UInt8]()), UInt32(0))


def test_adler32_matches_check_value() raises:
    assert_equal(adler32(_bytes("Wikipedia")), UInt32(0x11E60398))


def test_encode_one_pixel_has_png_structure() raises:
    var rgba: List[UInt8] = [255, 0, 0, 255]
    var png = encode_png(1, 1, rgba).value().copy()
    # Signature.
    assert_equal(png[0], 0x89)
    assert_equal(png[1], 0x50)
    assert_equal(png[2], 0x4E)
    assert_equal(png[3], 0x47)
    # IHDR: length 13, width 1, height 1, bit depth 8, colour type 6 (RGBA).
    assert_equal(_be32(png, 8), UInt32(13))
    assert_equal(png[12], 0x49)  # 'I'
    assert_equal(_be32(png, 16), UInt32(1))
    assert_equal(_be32(png, 20), UInt32(1))
    assert_equal(png[24], 8)
    assert_equal(png[25], 6)
    # The file ends with an empty IEND chunk and its well-known CRC.
    var n = len(png)
    assert_equal(_be32(png, n - 12), UInt32(0))
    assert_equal(png[n - 8], 0x49)  # 'I'
    assert_equal(_be32(png, n - 4), UInt32(0xAE426082))


def test_each_chunk_crc_covers_its_type_and_data() raises:
    var rgba = List[UInt8](length=4 * 3 * 2, fill=UInt8(7))
    var png = encode_png_stored(3, 2, rgba).value().copy()
    var at = 8
    var chunks = 0
    while at < len(png):
        var length = Int(_be32(png, at))
        var body = List[UInt8]()
        for k in range(4 + length):
            body.append(png[at + 4 + k])
        assert_equal(_be32(png, at + 8 + length), crc32(body))
        at += 12 + length
        chunks += 1
    assert_equal(chunks, 4)  # IHDR, sRGB, IDAT, IEND


def test_stored_writer_checksum_covers_filtered_rows() raises:
    # One row of two pixels, filter byte 0 then the RGBA bytes.
    var rgba: List[UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
    var png = encode_png_stored(2, 1, rgba).value().copy()
    var at = 8
    var idat = List[UInt8]()
    while at < len(png):
        var length = Int(_be32(png, at))
        if png[at + 4] == 0x49 and png[at + 5] == 0x44 and png[at + 6] == 0x41 and png[at + 7] == 0x54:
            for k in range(length):
                idat.append(png[at + 8 + k])
        at += 12 + length
    # zlib header, one final stored block of 9 bytes (filter + row), LEN and NLEN, payload.
    assert_equal(idat[0], 0x78)
    assert_equal(idat[1], 0x01)
    assert_equal(idat[2], 1)
    assert_equal(Int(idat[3]) | (Int(idat[4]) << 8), 9)
    var payload = List[UInt8]()
    payload.append(0)
    payload.extend(rgba.copy())
    assert_equal(Int(idat[5]) | (Int(idat[6]) << 8), 0xFFFF - 9)  # NLEN is the complement
    for k in range(9):
        assert_equal(idat[7 + k], payload[k])
    assert_equal(_be32(idat, len(idat) - 4), adler32(payload))


def test_rejects_bad_sizes() raises:
    var four: List[UInt8] = [0, 0, 0, 0]
    assert_false(Bool(encode_png(0, 1, four)))
    assert_false(Bool(encode_png(1, 0, four)))
    assert_false(Bool(encode_png(2, 1, four)))
    assert_false(Bool(encode_png(-1, 1, four)))
    assert_true(Bool(encode_png(1, 1, four)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
