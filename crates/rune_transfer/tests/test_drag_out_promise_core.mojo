# Focused PromisedFile tests from Rune's promise.rs and promise_tests.rs: shared once-only writer,
# failure callback, file/folder copy safety, staging cleanup, and URI-list construction. Mojo 1.3
# cannot catch a callback raise, so Rust panic-isolation tests have no direct counterpart.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from std.ffi import external_call
from std.memory.alloc import unsafe_alloc
from std.atomic import Atomic
from std.memory import ArcPointer
from rune_port_rt.dyn_fn import DynFn0, DynFn1
from rune_transfer.drag_out.promise.mod import (
    BytesResult,
    FOLDER_MIME,
    IoResult,
    PromisedFile,
    _cstr,
    _ensure_dir,
    _now_seconds,
    _read_file,
    _remove_tree,
    _stat_mode,
    _write_file,
    copy_fulfilled,
    create_staging_dir,
    stage_for_uri_list,
    stage_promises_in,
    sweep_stale_staging_dirs_in,
    unique_promise_names,
)
from rune_thread.job import spawn_job
from rune_thread.key import sleep_ns


def _ok_writer(dest: String) -> IoResult:
    return IoResult.success()


def _fail_writer(dest: String) -> IoResult:
    return IoResult.failure("Other", "boom")


def _tmp(name: String) -> String:
    return "/tmp/rune_transfer_test_" + name


def test_invalid_mime_is_ignored() raises:
    var p = PromisedFile("a.pdf", DynFn1[String, IoResult](_ok_writer))
    var q = p^.mime("")
    assert_false(q.mime_type())
    var r = q^.mime("application/pdf")
    assert_equal(r.mime_type().value(), "application/pdf")


def test_name_is_sanitized_and_size_hint_kept() raises:
    var p = PromisedFile(
        "../../report.pdf", DynFn1[String, IoResult](_ok_writer)
    ).size_hint(8)
    assert_equal(p.name(), "report.pdf")
    assert_equal(p.size().value(), UInt64(8))
    var clone = p.copy()
    assert_true(p == clone)
    var separate = PromisedFile(
        "report.pdf", DynFn1[String, IoResult](_ok_writer)
    ).size_hint(8)
    assert_false(p == separate)


def _produce_hello() -> BytesResult:
    var data = List[UInt8]()
    data.extend("hello".as_bytes())
    return BytesResult.success(data^)


def _produce_failure() -> BytesResult:
    return BytesResult.failure("Other", "producer failed")


def test_bytes_constructor_runs_lazy_producer_once() raises:
    var p = PromisedFile.bytes("lazy.txt", DynFn0[BytesResult](_produce_hello))
    var dest = _tmp("drag_promise_lazy_bytes.txt")
    assert_true(p.fulfill_to(dest).ok)
    var bytes = _read_file(dest).value().copy()
    assert_equal(String(unsafe_from_utf8=bytes), "hello")
    var failed = PromisedFile.bytes(
        "bad.txt", DynFn0[BytesResult](_produce_failure)
    )
    var result = failed.fulfill_to(_tmp("drag_promise_lazy_fail.txt"))
    assert_false(result.ok)
    assert_equal(result.message, "producer failed")


def test_failure_is_cached_and_callback_runs_once() raises:
    var hits = ArcPointer[Atomic[Int]](Atomic[Int](0))

    def on_error(err: IoResult) {var hits} -> None:
        _ = hits[].fetch_add(1)

    var p = PromisedFile(
        "x.bin", DynFn1[String, IoResult](_fail_writer)
    ).on_error(DynFn1[IoResult, NoneType](on_error))
    var first = p.fulfill_to(_tmp("drag_promise_fail.bin"))
    assert_false(first.ok)
    var second = p.fulfill_to(_tmp("drag_promise_fail.bin"))
    assert_false(second.ok)
    assert_equal(second.message, "boom")
    assert_equal(hits[].load(), 1)


def test_writer_runs_once_and_copies_to_second_destination() raises:
    var src = _tmp("drag_promise_src.txt")
    var dst = _tmp("drag_promise_dst.txt")
    var writer = DynFn1[String, IoResult](_write_hello)
    var p = PromisedFile("hello.txt", writer^)
    assert_true(p.fulfill_to(src).ok)
    assert_equal(_chmod(src, 0o600), Int32(0))
    assert_true(p.fulfill_to(dst).ok)
    assert_true(p.fulfill_to(src).ok)
    var again = copy_fulfilled(src, _tmp("drag_promise_copy.txt"))
    assert_true(again.ok)
    assert_equal(_stat_mode(dst).value() & 0o7777, UInt32(0o600))
    var empty = _write_file(_tmp("drag_promise_empty.txt"), List[UInt8]())
    assert_true(empty.ok)
    var empty_copy = copy_fulfilled(
        _tmp("drag_promise_empty.txt"), _tmp("drag_promise_empty_copy.txt")
    )
    assert_true(empty_copy.ok)
    assert_equal(
        len(_read_file(_tmp("drag_promise_empty_copy.txt")).value()), 0
    )


def test_directory_promise_deep_copies_to_second_destination() raises:
    var src = _tmp("drag_promise_folder")
    var dest = _tmp("drag_promise_folder_copy")
    var promise = PromisedFile(
        "photos", DynFn1[String, IoResult](_write_folder)
    ).mime(FOLDER_MIME)
    assert_true(promise.fulfill_to(src).ok)
    assert_true(promise.fulfill_to(dest).ok)
    var top = _read_file(dest + "/root.txt")
    var leaf = _read_file(dest + "/nested/leaf.txt")
    assert_true(Bool(top))
    assert_true(Bool(leaf))
    assert_equal(String(unsafe_from_utf8=top.value()), "top")
    assert_equal(String(unsafe_from_utf8=leaf.value()), "deep")


def test_directory_copy_rejects_nested_destination_and_symlinks() raises:
    var src = _tmp("drag_promise_folder_guard")
    var nested = src + "/inside"
    var promise = PromisedFile(
        "photos", DynFn1[String, IoResult](_write_folder)
    ).mime(FOLDER_MIME)
    assert_true(promise.fulfill_to(src).ok)
    var inner = promise.fulfill_to(nested)
    assert_false(inner.ok)
    var alias = _tmp("drag_promise_folder_link")
    _ = _remove_tree(alias)
    assert_equal(_make_symlink(src, alias), Int32(0))
    var copied = copy_fulfilled(alias, _tmp("drag_promise_folder_link_copy"))
    assert_false(copied.ok)

    var target = _tmp("drag_promise_symlink_target.txt")
    var link = _tmp("drag_promise_symlink_dest.txt")
    _ = _remove_tree(link)
    assert_true(_write_hello(target).ok)
    assert_equal(_make_symlink(target, link), Int32(0))
    var file_promise = PromisedFile(
        "safe.txt", DynFn1[String, IoResult](_write_hello)
    )
    assert_false(file_promise.fulfill_to(link).ok)
    assert_true(
        file_promise.fulfill_to(_tmp("drag_promise_safe_after_link.txt")).ok
    )
    assert_equal(String(unsafe_from_utf8=_read_file(target).value()), "hello")


def _write_hello(dest: String) -> IoResult:
    var data = List[UInt8]()
    data.extend("hello".as_bytes())
    return _write_file(dest, data)


def _write_folder(dest: String) -> IoResult:
    var made = _ensure_dir(dest)
    if not made.ok:
        return made^
    var nested = _ensure_dir(dest + "/nested")
    if not nested.ok:
        return nested^
    var top = List[UInt8]()
    top.extend("top".as_bytes())
    var wrote_top = _write_file(dest + "/root.txt", top)
    if not wrote_top.ok:
        return wrote_top^
    var leaf = List[UInt8]()
    leaf.extend("deep".as_bytes())
    return _write_file(dest + "/nested/leaf.txt", leaf)


def _write_partial(dest: String) -> IoResult:
    var data = List[UInt8]()
    data.extend("partial".as_bytes())
    var wrote = _write_file(dest, data)
    if not wrote.ok:
        return wrote^
    return IoResult.failure("Other", "writer failed after creating destination")


def _write_partial_folder(dest: String) -> IoResult:
    var made = _ensure_dir(dest + "/nested")
    if not made.ok:
        return made^
    return IoResult.failure("Other", "writer failed after creating directory")


def _make_symlink(target: String, path: String) -> Int32:
    var a = _cstr(target)
    var b = _cstr(path)
    var rc = external_call["symlink", Int32, Int, Int](
        Int(a.unsafe_ptr()), Int(b.unsafe_ptr())
    )
    _ = a^
    _ = b^
    return rc


def _chmod(path: String, mode: UInt32) -> Int32:
    var p = _cstr(path)
    var rc = external_call["chmod", Int32, Int, Int32](
        Int(p.unsafe_ptr()), Int32(mode)
    )
    _ = p^
    return rc


def _slow_counted_writer(
    dest: String, hits: ArcPointer[Atomic[Int]]
) -> IoResult:
    _ = hits[].fetch_add(1)
    sleep_ns(10_000)
    return _write_hello(dest)


def test_unique_names_via_promises() raises:
    var items = List[PromisedFile]()
    items.append(
        PromisedFile("report.pdf", DynFn1[String, IoResult](_ok_writer))
    )
    items.append(
        PromisedFile("report.pdf", DynFn1[String, IoResult](_ok_writer))
    )
    var names = unique_promise_names(items)
    assert_equal(names[1], "report (2).pdf")


def test_clones_share_writer_and_concurrent_fulfillment_waits() raises:
    var hits = ArcPointer[Atomic[Int]](Atomic[Int](0))

    def write_counted(dest: String) {var hits} -> IoResult:
        return _slow_counted_writer(dest, hits)

    var p = PromisedFile(
        "concurrent.txt", DynFn1[String, IoResult](write_counted)
    )
    var clone = p.copy()
    var dest = _tmp("drag_promise_concurrent.txt")

    def first_job() raises {var p^, var dest} -> Int:
        var result = p.fulfill_to(dest)
        return Int(result.ok)

    def second_job() raises {var clone^, var dest} -> Int:
        var result = clone.fulfill_to(dest)
        return Int(result.ok)

    var first = spawn_job(first_job^)
    var second = spawn_job(second_job^)
    var first_result = first^.join()
    var second_result = second^.join()
    assert_true(first_result.ok)
    assert_true(second_result.ok)
    assert_equal(first_result.value, 1)
    assert_equal(second_result.value, 1)
    assert_equal(hits[].load(), 1)


def _exists_for_test(path: String) -> Bool:
    var p = _cstr(path)
    var raw = unsafe_alloc[UInt8](512)
    var exists = (
        external_call["lstat", Int32, Int, Int](Int(p.unsafe_ptr()), Int(raw))
        == 0
    )
    raw.unsafe_free()
    _ = p^
    return exists


def test_staging_removes_partial_results_and_returns_successes() raises:
    var staging = create_staging_dir()
    assert_true(Bool(staging))
    var dir = staging.take()
    var promises = List[PromisedFile]()
    promises.append(
        PromisedFile("good.txt", DynFn1[String, IoResult](_write_hello))
    )
    promises.append(
        PromisedFile("broken.txt", DynFn1[String, IoResult](_write_partial))
    )
    promises.append(
        PromisedFile(
            "broken-folder", DynFn1[String, IoResult](_write_partial_folder)
        ).mime(FOLDER_MIME)
    )
    var written = stage_promises_in(dir, promises)
    assert_equal(len(written), 1)
    assert_true(_exists_for_test(dir + "/good.txt"))
    assert_false(_exists_for_test(dir + "/broken.txt"))
    assert_false(_exists_for_test(dir + "/broken-folder"))
    assert_true(_remove_tree(dir))


def test_stage_for_uri_list_includes_existing_and_promised_paths() raises:
    var promises = List[PromisedFile]()
    promises.append(
        PromisedFile("queued.txt", DynFn1[String, IoResult](_write_hello))
    )
    var existing = List[String]()
    existing.append("/tmp/rune_transfer_existing.txt")
    var payload = stage_for_uri_list(existing, promises)
    assert_true(Bool(payload))
    var text = String(unsafe_from_utf8=payload.value().get())
    assert_true("file:///tmp/rune_transfer_existing.txt" in text)
    assert_true("rune-drag-promises" in text)
    var no_paths = List[String]()
    var no_promises = List[PromisedFile]()
    assert_false(Bool(stage_for_uri_list(no_paths, no_promises)))


def test_stale_staging_sweep_removes_only_old_directories() raises:
    var root = _tmp("drag_promise_sweep")
    _ = _remove_tree(root)
    assert_true(_ensure_dir(root).ok)
    assert_true(_ensure_dir(root + "/old").ok)
    var now = _now_seconds()
    sweep_stale_staging_dirs_in(root, now, 0)
    assert_false(_exists_for_test(root + "/old"))
    assert_true(_remove_tree(root))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
