# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/operation.rs
# and drag_out/drag_image.rs. Upstream has no unit tests for these; the cases follow the rules
# in their doc comments and the `DragImage` doc examples.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_codecs.png_decode import decode_png_rgba8
from rune_core.keys import Mods
from rune_core.color import Color
from rune_transfer.drag_out.drag_image import DragImage, PL_ELEMENT, Rect
from rune_transfer.drag_out.operation import DragOperation, DragOperations
from rune_transfer.drag_out.mod import (
    DRAG_THRESHOLD,
    DragItem,
    DragOutcome,
    DragOutStart,
    past_threshold,
    picture,
    supported_overlay_backing,
)


def _mods(shift: Bool = False, ctrl: Bool = False, alt: Bool = False) -> Mods:
    var m = Mods()
    m.shift = shift
    m.ctrl = ctrl
    m.alt = alt
    return m


def test_union_contains_and_intersection() raises:
    var allowed = DragOperations.from_operation(DragOperation.Copy).union(
        DragOperations.from_operation(DragOperation.Move)
    )
    assert_true(allowed.contains(DragOperation.Move))
    assert_false(allowed.contains(DragOperation.Link))
    assert_true(DragOperations().is_empty())
    assert_false(allowed.is_empty())
    var both = allowed.intersection(
        DragOperations.from_operation(DragOperation.Move).with_op(DragOperation.Link)
    )
    assert_true(both.contains(DragOperation.Move))
    assert_false(both.contains(DragOperation.Copy))


def test_resolve_follows_modifiers() raises:
    var allowed = DragOperations.all()
    assert_true(allowed.resolve(_mods(shift=True)).value() == DragOperation.Move)
    assert_true(allowed.resolve(_mods(ctrl=True)).value() == DragOperation.Copy)
    assert_true(allowed.resolve(_mods(alt=True)).value() == DragOperation.Link)
    assert_true(allowed.resolve(_mods(ctrl=True, shift=True)).value() == DragOperation.Link)
    assert_true(allowed.resolve(_mods()).value() == DragOperation.Copy)
    # With no copy offered, the fallback order is Move, then Link.
    assert_true(
        DragOperations.from_operation(DragOperation.Move)
        .with_op(DragOperation.Link)
        .resolve(_mods()).value() == DragOperation.Move
    )
    assert_true(
        DragOperations.from_operation(DragOperation.Link).resolve(_mods()).value() == DragOperation.Link
    )
    assert_true(DragOperations.ask().resolve(_mods()).value() == DragOperation.Ask)
    assert_false(Bool(DragOperations().resolve(_mods())))


def test_drag_image_frame_and_hotspot() raises:
    var pixels = List[UInt8](length=4 * 4 * 4, fill=UInt8(0))
    var hot = DragImage.from_rgba(4, 4, pixels).value().copy().size(48.0, 48.0).hotspot(12.0, 12.0)
    assert_equal(hot.hotspot_point().value()[0], Float32(12.0))
    assert_equal(hot.hotspot_point().value()[1], Float32(12.0))
    var page: Rect = (0.0, 0.0, 100.0, 100.0)
    var press: Tuple[Float32, Float32] = (50.0, 60.0)
    var natural: Tuple[Float32, Float32] = (4.0, 4.0)
    var at_press = hot.frame(page, press, natural)
    assert_equal(at_press[0], Float32(38.0))
    assert_equal(at_press[1], Float32(48.0))
    assert_equal(at_press[2], Float32(48.0))

    var centred = DragImage(List[UInt8]()).size(10.0, 20.0)
    var tiny: Rect = (0.0, 0.0, 1.0, 1.0)
    var press2: Tuple[Float32, Float32] = (100.0, 100.0)
    var c = centred.frame(tiny, press2, natural)
    assert_equal(c[0], Float32(95.0))
    assert_equal(c[1], Float32(90.0))

    var over = DragImage(List[UInt8]()).over_element()
    assert_equal(over.placement, PL_ELEMENT)
    var thin: Rect = (5.0, 6.0, 0.5, 30.0)
    var origin: Tuple[Float32, Float32] = (0.0, 0.0)
    var e = over.frame(thin, origin, natural)
    assert_equal(e[2], Float32(1.0))  # clamped to at least one point
    assert_equal(e[3], Float32(30.0))

    var nan_hot = DragImage(List[UInt8]()).hotspot(Float32(0.0) / Float32(0.0), 2.0)
    assert_equal(nan_hot.hotspot_point().value()[0], Float32(0.0))


def test_threshold_and_overlay_support() raises:
    assert_equal(DRAG_THRESHOLD, Float32(4.0))
    var origin: Tuple[Float32, Float32] = (0.0, 0.0)
    var diagonal: Tuple[Float32, Float32] = (3.0, 3.0)
    var near: Tuple[Float32, Float32] = (2.0, 2.0)
    var equal: Tuple[Float32, Float32] = (4.0, 0.0)
    assert_true(past_threshold(origin, diagonal, DRAG_THRESHOLD))
    assert_false(past_threshold(origin, near, DRAG_THRESHOLD))
    assert_false(past_threshold(origin, equal, DRAG_THRESHOLD))
    assert_true(supported_overlay_backing(False, False, False))
    assert_false(supported_overlay_backing(True, True, False))
    assert_false(supported_overlay_backing(True, False, True))


def test_picture_uses_item_image_else_snapshot_and_flattens_backing() raises:
    var transparent: List[UInt8] = [0, 0, 0, 0]
    var snapshot = DragImage.from_rgba(1, 1, transparent).value().copy()
    var own_pixels: List[UInt8] = [255, 0, 0, 255]
    var own = DragImage.from_rgba(1, 1, own_pixels).value().copy()
    var snap_picture = picture(DragItem.new(), Optional[DragImage](snapshot.copy()))
    assert_true(Bool(snap_picture))
    assert_true(snap_picture.value().png == snapshot.png)
    var own_picture = picture(DragItem.new().image(own.copy()), Optional[DragImage](snapshot.copy()))
    assert_true(Bool(own_picture))
    assert_true(own_picture.value().png == own.png)
    var flattened = picture(DragItem.new().opaque(Color.WHITE()), Optional[DragImage](snapshot.copy()))
    var decoded = decode_png_rgba8(flattened.value().png.copy())
    assert_equal(decoded.rgba[0], UInt8(255))
    assert_equal(decoded.rgba[1], UInt8(255))
    assert_equal(decoded.rgba[2], UInt8(255))
    assert_equal(decoded.rgba[3], UInt8(255))
    assert_true(DragOutcome.Cancelled == DragOutcome.Cancelled)
    var start = DragOutStart(
        "row",
        DragItem.new().text("hi"),
        (Float32(0), Float32(0), Float32(2), Float32(2)),
        (Float32(0), Float32(0), Float32(3), Float32(3)),
        (Float32(1), Float32(1)),
    )
    assert_equal(start.path, "row")
    assert_equal(start.item.plain_text().value(), "hi")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
