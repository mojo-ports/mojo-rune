# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/promise.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Lazy promised files with sanitized names, one-shot writers, shared clone state, safe file and
directory copies, and URI-list staging.

Clones share a mutex-protected writer/result slot. The writer runs once; concurrent callers wait
for it, then reuse its result or copy the written entry. Staging removes partial results created
by failed writers and never traverses symlinks during cleanup or copy.

Deviations from Rust:
- Mojo callbacks cannot raise through `DynFn1`; panics and `catch_unwind` around writers and error
  callbacks have no equivalent. Callback errors use the local `IoResult` value type.
- Paths are represented as strings and trailing slashes are trimmed. Directory overlap checks use
  canonical POSIX paths; Rust `Path`/`PathBuf` component APIs are not exposed.
- POSIX libc file and directory calls support the macOS and Linux builds in this port. Windows and
  wasm targets are not built here.
- `stage_for_uri_list` returns a shared `Arc[List[UInt8]]`, since Mojo has no slice-backed Arc type.
"""

from std.ffi import external_call, get_errno
from std.atomic import Atomic
from std.memory.alloc import unsafe_alloc
from std.sys import CompilationTarget

from rune_port_rt.dyn_fn import DynFn0, DynFn1
from rune_port_rt.arc import Arc
from rune_thread.sync import Condvar, Mutex
from rune_transfer.drag_out.promise.name import (
    sanitize_promise_name,
    unique_sanitized_names,
)
from rune_transfer.clipboard.uri_list import encode as encode_uri_list

comptime _IS_MACOS = CompilationTarget.is_macos()
comptime _O_RDONLY: Int32 = 0
comptime _O_WRONLY: Int32 = 1
comptime _O_CREAT: Int32 = 0x200 if _IS_MACOS else 0x40
comptime _O_TRUNC: Int32 = 0x400 if _IS_MACOS else 0x200
comptime _O_NOFOLLOW: Int32 = 0x100 if _IS_MACOS else 0x20000
comptime _MODE_FILE: Int32 = 0o666
comptime _MODE_DIR: Int32 = 0o777
comptime _CHUNK = 65536
comptime _S_IFMT: UInt32 = 0o170000
comptime _S_IFREG: UInt32 = 0o100000
comptime _S_IFDIR: UInt32 = 0o040000
comptime _S_IFLNK: UInt32 = 0o120000
comptime _ENOENT: Int32 = 2
comptime _D_NAME_OFFSET = 21 if _IS_MACOS else 19

comptime _READY = 0
comptime _RUNNING = 1
comptime _WRITTEN = 2
comptime _FAILED = 3

comptime FOLDER_MIME = "inode/directory"


struct IoResult(Copyable, Movable):
    """Port of `io::Result<()>`: `ok`, or an error kind name and message."""

    var ok: Bool
    var kind: String
    var message: String

    def __init__(out self, ok: Bool, kind: String, message: String):
        self.ok = ok
        self.kind = kind
        self.message = message

    @staticmethod
    def success() -> IoResult:
        return IoResult(True, "", "")

    @staticmethod
    def failure(kind: String, message: String) -> IoResult:
        return IoResult(False, kind, message)


struct BytesResult(Movable):
    """Result of a lazy byte producer used by `PromisedFile.bytes`."""

    var ok: Bool
    var bytes: List[UInt8]
    var kind: String
    var message: String

    def __init__(out self, var bytes: List[UInt8]):
        self.ok = True
        self.bytes = bytes^
        self.kind = String("")
        self.message = String("")

    def __init__(
        out self,
        ok: Bool,
        var bytes: List[UInt8],
        kind: String,
        message: String,
    ):
        self.ok = ok
        self.bytes = bytes^
        self.kind = kind
        self.message = message

    @staticmethod
    def success(var bytes: List[UInt8]) -> BytesResult:
        return BytesResult(bytes^)

    @staticmethod
    def failure(kind: String, message: String) -> BytesResult:
        return BytesResult(False, List[UInt8](), kind, message)


def valid_mime(mime: String) -> Bool:
    """Same rule as `drag_out/mod.mojo`: non-empty, at most 255 bytes, printable ASCII, no
    leading or trailing space."""
    var bytes = mime.as_bytes()
    if len(bytes) == 0 or len(bytes) > 255:
        return False
    if bytes[0] == 32 or bytes[len(bytes) - 1] == 32:
        return False
    for b in bytes:
        if b < 0x20 or b > 0x7E:
            return False
    return True


def _cstr(path: String) -> String:
    return path + String("\0")


def _trim_trailing_slashes(path: String) -> String:
    var bytes = path.as_bytes()
    var end = len(bytes)
    while end > 1 and bytes[end - 1] == 47:
        end -= 1
    return String(path[byte=0:end])


def _contains_nul(path: String) -> Bool:
    for b in path.as_bytes():
        if b == 0:
            return True
    return False


def _is_symlink(path: String) -> Bool:
    return _kind(path) == 3


def _stat_mode(path: String) -> Optional[UInt32]:
    var p = _cstr(path)
    var raw = unsafe_alloc[UInt8](512)
    var rc = external_call["lstat", Int32, Int, Int](
        Int(p.unsafe_ptr()), Int(raw)
    )
    _ = p^
    if rc != 0:
        raw.unsafe_free()
        return None
    var mode: UInt32
    comptime if _IS_MACOS:
        mode = UInt32(
            Pointer[UInt16, MutUntrackedOrigin](
                unsafe_from_address=Int(raw) + 4
            )[unsafe_offset=0]
        )
    else:
        mode = Pointer[UInt32, MutUntrackedOrigin](
            unsafe_from_address=Int(raw) + 24
        )[unsafe_offset=0]
    raw.unsafe_free()
    return Optional[UInt32](mode)


def _kind(path: String) -> Int:
    """lstat file type: 0 missing/error, 1 regular, 2 directory, 3 symlink, 4 other.
    """
    var kind = _kind_checked(path)
    return 0 if kind < 0 else kind


def _kind_checked(path: String) -> Int:
    """Like `_kind`, but returns -1 for metadata errors other than a missing path."""
    var p = _cstr(path)
    var raw = unsafe_alloc[UInt8](512)
    var rc = external_call["lstat", Int32, Int, Int](
        Int(p.unsafe_ptr()), Int(raw)
    )
    var error = Int32(0)
    if rc != 0:
        error = Int32(get_errno().value)
    _ = p^
    if rc != 0:
        raw.unsafe_free()
        return 0 if error == _ENOENT else -1
    var mode: UInt32
    comptime if _IS_MACOS:
        mode = UInt32(
            Pointer[UInt16, MutUntrackedOrigin](
                unsafe_from_address=Int(raw) + 4
            )[unsafe_offset=0]
        )
    else:
        mode = Pointer[UInt32, MutUntrackedOrigin](
            unsafe_from_address=Int(raw) + 24
        )[unsafe_offset=0]
    raw.unsafe_free()
    var kind = mode & _S_IFMT
    if kind == _S_IFREG:
        return 1
    if kind == _S_IFDIR:
        return 2
    if kind == _S_IFLNK:
        return 3
    return 4


def _exists(path: String) -> Bool:
    return _kind(path) != 0


def _is_dir(path: String) -> Bool:
    return _kind(path) == 2


def _dir_names(path: String) -> Optional[List[String]]:
    """Reads child names without following them; callers lstat each child before copying.
    """
    var p = _cstr(path)
    var dir = external_call["opendir", Int, Int](Int(p.unsafe_ptr()))
    _ = p^
    if dir == 0:
        return None
    var names = List[String]()
    while True:
        var entry = external_call["readdir", Int, Int](dir)
        if entry == 0:
            break
        var name_ptr = Pointer[UInt8, MutUntrackedOrigin](
            unsafe_from_address=entry + _D_NAME_OFFSET
        )
        var name_bytes = List[UInt8]()
        var i = 0
        while name_ptr[unsafe_offset=i] != 0:
            name_bytes.append(name_ptr[unsafe_offset=i])
            i += 1
        var name = String(unsafe_from_utf8=name_bytes)
        if name != "." and name != "..":
            names.append(name)
    _ = external_call["closedir", Int32, Int](dir)
    return names^


def _read_file(path: String) -> Optional[List[UInt8]]:
    var p = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, Int32, num_fixed_args=2](
        Int(p.unsafe_ptr()), _O_RDONLY | _O_NOFOLLOW, Int32(0)
    )
    if fd < 0:
        return None
    var out = List[UInt8]()
    var buf = List[UInt8](length=_CHUNK, fill=UInt8(0))
    while True:
        var n = external_call["read", Int, Int32, Int, Int](
            fd, Int(buf.unsafe_ptr()), _CHUNK
        )
        if n < 0:
            _ = external_call["close", Int32, Int32](fd)
            return None
        if n == 0:
            break
        for i in range(n):
            out.append(buf[i])
    _ = external_call["close", Int32, Int32](fd)
    return out^


def _write_file(path: String, data: List[UInt8]) -> IoResult:
    """Creates or truncates `path` and writes `data`, refusing to follow a symlink.
    """
    var p = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, Int32, num_fixed_args=2](
        Int(p.unsafe_ptr()),
        _O_WRONLY | _O_CREAT | _O_TRUNC | _O_NOFOLLOW,
        _MODE_FILE,
    )
    if fd < 0:
        return IoResult.failure("Other", "cannot open destination for writing")
    var off = 0
    var n = len(data)
    var buf = List[UInt8](length=n, fill=UInt8(0))
    for i in range(n):
        buf[i] = data[i]
    while off < n:
        var w = external_call["pwrite", Int, Int32, Int, Int, Int](
            fd, Int(buf.unsafe_ptr()) + off, n - off, off
        )
        if w <= 0:
            _ = external_call["close", Int32, Int32](fd)
            return IoResult.failure("Other", "write failed")
        off += w
    _ = external_call["close", Int32, Int32](fd)
    return IoResult.success()


def _canonical(path: String) -> Optional[String]:
    var p = _cstr(path)
    var resolved = external_call["realpath", Int, Int, Int](
        Int(p.unsafe_ptr()), 0
    )
    _ = p^
    if resolved == 0:
        return None
    var bytes = List[UInt8]()
    var ptr = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=resolved)
    var i = 0
    while ptr[unsafe_offset=i] != 0:
        bytes.append(ptr[unsafe_offset=i])
        i += 1
    external_call["free", NoneType](resolved)
    return String(unsafe_from_utf8=bytes)


def _parent_path(path: String) -> String:
    var bytes = path.as_bytes()
    var i = len(bytes) - 1
    while i >= 0:
        if bytes[i] == 47:
            if i == 0:
                return "/"
            return String(path[byte=0:i])
        i -= 1
    return ""


def _absolute_path(path: String) -> Optional[String]:
    if path.startswith("/"):
        return path.copy()
    var buf = unsafe_alloc[UInt8](4096)
    var cwd = external_call["getcwd", Int, Int, Int](Int(buf), 4096)
    if cwd == 0:
        buf.unsafe_free()
        return None
    var bytes = List[UInt8]()
    var i = 0
    while buf[unsafe_offset=i] != 0:
        bytes.append(buf[unsafe_offset=i])
        i += 1
    buf.unsafe_free()
    var base = String(unsafe_from_utf8=bytes)
    return Optional[String](base + "/" + path)


def _leaf(path: String) -> String:
    var bytes = path.as_bytes()
    var i = len(bytes) - 1
    while i >= 0:
        if bytes[i] == 47:
            return String(path[byte = i + 1 :])
        i -= 1
    return path.copy()


def _resolve_missing_tail(path: String) -> Optional[String]:
    var missing = List[String]()
    var absolute = _absolute_path(path)
    if not absolute:
        return None
    var probe = absolute.take()
    while not _exists(probe):
        if probe == "" or probe == "/":
            return None
        missing.append(_leaf(probe))
        probe = _parent_path(probe)
    var result = _canonical(probe)
    if not result:
        return None
    var resolved = result.take()
    for i in range(len(missing) - 1, -1, -1):
        if resolved.endswith("/"):
            resolved += missing[i]
        else:
            resolved += "/" + missing[i]
    return resolved^


def _is_within(path: String, root: String) -> Bool:
    if path == root:
        return True
    if root == "/":
        return path.startswith("/")
    return path.startswith(root + "/")


def _ensure_dir(path: String) -> IoResult:
    if _is_symlink(path):
        return IoResult.failure(
            "InvalidInput", "refusing to copy promised directory into symlink"
        )
    if _is_dir(path):
        return IoResult.success()
    if _exists(path):
        return IoResult.failure(
            "InvalidInput",
            "refusing to copy promised directory into non-directory",
        )
    var p = _cstr(path)
    var rc = external_call["mkdir", Int32, Int, Int32](
        Int(p.unsafe_ptr()), _MODE_DIR
    )
    _ = p^
    if rc == 0 or _is_dir(path):
        return IoResult.success()
    return IoResult.failure("Other", "cannot create promised directory")


def _copy_file_no_symlinks(src: String, dest: String) -> IoResult:
    if _kind(src) != 1:
        return IoResult.failure(
            "InvalidInput",
            "refusing to copy non-regular or symlinked promised source",
        )
    if src == dest:
        return IoResult.success()
    var dst_kind = _kind(dest)
    if dst_kind == 3 or (dst_kind != 0 and dst_kind != 1):
        return IoResult.failure(
            "InvalidInput",
            "refusing to overwrite symlink or non-regular destination",
        )
    var source_mode = _stat_mode(src)
    if not source_mode:
        return IoResult.failure("Other", "cannot read promised source metadata")
    var source_path = _cstr(src)
    var source_fd = external_call[
        "open", Int32, Int, Int32, Int32, num_fixed_args=2
    ](Int(source_path.unsafe_ptr()), _O_RDONLY | _O_NOFOLLOW, Int32(0))
    _ = source_path^
    if source_fd < 0:
        return IoResult.failure("Other", "cannot open promised source")
    var dest_path = _cstr(dest)
    var dest_fd = external_call[
        "open", Int32, Int, Int32, Int32, num_fixed_args=2
    ](
        Int(dest_path.unsafe_ptr()),
        _O_WRONLY | _O_CREAT | _O_TRUNC | _O_NOFOLLOW,
        _MODE_FILE,
    )
    _ = dest_path^
    if dest_fd < 0:
        _ = external_call["close", Int32, Int32](source_fd)
        return IoResult.failure("Other", "cannot open destination for writing")
    var chmod_result = external_call["fchmod", Int32, Int32, Int32](
        dest_fd, Int32(source_mode.value() & 0o7777)
    )
    if chmod_result != 0:
        _ = external_call["close", Int32, Int32](source_fd)
        _ = external_call["close", Int32, Int32](dest_fd)
        return IoResult.failure(
            "Other", "cannot preserve promised file permissions"
        )
    var buf = List[UInt8](length=_CHUNK, fill=UInt8(0))
    var file_offset = 0
    while True:
        var n = external_call["read", Int, Int32, Int, Int](
            source_fd, Int(buf.unsafe_ptr()), _CHUNK
        )
        if n < 0:
            _ = external_call["close", Int32, Int32](source_fd)
            _ = external_call["close", Int32, Int32](dest_fd)
            return IoResult.failure("Other", "cannot read promised source")
        if n == 0:
            break
        var written = 0
        while written < n:
            var count = external_call["pwrite", Int, Int32, Int, Int, Int](
                dest_fd,
                Int(buf.unsafe_ptr()) + written,
                n - written,
                file_offset + written,
            )
            if count <= 0:
                _ = external_call["close", Int32, Int32](source_fd)
                _ = external_call["close", Int32, Int32](dest_fd)
                return IoResult.failure("Other", "write failed")
            written += count
        file_offset += n
    _ = external_call["close", Int32, Int32](source_fd)
    _ = external_call["close", Int32, Int32](dest_fd)
    return IoResult.success()


def _copy_dir_inner(src: String, dest: String) -> IoResult:
    var made = _ensure_dir(dest)
    if not made.ok:
        return made^
    var names = _dir_names(src)
    if not names:
        return IoResult.failure("Other", "cannot read promised directory")
    for name in names.value():
        var child_src = src + "/" + name
        var to = dest + "/" + name
        var kind = _kind(child_src)
        if kind == 2:
            var nested = _copy_dir_inner(child_src, to)
            if not nested.ok:
                return nested^
        elif kind == 1:
            var copied = _copy_file_no_symlinks(child_src, to)
            if not copied.ok:
                return copied^
        else:
            return IoResult.failure(
                "InvalidInput",
                (
                    "refusing to copy symlink or non-regular entry inside"
                    " promised directory"
                ),
            )
    return IoResult.success()


def _copy_dir_no_symlinks(src: String, dest: String) -> IoResult:
    var dest_kind = _kind(dest)
    if dest_kind == 3:
        return IoResult.failure(
            "InvalidInput", "refusing to copy promised directory into symlink"
        )
    if dest_kind != 0 and dest_kind != 2:
        return IoResult.failure(
            "InvalidInput",
            "refusing to copy promised directory into non-directory",
        )
    var canon_src = _canonical(src)
    var canon_dest = _resolve_missing_tail(dest)
    if not canon_src or not canon_dest:
        return IoResult.failure(
            "Other", "cannot resolve promised directory path"
        )
    if _is_within(canon_dest.value(), canon_src.value()):
        return IoResult.failure(
            "InvalidInput", "destination is inside source directory"
        )
    return _copy_dir_inner(src, dest)


def copy_fulfilled(src: String, dest: String) -> IoResult:
    """Copies an already-fulfilled regular file or directory while rejecting symlinks.
    """
    var source = _trim_trailing_slashes(src)
    var destination = _trim_trailing_slashes(dest)
    if _contains_nul(source) or _contains_nul(destination):
        return IoResult.failure("InvalidInput", "path contains NUL")
    var kind = _kind(source)
    if kind == 2:
        return _copy_dir_no_symlinks(source, destination)
    if kind == 1:
        return _copy_file_no_symlinks(source, destination)
    if kind == 0:
        return IoResult.failure("NotFound", "promised source does not exist")
    return IoResult.failure(
        "InvalidInput",
        "refusing to copy non-regular or symlinked promised source",
    )


struct _PromiseShared(Movable):
    """Heap state shared by PromisedFile clones. Every field except refs is under lock.
    """

    var refs: Atomic[Int]
    var lock: Mutex
    var ready: Condvar
    var state: Int
    var write: Optional[DynFn1[String, IoResult]]
    var on_error: Optional[DynFn1[IoResult, NoneType]]
    var written: String
    var fail: IoResult

    def __init__(out self, var write: DynFn1[String, IoResult]):
        self.refs = Atomic[Int](1)
        self.lock = Mutex()
        self.ready = Condvar()
        self.state = _READY
        self.write = Optional(write^)
        self.on_error = None
        self.written = String("")
        self.fail = IoResult.success()

    def __init__(out self, *, deinit move: Self):
        self.refs = Atomic[Int](move.refs.load())
        self.lock = move.lock^
        self.ready = move.ready^
        self.state = move.state
        self.write = move.write^
        self.on_error = move.on_error^
        self.written = move.written^
        self.fail = move.fail^


struct PromisedFile(Copyable, Equatable, Movable):
    """A file promised by a `DragItem`, written by a once-only writer after a drop.

    The writer receives the destination path and returns an `IoResult`. Its error callback runs
    at most once, only on failure. `fulfill_to` caches the outcome, so a second call never
    invokes the writer again.
    """

    var _name: String
    var _mime: Optional[String]
    var _size_hint: Optional[UInt64]
    var _inner: Pointer[_PromiseShared, MutUntrackedOrigin]

    def __init__(out self, name: String, var write: DynFn1[String, IoResult]):
        self._name = sanitize_promise_name(name)
        self._mime = None
        self._size_hint = None
        self._inner = unsafe_alloc[_PromiseShared](1)
        self._inner.unsafe_write(_PromiseShared(write^))

    @staticmethod
    def new(name: String, var write: DynFn1[String, IoResult]) -> PromisedFile:
        """Creates a promise whose one-shot writer receives its destination path.
        """
        return PromisedFile(name, write^)

    @staticmethod
    def bytes(name: String, var produce: DynFn0[BytesResult]) -> PromisedFile:
        """Creates a promise whose one-shot producer returns bytes or an error.
        """

        def write(dest: String) {var produce^} -> IoResult:
            var result = produce()
            if not result.ok:
                return IoResult.failure(
                    result.kind.copy(), result.message.copy()
                )
            return _write_file(dest, result.bytes)

        var writer = DynFn1[String, IoResult](write^)
        return PromisedFile(name, writer^)

    def __init__(out self, *, copy: Self):
        self._name = copy._name.copy()
        self._mime = copy._mime.copy()
        self._size_hint = copy._size_hint
        self._inner = copy._inner
        _ = self._inner[].refs.fetch_add(1)

    def __init__(out self, *, deinit move: Self):
        self._name = move._name^
        self._mime = move._mime^
        self._size_hint = move._size_hint
        self._inner = move._inner

    def __eq__(self, other: Self) -> Bool:
        if self._name != other._name:
            return False
        if Bool(self._mime) != Bool(other._mime):
            return False
        if self._mime and self._mime.value() != other._mime.value():
            return False
        if Bool(self._size_hint) != Bool(other._size_hint):
            return False
        if (
            self._size_hint
            and self._size_hint.value() != other._size_hint.value()
        ):
            return False
        return Int(self._inner) == Int(other._inner)

    def __deinit__(deinit self):
        if self._inner[].refs.fetch_sub(1) == 1:
            self._inner.unsafe_deinit_pointee()
            self._inner.unsafe_free()

    def mime(var self, mime: String) -> PromisedFile:
        """Sets the MIME hint if it is valid; an invalid hint is ignored."""
        if valid_mime(mime):
            self._mime = mime
        return self^

    def size_hint(var self, bytes: UInt64) -> PromisedFile:
        self._size_hint = bytes
        return self^

    def on_error(var self, var f: DynFn1[IoResult, NoneType]) -> PromisedFile:
        """Sets the shared error callback while the promise is still Ready."""
        self._inner[].lock.lock()
        if self._inner[].state == _READY:
            self._inner[].on_error = Optional(f^)
        else:
            self._inner[].lock.unlock()
            return self^
        self._inner[].lock.unlock()
        return self^

    def name(self) -> String:
        return self._name

    def mime_type(self) -> Optional[String]:
        return self._mime

    def size(self) -> Optional[UInt64]:
        return self._size_hint

    def fulfill_to(self, dest: String) -> IoResult:
        """Fulfills the promise into `dest` at most once. A repeat call with the same path
        returns the cached outcome; a call with another path copies the first result.
        """
        var clean_dest = _trim_trailing_slashes(dest)
        if _contains_nul(clean_dest):
            return IoResult.failure("InvalidInput", "path contains NUL")
        var destination_kind = _kind_checked(clean_dest)
        if destination_kind == 3:
            return IoResult.failure("InvalidInput", "destination is a symlink")
        if destination_kind == -1:
            return IoResult.failure("Other", "cannot inspect destination metadata")
        self._inner[].lock.lock()
        while self._inner[].state == _RUNNING:
            self._inner[].ready.wait(self._inner[].lock)
        if self._inner[].state == _WRITTEN:
            var prev = self._inner[].written.copy()
            self._inner[].lock.unlock()
            if prev == clean_dest:
                return IoResult.success()
            return copy_fulfilled(prev, clean_dest)
        if self._inner[].state == _FAILED:
            var fail = self._inner[].fail.copy()
            self._inner[].lock.unlock()
            return fail^
        # Reserve the one-shot writer while locked; invoke it after unlocking.
        self._inner[].state = _RUNNING
        var write = self._inner[].write.take()
        var on_error = Optional[DynFn1[IoResult, NoneType]](None)
        if self._inner[].on_error:
            on_error = Optional[DynFn1[IoResult, NoneType]](
                self._inner[].on_error.take()
            )
        self._inner[].lock.unlock()
        var result = write(clean_dest)
        if not result.ok:
            if on_error:
                var cb = on_error.take()
                cb(result.copy())
        self._inner[].lock.lock()
        if result.ok:
            self._inner[].state = _WRITTEN
            self._inner[].written = clean_dest
        else:
            self._inner[].state = _FAILED
            self._inner[].fail = result.copy()
        self._inner[].ready.notify_all()
        self._inner[].lock.unlock()
        return result^


def unique_promise_names(ref promises: List[PromisedFile]) -> List[String]:
    """Collision-free leaf names matching `promises` order."""
    var names = List[String]()
    for i in range(len(promises)):
        names.append(promises[i].name())
    return unique_sanitized_names(names)


def _remove_tree(path: String) -> Bool:
    """Best-effort removal that never traverses symlinks."""
    var kind = _kind(path)
    if kind == 0:
        return True
    if kind == 2:
        var names = _dir_names(path)
        if not names:
            return False
        for name in names.value():
            if not _remove_tree(path + "/" + name):
                return False
        var p = _cstr(path)
        var rc = external_call["rmdir", Int32, Int](Int(p.unsafe_ptr()))
        _ = p^
        return rc == 0
    var p = _cstr(path)
    var rc = external_call["unlink", Int32, Int](Int(p.unsafe_ptr()))
    _ = p^
    return rc == 0


def _now_seconds() -> Int64:
    return external_call["time", Int64, Int](0)


def _modified_seconds(path: String) -> Optional[Int64]:
    var p = _cstr(path)
    var raw = unsafe_alloc[UInt8](512)
    var rc = external_call["stat", Int32, Int, Int](
        Int(p.unsafe_ptr()), Int(raw)
    )
    _ = p^
    if rc != 0:
        raw.unsafe_free()
        return None
    var stamp: Int64
    comptime if _IS_MACOS:
        stamp = Pointer[Int64, MutUntrackedOrigin](
            unsafe_from_address=Int(raw) + 48
        )[unsafe_offset=0]
    else:
        stamp = Pointer[Int64, MutUntrackedOrigin](
            unsafe_from_address=Int(raw) + 88
        )[unsafe_offset=0]
    raw.unsafe_free()
    return Optional[Int64](stamp)


def sweep_stale_staging_dirs_in(
    root: String, now_seconds: Int64, max_age_seconds: Int64
):
    """Removes only child directories whose modification time is at least the given age.
    """
    var names = _dir_names(root)
    if not names:
        return
    for name in names.value():
        var child = root + "/" + name
        if _kind(child) != 2:
            continue
        var modified = _modified_seconds(child)
        if (
            modified
            and now_seconds >= modified.value()
            and now_seconds - modified.value() >= max_age_seconds
        ):
            _ = _remove_tree(child)


def create_staging_dir() -> Optional[String]:
    """Creates a private, unique staging directory below the platform temporary directory.
    """
    var temp = String("/tmp")
    var env_name = _cstr("TMPDIR")
    var tmp_ptr = external_call["getenv", Int, Int](Int(env_name.unsafe_ptr()))
    _ = env_name^
    if tmp_ptr != 0:
        var p = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=tmp_ptr)
        var bytes = List[UInt8]()
        var i = 0
        while p[unsafe_offset=i] != 0:
            bytes.append(p[unsafe_offset=i])
            i += 1
        if len(bytes) > 0:
            temp = String(unsafe_from_utf8=bytes)
    var root = temp + "/rune-drag-promises"
    var root_result = _ensure_dir(root)
    if not root_result.ok:
        return None
    sweep_stale_staging_dirs_in(root, _now_seconds(), 24 * 60 * 60)
    var template = List[UInt8]()
    template.extend((root + "/drop-XXXXXX").as_bytes())
    template.append(0)
    var made = external_call["mkdtemp", Int, Int](Int(template.unsafe_ptr()))
    if made == 0:
        _ = template^
        return None
    var bytes = List[UInt8]()
    var i = 0
    while template[i] != 0:
        bytes.append(template[i])
        i += 1
    _ = template^
    return Optional[String](String(unsafe_from_utf8=bytes))


def stage_promises_in(
    dir: String, ref promises: List[PromisedFile]
) -> List[String]:
    """Writes promises to unique sanitized names, removing newly-created partial results on error.
    """
    var names = unique_promise_names(promises)
    var written = List[String]()
    for i in range(len(promises)):
        var dest = dir + "/" + names[i]
        var kind_before = _kind_checked(dest)
        if kind_before == 3 or kind_before == -1:
            continue
        var result = promises[i].fulfill_to(dest)
        if result.ok:
            written.append(dest)
        elif kind_before == 0:
            _ = _remove_tree(dest)
    return written^


def stage_for_uri_list(
    existing: List[String], ref promises: List[PromisedFile]
) -> Optional[Arc[List[UInt8]]]:
    """Stages promised paths and encodes them with existing paths as RFC 2483 text/uri-list.
    """
    var paths = existing.copy()
    if len(promises) > 0:
        var staging = create_staging_dir()
        if staging:
            var dir = staging.take()
            var staged = stage_promises_in(dir, promises)
            if len(staged) == 0:
                _ = _remove_tree(dir)
            else:
                for path in staged:
                    paths.append(path.copy())
    if len(paths) == 0:
        return None
    var raw_paths = List[List[UInt8]]()
    for path in paths:
        var raw = List[UInt8]()
        raw.extend(path.as_bytes())
        raw_paths.append(raw^)
    var encoded = encode_uri_list(raw_paths)
    if len(encoded) == 0:
        return None
    return Optional[Arc[List[UInt8]]](Arc[List[UInt8]](encoded^))
