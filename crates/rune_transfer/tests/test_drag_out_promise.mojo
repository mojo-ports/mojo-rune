# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/promise_tests.rs
# and drag_out/mod.rs. Shared writer, name, copy, and staging behavior is covered in
# test_drag_out_promise_core.mojo and test_drag_out_promise_name.mojo; this tests DragItem's
# public promise builders and their integration with item emptiness and metadata.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from std.atomic import Atomic
from std.memory import ArcPointer
from rune_port_rt.dyn_fn import DynFn1
from rune_port_rt.dyn_fn import DynFn1
from rune_transfer.drag_out.mod import DragItem
from rune_transfer.drag_out.promise.mod import (
    BytesResult,
    IoResult,
    PromisedFile,
    _ensure_dir,
    _read_file,
    _remove_tree,
    _write_file,
    stage_for_uri_list,
    stage_promises_in,
)


def _ok_writer(dest: String) -> IoResult:
    return IoResult.success()


def _fail_writer(dest: String) -> IoResult:
    return IoResult.failure("Other", "boom")


def _write_hello(dest: String) -> IoResult:
    var data = List[UInt8]()
    data.extend("hello".as_bytes())
    return _write_file(dest, data)


def _produce_bytes() -> BytesResult:
    var data = List[UInt8]()
    data.extend("bytes".as_bytes())
    return BytesResult.success(data^)


def _write_partial(dest: String) -> IoResult:
    var data = List[UInt8]()
    data.extend("partial".as_bytes())
    var wrote = _write_file(dest, data)
    if not wrote.ok:
        return wrote^
    return IoResult.failure("Other", "writer failed after creating destination")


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


def test_unfulfilled_drag_promise_does_not_run_its_writer() raises:
    var hits = ArcPointer[Atomic[Int]](Atomic[Int](0))

    def write(dest: String) {var hits} -> IoResult:
        _ = hits[].fetch_add(1)
        return _write_hello(dest)

    var item = DragItem.new().promise("cancelled.txt", write^)
    assert_false(item.is_empty())
    assert_equal(hits[].load(), 0)


def test_staging_orders_duplicate_names_cleans_partials_and_preserves_existing_files() raises:
    var root = _tmp("drag_item_promise_staging")
    _ = _remove_tree(root)
    assert_true(_ensure_dir(root).ok)
    var files = List[PromisedFile]()
    files.append(PromisedFile("first.txt", DynFn1[String, IoResult](_write_hello)))
    files.append(PromisedFile("broken.txt", DynFn1[String, IoResult](_write_partial)))
    files.append(PromisedFile("first.txt", DynFn1[String, IoResult](_produce_file_bytes)))
    var staged = stage_promises_in(root, files)
    assert_equal(len(staged), 2)
    assert_equal(staged[0], root + "/first.txt")
    assert_equal(staged[1], root + "/first (2).txt")
    assert_equal(String(unsafe_from_utf8=_read_file(staged[0]).value()), "hello")
    assert_equal(String(unsafe_from_utf8=_read_file(staged[1]).value()), "bytes")
    assert_false(Bool(_read_file(root + "/broken.txt")))

    var keep = root + "/keep.txt"
    var original = List[UInt8]()
    original.extend("stay".as_bytes())
    assert_true(_write_file(keep, original).ok)
    var keep_folder = root + "/keep-folder"
    assert_true(_ensure_dir(keep_folder).ok)
    var note = List[UInt8]()
    note.extend("preserve".as_bytes())
    assert_true(_write_file(keep_folder + "/note.txt", note).ok)
    var existing = List[PromisedFile]()
    existing.append(PromisedFile("keep.txt", DynFn1[String, IoResult](_fail_writer)))
    existing.append(
        PromisedFile("keep-folder", DynFn1[String, IoResult](_write_hello)).mime("inode/directory")
    )
    assert_equal(len(stage_promises_in(root, existing)), 0)
    assert_equal(String(unsafe_from_utf8=_read_file(keep).value()), "stay")
    assert_equal(
        String(unsafe_from_utf8=_read_file(keep_folder + "/note.txt").value()),
        "preserve",
    )
    _ = _remove_tree(root)


def _produce_file_bytes(dest: String) -> IoResult:
    var data = List[UInt8]()
    data.extend("bytes".as_bytes())
    return _write_file(dest, data)


def test_all_failed_promises_return_no_uri_payload() raises:
    var failed = List[PromisedFile]()
    failed.append(PromisedFile("broken.txt", DynFn1[String, IoResult](_write_partial)))
    var existing = List[String]()
    assert_false(Bool(stage_for_uri_list(existing, failed)))


def test_non_missing_metadata_errors_skip_writer_and_staging() raises:
    var parent_file = _tmp("drag_item_promise_parent_file")
    _ = _remove_tree(parent_file)
    var bytes = List[UInt8]()
    bytes.extend("keep".as_bytes())
    assert_true(_write_file(parent_file, bytes).ok)
    var hits = ArcPointer[Atomic[Int]](Atomic[Int](0))

    def counted(dest: String) {var hits} -> IoResult:
        _ = hits[].fetch_add(1)
        return _write_hello(dest)

    var item = DragItem.new().promise("child.txt", counted^)
    var item_files = item.promises()
    var promised = item_files[0].copy()
    var first = promised.fulfill_to(parent_file + "/child.txt")
    assert_false(first.ok)
    assert_equal(hits[].load(), 0)
    var staging_files = item.promises()
    assert_equal(len(stage_promises_in(parent_file, staging_files)), 0)
    assert_equal(hits[].load(), 0)
    assert_equal(String(unsafe_from_utf8=_read_file(parent_file).value()), "keep")
    _ = _remove_tree(parent_file)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
