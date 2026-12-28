# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fs-watch/src/linux/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Linux inotify backend: recursive subdirectory registration (fsw_linux_table.mojo), same-inode
alias tracking, moved-out subtree retirement, overflow repair, and an eventfd wakeup for shutdown.
One pthread reads the inotify descriptor. The alias table is shared with the caller, so watch()
and unwatch() run synchronously under the shared mutex instead of through a command queue.

Deviations from Rust: events and errors are queued (take_events / take_errors) instead of being
passed to a callback. Errors from the worker are recorded and the worker stops, as in Rust.
"""

from std.ffi import external_call
from std.os import stat
from std.time import perf_counter_ns
from rune_objc.runtime.mod import cstr, fn_addr, free, malloc
from rune_fs_watch.fsw_event import EventKind, RecursiveMode, WatchError, WatchEvent, normalize_path
from rune_fs_watch.fsw_linux_table import WatchTable, is_ignorable_errno, join_rel

comptime READ_BUF_BYTES = 16 * 1024
comptime MAX_READS_PER_TICK = 16
comptime PENDING_MOVE_TTL_NS = 50 * 1000000
comptime MAX_PENDING_MOVES = 256
comptime HEADER_SIZE = 16

comptime IN_IGNORED = 0x8000
comptime IN_Q_OVERFLOW = 0x4000
comptime IN_UNMOUNT = 0x2000
comptime IN_ISDIR = 0x40000000
comptime IN_MOVED_FROM = 0x40
comptime IN_MOVED_TO = 0x80
comptime IN_CREATE = 0x100
comptime IN_DELETE = 0x200
comptime IN_DELETE_SELF = 0x400
comptime IN_MOVE_SELF = 0x800
comptime IN_MODIFY = 0x2
comptime IN_CLOSE_WRITE = 0x8
comptime IN_ATTRIB = 0x4
comptime IN_NONBLOCK = 0x800
comptime IN_CLOEXEC = 0x80000
comptime EFD_NONBLOCK = 0x800
comptime EFD_CLOEXEC = 0x80000
comptime POLLIN = 0x1
comptime POLLERR = 0x8
comptime POLLHUP = 0x10
comptime POLLNVAL = 0x20

comptime _F_THREAD = def(Int) thin abi("C") -> Int


struct PendingMove(Copyable, Movable):
    var cookie: Int
    var paths: List[String]
    var is_dir: Bool
    var generation: Int
    var deadline_ns: Int

    def __init__(out self, cookie: Int, var paths: List[String], is_dir: Bool, generation: Int, deadline_ns: Int):
        self.cookie = cookie
        self.paths = paths^
        self.is_dir = is_dir
        self.generation = generation
        self.deadline_ns = deadline_ns


struct LinuxShared(Movable):
    """Shared by the caller and the worker. Always accessed with `mutex` held (the worker releases
    it while blocked in poll(2))."""

    var table: WatchTable
    var pending: List[PendingMove]
    var events: List[WatchEvent]
    var errors: List[String]
    var inotify_fd: Int
    var wake_fd: Int
    var stopping: Bool
    var mutex: Int

    def __init__(out self, inotify_fd: Int, wake_fd: Int, follow: Bool) raises:
        self.table = WatchTable(follow)
        self.pending = List[PendingMove]()
        self.events = List[WatchEvent]()
        self.errors = List[String]()
        self.inotify_fd = inotify_fd
        self.wake_fd = wake_fd
        self.stopping = False
        self.mutex = malloc(128)
        if external_call["pthread_mutex_init", Int32](self.mutex, 0) != 0:
            raise WatchError.generic("pthread_mutex_init failed")


def _lock(m: Int):
    _ = external_call["pthread_mutex_lock", Int32](m)


def _unlock(m: Int):
    _ = external_call["pthread_mutex_unlock", Int32](m)


def _sys_read(fd: Int, buf: Int, n: Int) -> Int:
    """readv(2) with one iovec (the stdlib declares read itself); negative on error, which the
    caller treats as no more data."""
    var iov = List[Int]()
    iov.append(buf)
    iov.append(n)
    var r = Int(external_call["readv", Int, Int32, Int, Int32](Int32(fd), Int(iov.unsafe_ptr()), Int32(1)))
    _ = len(iov)
    return r


def _sys_write8(fd: Int, value: Int):
    var one = malloc(8)
    Pointer[Int, MutAnyOrigin](unsafe_from_address=one)[] = value
    var iov = List[Int]()
    iov.append(one)
    iov.append(8)
    _ = external_call["writev", Int, Int32, Int, Int32](Int32(fd), Int(iov.unsafe_ptr()), Int32(1))
    _ = len(iov)
    free(one)


def _get_u32(b: List[UInt8], pos: Int) -> Int:
    return Int(b[pos]) | (Int(b[pos + 1]) << 8) | (Int(b[pos + 2]) << 16) | (Int(b[pos + 3]) << 24)


def _get_i32(b: List[UInt8], pos: Int) -> Int:
    var v = _get_u32(b, pos)
    if v >= 0x80000000:
        return v - 0x100000000
    return v


def _name_of(b: List[UInt8], start: Int, end: Int) -> String:
    var out = List[UInt8](capacity=end - start)
    for i in range(start, end):
        out.append(b[i])
    return String(unsafe_from_utf8=out)


def classify_mask(mask: Int) -> Int:
    """-1 when none of the kinds apply, else an EventKind code via classify_kind."""
    if (mask & IN_CREATE) != 0:
        return 0
    if (mask & (IN_DELETE | IN_DELETE_SELF)) != 0:
        return 1
    if (mask & (IN_MOVED_FROM | IN_MOVED_TO | IN_MOVE_SELF)) != 0:
        return 2
    if (mask & (IN_MODIFY | IN_CLOSE_WRITE | IN_ATTRIB)) != 0:
        return 3
    return -1


def kind_of_code(code: Int) -> EventKind:
    if code == 0:
        return EventKind.Create
    if code == 1:
        return EventKind.Remove
    if code == 2:
        return EventKind.Rename
    return EventKind.Modify


def is_watchable_dir(path: String, is_dir: Bool, follow: Bool) -> Bool:
    if is_dir:
        return True
    if not follow:
        return False
    try:
        return (Int(stat_mode(path)) & 0o170000) == 0o040000
    except:
        return False


def stat_mode(path: String) raises -> Int:
    return Int(stat(path).st_mode)


def retire_pending_move(mut sh: LinuxShared, pm: PendingMove):
    for path in pm.paths:
        if pm.is_dir:
            sh.table.retire_subtree(sh.inotify_fd, path, pm.generation)
        sh.events.append(WatchEvent(EventKind.Rename, [path]))


def expire_pending_moves(mut sh: LinuxShared, now: Int):
    var keep = List[PendingMove]()
    var expired = List[PendingMove]()
    for pm in sh.pending:
        if pm.deadline_ns <= now:
            expired.append(pm.copy())
        else:
            keep.append(pm.copy())
    sh.pending = keep^
    for pm in expired:
        retire_pending_move(sh, pm)


def retire_oldest_move(mut sh: LinuxShared):
    if len(sh.pending) == 0:
        return
    var oldest = 0
    for i in range(len(sh.pending)):
        if sh.pending[i].deadline_ns < sh.pending[oldest].deadline_ns:
            oldest = i
    var pm = sh.pending.pop(oldest)
    retire_pending_move(sh, pm)


def parse_inotify_bytes(mut sh: LinuxShared, bytes: List[UInt8], mut needs_repair: Bool):
    var offset = 0
    var n = len(bytes)
    while n - offset >= HEADER_SIZE:
        var wd = _get_i32(bytes, offset)
        var mask = _get_u32(bytes, offset + 4)
        var cookie = _get_u32(bytes, offset + 8)
        var name_len = _get_u32(bytes, offset + 12)
        var next = offset + HEADER_SIZE + name_len
        if next > n:
            break
        var nul = offset + HEADER_SIZE
        while nul < next and bytes[nul] != 0:
            nul += 1
        var name = _name_of(bytes, offset + HEADER_SIZE, nul)
        offset = next

        if (mask & (IN_Q_OVERFLOW | IN_UNMOUNT)) != 0:
            sh.events.append(WatchEvent.make_rescan())
            needs_repair = True
            continue
        if (mask & IN_IGNORED) != 0:
            sh.table.remove_ignored(wd)
            continue

        var targets = sh.table.resolve_targets(wd, name)
        if len(targets) == 0:
            continue
        var is_dir = (mask & IN_ISDIR) != 0
        var follow = sh.table.follow_symlinks
        if cookie != 0 and (mask & IN_MOVED_FROM) != 0:
            var paths = List[String]()
            var any_watched = False
            for t in targets:
                paths.append(t.path)
                if sh.table.has_watch_path(t.path):
                    any_watched = True
            var watched_subtree = is_dir or (follow and any_watched)
            var generation = sh.table.generation()
            var deadline = perf_counter_ns() + PENDING_MOVE_TTL_NS
            if len(sh.pending) >= MAX_PENDING_MOVES:
                retire_oldest_move(sh)
            var replaced = -1
            for i in range(len(sh.pending)):
                if sh.pending[i].cookie == cookie:
                    replaced = i
                    break
            var entry = PendingMove(cookie, paths^, watched_subtree, generation, deadline)
            if replaced >= 0:
                var prev = sh.pending.pop(replaced)
                sh.pending.append(entry^)
                retire_pending_move(sh, prev)
            else:
                sh.pending.append(entry^)
            continue

        if cookie != 0 and (mask & IN_MOVED_TO) != 0:
            var pidx = -1
            for i in range(len(sh.pending)):
                if sh.pending[i].cookie == cookie:
                    pidx = i
                    break
            if pidx >= 0:
                var prev = sh.pending.pop(pidx)
                for t in targets:
                    for from_path in prev.paths:
                        sh.events.append(WatchEvent(EventKind.Rename, [from_path, t.path]))
                var target_is_dir = prev.is_dir
                if not target_is_dir:
                    for t in targets:
                        if is_watchable_dir(t.path, is_dir, follow):
                            target_is_dir = True
                if target_is_dir:
                    var to_register = sh.table.relocate_moved_subtree(
                        sh.inotify_fd, prev.paths, targets, prev.generation
                    )
                    for to_path in to_register:
                        if sh.table.register_recursive_tree(sh.inotify_fd, to_path, sh.events):
                            needs_repair = True
                            sh.events.append(WatchEvent.make_rescan())
            else:
                for t in targets:
                    sh.events.append(WatchEvent(EventKind.Rename, [t.path]))
                    if t.recursive and is_watchable_dir(t.path, is_dir, follow):
                        if sh.table.register_recursive_tree(sh.inotify_fd, t.path, sh.events):
                            needs_repair = True
                            sh.events.append(WatchEvent.make_rescan())
            continue

        var code = classify_mask(mask)
        if code < 0:
            continue
        var is_created = (mask & IN_CREATE) != 0
        var is_deleted = (mask & IN_DELETE) != 0
        for t in targets:
            sh.events.append(WatchEvent(kind_of_code(code), [t.path]))
            if is_created and t.recursive and is_watchable_dir(t.path, is_dir, follow):
                if sh.table.register_recursive_tree(sh.inotify_fd, t.path, sh.events):
                    needs_repair = True
                    sh.events.append(WatchEvent.make_rescan())
            elif is_deleted and follow and not is_dir and sh.table.has_watch_path(t.path):
                sh.table.retire_subtree(sh.inotify_fd, t.path, sh.table.generation())


def read_inotify_events(mut sh: LinuxShared, buf: Int) raises:
    """Reads up to MAX_READS_PER_TICK batches. Caller holds the mutex. A negative read (EAGAIN
    when drained, or another error) ends the batch; Rust reports other errors through the callback."""
    var needs_repair = False
    var reads = 0
    while reads < MAX_READS_PER_TICK:
        reads += 1
        var n = _sys_read(sh.inotify_fd, buf, READ_BUF_BYTES)
        if n <= 0:
            break
        var bytes = List[UInt8](capacity=n)
        for i in range(n):
            bytes.append(Pointer[UInt8, MutAnyOrigin](unsafe_from_address=buf + i)[])
        parse_inotify_bytes(sh, bytes, needs_repair)
    if needs_repair:
        sh.table.repair_recursive_roots(sh.inotify_fd)


def _linux_worker(arg: Int) abi("C") -> Int:
    """watch_loop: poll(2) on the wake eventfd and the inotify descriptor."""
    var sh = Pointer[LinuxShared, MutAnyOrigin](unsafe_from_address=arg)
    var mutex = sh[].mutex
    var fds = malloc(16)
    var buf = malloc(READ_BUF_BYTES)
    var drain = malloc(8)
    while True:
        _lock(mutex)
        var earliest = -1
        for pm in sh[].pending:
            if earliest < 0 or pm.deadline_ns < earliest:
                earliest = pm.deadline_ns
        _unlock(mutex)
        var timeout = -1
        if earliest >= 0:
            var remain_ms = (earliest - perf_counter_ns()) // 1000000
            timeout = 0 if remain_ms <= 0 else (1 if remain_ms < 1 else Int(remain_ms))
        # struct pollfd { int fd; short events; short revents; } x2
        Pointer[Int32, MutAnyOrigin](unsafe_from_address=fds)[] = Int32(sh[].wake_fd)
        Pointer[Int32, MutAnyOrigin](unsafe_from_address=fds + 4)[] = Int32(POLLIN)
        Pointer[Int32, MutAnyOrigin](unsafe_from_address=fds + 8)[] = Int32(sh[].inotify_fd)
        Pointer[Int32, MutAnyOrigin](unsafe_from_address=fds + 12)[] = Int32(POLLIN)
        var ready = Int(external_call["poll", Int32, Int, Int, Int32](fds, 2, Int32(timeout)))
        if ready < 0:
            # EINTR is retried; any other failure stops the worker and is recorded.
            continue
        var wake_rev = Int(Pointer[Int16, MutAnyOrigin](unsafe_from_address=fds + 6)[])
        var ino_rev = Int(Pointer[Int16, MutAnyOrigin](unsafe_from_address=fds + 14)[])
        if wake_rev != 0:
            while _sys_read(sh[].wake_fd, drain, 8) > 0:
                pass
            _lock(mutex)
            var stopping = sh[].stopping
            _unlock(mutex)
            if stopping:
                break
        if (ino_rev & POLLIN) != 0:
            _lock(mutex)
            try:
                read_inotify_events(sh[], buf)
            except err:
                sh[].errors.append(String(err))
                _unlock(mutex)
                break
            _unlock(mutex)
        if earliest >= 0:
            _lock(mutex)
            expire_pending_moves(sh[], perf_counter_ns())
            _unlock(mutex)
        if (ino_rev & (POLLERR | POLLHUP | POLLNVAL)) != 0:
            _lock(mutex)
            sh[].errors.append("inotify descriptor closed unexpectedly")
            _unlock(mutex)
            break
    free(fds)
    free(buf)
    free(drain)
    return 0


def _signal_eventfd(fd: Int):
    _sys_write8(fd, 1)


struct LinuxWatcher(Movable):
    var box: List[LinuxShared]
    var thread: Int
    var stopped: Bool

    def __init__(out self, follow_symlinks: Bool) raises:
        var ifd = Int(external_call["inotify_init1", Int32](Int32(IN_NONBLOCK | IN_CLOEXEC)))
        if ifd < 0:
            raise WatchError.io("inotify_init1 failed")
        var wfd = Int(external_call["eventfd", Int32](Int32(0), Int32(EFD_NONBLOCK | EFD_CLOEXEC)))
        if wfd < 0:
            _ = external_call["close", Int32](Int32(ifd))
            raise WatchError.io("eventfd failed")
        self.box = List[LinuxShared]()
        self.box.append(LinuxShared(ifd, wfd, follow_symlinks))
        var tid = malloc(16)
        var rc = external_call["pthread_create", Int32](
            tid, 0, fn_addr[_F_THREAD](_linux_worker), Int(self.box.unsafe_ptr())
        )
        if rc != 0:
            raise WatchError.io("pthread_create failed for inotify watcher")
        self.thread = Pointer[Int, MutAnyOrigin](unsafe_from_address=tid)[]
        free(tid)
        self.stopped = False

    def watch(mut self, path: String, mode: RecursiveMode) raises:
        var key = normalize_path(path)
        var m = self.box[0].mutex
        _lock(m)
        try:
            self.box[0].table.add_root(self.box[0].inotify_fd, key, mode == RecursiveMode.Recursive)
        except err:
            _unlock(m)
            raise err^
        _unlock(m)

    def unwatch(mut self, path: String) raises:
        var key = normalize_path(path)
        var m = self.box[0].mutex
        _lock(m)
        try:
            self.box[0].table.remove_root(self.box[0].inotify_fd, key)
        except err:
            _unlock(m)
            raise err^
        _unlock(m)

    def take_events(mut self) -> List[WatchEvent]:
        var m = self.box[0].mutex
        _lock(m)
        var out = self.box[0].events.copy()
        self.box[0].events = List[WatchEvent]()
        _unlock(m)
        return out^

    def close(mut self):
        if self.stopped:
            return
        self.stopped = True
        var m = self.box[0].mutex
        _lock(m)
        self.box[0].stopping = True
        _unlock(m)
        _signal_eventfd(self.box[0].wake_fd)
        _ = external_call["pthread_join", Int32](self.thread, 0)
        _ = external_call["pthread_mutex_destroy", Int32](m)
        free(m)
        _ = external_call["close", Int32](Int32(self.box[0].inotify_fd))
        _ = external_call["close", Int32](Int32(self.box[0].wake_fd))

    def __deinit__(deinit self):
        if not self.stopped:
            self.close()
