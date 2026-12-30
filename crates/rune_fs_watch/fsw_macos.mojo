# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fs-watch/src/macos/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""macOS FSEvents backend: one FSEventStream per watched root on a serial libdispatch queue.

Deviations from Rust (Mojo 1.3 has no closures and no typed heap structs used here):
- The Rust handler callback becomes a queue. The FSEvents callback (on the dispatch queue thread)
  appends raw records (stream id, flags, path bytes) to a malloc'd buffer guarded by a pthread
  mutex. `take_events()` (main thread) parses the buffer and applies the Rust filter logic
  (`resolve_event_path`, `push_event_for_flags`) there. The Rust `ItemRemoved` existence check
  therefore runs at drain time, not at callback time.
- Teardown (`unwatch`, `close`, `__del__`) stops, invalidates and releases each stream, then runs
  the same `dispatch_sync_f` barrier as Rust before freeing per-stream blocks.
- Per-stream blocks: info (accum address, stream id), accum (mutex, buffer, length, capacity),
  all malloc'd; the FSEvents context is copied by CoreServices and freed right after create.
"""

from std.ffi import external_call
from std.os import abort, lstat, stat
from rune_objc.runtime.mod import as_fn, cstr, free, fn_addr, malloc, peek, poke, read_cstr, sym, global_ptr
from rune_fs_watch.fsw_event import EventKind, RecursiveMode, WatchEvent, WatchError, normalize_path, path_parts, path_push
from rune_fs_watch.fsw_poll import path_starts_with

comptime EVENT_LATENCY_SECS = Float64(0.005)
comptime CREATE_FLAGS = 0x2 | 0x4 | 0x10  # NoDefer | WatchRoot | FileEvents; IgnoreSelf (0x8) omitted

comptime EVENT_FLAG_MUST_SCAN_SUBDIRS = 0x1
comptime EVENT_FLAG_USER_DROPPED = 0x2
comptime EVENT_FLAG_KERNEL_DROPPED = 0x4
comptime EVENT_FLAG_EVENT_IDS_WRAPPED = 0x8
comptime EVENT_FLAG_HISTORY_DONE = 0x10
comptime EVENT_FLAG_ROOT_CHANGED = 0x20
comptime EVENT_FLAG_MOUNT = 0x40
comptime EVENT_FLAG_UNMOUNT = 0x80
comptime EVENT_FLAG_ITEM_CREATED = 0x100
comptime EVENT_FLAG_ITEM_REMOVED = 0x200
comptime EVENT_FLAG_ITEM_INODE_META_MOD = 0x400
comptime EVENT_FLAG_ITEM_RENAMED = 0x800
comptime EVENT_FLAG_ITEM_MODIFIED = 0x1000
comptime EVENT_FLAG_ITEM_FINDER_INFO_MOD = 0x2000
comptime EVENT_FLAG_ITEM_CHANGE_OWNER = 0x4000
comptime EVENT_FLAG_ITEM_XATTR_MOD = 0x8000
comptime EVENT_FLAG_ITEM_IS_DIR = 0x20000
comptime EVENT_FLAG_ITEM_CLONED = 0x400000
comptime ALWAYS_RESCAN_FLAGS = EVENT_FLAG_USER_DROPPED | EVENT_FLAG_KERNEL_DROPPED | EVENT_FLAG_ROOT_CHANGED | EVENT_FLAG_EVENT_IDS_WRAPPED
comptime MODIFY_FLAGS = (
    EVENT_FLAG_ITEM_MODIFIED | EVENT_FLAG_ITEM_INODE_META_MOD | EVENT_FLAG_ITEM_FINDER_INFO_MOD
    | EVENT_FLAG_ITEM_CHANGE_OWNER | EVENT_FLAG_ITEM_XATTR_MOD | EVENT_FLAG_ITEM_CLONED
)

comptime _F_CREATE = def(Int, Int, Int, Int, Int, Float64, Int) thin abi("C") -> Int
comptime _F_SET_QUEUE = def(Int, Int) thin abi("C") -> None
comptime _F_START = def(Int) thin abi("C") -> Int
comptime _F_STOP = def(Int) thin abi("C") -> None
comptime _F_RELEASE = def(Int) thin abi("C") -> None
comptime _F_CFSTR = def(Int, Int) thin abi("C") -> Int
comptime _F_CFARRAY = def(Int, Int, Int, Int) thin abi("C") -> Int
comptime _F_CFREL = def(Int) thin abi("C") -> None
comptime _F_QCREATE = def(Int, Int) thin abi("C") -> Int
comptime _F_SYNC_F = def(Int, Int, Int) thin abi("C") -> None
comptime _F_WORK = def(Int) thin abi("C") -> None


def _noop_barrier(ctx: Int) abi("C"):
    pass



def _stream_callback(stream: Int, info: Int, num: Int, paths: Int, flags: Int, ids: Int) abi("C"):
    """Runs on the dispatch queue. Appends one batch (header + one record per path) to the buffer."""
    if info == 0 or num <= 0 or paths == 0 or flags == 0:
        return
    var accum = peek[Int](info)
    var sid = peek[Int](info + 8)
    var batch = List[UInt8]()
    _put_int(batch, 0)
    _put_int(batch, 0)
    _put_int(batch, num)
    for i in range(num):
        var pp = peek[Int](paths + 8 * i)
        var fl = Int(peek[UInt32](flags + 4 * i))
        var text = String("")
        var plen = 0
        if pp != 0:
            text = read_cstr(pp)
            plen = text.byte_length() + 1
        _put_int(batch, sid)
        _put_int(batch, fl)
        _put_int(batch, plen)
        if pp != 0:
            var b = text.as_bytes()
            for j in range(len(b)):
                batch.append(b[j])
    _ = external_call["pthread_mutex_lock", Int32](peek[Int](accum))
    _buf_append(accum, batch)
    _ = external_call["pthread_mutex_unlock", Int32](peek[Int](accum))


def _put_int(mut out: List[UInt8], v: Int):
    var u = UInt64(v)
    for i in range(8):
        out.append(UInt8((u >> UInt64(8 * i)) & 0xFF))


def _get_int(b: List[UInt8], pos: Int) -> Int:
    var u = UInt64(0)
    for i in range(8):
        u |= UInt64(b[pos + i]) << UInt64(8 * i)
    return Int(u)


def _buf_append(accum: Int, data: List[UInt8]):
    """Caller holds the accum mutex. accum block: [mutex, buf, len, cap]."""
    var n = len(data)
    var length = peek[Int](accum + 16)
    var cap = peek[Int](accum + 24)
    var need = length + n
    if need > cap:
        var newcap = cap * 2
        if newcap < need:
            newcap = need
        if newcap < 4096:
            newcap = 4096
        var nb = external_call["realloc", Int](peek[Int](accum + 8), newcap)
        if nb == 0:
            abort("fsw_macos: realloc failed")
        poke[Int](accum + 8, nb)
        poke[Int](accum + 24, newcap)
    var buf = peek[Int](accum + 8)
    for i in range(n):
        poke[UInt8](buf + length + i, data[i])
    poke[Int](accum + 16, length + n)


def resolve_event_path(filter: MacosFilter, raw: String) -> Resolved:
    """Rust resolve_event_path: map a canonical FSEvents path to the logical path."""
    var cparts = path_parts(filter.canonical_dir)
    var rparts = path_parts(raw)
    if len(rparts) < len(cparts):
        return Resolved(False, String(""), False)
    for i in range(len(cparts)):
        if cparts[i] != rparts[i]:
            return Resolved(False, String(""), False)
    var rel = List[String]()
    for i in range(len(cparts), len(rparts)):
        rel.append(rparts[i])
    if filter.is_dir_scope:
        if len(rel) == 0:
            return Resolved(True, filter.logical_dir, True)
        var has_second = len(rel) > 1
        if not has_second and rel[0] == ".":
            return Resolved(True, filter.logical_dir, True)
        if not filter.recursive and has_second:
            return Resolved(False, String(""), False)
        var p = filter.logical_dir
        for c in rel:
            path_push(p, c)
        return Resolved(True, p, False)
    if len(rel) == 1 and rel[0] == filter.file_name:
        return Resolved(True, filter.logical_dir, False)
    return Resolved(False, String(""), False)


def _path_exists(p: String) -> Bool:
    try:
        _ = lstat(p)
        return True
    except e:
        return False


def push_event_for_flags(
    filter: MacosFilter, raw: String, flags: Int, mut events: List[WatchEvent], mut batch_rescan: Bool
):
    """Rust push_event_for_flags. ItemRemoved existence check is done here (drain time)."""
    if (flags & EVENT_FLAG_HISTORY_DONE) != 0:
        return
    if (flags & ALWAYS_RESCAN_FLAGS) != 0:
        batch_rescan = True
        return
    if (flags & (EVENT_FLAG_MUST_SCAN_SUBDIRS | EVENT_FLAG_MOUNT | EVENT_FLAG_UNMOUNT)) != 0:
        if path_starts_with(filter.canonical_dir, raw) or resolve_event_path(filter, raw).ok:
            batch_rescan = True
        return
    var r = resolve_event_path(filter, raw)
    if not r.ok:
        return
    if flags == 0:
        batch_rescan = True
        return
    var created = (flags & EVENT_FLAG_ITEM_CREATED) != 0
    var removed = (flags & EVENT_FLAG_ITEM_REMOVED) != 0
    var renamed = (flags & EVENT_FLAG_ITEM_RENAMED) != 0
    var modified = (flags & MODIFY_FLAGS) != 0
    if r.is_root and (flags & EVENT_FLAG_ITEM_IS_DIR) != 0 and not removed and not renamed:
        return
    if removed:
        events.append(_one(EventKind.Remove, r.path))
        if not (created or renamed) or not _path_exists(raw):
            return
    if created:
        events.append(_one(EventKind.Create, r.path))
    if renamed:
        events.append(_one(EventKind.Rename, r.path))
    if modified:
        events.append(_one(EventKind.Modify, r.path))


def _one(kind: EventKind, path: String) -> WatchEvent:
    var ps = List[String]()
    ps.append(path)
    return WatchEvent(kind, ps)


struct MacosFilter(Copyable, Movable):
    var canonical_dir: String
    var is_dir_scope: Bool
    var logical_dir: String  # Directory scope: logical root; SingleFile: the watched file path
    var recursive: Bool
    var file_name: String

    def __init__(out self, canonical_dir: String, is_dir_scope: Bool, logical_dir: String, recursive: Bool, file_name: String):
        self.canonical_dir = canonical_dir
        self.is_dir_scope = is_dir_scope
        self.logical_dir = logical_dir
        self.recursive = recursive
        self.file_name = file_name


struct Resolved(Copyable, Movable):
    var ok: Bool
    var path: String
    var is_root: Bool

    def __init__(out self, ok: Bool, path: String, is_root: Bool):
        self.ok = ok
        self.path = path
        self.is_root = is_root


struct _Entry(Copyable, Movable):
    var id: Int
    var key: String
    var filter: MacosFilter
    var stream: Int
    var info: Int
    var active: Bool

    def __init__(out self, id: Int, key: String, filter: MacosFilter, stream: Int, info: Int):
        self.id = id
        self.key = key
        self.filter = filter.copy()
        self.stream = stream
        self.info = info
        self.active = True


def _last_slash(s: String) -> Int:
    var b = s.as_bytes()
    var i = len(b) - 1
    while i >= 0:
        if b[i] == 47:
            return i
        i -= 1
    return -1


def _realpath(p: String) raises -> String:
    var c = cstr(p)
    var r = external_call["realpath", Int](c.unsafe_ptr(), 0)
    if r == 0:
        raise WatchError.io("realpath failed for " + p)
    var s = read_cstr(r)
    free(r)
    return s


struct MacosWatcher(Movable):
    var queue: Int
    var accum: Int
    var next_id: Int
    var entries: List[_Entry]

    def __init__(out self) raises:
        var fw = cstr("/System/Library/Frameworks/CoreServices.framework/CoreServices")
        _ = external_call["dlopen", Int](fw.unsafe_ptr(), Int32(2))
        _ = len(fw)
        var lbl = cstr("dev.rune.fs-watch")
        var q = as_fn[_F_QCREATE](sym("dispatch_queue_create"))(0, 0)
        if q == 0:
            raise WatchError.generic("failed to create macOS FSEvents dispatch queue")
        self.queue = q
        _ = len(lbl)
        var mutex = malloc(128)
        self.accum = malloc(32)
        poke[Int](self.accum, mutex)
        poke[Int](self.accum + 8, 0)
        poke[Int](self.accum + 16, 0)
        poke[Int](self.accum + 24, 0)
        self.next_id = 1
        self.entries = List[_Entry]()

    def watch(mut self, path: String, mode: RecursiveMode) raises:
        var key = normalize_path(path)
        try:
            _ = stat(key)
        except e:
            raise WatchError.io(String(e))
        var is_dir = (Int(stat(key).st_mode) & 0o170000) == 0o040000
        var filter: MacosFilter
        if is_dir:
            # FSEvents needs an absolute, canonical path; a relative root never delivers events.
            var canonical = _realpath(key)
            filter = MacosFilter(canonical, True, key, mode == RecursiveMode.Recursive, String(""))
        else:
            var parent = String(".")
            var name = key
            var slash = _last_slash(key)
            if slash >= 0:
                parent = String(key[byte=0:slash])
                if parent.byte_length() == 0:
                    parent = String("/")
                name = String(key[byte=slash + 1:])
            var canonical = _realpath(parent)
            filter = MacosFilter(canonical, False, key, False, name)
        var cpath = cstr(filter.canonical_dir)
        var cf_path = as_fn[_F_CFSTR](sym("CFStringCreateWithFileSystemRepresentation"))(0, Int(cpath.unsafe_ptr()))
        _ = len(cpath)
        if cf_path == 0:
            raise WatchError.generic("failed to convert watch path to CFString")
        var vals = malloc(8)
        poke[Int](vals, cf_path)
        var arr = as_fn[_F_CFARRAY](sym("CFArrayCreate"))(0, vals, 1, global_ptr("kCFTypeArrayCallBacks"))
        free(vals)
        if arr == 0:
            raise WatchError.generic("failed to allocate CFArray for FSEventStream")
        var info = malloc(16)
        poke[Int](info, self.accum)
        poke[Int](info + 8, self.next_id)
        var ctx = malloc(40)
        poke[Int](ctx, 0)
        poke[Int](ctx + 8, info)
        poke[Int](ctx + 16, 0)
        poke[Int](ctx + 24, 0)
        poke[Int](ctx + 32, 0)
        var cb = fn_addr[def(Int, Int, Int, Int, Int, Int) thin abi("C") -> None](_stream_callback)
        var stream = as_fn[_F_CREATE](sym("FSEventStreamCreate"))(0, cb, ctx, arr, -1, EVENT_LATENCY_SECS, CREATE_FLAGS)
        free(ctx)
        as_fn[_F_CFREL](sym("CFRelease"))(arr)
        as_fn[_F_CFREL](sym("CFRelease"))(cf_path)
        if stream == 0:
            free(info)
            raise WatchError.generic("FSEventStreamCreate returned null")
        as_fn[_F_SET_QUEUE](sym("FSEventStreamSetDispatchQueue"))(stream, self.queue)
        if as_fn[_F_START](sym("FSEventStreamStart"))(stream) == 0:
            as_fn[_F_STOP](sym("FSEventStreamInvalidate"))(stream)
            as_fn[_F_RELEASE](sym("FSEventStreamRelease"))(stream)
            self._barrier()
            free(info)
            raise WatchError.generic("FSEventStreamStart failed")
        var id = self.next_id
        self.next_id += 1
        # Replace an existing watch on the same key only after the new stream started.
        var old = self._find(key)
        self.entries.append(_Entry(id, key, filter, stream, info))
        if old >= 0:
            self._retire(old)
            self._barrier()
            self._free_inactive()

    def unwatch(mut self, path: String) raises:
        var key = normalize_path(path)
        var idx = self._find(key)
        if idx < 0:
            raise WatchError.watch_not_found(path)
        self._retire(idx)
        self._barrier()
        self._free_inactive()

    def take_events(mut self) -> List[WatchEvent]:
        """Parses and removes all buffered events, applying the Rust filter logic."""
        var mutex = peek[Int](self.accum)
        _ = external_call["pthread_mutex_lock", Int32](mutex)
        var n = peek[Int](self.accum + 16)
        var raw = List[UInt8]()
        var buf = peek[Int](self.accum + 8)
        for i in range(n):
            raw.append(peek[UInt8](buf + i))
        poke[Int](self.accum + 16, 0)
        _ = external_call["pthread_mutex_unlock", Int32](mutex)
        var out = List[WatchEvent]()
        var pos = 0
        while pos + 24 <= n:
            var count = _get_int(raw, pos + 16)
            pos += 24
            var batch_rescan = False
            for _ in range(count):
                var sid = _get_int(raw, pos)
                var flags = _get_int(raw, pos + 8)
                var plen = _get_int(raw, pos + 16)
                pos += 24
                var text = String("")
                if plen > 0:
                    var bytes = List[UInt8]()
                    for j in range(plen - 1):
                        bytes.append(raw[pos + j])
                    text = String(unsafe_from_utf8=bytes)
                    pos += plen - 1
                var idx = self._find_id(sid)
                if idx < 0 or not self.entries[idx].active:
                    continue
                if plen == 0:
                    if (flags & ALWAYS_RESCAN_FLAGS) != 0:
                        batch_rescan = True
                    continue
                push_event_for_flags(self.entries[idx].filter, text, flags, out, batch_rescan)
            if batch_rescan:
                out.append(WatchEvent.make_rescan())
        return out^

    def close(mut self):
        for i in range(len(self.entries)):
            if self.entries[i].active:
                self._retire(i)
        self._barrier()
        self._free_inactive()
        self.entries = List[_Entry]()
        _ = external_call["pthread_mutex_destroy", Int32](peek[Int](self.accum))
        free(peek[Int](self.accum))
        free(self.accum)
        self.accum = 0
        as_fn[_F_CFREL](sym("dispatch_release"))(self.queue)
        self.queue = 0

    def _retire(mut self, idx: Int):
        """Stops, invalidates and releases the stream of entry idx. The caller runs a barrier
        and then `_free_inactive`."""
        var stream = self.entries[idx].stream
        self.entries[idx].active = False
        as_fn[_F_STOP](sym("FSEventStreamStop"))(stream)
        as_fn[_F_STOP](sym("FSEventStreamInvalidate"))(stream)
        as_fn[_F_RELEASE](sym("FSEventStreamRelease"))(stream)
        self.entries[idx].stream = 0

    def _free_inactive(mut self):
        """Frees info blocks of retired streams; call only after a barrier."""
        for i in range(len(self.entries)):
            if not self.entries[i].active and self.entries[i].info != 0:
                free(self.entries[i].info)
                self.entries[i].info = 0

    def _barrier(self):
        as_fn[_F_SYNC_F](sym("dispatch_sync_f"))(self.queue, 0, fn_addr[_F_WORK](_noop_barrier))

    def _find(self, key: String) -> Int:
        for i in range(len(self.entries)):
            if self.entries[i].active and self.entries[i].key == key:
                return i
        return -1

    def _find_id(self, id: Int) -> Int:
        for i in range(len(self.entries)):
            if self.entries[i].id == id:
                return i
        return -1
