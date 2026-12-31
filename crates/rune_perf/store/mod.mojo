# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf/src/store.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded on-disk record files: the rotating `perf.log` and atomic JSON files.

Not ported here (reason: threads, process memory, lock waits): the writer thread `run`, the
`flock` acquire loop with park/cancel, `IdleTidy` timers, the `Writer` that batches frames and
incidents, and `write_snapshot`, which needs the process memory reader (`procwatch::usage`) and
the recorder's health counters. Without those, the writer tests in store/tests.rs are not
portable.
"""
from std.ffi import external_call
from std.sys import CompilationTarget
from rune_core.fs import rename_replace, write_atomic
from rune_json.value import Value
from rune_json.writer import to_string

comptime LOG_BYTES: Int = 4 << 20
comptime INCIDENT_BYTES: Int = 256 << 10

comptime _O_WRONLY: Int32 = 1
comptime _O_CREAT: Int32 = 0x200 if CompilationTarget.is_macos() else 0x40
comptime _MODE_FILE: Int32 = 0o666
comptime _SEEK_END: Int32 = 2


def _cstr(s: String) -> List[UInt8]:
    var b = List[UInt8]()
    for c in s.as_bytes():
        b.append(c)
    b.append(0)
    return b^


def _bytes(s: String) -> List[UInt8]:
    var b = List[UInt8]()
    for c in s.as_bytes():
        b.append(c)
    return b^


def _open_write(path: String) -> Int32:
    """Opens for writing without truncating; writes go to explicit offsets, never to a
    kernel-chosen append position."""
    var cp = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, Int32, num_fixed_args=2](
        Int(cp.unsafe_ptr()), _O_WRONLY | _O_CREAT, _MODE_FILE
    )
    _ = cp^
    return fd


def _end_offset(fd: Int32) -> Int:
    return Int(external_call["lseek", Int, Int32, Int, Int32](fd, 0, _SEEK_END))


def _write_at(fd: Int32, data: List[UInt8], at: Int) raises:
    var off = 0
    var n = len(data)
    while off < n:
        var w = external_call["pwrite", Int, Int32, Int, Int, Int](
            fd, Int(data.unsafe_ptr()) + off, n - off, at + off
        )
        if w <= 0:
            raise Error("write failed")
        off += w


struct Log(Movable):
    """`perf.log` kept open for appending. Rotates to `perf.log.1` when a line would pass `limit`.

    A line longer than `limit` is refused. A partial write closes the file, so the next line
    reopens it and reads the real size.
    """

    var dir: String
    var fd: Int32
    var size: Int
    var limit: Int

    def __init__(out self, var dir: String, limit: Int):
        self.dir = dir^
        self.fd = -1
        self.size = 0
        self.limit = limit

    def __deinit__(deinit self):
        if self.fd >= 0:
            _ = external_call["close", Int32, Int32](self.fd)

    def close(mut self):
        if self.fd >= 0:
            _ = external_call["close", Int32, Int32](self.fd)
            self.fd = -1

    def append(mut self, value: Value) raises:
        var bytes = _bytes(to_string(value) + "\n")
        var n = len(bytes)
        if n > self.limit:
            raise Error("performance record exceeds log limit")
        if self.fd < 0:
            self.fd = _open_write(self.dir + "/perf.log")
            if self.fd < 0:
                raise Error("cannot open perf.log")
            self.size = _end_offset(self.fd)
        if self.size + n > self.limit:
            self.close()
            rename_replace(self.dir + "/perf.log", self.dir + "/perf.log.1")
            self.fd = _open_write(self.dir + "/perf.log")
            if self.fd < 0:
                raise Error("cannot reopen perf.log")
            self.size = 0
        try:
            _write_at(self.fd, bytes, self.size)
        except e:
            self.close()
            raise e^
        self.size += n


def atomic_json(dir: String, name: String, value: Value, limit: Int) raises:
    """Writes `value` as compact JSON to `dir/name` atomically. A record over `limit` bytes is
    refused before anything is written, so no partial file is left behind."""
    var bytes = _bytes(to_string(value))
    if len(bytes) > limit:
        raise Error("performance record exceeds byte cap")
    write_atomic(dir + "/" + name, bytes)


def is_memory_line(line: Value) -> Bool:
    var kind = line.get("kind")
    if not kind:
        return False
    var s = kind.value().as_str()
    return s and s.value() == "memory"
