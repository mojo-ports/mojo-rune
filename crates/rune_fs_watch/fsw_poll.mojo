# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fs-watch/src/poll.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Synchronous core of PollWatcher: scan_root (metadata snapshot via WalkDir) and diff_snapshots.
The worker thread, Mutex/Condvar state, watch/unwatch registry and Drop join are not ported
(Mojo here is single-threaded); callers drive scan + diff themselves. Fingerprint fields use the
macOS stat layout (st_mtimespec/st_ctimespec)."""

from std.os import lstat, stat
from rune_fs_watch.fsw_event import EventKind, RecursiveMode, WatchEvent, path_parts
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
