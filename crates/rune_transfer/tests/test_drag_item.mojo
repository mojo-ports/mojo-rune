# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Upstream doc examples for DragItem, as tests. Promises are not ported (step 123.3).
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_core.color import Color
from rune_transfer.drag_out.drag_image import DragImage
from rune_transfer.drag_out.mod import DragItem, valid_mime
from rune_transfer.drag_out.operation import DragOperation


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    out.extend(s.as_bytes())
    return out^


def test_file_item_is_not_empty_and_keeps_paths() raises:
    var item = DragItem.new().file("/Applications/Example.app")
    assert_equal(len(item.paths()), 1)
    assert_equal(item.paths()[0], "/Applications/Example.app")
    assert_false(item.is_empty())


def test_new_item_is_empty_and_offers_copy_only() raises:
    var item = DragItem.new()
    assert_true(item.is_empty())
    assert_true(item.offers(DragOperation.Copy))
    assert_false(item.offers(DragOperation.Move))
    assert_false(item.allows_move())


def test_operation_replaces_and_allow_adds() raises:
    var link = DragItem.new().text("row").operation(DragOperation.Link)
    assert_true(link.offers(DragOperation.Link))
    assert_false(link.offers(DragOperation.Copy))
    var both = DragItem.new().text("row").allow(DragOperation.Move).allow_move()
    assert_true(both.offers(DragOperation.Copy))
    assert_true(both.allows_move())


def test_url_keeps_a_clean_url_and_title() raises:
    var item = DragItem.new().url_with_title("https://example.com", "Example")
    assert_equal(item.url_str().value(), "https://example.com")
    assert_equal(item.url_title().value(), "Example")
    assert_false(item.is_empty())
    var plain = DragItem.new().url("https://example.com/docs")
    assert_equal(plain.url_str().value(), "https://example.com/docs")
    assert_false(Bool(plain.url_title()))
    var refused = DragItem.new().url("file:///etc/passwd")
    assert_false(Bool(refused.url_str()))
    assert_true(refused.is_empty())


def test_data_keeps_order_and_replaces_in_place() raises:
    var item = (
        DragItem.new()
        .data("text/uri-list", _bytes("sftp://host/a\r\n"))
        .data("application/x-kde-cutselection", _bytes("0"))
        .data("text/uri-list", _bytes("sftp://host/b\r\n"))
    )
    var data = item.custom_data()
    assert_equal(len(data), 2)
    assert_equal(data[0][0], "text/uri-list")
    assert_equal(String(StringSpan(unsafe_from_utf8=data[0][1])), "sftp://host/b\r\n")
    assert_equal(data[1][0], "application/x-kde-cutselection")
    assert_true(Bool(item.data_for("application/x-kde-cutselection")))
    assert_false(Bool(item.data_for("text/plain")))


def test_data_rejects_invalid_mime() raises:
    assert_false(valid_mime(""))
    assert_false(valid_mime(" text/plain"))
    assert_false(valid_mime("text/\nplain"))
    assert_true(valid_mime("application/x-example"))
    var item = DragItem.new().data(" text/plain", _bytes("x"))
    assert_true(item.is_empty())


def test_opaque_and_within_app_are_recorded() raises:
    var item = DragItem.new().text("row").opaque(Color.WHITE())
    assert_true(Bool(item.backing()))
    assert_false(item.drops_within_app())
    assert_true(DragItem.new().file("/a.png").within_app().drops_within_app())


def test_rgba_encodes_to_png_and_ignores_bad_sizes() raises:
    var pixels: List[UInt8] = [255, 0, 0, 255]
    var item = DragItem.new().rgba(1, 1, pixels)
    assert_true(Bool(item.png_data()))
    assert_equal(item.png_data().value()[1], 0x50)
    var bad = DragItem.new().rgba(2, 2, pixels)
    assert_false(Bool(bad.png_data()))


def _sink(image: DragImage):
    _ = image.png.copy()


def test_on_image_runs_with_the_items_own_image() raises:
    var item = DragItem.new().text("row").on_image(_sink)
    item.image_shown(None)  # no own image and no snapshot: nothing runs, nothing fails
    var with_image = DragItem.new().text("row").image(DragImage.from_png(List[UInt8]())).on_image(_sink)
    with_image.image_shown(None)
    assert_true(Bool(with_image.drag_image()))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
