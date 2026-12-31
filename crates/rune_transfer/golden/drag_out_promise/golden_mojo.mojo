from std.ffi import external_call
from std.atomic import Atomic
from std.memory import ArcPointer

from rune_port_rt.dyn_fn import DynFn1
from rune_transfer.drag_out.promise.mod import (
    FOLDER_MIME,
    IoResult,
    PromisedFile,
    _ensure_dir,
    _read_file,
    _remove_tree,
    _write_file,
    stage_for_uri_list,
    stage_promises_in,
    unique_promise_names,
)

comptime ROOT = "/tmp/rune-promise-golden"


def _write_hello(dest: String) -> IoResult:
    var data = List[UInt8]()
    data.extend("hello".as_bytes())
    return _write_file(dest, data)


def _write_folder(dest: String) -> IoResult:
    var made = _ensure_dir(dest)
    if not made.ok:
        return made^
    var made_nested = _ensure_dir(dest + "/nested")
    if not made_nested.ok:
        return made_nested^
    var top = List[UInt8]()
    top.extend("top".as_bytes())
    var wrote_top = _write_file(dest + "/root.txt", top)
    if not wrote_top.ok:
        return wrote_top^
    var deep = List[UInt8]()
    deep.extend("deep".as_bytes())
    return _write_file(dest + "/nested/leaf.txt", deep)


def _remove_root():
    _ = _remove_tree(ROOT)


def _ok(value: Bool) -> String:
    return "true" if value else "false"


def main():
    _remove_root()
    _ = _ensure_dir(ROOT)
    var calls = ArcPointer[Atomic[Int]](Atomic[Int](0))

    def write_counted(dest: String) {var calls} -> IoResult:
        _ = calls[].fetch_add(1)
        return _write_hello(dest)

    var promised = PromisedFile(
        "../../report.pdf", DynFn1[String, IoResult](write_counted)
    )
    promised = promised^.mime("application/pdf").size_hint(5)
    print("name=" + promised.name())
    print("mime=" + promised.mime_type().value())
    print("size=" + String(promised.size().value()))
    var first = promised.fulfill_to(ROOT + "/first.pdf")
    var clone = promised.copy()
    var second = clone.fulfill_to(ROOT + "/second.pdf")
    var content = _read_file(ROOT + "/second.pdf").value().copy()
    print(
        "fulfilled="
        + _ok(first.ok)
        + ","
        + _ok(second.ok)
        + ","
        + String(calls[].load())
        + ","
        + String(unsafe_from_utf8=content)
    )

    var errors = ArcPointer[Atomic[Int]](Atomic[Int](0))

    def on_error(err: IoResult) {var errors} -> None:
        _ = errors[].fetch_add(1)

    var failed = PromisedFile(
        "failed.bin", DynFn1[String, IoResult](_fail_writer)
    ).on_error(DynFn1[IoResult, NoneType](on_error))
    var e1 = failed.fulfill_to(ROOT + "/failed.bin")
    var e2 = failed.fulfill_to(ROOT + "/failed.bin")
    print(
        "failure="
        + _ok(not e1.ok)
        + ","
        + _ok(not e2.ok)
        + ","
        + String(errors[].load())
        + ","
        + e1.message
    )

    var duplicates = List[PromisedFile]()
    duplicates.append(
        PromisedFile("report.pdf", DynFn1[String, IoResult](_noop_writer))
    )
    duplicates.append(
        PromisedFile("report.pdf", DynFn1[String, IoResult](_noop_writer))
    )
    var unique = unique_promise_names(duplicates)
    print("unique=" + unique[0] + "," + unique[1])

    var folder = PromisedFile(
        "photos", DynFn1[String, IoResult](_write_folder)
    ).mime(FOLDER_MIME)
    var folder_first = folder.fulfill_to(ROOT + "/photos")
    var folder_second = folder.fulfill_to(ROOT + "/photos-copy")
    var deep = _read_file(ROOT + "/photos-copy/nested/leaf.txt").value().copy()
    print(
        "folder="
        + folder.mime_type().value()
        + ","
        + _ok(folder_first.ok)
        + ","
        + _ok(folder_second.ok)
        + ","
        + String(unsafe_from_utf8=deep)
    )

    var stage_dir = ROOT + "/stage"
    _ = _ensure_dir(stage_dir)
    var staged_promises = List[PromisedFile]()
    staged_promises.append(
        PromisedFile("staged.txt", DynFn1[String, IoResult](_write_hello))
    )
    var staged = stage_promises_in(stage_dir, staged_promises)
    var stage_exists = Bool(_read_file(stage_dir + "/staged.txt"))
    print("staging=" + String(len(staged)) + "," + _ok(stage_exists))

    var uri_promises = List[PromisedFile]()
    uri_promises.append(
        PromisedFile("uri.txt", DynFn1[String, IoResult](_write_hello))
    )
    var existing = List[String]()
    existing.append("/tmp/rune-promise-existing")
    var uri = stage_for_uri_list(existing, uri_promises).value().get()
    var uri_text = String(unsafe_from_utf8=uri)
    print(
        "uri="
        + _ok("file:///tmp/rune-promise-existing" in uri_text)
        + ","
        + _ok("rune-drag-promises" in uri_text)
    )
    _remove_root()


def _fail_writer(dest: String) -> IoResult:
    return IoResult.failure("Other", "boom")


def _noop_writer(dest: String) -> IoResult:
    return IoResult.success()
