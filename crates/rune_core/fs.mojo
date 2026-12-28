# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/fs.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Atomic filesystem writes: a fresh sibling temp file (O_CREAT|O_EXCL, so existing files and
symlinks are never followed or clobbered), fsync or flush, then rename over the destination.
The temp file is removed only if this call created it and a later step failed.

Mojo has no closures, so the writer is the byte list itself. Upstream's `write_atomic_with`
streams from a callback; `write_atomic_with` here takes a `fail_writer` flag that makes the
write step fail, which is how the upstream "writer error" test is expressed.
Single-threaded; the upstream Windows retry loop is not ported (it is only needed on Windows).

libc notes: paths are passed as NUL-terminated byte buffers (`_cstr`), because a concatenated
Mojo String is not guaranteed to be NUL-terminated. `open` is variadic in C, so it is called
with num_fixed_args=2 (otherwise the mode is garbage on arm64). `pwrite`/`pread` are used
instead of write/read, which std.io declares with a different signature.
"""

from std.ffi import external_call
from std.sys import CompilationTarget

comptime _O_WRONLY: Int32 = 1
comptime _O_CREAT: Int32 = 0x200 if CompilationTarget.is_macos() else 0x40
comptime _O_EXCL: Int32 = 0x800 if CompilationTarget.is_macos() else 0x80
comptime _MODE_FILE: Int32 = 0o666
comptime _MODE_DIR: Int32 = 0o755
comptime _MAX_ATTEMPTS = 64


def _cstr(s: String) -> List[UInt8]:
    var b = List[UInt8]()
    for c in s.as_bytes():
        b.append(c)
    b.append(0)
    return b^


def _parent(path: String) -> String:
    var b = path.as_bytes()
    var i = len(b) - 1
    while i >= 0 and b[i] != 47:  # '/'
        i -= 1
    if i <= 0:
        return ""
    return String(path[byte=0:i])


def create_dir_all(dir: String):
    """Creates `dir` and missing ancestors. Existing directories are fine; failures surface later
    when the temp file cannot be opened."""
    if dir == "":
        return
    var b = dir.as_bytes()
    for i in range(1, len(b) + 1):
        if i == len(b) or b[i] == 47:
            var cp = _cstr(String(dir[byte=0:i]))
            _ = external_call["mkdir", Int32, Int, Int32](Int(cp.unsafe_ptr()), _MODE_DIR)
            _ = cp^


def _rename(src: String, dst: String) raises:
    var a = _cstr(src)
    var b = _cstr(dst)
    var rc = external_call["rename", Int32, Int, Int](Int(a.unsafe_ptr()), Int(b.unsafe_ptr()))
    _ = a^
    _ = b^
    if rc != 0:
        raise Error("rename failed: " + dst)


def _unlink(path: String):
    var cp = _cstr(path)
    _ = external_call["unlink", Int32, Int](Int(cp.unsafe_ptr()))
    _ = cp^


def _create_unique_temp(path: String) raises -> Tuple[String, Int32]:
    var pid = Int(external_call["getpid", Int32]())
    for seq in range(_MAX_ATTEMPTS):
        var tmp = path + "." + String(pid) + "." + String(seq) + ".tmp"
        var cp = _cstr(tmp)
        var fd = external_call["open", Int32, Int, Int32, Int32, num_fixed_args=2](
            Int(cp.unsafe_ptr()), _O_WRONLY | _O_CREAT | _O_EXCL, _MODE_FILE
        )
        _ = cp^
        if fd >= 0:
            return (tmp, fd)
    raise Error("could not allocate unique sibling temp file")


def _write_all(fd: Int32, data: List[UInt8]) raises:
    var off = 0
    var n = len(data)
    while off < n:
        var w = external_call["pwrite", Int, Int32, Int, Int, Int](
            fd, Int(data.unsafe_ptr()) + off, n - off, off
        )
        if w <= 0:
            raise Error("write failed")
        off += w


def _write_atomic_impl(path: String, sync: Bool, data: List[UInt8], fail_writer: Bool) raises:
    create_dir_all(_parent(path))
    var made = _create_unique_temp(path)
    var tmp = made[0]
    var fd = made[1]
    var open_fd = True
    try:
        if fail_writer:
            raise Error("boom")
        _write_all(fd, data)
        if sync:
            _ = external_call["fsync", Int32, Int32](fd)
        _ = external_call["close", Int32, Int32](fd)
        open_fd = False
        _rename(tmp, path)
    except e:
        if open_fd:
            _ = external_call["close", Int32, Int32](fd)
        _unlink(tmp)
        raise e^


def write_atomic(path: String, data: List[UInt8]) raises:
    """Atomically writes `data` to `path`, fsyncing before the rename. Creates parent dirs."""
    _write_atomic_impl(path, True, data, False)


def write_atomic_nosync(path: String, data: List[UInt8]) raises:
    """As `write_atomic`, but flushes without fsync (dev snapshots, launch receipts)."""
    _write_atomic_impl(path, False, data, False)


def write_atomic_with(path: String, sync: Bool, data: List[UInt8], fail_writer: Bool) raises:
    """Generic form of the two above; `fail_writer` simulates a failing writer callback."""
    _write_atomic_impl(path, sync, data, fail_writer)


def rename_replace(src: String, dst: String) raises:
    """Renames `src` over `dst`."""
    _rename(src, dst)
