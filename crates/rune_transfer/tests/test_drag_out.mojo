# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/tests.rs.
# This covers the non-platform DragItem surface; operation, image, PNG, and promise details are
# exercised in the focused sibling test files.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from std.atomic import Atomic
from std.math import isfinite, isnan
from std.memory import ArcPointer
from rune_codecs.png_decode import decode_png_rgba8
from rune_core.color import Color
from rune_transfer.drag_out.mod import DRAG_THRESHOLD, DragItem, past_threshold
from rune_transfer.drag_out.drag_image import DragImage, PL_AT, PL_ELEMENT
from rune_transfer.drag_out.operation import DragOperation
from rune_transfer.drag_out.png_enc import encode_png, encode_png_stored
from rune_transfer.drag_out.promise.mod import IoResult


def _writer(dest: String) -> IoResult:
    return IoResult.success()


def _bytes(text: String) -> List[UInt8]:
    var out = List[UInt8]()
    out.extend(text.as_bytes())
    return out^


def test_threshold_uses_straight_line_travel_and_strict_comparison() raises:
    var threshold = Float32(DRAG_THRESHOLD)
    assert_false(past_threshold((Float32(10), Float32(10)), (Float32(10), Float32(10)), threshold))
    assert_false(past_threshold((Float32(10), Float32(10)), (Float32(10) + threshold, Float32(10)), threshold))
    assert_true(past_threshold((Float32(10), Float32(10)), (Float32(10) + threshold + Float32(0.1), Float32(10)), threshold))
    var diagonal = threshold * 0.75
    assert_true(past_threshold((Float32(0), Float32(0)), (diagonal, diagonal), threshold))


def test_drag_item_combines_paths_text_and_promises() raises:
    var item = (
        DragItem.new()
        .file("/a.png")
        .file("/b.txt")
        .text("hello")
        .data("application/x-note", _bytes("note"))
        .promise("report.txt", _writer)
    )
    var paths = item.paths()
    var promises = item.promises()
    assert_equal(len(paths), 2)
    assert_equal(paths[0], "/a.png")
    assert_equal(paths[1], "/b.txt")
    assert_equal(item.plain_text().value(), "hello")
    assert_equal(len(promises), 1)
    assert_equal(promises[0].name(), "report.txt")
    assert_equal(item.custom_data()[0][0], "application/x-note")
    assert_false(item.is_empty())


def test_drag_item_copy_and_move_operations_keep_the_default() raises:
    var item = DragItem.new()
    assert_true(item.offers(DragOperation.Copy))
    assert_false(item.offers(DragOperation.Move))
    var movable = DragItem.new().allow_move()
    assert_true(movable.offers(DragOperation.Copy))
    assert_true(movable.offers(DragOperation.Move))


def test_snapshot_frame_stays_pixel_aligned_and_moves_after_handoff() raises:
    var rgba = List[UInt8](length=64, fill=UInt8(255))
    var normal = DragImage.from_rgba(4, 4, rgba.copy()).value().copy().size(80.0, 40.0).at_origin(10.0, 10.0)
    var rect: Tuple[Float32, Float32, Float32, Float32] = (10.0, 10.0, 80.0, 40.0)
    normal.align_snapshot_to_bounds(rect, rect, (Float32(25), Float32(25)))
    assert_equal(normal.placement, PL_AT)
    var crop_image = DragImage.from_rgba(4, 4, rgba.copy()).value().copy().size(20.5, 10.5).at_origin(10.0, 5.0)
    var crop_rect: Tuple[Float32, Float32, Float32, Float32] = (10.2, 5.3, 20.0, 10.0)
    var crop = crop_image.frame(crop_rect, (Float32(0), Float32(0)), (Float32(41), Float32(21)))
    var expected_crop: Tuple[Float32, Float32, Float32, Float32] = (10.0, 5.0, 20.5, 10.5)
    assert_equal(crop, expected_crop)

    var handed = DragImage.from_rgba(4, 4, rgba.copy()).value().copy().size(80.0, 40.0).at_origin(10.0, 10.0)
    var moved: Tuple[Float32, Float32, Float32, Float32] = (225.0, 35.0, 80.0, 40.0)
    handed.align_snapshot_to_bounds(rect, moved, (Float32(240), Float32(50)))
    assert_equal(handed.placement, PL_ELEMENT)
    assert_equal(handed.frame(moved, (Float32(240), Float32(50)), (Float32(80), Float32(40))), moved)


def test_drag_image_frame_preserves_non_finite_sizes() raises:
    var nan = Float32(0.0) / Float32(0.0)
    var inf = Float32(1.0) / Float32(0.0)
    var values: List[Float32] = [nan, 10.0, 10.0, nan, inf, 10.0, 10.0, -inf]
    var pixels: List[UInt8] = [0, 0, 0, 0]
    var base = DragImage.from_rgba(1, 1, pixels).value().copy()
    var rect: Tuple[Float32, Float32, Float32, Float32] = (20.0, 40.0, 200.0, 32.0)
    var press: Tuple[Float32, Float32] = (50.0, 60.0)
    var natural: Tuple[Float32, Float32] = (64.0, 64.0)
    for i in range(0, len(values), 2):
        var w = values[i]
        var h = values[i + 1]
        var pointer = base.copy().size(w, h).frame(rect, press, natural)
        assert_equal(isfinite(pointer[2]), isfinite(w))
        assert_equal(isfinite(pointer[3]), isfinite(h))
        var element = base.copy().size(w, h).over_element().frame(rect, press, natural)
        assert_equal(isfinite(element[2]), isfinite(w))
        assert_equal(isfinite(element[3]), isfinite(h))
        var hotspot = base.copy().size(w, h).hotspot(4.0, 6.0).frame(rect, press, natural)
        assert_equal(isfinite(hotspot[2]), isfinite(w))
        assert_equal(isfinite(hotspot[3]), isfinite(h))
        var at = base.copy().size(w, h).at_origin(10.0, 5.0).frame(rect, press, natural)
        assert_equal(isfinite(at[2]), isfinite(w))
        assert_equal(isfinite(at[3]), isfinite(h))
    assert_true(isnan(values[0]))


def test_opaque_backing_keeps_opaque_and_fills_transparent_pixels() raises:
    var pixels: List[UInt8] = [
        255, 0, 0, 255,
        0, 0, 0, 0,
        255, 255, 255, 128,
    ]
    var image = DragImage.from_rgba(3, 1, pixels).value().copy().size(3.0, 1.0).over_element()
    var flattened = image.over(Color(0.0, 0.0, 1.0, 1.0)).value().copy()
    assert_equal(flattened.points().value(), (Float32(3), Float32(1)))
    assert_equal(flattened.placement, PL_ELEMENT)
    var decoded = decode_png_rgba8(flattened.png.copy())
    assert_equal(decoded.rgba[0], UInt8(255))
    assert_equal(decoded.rgba[1], UInt8(0))
    assert_equal(decoded.rgba[2], UInt8(0))
    assert_equal(decoded.rgba[3], UInt8(255))
    assert_equal(decoded.rgba[4], UInt8(0))
    assert_equal(decoded.rgba[5], UInt8(0))
    assert_equal(decoded.rgba[6], UInt8(255))
    assert_equal(decoded.rgba[7], UInt8(255))
    assert_true(decoded.rgba[8] == decoded.rgba[9] and decoded.rgba[8] > 150)
    assert_equal(decoded.rgba[10], UInt8(255))
    assert_equal(decoded.rgba[11], UInt8(255))


def test_custom_mime_validation_entry_and_byte_limits() raises:
    var bad = DragItem.new()
    bad = bad^.data("", _bytes("x"))
    bad = bad^.data(" text/plain", _bytes("x"))
    bad = bad^.data("text/plain ", _bytes("x"))
    bad = bad^.data("text/plain\0", _bytes("x"))
    bad = bad^.data("text/plain\n", _bytes("x"))
    bad = bad^.data("text/plain\t", _bytes("x"))
    bad = bad^.data("text/\u00e9", _bytes("x"))
    var long_mime = String("a")
    for _ in range(255):
        long_mime += "a"
    bad = bad^.data(long_mime, _bytes("x"))
    assert_true(bad.is_empty())

    var entries = DragItem.new()
    for i in range(64):
        entries = entries^.data("application/x-entry-" + String(i), _bytes("x"))
    assert_equal(len(entries.custom_data()), 64)
    entries = entries^.data("application/x-overflow", _bytes("x"))
    assert_false(Bool(entries.data_for("application/x-overflow")))
    entries = entries^.data("application/x-entry-0", _bytes("changed"))
    assert_equal(String(unsafe_from_utf8=entries.data_for("application/x-entry-0").value()), "changed")

    var half = 16 * 1024 * 1024
    var first = List[UInt8](length=half, fill=UInt8(1))
    var second = List[UInt8](length=half, fill=UInt8(2))
    var sized = DragItem.new().data("application/x-a", first^).data("application/x-b", second^)
    assert_equal(len(sized.custom_data()), 2)
    sized = sized^.data("application/x-c", _bytes("x"))
    assert_false(Bool(sized.data_for("application/x-c")))
    var oversized = List[UInt8](length=half + 1, fill=UInt8(9))
    var refused_replace = sized.copy().data("application/x-a", oversized^)
    assert_equal(len(refused_replace.data_for("application/x-a").value()), half)
    var replacement = List[UInt8](length=half, fill=UInt8(7))
    var accepted_replace = sized.copy().data("application/x-a", replacement^)
    assert_equal(accepted_replace.data_for("application/x-a").value()[0], UInt8(7))


def test_stored_and_default_png_encoders_roundtrip_pixels() raises:
    var rgba: List[UInt8] = [255, 0, 0, 0, 0, 255, 0, 128, 0, 0, 255, 255]
    var stored = encode_png_stored(3, 1, rgba.copy()).value().copy()
    var decoded = decode_png_rgba8(stored)
    assert_equal(decoded.width, 3)
    assert_equal(decoded.height, 1)
    assert_equal(decoded.rgba, rgba)

    var default_png = encode_png(3, 1, rgba.copy()).value().copy()
    var default_decoded = decode_png_rgba8(default_png)
    assert_equal(default_decoded.rgba, rgba)

    var big = List[UInt8](capacity=200 * 100 * 4)
    for y in range(100):
        for x in range(200):
            big.append(UInt8((x * 7 + y * 3) & 0xFF))
            big.append(UInt8((x * 11 + y * 5) & 0xFF))
            big.append(UInt8((x ^ y) & 0xFF))
            big.append(UInt8(128 if (x + y) % 5 == 0 else 255))
    var large_png = encode_png_stored(200, 100, big.copy()).value().copy()
    var large_decoded = decode_png_rgba8(large_png)
    assert_equal(large_decoded.width, 200)
    assert_equal(large_decoded.height, 100)
    assert_equal(large_decoded.rgba, big)


def test_on_image_receives_selected_picture_once() raises:
    var seen = ArcPointer[Atomic[Int]](Atomic[Int](0))
    var hits = ArcPointer[Atomic[Int]](Atomic[Int](0))

    def record(image: DragImage) {var seen, var hits}:
        _ = seen[].store(Int(image.png[0]))
        _ = hits[].fetch_add(1)

    var item = DragItem.new().on_image(record^)
    item.image_shown(Optional[DragImage](DragImage.from_png(_bytes("\x02"))))
    assert_equal(seen[].load(), 2)
    assert_equal(hits[].load(), 1)
    item.image_shown(None)
    assert_equal(seen[].load(), 2)
    assert_equal(hits[].load(), 1)

    def record_own(image: DragImage) {var seen, var hits}:
        _ = seen[].store(Int(image.png[0]))
        _ = hits[].fetch_add(1)

    var own = DragItem.new().image(DragImage.from_png(_bytes("\x01"))).on_image(record_own^)
    own.image_shown(Optional[DragImage](DragImage.from_png(_bytes("\x03"))))
    assert_equal(seen[].load(), 1)
    assert_equal(hits[].load(), 2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
