# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fs-watch/src/win32.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Windows overlapped ReadDirectoryChangesW watcher: one worker thread per root.

Status: the notification parser (parse_notify_buffer, push_win32_event, case-insensitive wide
compare) is pure code and is tested on any host (tests/test_win32_parse.mojo). The Windows calls
(CreateFileW, CreateEventW, ReadDirectoryChangesW, WaitForMultipleObjects, CancelIoEx,
GetOverlappedResult, CreateThread) are compile-checked on macOS only; they have not been run on
Windows.

Deviations from Rust: events are queued (take_events) instead of a callback; the handle and
buffer teardown order (CancelIoEx, then GetOverlappedResult(TRUE), then free) is kept.
"""

from std.ffi import external_call
from std.sys import CompilationTarget
from rune_objc.runtime.mod import fn_addr, free, malloc
from std.os import stat as _stat
from rune_fs_watch.fsw_event import EventKind, RecursiveMode, WatchError, WatchEvent, normalize_path

comptime BUF_BYTES = 16 * 1024 * 4
comptime FILE_NOTIFY_CHANGE_FILE_NAME = 1
comptime FILE_NOTIFY_CHANGE_DIR_NAME = 2
comptime FILE_NOTIFY_CHANGE_ATTRIBUTES = 4
comptime FILE_NOTIFY_CHANGE_SIZE = 8
comptime FILE_NOTIFY_CHANGE_LAST_WRITE = 16
comptime FILE_NOTIFY_CHANGE_CREATION = 64
comptime NOTIFY_FILTER = (
    FILE_NOTIFY_CHANGE_FILE_NAME | FILE_NOTIFY_CHANGE_DIR_NAME | FILE_NOTIFY_CHANGE_ATTRIBUTES
    | FILE_NOTIFY_CHANGE_SIZE | FILE_NOTIFY_CHANGE_LAST_WRITE | FILE_NOTIFY_CHANGE_CREATION
)
comptime FILE_ACTION_ADDED = 1
comptime FILE_ACTION_REMOVED = 2
comptime FILE_ACTION_MODIFIED = 3
comptime FILE_ACTION_RENAMED_OLD_NAME = 4
comptime FILE_ACTION_RENAMED_NEW_NAME = 5
comptime ERROR_NOTIFY_ENUM_DIR = 1022
comptime ERROR_OPERATION_ABORTED = 995
comptime ERROR_IO_PENDING = 997
comptime ERROR_ACCESS_DENIED = 5
comptime FILE_NOTIFY_HEADER_BYTES = 12
comptime WAIT_OBJECT_0 = 0
comptime INFINITE = 0xFFFFFFFF
comptime _F_THREAD = def(Int) thin abi("C") -> UInt32
comptime _IS_WINDOWS = not (CompilationTarget.is_linux() or CompilationTarget.is_macos())


def ascii_lower_u16(unit: Int) -> Int:
    if unit >= 65 and unit <= 90:
        return unit + 32
    return unit


def eq_wide_ascii_nocase(a: List[Int], b: List[Int]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if ascii_lower_u16(a[i]) != ascii_lower_u16(b[i]):
            return False
    return True


def _u32le(data: List[UInt8], pos: Int) -> Int:
    return Int(data[pos]) | (Int(data[pos + 1]) << 8) | (Int(data[pos + 2]) << 16) | (Int(data[pos + 3]) << 24)


def _join_wide(base: String, units: List[Int]) -> String:
    """base + "\\" + UTF-16 name (ASCII-range names; other code units are kept as code points)."""
    var out = base
    if not out.endswith("\\"):
        out += "\\"
    for u in units:
        out += String(chr(u))
    return out


def push_win32_event(
    full_path: String, action: Int, mut pending: Optional[String], mut events: List[WatchEvent]
):
    """Push_win32_event: a RENAMED_OLD_NAME waits for its NEW_NAME; any other action first flushes
    a waiting old name as a Rename."""
    if action == FILE_ACTION_RENAMED_OLD_NAME:
        if pending:
            events.append(WatchEvent(EventKind.Rename, [pending.value()]))
        pending = full_path
    elif action == FILE_ACTION_RENAMED_NEW_NAME:
        if pending:
            var prev = pending.value()
            events.append(WatchEvent(EventKind.Rename, [prev, full_path]))
            pending = None
        else:
            events.append(WatchEvent(EventKind.Rename, [full_path]))
    else:
        if pending:
            events.append(WatchEvent(EventKind.Rename, [pending.value()]))
            pending = None
        var kind = EventKind.Other
        if action == FILE_ACTION_ADDED:
            kind = EventKind.Create
        elif action == FILE_ACTION_REMOVED:
            kind = EventKind.Remove
        elif action == FILE_ACTION_MODIFIED:
            kind = EventKind.Modify
        events.append(WatchEvent(kind, [full_path]))


def parse_notify_buffer(
    base_dir: String, has_filter: Bool, filter: List[Int], data: List[UInt8], mut events: List[WatchEvent]
):
    """Parse_notify_buffer: walks FILE_NOTIFY_INFORMATION records (next offset, action, byte length,
    UTF-16 name). A record rejected by the filter (or with an empty name) flushes a waiting rename."""
    var offset = 0
    var pending = Optional[String]()
    var malformed = False
    var n = len(data)
    while True:
        var name_start = offset + FILE_NOTIFY_HEADER_BYTES
        if name_start > n:
            malformed = True
            break
        var next_offset = _u32le(data, offset)
        var action = _u32le(data, offset + 4)
        var name_len = _u32le(data, offset + 8)
        var name_end = name_start + name_len
        if name_len % 2 != 0 or name_end > n:
            malformed = True
            break
        var record_len = FILE_NOTIFY_HEADER_BYTES + name_len
        var next = -1
        if next_offset != 0:
            var step = next_offset
            var candidate = offset + step
            if step < record_len or step % 4 != 0 or candidate > n:
                malformed = True
                break
            next = candidate
        var units = List[Int]()
        var p = name_start
        while p + 1 < name_end:
            units.append(Int(data[p]) | (Int(data[p + 1]) << 8))
            p += 2
        var accepted = len(units) > 0 and ((not has_filter) or eq_wide_ascii_nocase(units, filter))
        if accepted:
            push_win32_event(_join_wide(base_dir, units), action, pending, events)
        elif pending:
            events.append(WatchEvent(EventKind.Rename, [pending.value()]))
            pending = None
        if next < 0:
            break
        offset = next
    if pending:
        events.append(WatchEvent(EventKind.Rename, [pending.value()]))
    if malformed:
        events.append(WatchEvent.make_rescan())


struct Win32Job(Copyable, Movable):
    """Everything one worker needs; lives in a List slot whose buffer never moves."""

    var dir: Int
    var stop_event: Int
    var io_event: Int
    var overlapped: Int
    var buf: Int
    var base_dir: String
    var watched_root: String
    var subtree: Bool
    var has_filter: Bool
    var filter: List[Int]
    var shared: Int
    var thread: Int

    def __init__(out self):
        self.dir = 0
        self.stop_event = 0
        self.io_event = 0
        self.overlapped = 0
        self.buf = 0
        self.base_dir = String()
        self.watched_root = String()
        self.subtree = False
        self.has_filter = False
        self.filter = List[Int]()
        self.shared = 0
        self.thread = 0


struct Win32Shared(Movable):
    var mutex: Int
    var events: List[WatchEvent]
    var errors: List[String]

    def __init__(out self) raises:
        self.mutex = malloc(128)
        self.events = List[WatchEvent]()
        self.errors = List[String]()
        _mx_init(self.mutex)


def _k32_wait(handles: Int) -> Int:
    return Int(external_call["WaitForMultipleObjects", UInt32](UInt32(2), handles, Int32(0), UInt32(INFINITE)))


def _finish_read(job: Win32Job) -> Int:
    """GetOverlappedResult(..., TRUE): returns bytes transferred, or -code on failure."""
    var bytes_slot = malloc(8)
    var ok = external_call["GetOverlappedResult", Int32](Int(job.dir), job.overlapped, bytes_slot, Int32(1))
    var bytes = Int(Pointer[UInt32, MutAnyOrigin](unsafe_from_address=bytes_slot)[])
    free(bytes_slot)
    if ok != 0:
        return bytes
    return -Int(external_call["GetLastError", UInt32]())


def _arm(job: Win32Job) -> Int:
    """ReadDirectoryChangesW into job.buf. Returns 0 when pending, else a Win32 error code."""
    _ = external_call["ResetEvent", Int32](job.io_event)
    # OVERLAPPED (x64): Internal 8, InternalHigh 8, Offset 4, OffsetHigh 4, hEvent 8 at offset 24.
    var ov = job.overlapped
    _ = external_call["memset", Int](ov, 0, 32)
    Pointer[Int, MutAnyOrigin](unsafe_from_address=ov + 24)[] = job.io_event
    var ok = external_call["ReadDirectoryChangesW", Int32](
        job.dir, job.buf, UInt32(BUF_BYTES), Int32(1 if job.subtree else 0),
        UInt32(NOTIFY_FILTER), 0, ov, 0,
    )
    if ok != 0:
        return 0
    var code = Int(external_call["GetLastError", UInt32]())
    if code == ERROR_IO_PENDING:
        return 0
    return code


def _win32_worker(arg: Int) abi("C") -> UInt32:
    var job = Pointer[Win32Job, MutAnyOrigin](unsafe_from_address=arg)
    var handles = malloc(16)
    Pointer[Int, MutAnyOrigin](unsafe_from_address=handles)[] = job[].stop_event
    Pointer[Int, MutAnyOrigin](unsafe_from_address=handles + 8)[] = job[].io_event
    var shared = Pointer[Win32Shared, MutAnyOrigin](unsafe_from_address=job[].shared)
    while True:
        var code = _arm(job[])
        if code != 0:
            _lock(shared[].mutex)
            shared[].errors.append("ReadDirectoryChangesW failed (" + String(code) + ")")
            _unlock(shared[].mutex)
            break
        var wait = _k32_wait(handles)
        if wait == WAIT_OBJECT_0:
            _ = external_call["CancelIoEx", Int32](job[].dir, job[].overlapped)
            _ = _finish_read(job[])
            break
        var got = _finish_read(job[])
        if got == 0 or got == -ERROR_NOTIFY_ENUM_DIR:
            _lock(shared[].mutex)
            shared[].events.append(WatchEvent.make_rescan())
            _unlock(shared[].mutex)
            continue
        if got < 0:
            var err = -got
            if err == ERROR_OPERATION_ABORTED:
                break
            _lock(shared[].mutex)
            shared[].errors.append("ReadDirectoryChangesW result (" + String(err) + ")")
            _unlock(shared[].mutex)
            break
        var data = List[UInt8](capacity=got)
        for i in range(got):
            data.append(Pointer[UInt8, MutAnyOrigin](unsafe_from_address=job[].buf + i)[])
        var batch = List[WatchEvent]()
        parse_notify_buffer(job[].base_dir, job[].has_filter, job[].filter, data, batch)
        _lock(shared[].mutex)
        for ev in batch:
            shared[].events.append(ev.copy())
        _unlock(shared[].mutex)
    free(handles)
    return 0


def _mx_init(m: Int):
    comptime if _IS_WINDOWS:
        _ = external_call["InitializeCriticalSection", Int32](m)
    else:
        _ = external_call["pthread_mutex_init", Int32](m, 0)


def _lock(m: Int):
    comptime if _IS_WINDOWS:
        _ = external_call["EnterCriticalSection", Int32](m)
    else:
        _ = external_call["pthread_mutex_lock", Int32](m)


def _unlock(m: Int):
    comptime if _IS_WINDOWS:
        _ = external_call["LeaveCriticalSection", Int32](m)
    else:
        _ = external_call["pthread_mutex_unlock", Int32](m)


def _mx_destroy(m: Int):
    comptime if _IS_WINDOWS:
        _ = external_call["DeleteCriticalSection", Int32](m)
    else:
        _ = external_call["pthread_mutex_destroy", Int32](m)


def _wide(path: String) -> List[UInt16]:
    var out = List[UInt16]()
    for cp in path.codepoints():
        var v = Int(cp.to_u32())
        if v >= 0x10000:
            var u = v - 0x10000
            out.append(UInt16(0xD800 + (u >> 10)))
            out.append(UInt16(0xDC00 + (u & 0x3FF)))
        else:
            out.append(UInt16(v))
    out.append(UInt16(0))
    return out^


@fieldwise_init
struct Win32Root(Copyable, Movable):
    var key: String
    var box: Int
    var thread: Int
    var dir: Int
    var stop_event: Int
    var io_event: Int
    var overlapped: Int
    var buf: Int


struct Win32Watcher(Movable):
    """One worker per root. Each Win32Job sits in its own one-element List (`boxes`) so its
    address stays valid while the worker runs."""

    var roots: List[Win32Root]
    var boxes: List[List[Win32Job]]
    var shared: List[Win32Shared]

    def __init__(out self) raises:
        self.roots = List[Win32Root]()
        self.boxes = List[List[Win32Job]]()
        self.shared = List[Win32Shared]()
        self.shared.append(Win32Shared())

    def _find(self, key: String) -> Int:
        for i in range(len(self.roots)):
            if self.roots[i].key == key:
                return i
        return -1

    def watch(mut self, path: String, mode: RecursiveMode) raises:
        var key = normalize_path(path)
        var is_dir: Bool
        try:
            is_dir = (Int(_stat(key).st_mode) & 0o170000) == 0o040000
        except e:
            raise WatchError.io(String(e))
        var job = Win32Job()
        var watch_dir = key
        if is_dir:
            job.subtree = mode == RecursiveMode.Recursive
        else:
            var cut = key.rfind("\\")
            if not cut:
                cut = key.rfind("/")
            if not cut:
                raise WatchError.io("cannot watch path without parent directory")
            var at = cut.value()
            watch_dir = String(key[byte=0:at])
            var name = String(key[byte=at + 1:])
            job.has_filter = True
            for u in _wide(name):
                if u != 0:
                    job.filter.append(Int(u))
        var wpath = _wide(watch_dir)
        var h = Int(external_call["CreateFileW", Int](
            Int(wpath.unsafe_ptr()), UInt32(1), UInt32(7), 0, UInt32(3),
            UInt32(0x02000000 | 0x40000000), 0,
        ))
        if h == -1 or h == 0:
            raise WatchError.io("CreateFileW failed for " + watch_dir)
        job.dir = h
        job.stop_event = Int(external_call["CreateEventW", Int](0, Int32(1), Int32(0), 0))
        job.io_event = Int(external_call["CreateEventW", Int](0, Int32(1), Int32(0), 0))
        job.overlapped = malloc(32)
        job.buf = malloc(BUF_BYTES)
        job.base_dir = watch_dir
        job.watched_root = key
        job.shared = Int(self.shared.unsafe_ptr())
        var box = List[Win32Job]()
        box.append(job^)
        var addr = Int(box.unsafe_ptr())
        var thread = Int(external_call["CreateThread", Int](0, 0, fn_addr[_F_THREAD](_win32_worker), addr, UInt32(0), 0))
        if thread == 0:
            raise WatchError.io("CreateThread failed")
        var jb = box[0].copy()
        self.roots.append(Win32Root(key, addr, thread, jb.dir, jb.stop_event, jb.io_event, jb.overlapped, jb.buf))
        self.boxes.append(box^)

    def unwatch(mut self, path: String) raises:
        var key = normalize_path(path)
        var i = self._find(key)
        if i < 0:
            raise WatchError.watch_not_found(path)
        var r = self.roots[i].copy()
        _ = external_call["SetEvent", Int32](r.stop_event)
        _ = external_call["WaitForSingleObject", UInt32](r.thread, UInt32(INFINITE))
        _ = external_call["CloseHandle", Int32](r.thread)
        _ = external_call["CloseHandle", Int32](r.dir)
        _ = external_call["CloseHandle", Int32](r.stop_event)
        _ = external_call["CloseHandle", Int32](r.io_event)
        free(r.overlapped)
        free(r.buf)
        _ = self.roots.pop(i)
        _ = self.boxes.pop(i)

    def take_events(mut self) -> List[WatchEvent]:
        var sh = Pointer[Win32Shared, MutAnyOrigin](unsafe_from_address=Int(self.shared.unsafe_ptr()))
        _lock(sh[].mutex)
        var out = sh[].events.copy()
        sh[].events = List[WatchEvent]()
        _unlock(sh[].mutex)
        return out^

    def close(mut self):
        while len(self.roots) > 0:
            var key = self.roots[0].key
            try:
                self.unwatch(key)
            except:
                break
