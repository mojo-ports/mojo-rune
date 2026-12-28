# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fs-watch/src/poll.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""PollWatcher: scan_root (metadata snapshot via WalkDir), diff_snapshots, and the worker-thread
watcher (watch, unwatch, take_events, close).

Deviations from Rust:
- The worker is a pthread running a C-ABI function. The shared state (roots, events, pthread mutex
  and condvar) lives in a List-owned slot whose heap buffer never moves; every access from either
  thread holds the mutex.
- The Rust handler callback becomes a queue: the worker appends events, `take_events()` drains them.
- The interval wait polls the monotonic clock in 1 ms steps (no timed condvar: clock_gettime clashes
  with a stdlib declaration in one module); the loop structure follows poll_loop.
"""

from std.ffi import external_call
from std.os import lstat, stat
from std.time import perf_counter_ns, sleep
from rune_objc.runtime.mod import fn_addr, free, malloc
from rune_fs_watch.fsw_event import EventKind, RecursiveMode, WatchError, WatchEvent, normalize_path, path_parts
from rune_fs_watch.fsw_walk import WalkDir, WalkError

comptime DEFAULT_POLL_INTERVAL_MS = 200
comptime MIN_POLL_INTERVAL_MS = 1


def comp_rank(c: String) -> Int:
    if c == "/":
        return 1
    if c == ".":
        return 2
    if c == "..":
        return 3
    return 4


def path_cmp(a: String, b: String) -> Int:
    """Rust Path ordering: component-wise (-1, 0, 1)."""
    var pa = path_parts(a)
    var pb = path_parts(b)
    var n = min(len(pa), len(pb))
    for i in range(n):
        var ra = comp_rank(pa[i])
        var rb = comp_rank(pb[i])
        if ra != rb:
            return -1 if ra < rb else 1
        if pa[i] != pb[i]:
            return -1 if pa[i] < pb[i] else 1
    if len(pa) == len(pb):
        return 0
    return -1 if len(pa) < len(pb) else 1


def path_eq(a: String, b: String) -> Bool:
    return path_cmp(a, b) == 0


def path_starts_with(path: String, prefix: String) -> Bool:
    var pa = path_parts(path)
    var pb = path_parts(prefix)
    if len(pb) > len(pa):
        return False
    for i in range(len(pb)):
        if pa[i] != pb[i]:
            return False
    return True


@fieldwise_init
struct FileFingerprint(Copyable, Equatable):
    var length: Int
    var mtime_sec: Int
    var mtime_nsec: Int
    var is_dir: Bool
    var dev: Int
    var ino: Int
    var ctime_sec: Int
    var ctime_nsec: Int

    def __eq__(self, other: Self) -> Bool:
        return (
            self.length == other.length and self.mtime_sec == other.mtime_sec
            and self.mtime_nsec == other.mtime_nsec and self.is_dir == other.is_dir
            and self.dev == other.dev and self.ino == other.ino
            and self.ctime_sec == other.ctime_sec and self.ctime_nsec == other.ctime_nsec
        )


struct Snapshot(Copyable, Sized):
    """BTreeMap<PathBuf, FileFingerprint> as two parallel lists kept in Path order."""

    var paths: List[String]
    var prints: List[FileFingerprint]

    def __init__(out self):
        self.paths = List[String]()
        self.prints = List[FileFingerprint]()

    def lower_bound(self, path: String) -> Int:
        var lo = 0
        var hi = len(self.paths)
        while lo < hi:
            var mid = (lo + hi) // 2
            if path_cmp(self.paths[mid], path) < 0:
                lo = mid + 1
            else:
                hi = mid
        return lo

    def insert(mut self, path: String, fp: FileFingerprint):
        var i = self.lower_bound(path)
        if i < len(self.paths) and path_cmp(self.paths[i], path) == 0:
            self.prints[i] = fp.copy()
            return
        self.paths.insert(i, path)
        self.prints.insert(i, fp.copy())

    def remove(mut self, path: String):
        var i = self.lower_bound(path)
        if i < len(self.paths) and path_cmp(self.paths[i], path) == 0:
            _ = self.paths.pop(i)
            _ = self.prints.pop(i)

    def contains(self, path: String) -> Bool:
        var i = self.lower_bound(path)
        return i < len(self.paths) and path_cmp(self.paths[i], path) == 0

    def __len__(self) -> Int:
        return len(self.paths)


struct ScanResult(Copyable):
    var entries: Snapshot
    var failed_prefixes: List[String]
    var root_error: Bool

    def __init__(out self):
        self.entries = Snapshot()
        self.failed_prefixes = List[String]()
        self.root_error = False


def fingerprint_of(path: String, follow: Bool) raises WalkError -> FileFingerprint:
    """entry.metadata(): stat when following links, lstat otherwise."""
    try:
        if follow:
            var s = stat(path)
            return FileFingerprint(
                Int(s.st_size), Int(s.st_mtimespec.tv_sec), Int(s.st_mtimespec.tv_nsec),
                (Int(s.st_mode) & 0o170000) == 0o040000, Int(s.st_dev), Int(s.st_ino),
                Int(s.st_ctimespec.tv_sec), Int(s.st_ctimespec.tv_nsec),
            )
        var l = lstat(path)
        return FileFingerprint(
            Int(l.st_size), Int(l.st_mtimespec.tv_sec), Int(l.st_mtimespec.tv_nsec),
            (Int(l.st_mode) & 0o170000) == 0o040000, Int(l.st_dev), Int(l.st_ino),
            Int(l.st_ctimespec.tv_sec), Int(l.st_ctimespec.tv_nsec),
        )
    except e:
        raise WalkError(False, String(e))


def scan_root(root: String, mode: RecursiveMode, follow_symlinks: Bool) -> ScanResult:
    var walker = WalkDir(root).with_follow_links(follow_symlinks)
    if mode == RecursiveMode.NonRecursive:
        walker = walker^.with_max_depth(1)
    var res = ScanResult()
    var it = walker.iter()
    while True:
        var item = it.next()
        if not item:
            break
        if not item.value().is_err:
            var entry = item.value().entry.copy()
            var is_root = entry.depth == 0
            try:
                var fp = fingerprint_of(entry.path, entry.follow_links)
                res.entries.insert(entry.path, fp)
            except err:
                if not err.not_found:
                    if is_root:
                        res.root_error = True
                    else:
                        res.failed_prefixes.append(entry.path)
        else:
            var err = item.value().err.copy()
            var is_cycle = follow_symlinks and err.other
            if is_cycle:
                continue
            var has_failed = it.has_last_error_path
            var failed = it.last_error_path
            if err.not_found:
                if has_failed:
                    res.entries.remove(failed)
            elif not has_failed or path_eq(failed, root):
                res.root_error = True
            else:
                res.failed_prefixes.append(failed)
    return res^


def is_under_any(path: String, prefixes: List[String]) -> Bool:
    for p in prefixes:
        if path_starts_with(path, p):
            return True
    return False


def diff_snapshots(prev: Snapshot, next: Snapshot, mut out: List[WatchEvent]):
    var i = 0
    var j = 0
    while True:
        var has_l = i < len(prev.paths)
        var has_r = j < len(next.paths)
        if has_l and has_r:
            var c = path_cmp(prev.paths[i], next.paths[j])
            if c < 0:
                out.append(WatchEvent(EventKind.Remove, [prev.paths[i]]))
                i += 1
            elif c > 0:
                out.append(WatchEvent(EventKind.Create, [next.paths[j]]))
                j += 1
            else:
                var a = prev.prints[i].copy()
                var b = next.prints[j].copy()
                if not (a.is_dir and b.is_dir) and a != b:
                    out.append(WatchEvent(EventKind.Modify, [next.paths[j]]))
                i += 1
                j += 1
        elif has_l:
            out.append(WatchEvent(EventKind.Remove, [prev.paths[i]]))
            i += 1
        elif has_r:
            out.append(WatchEvent(EventKind.Create, [next.paths[j]]))
            j += 1
        else:
            break


comptime _F_THREAD = def(Int) thin abi("C") -> Int
comptime _NS_PER_MS = 1000000
comptime _MIN_INTERVAL_MS = 1


struct PollRoot(Copyable, Movable):
    """One registered root: BTreeMap<PathBuf, RootSnapshot> entry."""

    var path: String
    var mode: RecursiveMode
    var generation: Int
    var entries: Snapshot
    var root_error_reported: Bool

    def __init__(out self, path: String, mode: RecursiveMode, generation: Int, var entries: Snapshot, root_error_reported: Bool):
        self.path = path
        self.mode = mode
        self.generation = generation
        self.entries = entries^
        self.root_error_reported = root_error_reported


struct PollShared(Movable):
    """State shared by the caller and the worker. Always accessed with `mutex` held."""

    var roots: List[PollRoot]
    var next_generation: Int
    var stopping: Bool
    var events: List[WatchEvent]
    var interval_ns: Int
    var follow_symlinks: Bool
    var mutex: Int
    var cond: Int

    def __init__(out self, interval_ns: Int, follow_symlinks: Bool) raises:
        self.roots = List[PollRoot]()
        self.next_generation = 1
        self.stopping = False
        self.events = List[WatchEvent]()
        self.interval_ns = interval_ns
        self.follow_symlinks = follow_symlinks
        self.mutex = malloc(128)
        self.cond = malloc(128)
        if external_call["pthread_mutex_init", Int32](self.mutex, 0) != 0:
            raise WatchError.generic("pthread_mutex_init failed")
        if external_call["pthread_cond_init", Int32](self.cond, 0) != 0:
            raise WatchError.generic("pthread_cond_init failed")


def _lock(mutex: Int):
    _ = external_call["pthread_mutex_lock", Int32](mutex)


def _unlock(mutex: Int):
    _ = external_call["pthread_mutex_unlock", Int32](mutex)


def _find_root(roots: List[PollRoot], path: String) -> Int:
    for i in range(len(roots)):
        if path_eq(roots[i].path, path):
            return i
    return -1


def _apply_scan(mut sh: PollShared, path: String, generation: Int, var scan: ScanResult):
    """Caller holds the mutex. Mirrors the per-root block of poll_loop."""
    var idx = _find_root(sh.roots, path)
    if idx < 0 or sh.roots[idx].generation != generation:
        return
    if scan.root_error:
        if not sh.roots[idx].root_error_reported:
            sh.roots[idx].root_error_reported = True
            sh.events.append(WatchEvent.make_rescan())
        return
    sh.roots[idx].root_error_reported = False
    var next = scan.entries.copy()
    if len(scan.failed_prefixes) > 0:
        var prev = sh.roots[idx].entries.copy()
        for i in range(len(prev.paths)):
            if not next.contains(prev.paths[i]) and is_under_any(prev.paths[i], scan.failed_prefixes):
                next.insert(prev.paths[i], prev.prints[i].copy())
    diff_snapshots(sh.roots[idx].entries, next, sh.events)
    sh.roots[idx].entries = next^


def _poll_worker(arg: Int) abi("C") -> Int:
    """poll_loop: wait for roots, wait one interval, scan every root without the lock, then diff."""
    var sh = Pointer[PollShared, MutAnyOrigin](unsafe_from_address=arg)
    var mutex = sh[].mutex
    var cond = sh[].cond
    var interval_ns = sh[].interval_ns
    var follow = sh[].follow_symlinks
    while True:
        _lock(mutex)
        while not sh[].stopping and len(sh[].roots) == 0:
            _ = external_call["pthread_cond_wait", Int32](cond, mutex)
        if sh[].stopping:
            _unlock(mutex)
            break
        var deadline = perf_counter_ns() + interval_ns
        while not sh[].stopping and len(sh[].roots) > 0 and perf_counter_ns() < deadline:
            _unlock(mutex)
            sleep(0.001)
            _lock(mutex)
        if sh[].stopping:
            _unlock(mutex)
            break
        if len(sh[].roots) == 0:
            _unlock(mutex)
            continue
        var paths = List[String]()
        var modes = List[RecursiveMode]()
        var gens = List[Int]()
        for i in range(len(sh[].roots)):
            paths.append(sh[].roots[i].path)
            modes.append(sh[].roots[i].mode)
            gens.append(sh[].roots[i].generation)
        _unlock(mutex)
        var scans = List[ScanResult]()
        for i in range(len(paths)):
            scans.append(scan_root(paths[i], modes[i], follow))
        _lock(mutex)
        if sh[].stopping:
            _unlock(mutex)
            break
        for i in range(len(paths)):
            _apply_scan(sh[], paths[i], gens[i], scans[i].copy())
        _unlock(mutex)
    return 0


def _stop_worker(sh_addr: Int, thread: Int):
    var sh = Pointer[PollShared, MutAnyOrigin](unsafe_from_address=sh_addr)
    var mutex = sh[].mutex
    var cond = sh[].cond
    _lock(mutex)
    sh[].stopping = True
    _ = external_call["pthread_cond_broadcast", Int32](cond)
    _unlock(mutex)
    _ = external_call["pthread_join", Int32](thread, 0)
    _ = external_call["pthread_cond_destroy", Int32](cond)
    _ = external_call["pthread_mutex_destroy", Int32](mutex)
    free(cond)
    free(mutex)


struct PollWatcher(Movable):
    """Worker-thread polling watcher. `box` holds the PollShared slot; its buffer never moves."""

    var box: List[PollShared]
    var thread: Int
    var interval_ms: Int
    var follow_symlinks: Bool
    var stopped: Bool

    def __init__(out self, interval_ms: Int = DEFAULT_POLL_INTERVAL_MS, follow_symlinks: Bool = False) raises:
        var ms = interval_ms if interval_ms > _MIN_INTERVAL_MS else _MIN_INTERVAL_MS
        self.interval_ms = ms
        self.follow_symlinks = follow_symlinks
        self.box = List[PollShared]()
        self.box.append(PollShared(ms * _NS_PER_MS, follow_symlinks))
        var tid = malloc(16)
        var rc = external_call["pthread_create", Int32](
            tid, 0, fn_addr[_F_THREAD](_poll_worker), Int(self.box.unsafe_ptr())
        )
        if rc != 0:
            raise WatchError.io("pthread_create failed for poll watcher")
        self.thread = Pointer[Int, MutAnyOrigin](unsafe_from_address=tid)[]
        free(tid)
        self.stopped = False

    def interval(self) -> Int:
        """Effective polling interval in milliseconds."""
        return self.interval_ms

    def watch(mut self, path: String, mode: RecursiveMode) raises:
        var key = normalize_path(path)
        try:
            _ = lstat(key)
        except e:
            raise WatchError.io(String(e))
        var scan = scan_root(key, mode, self.follow_symlinks)
        var mutex = self.box[0].mutex
        _lock(mutex)
        ref sh = self.box[0]
        var gen = sh.next_generation
        sh.next_generation += 1
        var root = PollRoot(key, mode, gen, scan.entries.copy(), scan.root_error)
        var idx = _find_root(sh.roots, key)
        if idx >= 0:
            sh.roots[idx] = root^
        else:
            var at = 0
            while at < len(sh.roots) and path_cmp(sh.roots[at].path, key) < 0:
                at += 1
            sh.roots.insert(at, root^)
        _ = external_call["pthread_cond_broadcast", Int32](self.box[0].cond)
        _unlock(mutex)

    def unwatch(mut self, path: String) raises:
        var key = normalize_path(path)
        var mutex = self.box[0].mutex
        _lock(mutex)
        var idx = _find_root(self.box[0].roots, key)
        if idx >= 0:
            _ = self.box[0].roots.pop(idx)
        _unlock(mutex)
        if idx < 0:
            raise WatchError.watch_not_found(path)

    def take_events(mut self) -> List[WatchEvent]:
        """Removes and returns every event queued since the last call."""
        var mutex = self.box[0].mutex
        _lock(mutex)
        var out = self.box[0].events.copy()
        self.box[0].events = List[WatchEvent]()
        _unlock(mutex)
        return out^

    def close(mut self):
        """Stops the worker, joins it, and frees the mutex and condvar. Idempotent."""
        if self.stopped:
            return
        self.stopped = True
        _stop_worker(Int(self.box.unsafe_ptr()), self.thread)

    def __deinit__(deinit self):
        if not self.stopped:
            _stop_worker(Int(self.box.unsafe_ptr()), self.thread)
