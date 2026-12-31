# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/promise_tests.rs
# and drag_out/mod.rs. Shared writer, name, copy, and staging behavior is covered in
# test_drag_out_promise_core.mojo and test_drag_out_promise_name.mojo; this tests DragItem's
# public promise builders and their integration with item emptiness and metadata.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from std.atomic import Atomic
from std.memory import ArcPointer
from rune_port_rt.dyn_fn import DynFn1
from rune_transfer.drag_out.mod import DragItem
from rune_transfer.drag_out.promise.mod import (
    BytesResult,
    IoResult,
    PromisedFile,
    _read_file,
    _write_file,
)


def _ok_writer(dest: String) -> IoResult:
    return IoResult.success()


def _write_hello(dest: String) -> IoResult:
    var data = List[UInt8]()
    data.extend("hello".as_bytes())
    return _write_file(dest, data)


def _produce_bytes() -> BytesResult:
    var data = List[UInt8]()
    data.extend("bytes".as_bytes())
    return BytesResult.success(data^)


def _tmp(name: String) -> String:
    return "/tmp/rune_transfer_test_" + name


def test_promise_builder_sanitizes_name_and_exposes_promised_file() raises:
    var item = DragItem.new().promise("../../hello.txt", _write_hello)
    assert_false(item.is_empty())
    var files = item.promises()
    assert_equal(len(files), 1)
    assert_equal(files[0].name(), "hello.txt")
    var dest = _tmp("drag_item_promise_writer.txt")
    assert_true(files[0].fulfill_to(dest).ok)
    assert_equal(String(unsafe_from_utf8=_read_file(dest).value()), "hello")


def test_promise_bytes_builder_produces_lazily_and_only_when_fulfilled() raises:
    var hits = ArcPointer[Atomic[Int]](Atomic[Int](0))

    def produce() {var hits} -> BytesResult:
        _ = hits[].fetch_add(1)
        return _produce_bytes()

    var item = DragItem.new().promise_bytes("lazy.txt", produce^)
    assert_false(item.is_empty())
    var offered = item.promises()
    assert_equal(offered[0].name(), "lazy.txt")
    assert_equal(hits[].load(), 0)
    var dest = _tmp("drag_item_promise_bytes.txt")
    assert_true(offered[0].fulfill_to(dest).ok)
    assert_equal(hits[].load(), 1)
    assert_equal(String(unsafe_from_utf8=_read_file(dest).value()), "bytes")


def test_preconfigured_promised_file_keeps_metadata_when_attached() raises:
    var file = PromisedFile(
        "report.pdf", DynFn1[String, IoResult](_ok_writer)
    ).mime("application/pdf").size_hint(8)
    var item = DragItem.new().promised_file(file^)
    var offered = item.promises()
    assert_equal(len(offered), 1)
    assert_equal(offered[0].name(), "report.pdf")
    assert_equal(offered[0].mime_type().value(), "application/pdf")
    assert_equal(offered[0].size().value(), UInt64(8))
    assert_false(item.is_empty())


def test_item_promise_builders_preserve_order_and_empty_item_state() raises:
    var item = (
        DragItem.new()
        .promise("first.txt", _write_hello)
        .promise_bytes("second.txt", _produce_bytes)
    )
    var files = item.promises()
    assert_equal(len(files), 2)
    assert_equal(files[0].name(), "first.txt")
    assert_equal(files[1].name(), "second.txt")
    assert_false(item.is_empty())
    assert_true(DragItem.new().is_empty())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
