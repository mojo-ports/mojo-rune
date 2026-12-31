# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-surface/src/native_surface/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Smoke tests for the frame pairing helpers in native_surface/types.mojo.

Upstream has no separate test file for these helpers, so the asserts follow the Rust definitions of
`ByteFrame::with_stride_bytes`, `ByteFrame::with_delta`, `DirtyByteFrame::with_stride_bytes` and
`checked_strided_plane_len`. The 2x2 frame and its values are chosen for this file.

Run: pixi run mojo run --Werror -I crates -I port crates/rune_media_surface/tests/test_native_surface_types.mojo
"""
from std.testing import assert_equal, assert_true, assert_raises, TestSuite
from rune_image.color_info import color_info_default
from rune_media_surface.native_surface.types import (
    ByteFrame,
    ByteFrameDelta,
    DirtyByteFrame,
    DirtyRect,
    Format,
    checked_strided_plane_len,
)


def _frame_2x2() -> ByteFrame:
    var plane0 = List[UInt8](length=16, fill=0)
    var plane1 = List[UInt8]()
    return ByteFrame(UInt32(2), UInt32(2), Format.Bgra, color_info_default(), plane0^, plane1^)


def test_with_stride_bytes_has_no_delta() raises:
    var sf = _frame_2x2().with_stride_bytes(8)
    assert_equal(sf.stride_bytes, 8)
    assert_true(sf.delta.is_none())
    assert_equal(sf.frame.width, UInt32(2))
    assert_equal(len(sf.frame.plane0), 16)


def test_with_delta_then_stride_keeps_predecessor_and_rect() raises:
    var rects = List[DirtyRect]()
    rects.append(DirtyRect(UInt32(0), UInt32(0), UInt32(1), UInt32(1)))
    var dirty = _frame_2x2().with_delta(ByteFrameDelta.new(UInt64(7), rects^))
    var sf = dirty^.with_stride_bytes(8)
    assert_equal(sf.stride_bytes, 8)
    assert_true(not sf.delta.is_none())
    assert_equal(sf.delta.predecessor_frame_id, UInt64(7))
    assert_equal(len(sf.delta.dirty_rects), 1)
    assert_equal(sf.delta.dirty_rects[0].width, UInt32(1))


def test_checked_strided_plane_len_accepts_padded_stride() raises:
    assert_equal(checked_strided_plane_len(UInt32(2), UInt32(2), 4, 8), 16)


def test_checked_strided_plane_len_rejects_short_stride() raises:
    with assert_raises(contains="video row stride is smaller than packed row width"):
        _ = checked_strided_plane_len(UInt32(2), UInt32(2), 4, 4)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
