# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/apple_hvgl_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""HVGL face detection and retryable descriptor failure cases."""

from std.math import abs
from std.os import getenv
from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_font.sfnt import FontRef
from rune_text_fonts.fonts_blob import BlobIds, FontBlob
from rune_text_raster.raster.apple_hvgl import (
    Faces,
    HvglRaster,
    Job,
    is_hvgl_only,
    rasterize_alpha,
    _user_axis_values,
    _open_url_face,
)
from rune_text_raster.raster.macos.mod import WHITE_BUCKET
from rune_text_raster.raster.mod import RasterState
from rune_text_raster.atlas.mod import Atlas


def _put_u16(mut bytes: List[UInt8], offset: Int, value: UInt16):
    bytes[offset] = UInt8(value >> 8)
    bytes[offset + 1] = UInt8(value & 0xFF)


def _put_u32(mut bytes: List[UInt8], offset: Int, value: UInt32):
    bytes[offset] = UInt8(value >> 24)
    bytes[offset + 1] = UInt8((value >> 16) & 0xFF)
    bytes[offset + 2] = UInt8((value >> 8) & 0xFF)
    bytes[offset + 3] = UInt8(value & 0xFF)


def _minimal_sfnt(hybrid: Bool) raises -> List[UInt8]:
    var count = 3 if hybrid else 2
    var out = List[UInt8](length=12 + count * 16 + count * 4, fill=0)
    _put_u32(out, 0, UInt32(0x00010000))
    _put_u16(out, 4, UInt16(count))
    var tags = List[UInt32]()
    tags.append(UInt32(0x636D6170))  # cmap
    if hybrid:
        tags.append(UInt32(0x676C7966))  # glyf
    tags.append(UInt32(0x6876676C))  # hvgl
    var data_offset = 12 + count * 16
    for i in range(count):
        var record = 12 + i * 16
        _put_u32(out, record, tags[i])
        _put_u32(out, record + 8, UInt32(data_offset))
        _put_u32(out, record + 12, UInt32(4))
        data_offset += 4
    return out^


def _minimal_variable_sfnt() raises -> List[UInt8]:
    var out = List[UInt8](length=64, fill=0)
    _put_u32(out, 0, UInt32(0x00010000))
    _put_u16(out, 4, UInt16(1))
    _put_u32(out, 12, UInt32(0x66766172))  # fvar
    _put_u32(out, 20, UInt32(28))
    _put_u32(out, 24, UInt32(36))
    _put_u16(out, 28, UInt16(1))
    _put_u16(out, 32, UInt16(16))
    _put_u16(out, 36, UInt16(1))
    _put_u16(out, 38, UInt16(20))
    _put_u32(out, 44, UInt32(0x77676874))  # wght
    _put_u32(out, 48, UInt32(100 * 65536))
    _put_u32(out, 52, UInt32(400 * 65536))
    _put_u32(out, 56, UInt32(900 * 65536))
    _put_u16(out, 62, UInt16(256))
    return out^


def test_hvgl_only_detection_rejects_hybrid_and_non_hvgl_faces() raises:
    var ids = BlobIds()
    var only_bytes = _minimal_sfnt(False)
    var only = FontRef(only_bytes.copy(), UInt32(0))
    var hybrid_bytes = _minimal_sfnt(True)
    var hybrid = FontRef(hybrid_bytes.copy(), UInt32(0))
    assert_true(is_hvgl_only(only))
    assert_false(is_hvgl_only(hybrid))
    var blob = FontBlob(only_bytes^, ids)
    var faces = Faces()
    var job = Job(
        blob.copy(),
        UInt32(0),
        only.copy(),
        List[Int16](),
        UInt32(1),
        Float32(16.0),
        Float32(0.0),
        Float32(0.0),
        UInt8(0),
        False,
        False,
        WHITE_BUCKET,
        None,
    )
    var result = rasterize_alpha(faces, job)
    match result:
        case HvglRaster.Failed():
            pass
        case _:
            assert_true(False)
    assert_equal(faces.heap_bytes(), 0)


def test_variable_coordinates_map_back_to_coretext_user_axis_values() raises:
    var bytes = _minimal_variable_sfnt()
    var font = FontRef(bytes^, UInt32(0))
    var converted = _user_axis_values(font, [Int16(8192)])
    assert_equal(len(converted[0]), 1)
    assert_equal(converted[0][0], UInt32(0x77676874))
    assert_true(abs(converted[1][0] - Float32(650.0)) < 0.01)
    var defaults = _user_axis_values(font, [Int16(0)])
    assert_equal(len(defaults[0]), 0)
    var reset = _user_axis_values(font, [Int16(0)], True)
    assert_equal(len(reset[0]), 1)
    assert_equal(reset[0][0], UInt32(0x77676874))
    assert_true(abs(reset[1][0] - Float32(400.0)) < 0.01)


def test_raster_state_starts_without_retained_masks() raises:
    var state = RasterState.empty()
    var atlas = Atlas()
    assert_false(state.has_masks(atlas))


def test_coretext_can_open_a_font_descriptor_from_a_file_url() raises:
    var path = getenv("RUNE_GOLDEN_FONT")
    if not path:
        return
    var face = _open_url_face(path, UInt32(0))
    assert_true(Bool(face))


def test_system_hvgl_font_uses_coretext_fallback_descriptor() raises:
    var path = getenv("RUNE_HVGL_SYSTEM_FONT")
    if not path:
        return
    var bytes: List[UInt8]
    try:
        bytes = open(path, "r").read_bytes()
    except:
        return
    var ids = BlobIds()
    var blob = FontBlob(bytes.copy(), ids)
    var font = FontRef(blob.data.copy(), UInt32(0))
    assert_true(is_hvgl_only(font))
    var gid = font.cmap().map(UInt32(0x4E2D))
    assert_true(Bool(gid))
    var job = Job(
        blob.copy(),
        UInt32(0),
        font.copy(),
        List[Int16](),
        UInt32(gid.value()),
        Float32(16.0),
        Float32(0.0),
        Float32(0.0),
        UInt8(0),
        False,
        False,
        WHITE_BUCKET,
        Optional[String](path),
    )
    var faces = Faces()
    match rasterize_alpha(faces, job):
        case HvglRaster.Bitmap(mask, placement):
            assert_true(len(mask) > 0)
            assert_true(placement.width > 0)
        case _:
            assert_true(False)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
