# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/tests.rs.
# This covers the non-platform DragItem surface; operation, image, PNG, and promise details are
# exercised in the focused sibling test files.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_transfer.drag_out.mod import DRAG_THRESHOLD, DragItem, past_threshold
from rune_transfer.drag_out.operation import DragOperation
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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
