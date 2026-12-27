# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fs-watch/src/walk.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Iterative, stack-based directory walker (Unix path of walk.rs). Differences: directory
listings are read eagerly with os.listdir instead of a lazy ReadDir stream, file types come from
lstat/stat instead of d_type, filter_entry takes a trait-bound predicate instead of a closure."""

from std.os import listdir, lstat, stat
from rune_fs_watch.fsw_event import path_parts

comptime DEFAULT_MAX_FOLLOW_DEPTH = 64
comptime S_IFMT = 0o170000
comptime S_IFDIR = 0o040000
comptime S_IFLNK = 0o120000
comptime S_IFREG = 0o100000


enum FileKind(Copyable, ImplicitlyCopyable, Equatable):
    case File
    case Dir
    case Symlink
    case Other


def kind_of_mode(mode: Int) -> FileKind:
    var m = mode & S_IFMT
    if m == S_IFDIR:
        return FileKind.Dir
    if m == S_IFLNK:
        return FileKind.Symlink
    if m == S_IFREG:
        return FileKind.File
    return FileKind.Other


struct WalkError(Copyable, Writable):
    """other is True for errors Rust builds with io::Error::other (custom message); otherwise msg
    is the OS error text (which differs in wording from Rust's). not_found mirrors
    ErrorKind::NotFound (detected from errno 2 in the message)."""

    var other: Bool
    var msg: String
    var not_found: Bool

    def __init__(out self, other: Bool, msg: String):
        self.other = other
        self.msg = msg
        self.not_found = (not other) and msg.endswith("(os error 2)")

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.msg)


def join_path(base: String, name: String) -> String:
    if base.byte_length() == 0:
        return name
    if base.endswith("/"):
        return base + name
    return String(base, "/", name)


struct DirEntry(Copyable):
    var path: String
    var file_type: FileKind
    var depth: Int
    var is_symlink: Bool
    var follow_links: Bool

    def __init__(out self, path: String, file_type: FileKind, depth: Int, is_symlink: Bool, follow_links: Bool):
        self.path = path
        self.file_type = file_type
        self.depth = depth
        self.is_symlink = is_symlink
        self.follow_links = follow_links

    def file_name(self) -> String:
        """Final normal component, or the whole path for roots and paths ending in ".."."""
        var parts = path_parts(self.path)
        if len(parts) == 0:
            return self.path
        var last = parts[len(parts) - 1]
        if last == "/" or last == "." or last == "..":
            return self.path
        return last

    def path_is_symlink(self) -> Bool:
        return self.is_symlink


struct PendingDir(Copyable):
    var path: String
    var has_depth: Bool  # False models depth overflow (checked_add returned None)
    var depth: Int
    var has_dev_ino: Bool
    var dev: Int
    var ino: Int

    def __init__(out self, path: String, has_depth: Bool, depth: Int, has_dev_ino: Bool, dev: Int, ino: Int):
        self.path = path
        self.has_depth = has_depth
        self.depth = depth
        self.has_dev_ino = has_dev_ino
        self.dev = dev
        self.ino = ino


struct Frame(Copyable):
    var dir_path: String
    var depth: Int
    var names: List[String]
    var idx: Int
    var has_ancestor: Bool

    def __init__(out self, dir_path: String, depth: Int, names: List[String], has_ancestor: Bool):
        self.dir_path = dir_path
        self.depth = depth
        self.names = names.copy()
        self.idx = 0
        self.has_ancestor = has_ancestor


struct WalkItem(Copyable):
    """One iterator result: an entry (is_err False) or an error."""

    var is_err: Bool
    var entry: DirEntry
    var err: WalkError

    def __init__(out self, entry: DirEntry):
        self.is_err = False
        self.entry = entry.copy()
        self.err = WalkError(False, String())

    def __init__(out self, err: WalkError):
        self.is_err = True
        self.entry = DirEntry(String(), FileKind.Other, 0, False, False)
        self.err = err.copy()


struct WalkDir(Copyable):
    var root: String
    var min_depth: Int
    var has_max_depth: Bool
    var max_depth: Int
    var follow_links: Bool
    var sort: Bool
    var max_follow_depth: Int

    def __init__(out self, root: String):
        self.root = root
        self.min_depth = 0
        self.has_max_depth = False
        self.max_depth = 0
        self.follow_links = False
        self.sort = False
        self.max_follow_depth = DEFAULT_MAX_FOLLOW_DEPTH

    def with_min_depth(var self, depth: Int) -> Self:
        self.min_depth = depth
        return self^

    def with_max_depth(var self, depth: Int) -> Self:
        self.has_max_depth = True
        self.max_depth = depth
        return self^

    def with_follow_links(var self, yes: Bool) -> Self:
        self.follow_links = yes
        return self^

    def sorted(var self, yes: Bool) -> Self:
        self.sort = yes
        return self^

    def sort_by_file_name(var self) -> Self:
        return self^.sorted(True)

    def with_max_follow_depth(var self, depth: Int) -> Self:
        self.max_follow_depth = depth
        return self^

    def iter(self) -> WalkIter:
        return WalkIter(self)


struct WalkIter(Copyable):
    var has_root: Bool
    var root: String
    var has_deferred: Bool
    var deferred: PendingDir
    var stack: List[Frame]
    var last_error_path: String
    var has_last_error_path: Bool
    var anc_dev: List[Int]
    var anc_ino: List[Int]
    var min_depth: Int
    var has_max_depth: Bool
    var max_depth: Int
    var follow_links: Bool
    var sort: Bool

    def __init__(out self, w: WalkDir):
        self.has_root = True
        self.root = w.root
        self.has_deferred = False
        self.deferred = PendingDir(String(), False, 0, False, 0, 0)
        self.stack = List[Frame]()
        self.last_error_path = String()
        self.has_last_error_path = False
        self.anc_dev = List[Int]()
        self.anc_ino = List[Int]()
        self.min_depth = w.min_depth
        self.has_max_depth = w.has_max_depth
        self.max_depth = w.max_depth
        self.follow_links = w.follow_links
        self.sort = w.sort

    def skip_current_dir(mut self):
        """Skips descending into the directory just yielded, or the rest of the current one."""
        if self.has_deferred:
            self.has_deferred = False
            return
        if len(self.stack) > 0:
            var frame = self.stack.pop()
            self.pop_ancestor(frame)

    def should_descend(self, depth: Int, ft: FileKind, is_symlink: Bool) -> Bool:
        var traversable = ft == FileKind.Dir and (self.follow_links or not is_symlink)
        return traversable and (not self.has_max_depth or depth < self.max_depth)

    def pop_ancestor(mut self, frame: Frame):
        if frame.has_ancestor:
            _ = self.anc_dev.pop()
            _ = self.anc_ino.pop()

    def has_ancestor_id(self, dev: Int, ino: Int) -> Bool:
        for i in range(len(self.anc_dev)):
            if self.anc_dev[i] == dev and self.anc_ino[i] == ino:
                return True
        return False

    def open_pending(mut self, pending: PendingDir) raises WalkError -> Frame:
        if not pending.has_depth:
            raise WalkError(True, String("directory depth limit (18446744073709551615) exceeded at ", pending.path))
        var child_depth = pending.depth
        var has_id = False
        var id_dev = 0
        var id_ino = 0
        if self.follow_links:
            if pending.has_dev_ino:
                id_dev = pending.dev
                id_ino = pending.ino
            else:
                try:
                    var st = stat(pending.path)
                    id_dev = Int(st.st_dev)
                    id_ino = Int(st.st_ino)
                except e:
                    raise WalkError(False, String(e))
            if self.has_ancestor_id(id_dev, id_ino):
                raise WalkError(True, String("symlink loop detected at ", pending.path))
            has_id = True
        var names: List[String]
        try:
            names = listdir(pending.path)
        except e2:
            raise WalkError(False, String(e2))
        if self.sort:
            sort(names)
        if has_id:
            self.anc_dev.append(id_dev)
            self.anc_ino.append(id_ino)
        return Frame(pending.path, child_depth, names, has_id)

    def resolve_root(mut self, root_path: String) raises WalkError -> Optional[DirEntry]:
        var sym_mode: Int
        try:
            sym_mode = Int(lstat(root_path).st_mode)
        except e:
            raise WalkError(False, String(e))
        var is_symlink = kind_of_mode(sym_mode) == FileKind.Symlink
        var ft = kind_of_mode(sym_mode)
        var dev: Int
        var ino: Int
        if self.follow_links and is_symlink:
            try:
                var t = stat(root_path)
                ft = kind_of_mode(Int(t.st_mode))
                dev = Int(t.st_dev)
                ino = Int(t.st_ino)
            except e2:
                raise WalkError(False, String(e2))
        else:
            try:
                var l = lstat(root_path)
                dev = Int(l.st_dev)
                ino = Int(l.st_ino)
            except e3:
                raise WalkError(False, String(e3))
        if self.should_descend(0, ft, is_symlink):
            self.has_deferred = True
            self.deferred = PendingDir(root_path, True, 1, True, dev, ino)
        if self.min_depth == 0:
            return DirEntry(root_path, ft, 0, is_symlink, self.follow_links)
        return None

    def resolve_child(mut self, path: String, depth: Int) raises WalkError -> Optional[DirEntry]:
        var raw_mode: Int
        try:
            raw_mode = Int(lstat(path).st_mode)
        except e:
            raise WalkError(False, String(e))
        var raw_type = kind_of_mode(raw_mode)
        var is_symlink = raw_type == FileKind.Symlink
        var ft = raw_type
        var has_id = False
        var dev = 0
        var ino = 0
        if self.follow_links and is_symlink:
            try:
                var t = stat(path)
                ft = kind_of_mode(Int(t.st_mode))
                dev = Int(t.st_dev)
                ino = Int(t.st_ino)
                has_id = True
            except e2:
                raise WalkError(False, String(e2))
        if self.should_descend(depth, ft, is_symlink):
            self.has_deferred = True
            self.deferred = PendingDir(path, depth < Int.max, depth + 1 if depth < Int.max else 0, has_id, dev, ino)
        if depth >= self.min_depth:
            return DirEntry(path, ft, depth, is_symlink, self.follow_links)
        return None

    def next(mut self) -> Optional[WalkItem]:
        self.has_last_error_path = False
        while True:
            if self.has_deferred:
                self.has_deferred = False
                var pending = self.deferred.copy()
                try:
                    var frame = self.open_pending(pending)
                    self.stack.append(frame^)
                except err:
                    self.last_error_path = pending.path
                    self.has_last_error_path = True
                    return WalkItem(err)
            if self.has_root:
                self.has_root = False
                var root_path = self.root
                try:
                    var r = self.resolve_root(root_path)
                    if r:
                        return WalkItem(r.value())
                    continue
                except err2:
                    self.last_error_path = root_path
                    self.has_last_error_path = True
                    return WalkItem(err2)
            if len(self.stack) == 0:
                return None
            var top = len(self.stack) - 1
            var depth = self.stack[top].depth
            if self.stack[top].idx >= len(self.stack[top].names):
                var popped = self.stack.pop()
                self.pop_ancestor(popped)
                continue
            var name = self.stack[top].names[self.stack[top].idx]
            self.stack[top].idx += 1
            var path = join_path(self.stack[top].dir_path, name)
            try:
                var r2 = self.resolve_child(path, depth)
                if r2:
                    return WalkItem(r2.value())
            except err3:
                self.last_error_path = path
                self.has_last_error_path = True
                return WalkItem(err3)


trait EntryPredicate(Movable, Deinitable):
    def keep(mut self, entry: DirEntry) -> Bool:
        ...


struct FilterEntry[P: EntryPredicate]:
    """Directories rejected by the predicate are neither yielded nor opened."""

    var iter: WalkIter
    var predicate: Self.P

    def __init__(out self, var iter: WalkIter, var predicate: Self.P):
        self.iter = iter^
        self.predicate = predicate^

    def next(mut self) -> Optional[WalkItem]:
        while True:
            var item = self.iter.next()
            if not item:
                return None
            if item.value().is_err:
                return item^
            if self.predicate.keep(item.value().entry):
                return item^
            self.iter.has_deferred = False
