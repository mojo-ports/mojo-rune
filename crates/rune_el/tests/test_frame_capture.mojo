# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/frame/capture.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Checks for the frame capture types (`CaptureKind`, pixel payloads, `CaptureRequest`).

Upstream's inline doc tests (`to_png`, `pixel_color`, `capture_frame*`) need the PNG encoder, the
`Color` type or `Tx`, so they are not run here. The checks cover `CaptureKind`, `CaptureError`
text, the pixel bounds rule, and the take-once callback of `CaptureRequest`.
"""
from std.testing import TestSuite, assert_true, assert_false, assert_equal

from rune_el.el.tx import Tx
from rune_el.runtime_pods.frame import CaptureQueue
from rune_el.frame.capture import (
    CaptureError,
    CaptureFn,
    CaptureKind,
    CaptureRequest,
    CaptureResult,
    FramePixels,
    LinearFramePixels,
)
from rune_el.states import StateAccess


def test_capture_kind_equality() raises:
    assert_true(CaptureKind.Srgb8 == CaptureKind.Srgb8)
    assert_true(CaptureKind.Srgb8 != CaptureKind.LinearF32)


def test_capture_error_messages() raises:
    assert_equal(CaptureError.EmptyRect().message(), "capture rectangle is empty or outside the frame")
    assert_equal(CaptureError.WindowClosed().message(), "window closed before frame capture completed")
    assert_equal(CaptureError.DeviceLost().message(), "GPU device was lost during frame capture")
    assert_equal(CaptureError.Failed("boom").message(), "frame capture failed: boom")


def test_frame_pixels_consistency() raises:
    var px: List[UInt8] = [255, 0, 0, 255]
    var ok = FramePixels(1, 1, 1.0, px^)
    assert_true(ok.is_consistent())
    var px2: List[UInt8] = [255, 0, 0, 255]
    var short = FramePixels(2, 1, 1.0, px2^)
    assert_false(short.is_consistent())
    var none: List[UInt8] = []
    var empty = FramePixels(0, 0, 1.0, none^)
    assert_false(empty.is_consistent())


def test_linear_pixel_bounds() raises:
    var rows: List[SIMD[DType.float32, 4]] = [
        SIMD[DType.float32, 4](1.2, -0.1, -0.2, 1.0),
        SIMD[DType.float32, 4](0.0, 0.5, 0.0, 1.0),
    ]
    var px = LinearFramePixels(2, 1, 1.0, rows^)
    var wide = px.pixel(0, 0)
    assert_true(Bool(wide))
    assert_equal(wide.value()[0], 1.2)
    assert_equal(wide.value()[1], -0.1)
    assert_equal(px.pixel(1, 0).value()[1], 0.5)
    assert_false(Bool(px.pixel(2, 0)))
    assert_false(Bool(px.pixel(0, 1)))


def test_capture_request_takes_callback_once() raises:
    var req = CaptureRequest(None, CaptureKind.Srgb8, _noop_callback())
    assert_true(req.kind == CaptureKind.Srgb8)
    assert_true(Bool(req.take()))
    assert_false(Bool(req.take()))


def _noop_callback() -> CaptureFn:
    def cb(a: StateAccess, b: CaptureResult, mut c: Tx) -> NoneType:
        return None

    return CaptureFn(cb)


def test_capture_queue_fifo_and_take_callback() raises:
    var q = CaptureQueue()
    assert_false(q.has_pending())
    q.enqueue(CaptureRequest(None, CaptureKind.Srgb8, _noop_callback()))
    q.enqueue(CaptureRequest(SIMD[DType.float32, 4](1.0, 2.0, 3.0, 4.0), CaptureKind.LinearF32, _noop_callback()))
    assert_true(q.has_pending())
    assert_equal(q.len_callbacks(), 2)
    var pend = q.take_pending()
    assert_equal(len(pend), 2)
    assert_equal(pend[0].id, 1)
    assert_true(pend[0].kind == CaptureKind.Srgb8)
    assert_false(Bool(pend[0].rect))
    assert_equal(pend[1].id, 2)
    assert_true(pend[1].kind == CaptureKind.LinearF32)
    assert_equal(pend[1].rect.value()[3], 4.0)
    assert_false(q.has_pending())
    assert_true(Bool(q.take_callback(2)))
    assert_false(Bool(q.take_callback(2)))
    assert_equal(q.len_callbacks(), 1)


def test_capture_queue_unanswered_ids_on_close() raises:
    var q = CaptureQueue()
    q.enqueue_raw(None, CaptureKind.Srgb8, _noop_callback())
    q.enqueue_raw(None, CaptureKind.Srgb8, _noop_callback())
    _ = q.take_pending()
    q.enqueue_raw(None, CaptureKind.LinearF32, _noop_callback())
    var ids = q.take_all_unanswered_ids()
    assert_equal(len(ids), 3)
    assert_equal(ids[0], 1)
    assert_equal(ids[2], 3)
    assert_false(q.has_pending())
    q.clear()
    assert_equal(q.len_callbacks(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
