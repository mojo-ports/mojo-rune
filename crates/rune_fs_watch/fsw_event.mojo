# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fs-watch/src/event.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Event, mode, and error types of rune-fs-watch, plus lexical path normalization (lib.rs).
Paths are Strings with Unix semantics."""


enum RecursiveMode(Copyable, ImplicitlyCopyable, Equatable):
    case Recursive
    case NonRecursive


enum EventKind(Copyable, ImplicitlyCopyable, Equatable):
    case Create
    case Modify
    case Remove
    case Rename
    case Other

    def is_create(self) -> Bool:
        return self == Self.Create

    def is_modify(self) -> Bool:
        """True for Modify and Rename (renames count as modifications, like notify)."""
        return self == Self.Modify or self == Self.Rename

    def is_remove(self) -> Bool:
        return self == Self.Remove

    def is_rename(self) -> Bool:
        return self == Self.Rename

    def is_other(self) -> Bool:
        return self == Self.Other


struct WatchEvent(Copyable, Equatable):
    var kind: EventKind
    var paths: List[String]
    var rescan: Bool

    def __init__(out self, kind: EventKind, paths: List[String]):
        self.kind = kind
        self.paths = paths.copy()
        self.rescan = False

    @staticmethod
    def make_rescan() -> Self:
        var e = Self(EventKind.Other, List[String]())
        e.rescan = True
        return e^

    def with_rescan(var self, rescan: Bool) -> Self:
        self.rescan = rescan
        return self^

    def need_rescan(self) -> Bool:
        return self.rescan or self.kind.is_other()

    def __eq__(self, other: Self) -> Bool:
        if self.kind != other.kind or self.rescan != other.rescan or len(self.paths) != len(other.paths):
            return False
        for i in range(len(self.paths)):
            if self.paths[i] != other.paths[i]:
                return False
        return True


enum ErrorKind(Copyable, ImplicitlyCopyable, Equatable):
    case Io
    case WatchNotFound
    case Generic


struct WatchError(Copyable, Writable):
    """Io carries the OS message in msg; WatchNotFound carries the path; Generic the message."""

    var kind: ErrorKind
    var msg: String

    def __init__(out self, kind: ErrorKind, msg: String):
        self.kind = kind
        self.msg = msg

    @staticmethod
    def io(msg: String) -> Self:
        return Self(ErrorKind.Io, msg)

    @staticmethod
    def watch_not_found(path: String) -> Self:
        return Self(ErrorKind.WatchNotFound, path)

    @staticmethod
    def generic(msg: String) -> Self:
        return Self(ErrorKind.Generic, msg)

    def is_io(self) -> Bool:
        return self.kind == ErrorKind.Io

    def message(self) -> String:
        if self.kind == ErrorKind.Io:
            return String("filesystem watch I/O error: ", self.msg)
        if self.kind == ErrorKind.WatchNotFound:
            return String("no watch registered for ", self.msg)
        return self.msg

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.message())


def path_parts(path: String) -> List[String]:
    """Rust Path::components() rendered as strings: "/" for RootDir, "." for a leading CurDir,
    ".." for ParentDir, otherwise the normal component. Empty and inner "." parts are dropped."""
    var out = List[String]()
    var b = path.as_bytes()
    var start = 0
    var first = True
    if len(b) > 0 and b[0] == 47:
        out.append("/")
        first = False
        start = 1
    var i = start
    var n = len(b)
    var seg_start = start
    var pieces = List[String]()
    while i <= n:
        if i == n or b[i] == 47:
            pieces.append(String(unsafe_from_utf8=b[seg_start:i]))
            seg_start = i + 1
        i += 1
    var idx = 0
    for p in pieces:
        if p.byte_length() == 0:
            idx += 1
            continue
        if p == ".":
            if idx == 0 and first:
                out.append(".")
            idx += 1
            continue
        out.append(p)
        idx += 1
    return out^


def path_push(mut base: String, comp: String):
    """PathBuf::push for a single component."""
    if comp == "/":
        base = "/"
        return
    if base.byte_length() == 0 or base.endswith("/"):
        base += comp
    else:
        base += String("/", comp)


def normalize_path(path: String) -> String:
    """Lexically drops "." components and repeated or trailing slashes without touching the
    filesystem. A path that normalizes to nothing becomes "." when it contained a CurDir."""
    var normalized = String()
    var has_cur_dir = False
    for c in path_parts(path):
        if c == ".":
            has_cur_dir = True
        else:
            path_push(normalized, c)
    if normalized.byte_length() == 0:
        if has_cur_dir:
            return "."
        return path
    return normalized
