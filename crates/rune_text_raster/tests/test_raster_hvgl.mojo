# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/apple_hvgl_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""HVGL face detection and retryable descriptor failure cases."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_font.sfnt import FontRef
from rune_text_fonts.fonts_blob import BlobIds, FontBlob
from rune_text_raster.raster.apple_hvgl import (
    Faces,
    HvglRaster,
    Job,
    is_hvgl_only,
    rasterize_alpha,
)
from rune_text_raster.raster.macos.mod import WHITE_BUCKET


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
    )
    var result = rasterize_alpha(faces, job)
    match result:
        case HvglRaster.Failed():
            pass
        case _:
            assert_true(False)
    assert_equal(faces.heap_bytes(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
