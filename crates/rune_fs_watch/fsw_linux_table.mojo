# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fs-watch/src/linux/table.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Watch-descriptor registry for the Linux inotify backend (fsw_linux.mojo): several path aliases
per inotify wd (same-inode symlinks), recursive root repair, intra-tree subtree renames, and
moved-out subtree retirement.

Deviations from Rust: HashMap/HashSet become parallel Lists searched linearly (iteration order is
insertion order). Functions that can fail return an errno Int (0 = ok) instead of io::Error.
"""

from std.ffi import external_call
from std.os import listdir, lstat, stat
from rune_objc.runtime.mod import cstr, free, read_cstr
from rune_fs_watch.fsw_event import EventKind, RecursiveMode, WatchEvent, WatchError, path_parts
from rune_fs_watch.fsw_poll import path_cmp, path_eq, path_starts_with
from rune_fs_watch.fsw_walk import FileKind, WalkDir, WalkIter, DirEntry

comptime IN_MODIFY = 0x2
comptime IN_ATTRIB = 0x4
comptime IN_CLOSE_WRITE = 0x8
comptime IN_MOVED_FROM = 0x40
comptime IN_MOVED_TO = 0x80
comptime IN_CREATE = 0x100
comptime IN_DELETE = 0x200
comptime IN_DELETE_SELF = 0x400
comptime IN_MOVE_SELF = 0x800
comptime IN_ONLYDIR = 0x01000000
comptime IN_DONT_FOLLOW = 0x02000000
comptime IN_EXCL_UNLINK = 0x04000000
comptime BASE_MASK = IN_CREATE | IN_DELETE | IN_DELETE_SELF | IN_MODIFY | IN_CLOSE_WRITE | IN_ATTRIB | IN_MOVED_FROM | IN_MOVED_TO | IN_MOVE_SELF | IN_EXCL_UNLINK
comptime SUBDIR_MASK = BASE_MASK | IN_ONLYDIR | IN_DONT_FOLLOW
comptime FOLLOW_SUBDIR_MASK = BASE_MASK | IN_ONLYDIR
comptime ENOENT = 2
comptime ENOTDIR = 20
comptime ELOOP = 40

comptime ACT_DESCEND = 0
comptime ACT_ALIAS_ONLY = 1
comptime ACT_SKIP = 2


def os_error_code(path: String) -> Int:
    """errno after a failed inotify_add_watch(path), recovered from stat(2)'s error text
    ("... (os error N)"); EIO (5) when stat succeeds or its text has no code. Avoids a second
    errno symbol in the module (the stdlib declares __error with its own signature)."""
    try:
        _ = stat(path)
    except e:
        var b = String(e).as_bytes()
        var found = String(e).find("(os error ")
        if found:
            var i = found.value() + 10
            var code = 0
            var any = False
            while i < len(b) and b[i] >= 48 and b[i] <= 57:
                code = code * 10 + (Int(b[i]) - 48)
                any = True
                i += 1
            if any:
                return code
    return 5


def strerror_text(code: Int) -> String:
    return "os error " + String(code)


def canonical_path(path: String) raises -> String:
    """realpath(3); raises on failure."""
    var c = cstr(path)
    var r = external_call["realpath", Int](c.unsafe_ptr(), Int(0))
    if r == 0:
        raise Error("realpath failed for " + path)
    var out = read_cstr(r)
    free(r)
    return out^


def parent_of(p: String) -> Tuple[Bool, String]:
    """Path::parent: (False, "") for the root or an empty path."""
    if p.byte_length() == 0 or p == "/":
        return (False, String())
    var b = p.as_bytes()
    var last = -1
    for i in range(len(b)):
        if b[i] == 47:
            last = i
    if last < 0:
        return (True, String())
    if last == 0:
        return (True, String("/"))
    return (True, String(p[byte=0:last]))


def join_rel(base: String, rel: String) -> String:
    if rel.byte_length() == 0:
        return base
    if base.byte_length() == 0:
        return rel
    if base.endswith("/"):
        return base + rel
    return base + "/" + rel


def strip_prefix(path: String, prefix: String) -> Tuple[Bool, String]:
    """Path::strip_prefix (component-wise): (True, relative path) when prefix matches."""
    var pp = path_parts(path)
    var pr = path_parts(prefix)
    if len(pr) > len(pp):
        return (False, String())
    for i in range(len(pr)):
        if pp[i] != pr[i]:
            return (False, String())
    var out = String()
    for i in range(len(pr), len(pp)):
        if out.byte_length() > 0:
            out += "/"
        out += pp[i]
    return (True, out)


def is_ignorable_errno(code: Int, follow: Bool) -> Bool:
    return code == ENOENT or code == ENOTDIR or (follow and code == ELOOP)


@fieldwise_init
struct Alias(Copyable, Movable):
    var path: String
    var recursive: Bool
    var generation: Int


@fieldwise_init
struct Target(Copyable, Movable):
    var path: String
    var recursive: Bool


@fieldwise_init
struct VisitedEntry(Copyable, Movable):
    var path: String
    var recursive: Bool


struct VisitedMap(Movable):
    """HashMap<canonical PathBuf, Vec<VisitedEntry>> as parallel lists; `on` is false when
    symlinks are not followed (the Rust Option is None)."""

    var on: Bool
    var canons: List[String]
    var entries: List[List[VisitedEntry]]

    def __init__(out self, on: Bool):
        self.on = on
        self.canons = List[String]()
        self.entries = List[List[VisitedEntry]]()

    def record(mut self, canon: String, path: String, recursive: Bool):
        var idx = -1
        for i in range(len(self.canons)):
            if self.canons[i] == canon:
                idx = i
                break
        if idx < 0:
            self.canons.append(canon)
            self.entries.append(List[VisitedEntry]())
            idx = len(self.canons) - 1
        for j in range(len(self.entries[idx])):
            if self.entries[idx][j].path == path:
                self.entries[idx][j].recursive = self.entries[idx][j].recursive or recursive
                return
        self.entries[idx].append(VisitedEntry(path, recursive))


struct Classified(Copyable, Movable):
    var action: Int
    var source: String
    var canon: String
    var has_canon: Bool

    def __init__(out self, action: Int, source: String, canon: String, has_canon: Bool):
        self.action = action
        self.source = source
        self.canon = canon
        self.has_canon = has_canon


def classify_follow_dir(visited: VisitedMap, path: String) -> Classified:
    """classify_follow_dir: Descend (with the canonical path to record), AliasOnly (clone from the
    recursive alias `source`), or Skip (ancestor cycle, or unresolvable)."""
    if not visited.on:
        return Classified(ACT_DESCEND, String(), String(), False)
    var cp: String
    try:
        cp = canonical_path(path)
    except:
        return Classified(ACT_SKIP, String(), String(), False)
    var seen = -1
    for i in range(len(visited.canons)):
        if visited.canons[i] == cp:
            seen = i
            break
    if seen < 0:
        return Classified(ACT_DESCEND, String(), cp, True)
    for e in visited.entries[seen]:
        if path_starts_with(path, e.path) and (not path_eq(path, e.path) or e.recursive):
            return Classified(ACT_SKIP, String(), String(), False)
    var best = -1
    for j in range(len(visited.entries[seen])):
        if visited.entries[seen][j].recursive:
            if best < 0 or path_cmp(visited.entries[seen][j].path, visited.entries[seen][best].path) < 0:
                best = j
    if best >= 0:
        return Classified(ACT_ALIAS_ONLY, visited.entries[seen][best].path, String(), False)
    return Classified(ACT_DESCEND, String(), cp, True)


struct WwdOutcome(Copyable, Movable):
    """watch_walk_dir result: kind 0 = Ok(true), 1 = Ok(false), 2 = Err(errno)."""

    var kind: Int
    var errno: Int

    def __init__(out self, kind: Int, errno: Int):
        self.kind = kind
        self.errno = errno


def coverage(path: String, roots: List[String], modes: List[Bool]) -> Tuple[Bool, Bool]:
    """(covered, recursive) for path against the root list (modes True = Recursive)."""
    var covered = False
    var recursive = False
    for i in range(len(roots)):
        if path_eq(path, roots[i]):
            covered = True
            if modes[i]:
                recursive = True
        elif modes[i] and path_starts_with(path, roots[i]):
            covered = True
            recursive = True
    return (covered, recursive)


struct WatchTable(Movable):
    var root_paths: List[String]
    var root_recursive: List[Bool]
    var wd_ids: List[Int]
    var wd_aliases: List[List[Alias]]
    var key_paths: List[String]
    var key_wds: List[Int]
    var next_generation: Int
    var follow_symlinks: Bool

    def __init__(out self, follow_symlinks: Bool):
        self.root_paths = List[String]()
        self.root_recursive = List[Bool]()
        self.wd_ids = List[Int]()
        self.wd_aliases = List[List[Alias]]()
        self.key_paths = List[String]()
        self.key_wds = List[Int]()
        self.next_generation = 0
        self.follow_symlinks = follow_symlinks

    # ---- small indexed helpers -------------------------------------------------------------

    def _wd_index(self, wd: Int) -> Int:
        for i in range(len(self.wd_ids)):
            if self.wd_ids[i] == wd:
                return i
        return -1

    def _key_index(self, path: String) -> Int:
        for i in range(len(self.key_paths)):
            if self.key_paths[i] == path:
                return i
        return -1

    def _root_index(self, path: String) -> Int:
        for i in range(len(self.root_paths)):
            if self.root_paths[i] == path:
                return i
        return -1

    def _key_set(mut self, path: String, wd: Int):
        var i = self._key_index(path)
        if i >= 0:
            self.key_wds[i] = wd
        else:
            self.key_paths.append(path)
            self.key_wds.append(wd)

    def _key_remove(mut self, path: String):
        var i = self._key_index(path)
        if i >= 0:
            _ = self.key_paths.pop(i)
            _ = self.key_wds.pop(i)

    def has_watch_path(self, path: String) -> Bool:
        return self._key_index(path) >= 0

    def generation(self) -> Int:
        return self.next_generation

    def resolve_targets(self, wd: Int, name: String) -> List[Target]:
        var out = List[Target]()
        var idx = self._wd_index(wd)
        if idx < 0:
            return out^
        var is_empty = name.byte_length() == 0
        for a in self.wd_aliases[idx]:
            var full = a.path if is_empty else join_rel(a.path, name)
            out.append(Target(full, a.recursive))
        return out^

    # ---- registration ----------------------------------------------------------------------

    def add_root(mut self, fd: Int, path: String, recursive_mode: Bool) raises:
        """add_root: registers path (and its children when recursive), prunes uncovered aliases."""
        var ri = self._root_index(path)
        var had_prev = ri >= 0
        var prev_mode = False
        if had_prev:
            prev_mode = self.root_recursive[ri]
            _ = self.root_paths.pop(ri)
            _ = self.root_recursive.pop(ri)
        var err = self.add_watch_single(fd, path, recursive_mode, True)
        if err != 0:
            if had_prev:
                self.root_paths.append(path)
                self.root_recursive.append(prev_mode)
            self.prune_uncovered(fd)
            raise WatchError.io(strerror_text(err))
        if recursive_mode:
            var e2 = self.walk_recursive_children(fd, path, True)
            if e2 != 0:
                if had_prev:
                    self.root_paths.append(path)
                    self.root_recursive.append(prev_mode)
                self.prune_uncovered(fd)
                raise WatchError.io(strerror_text(e2))
        self.root_paths.append(path)
        self.root_recursive.append(recursive_mode)
        self.prune_uncovered(fd)

    def walk_recursive_children(mut self, fd: Int, root: String, stop_on_error: Bool) -> Int:
        """Returns 0 or the errno of the first failure when stop_on_error is set."""
        var names: List[String]
        try:
            names = listdir(root)
        except:
            return 0
        var visited = VisitedMap(self.follow_symlinks)
        if self.follow_symlinks:
            try:
                visited.record(canonical_path(root), root, True)
            except:
                pass
        for name in names:
            var child = join_rel(root, name)
            var child_is_dir: Bool
            try:
                var l = lstat(child)
                var ft_symlink = (Int(l.st_mode) & 0o170000) == 0o120000
                var real_dir = (Int(l.st_mode) & 0o170000) == 0o040000
                if self.follow_symlinks and ft_symlink:
                    child_is_dir = (Int(stat(child).st_mode) & 0o170000) == 0o040000
                else:
                    child_is_dir = real_dir and not ft_symlink
            except:
                child_is_dir = False
            if not child_is_dir:
                continue
            var it = WalkDir(child).with_follow_links(self.follow_symlinks).iter()
            while True:
                var item = it.next()
                if not item:
                    break
                if item.value().is_err:
                    continue
                var entry = item.value().entry.copy()
                if entry.file_type != FileKind.Dir or (not self.follow_symlinks and entry.is_symlink):
                    continue
                var out = self.watch_walk_dir(fd, it, visited, entry.path)
                if out.kind == 2 and stop_on_error:
                    return out.errno
        return 0

    def watch_walk_dir(mut self, fd: Int, mut it: WalkIter, mut visited: VisitedMap, path: String) -> WwdOutcome:
        var cls = classify_follow_dir(visited, path)
        var action = cls.action
        var source = cls.source
        var canon = cls.canon
        var has_canon = cls.has_canon
        if action == ACT_SKIP:
            it.skip_current_dir()
            return WwdOutcome(1, 0)
        var skipped = False
        var clone_source = action == ACT_ALIAS_ONLY
        if clone_source:
            it.skip_current_dir()
            skipped = True
        var err = self.add_watch_single(fd, path, True, False)
        if err == 0:
            if clone_source:
                self.clone_descendant_aliases(source, path)
            elif visited.on and has_canon:
                visited.record(canon, path, True)
            return WwdOutcome(0, 0)
        if is_ignorable_errno(err, self.follow_symlinks):
            if not skipped:
                it.skip_current_dir()
            return WwdOutcome(0, 0)
        if visited.on and has_canon:
            visited.record(canon, path, True)
        return WwdOutcome(2, err)

    def remove_root(mut self, fd: Int, path: String) raises:
        var ri = self._root_index(path)
        if ri < 0:
            raise WatchError.watch_not_found(path)
        _ = self.root_paths.pop(ri)
        _ = self.root_recursive.pop(ri)
        self.prune_uncovered(fd)

    def add_watch_single(mut self, fd: Int, path: String, is_recursive: Bool, is_root: Bool) -> Int:
        """inotify_add_watch plus alias bookkeeping. Returns 0 or errno."""
        var mask = BASE_MASK
        if not is_root:
            mask = FOLLOW_SUBDIR_MASK if self.follow_symlinks else SUBDIR_MASK
        var c = cstr(path)
        var wd = Int(external_call["inotify_add_watch", Int32](Int32(fd), c.unsafe_ptr(), UInt32(mask)))
        if wd < 0:
            return os_error_code(path)
        var old = self._key_index(path)
        if old >= 0 and self.key_wds[old] != wd:
            self.detach_alias(fd, self.key_wds[old], path)
        self.next_generation = self.next_generation + 1
        var cur_gen = self.next_generation
        var wi = self._wd_index(wd)
        if wi < 0:
            self.wd_ids.append(wd)
            self.wd_aliases.append(List[Alias]())
            wi = len(self.wd_ids) - 1
        var found = False
        for k in range(len(self.wd_aliases[wi])):
            if self.wd_aliases[wi][k].path == path:
                self.wd_aliases[wi][k].recursive = self.wd_aliases[wi][k].recursive or is_recursive
                self.wd_aliases[wi][k].generation = cur_gen
                found = True
                break
        if not found:
            self.wd_aliases[wi].append(Alias(path, is_recursive, cur_gen))
        self._key_set(path, wd)
        return 0

    def detach_alias(mut self, fd: Int, wd: Int, path: String):
        var wi = self._wd_index(wd)
        var should_remove = False
        if wi >= 0:
            var kept = List[Alias]()
            for a in self.wd_aliases[wi]:
                if a.path != path:
                    kept.append(a.copy())
            self.wd_aliases[wi] = kept^
            should_remove = len(self.wd_aliases[wi]) == 0
        var ki = self._key_index(path)
        if ki >= 0 and self.key_wds[ki] == wd:
            self._key_remove(path)
        if should_remove:
            _ = self.wd_ids.pop(wi)
            _ = self.wd_aliases.pop(wi)
            _ = external_call["inotify_rm_watch", Int32](Int32(fd), Int32(wd))

    def register_recursive_tree(mut self, fd: Int, dir: String, mut events: List[WatchEvent]) -> Bool:
        """Registers dir and its non-symlink descendants, emitting Create for entries below dir.
        Returns True when a non-transient error prevented full registration."""
        var failed = False
        var visited = VisitedMap(self.follow_symlinks)
        if self.follow_symlinks:
            for r in range(len(self.root_paths)):
                var root = self.root_paths[r]
                if self.has_watch_path(root):
                    try:
                        var cr = canonical_path(root)
                        var cov = coverage(root, self.root_paths, self.root_recursive)
                        visited.record(cr, root, cov[1])
                    except:
                        pass
            var cur = parent_of(dir)
            while cur[0]:
                var parent = cur[1]
                var ki = self._key_index(parent)
                if ki >= 0:
                    try:
                        var cp = canonical_path(parent)
                        var rec = False
                        var wi = self._wd_index(self.key_wds[ki])
                        if wi >= 0:
                            for a in self.wd_aliases[wi]:
                                if a.path == parent and a.recursive:
                                    rec = True
                        visited.record(cp, parent, rec)
                    except:
                        pass
                cur = parent_of(parent)
        var it = WalkDir(dir).with_follow_links(self.follow_symlinks).iter()
        while True:
            var item = it.next()
            if not item:
                break
            if item.value().is_err:
                var err = item.value().err.copy()
                var is_cycle = self.follow_symlinks and err.other
                if not err.not_found and not is_cycle:
                    failed = True
                continue
            var entry = item.value().entry.copy()
            var skip_push = False
            if entry.file_type == FileKind.Dir and (self.follow_symlinks or not entry.is_symlink):
                var out = self.watch_walk_dir(fd, it, visited, entry.path)
                if out.kind == 1:
                    skip_push = True
                elif out.kind == 2:
                    failed = True
            if skip_push:
                continue
            if entry.depth > 0:
                var ev_paths: List[String] = [entry.path]
                events.append(WatchEvent(EventKind.Create, ev_paths))
        return failed

    def repair_recursive_roots(mut self, fd: Int):
        var roots = List[String]()
        for i in range(len(self.root_paths)):
            if self.root_recursive[i]:
                roots.append(self.root_paths[i])
        for root in roots:
            if self.add_watch_single(fd, root, True, True) != 0:
                continue
            _ = self.walk_recursive_children(fd, root, False)

    def relocate_moved_subtree(
        mut self, fd: Int, from_paths: List[String], targets: List[Target], move_generation: Int
    ) -> List[String]:
        """Relocates aliases matching from_paths (generation <= move_generation) onto the recursive
        targets after a paired rename. Returns recursive destinations still to register."""
        var src_wd = List[Int]()
        var src_rel = List[String]()
        var had_recursive_source = False
        for wi in range(len(self.wd_ids)):
            var wd = self.wd_ids[wi]
            for alias in self.wd_aliases[wi]:
                if alias.generation > move_generation:
                    continue
                for from_path in from_paths:
                    var sp = strip_prefix(alias.path, from_path)
                    if sp[0]:
                        var rel = sp[1]
                        if alias.recursive and rel.byte_length() == 0:
                            had_recursive_source = True
                        var dup = False
                        for k in range(len(src_wd)):
                            if src_wd[k] == wd and src_rel[k] == rel:
                                dup = True
                                break
                        if not dup:
                            src_wd.append(wd)
                            src_rel.append(rel)
        # attachments: (wd, dest) for each recursive target and each source (wd, rel)
        var att_wd = List[Int]()
        var att_path = List[String]()
        var preserved_wd = List[Int]()
        var preserved_path = List[String]()
        for t in targets:
            if not t.recursive:
                continue
            for k in range(len(src_wd)):
                var dest = t.path if src_rel[k].byte_length() == 0 else join_rel(t.path, src_rel[k])
                var seen = False
                for p in range(len(preserved_wd)):
                    if preserved_wd[p] == src_wd[k] and preserved_path[p] == dest:
                        seen = True
                        break
                if not seen:
                    preserved_wd.append(src_wd[k])
                    preserved_path.append(dest)
                    att_wd.append(src_wd[k])
                    att_path.append(dest)
        # displaced aliases at or under a target, not roots and not preserved
        var disp_wd = List[Int]()
        var disp_path = List[String]()
        for wi in range(len(self.wd_ids)):
            var wd = self.wd_ids[wi]
            for alias in self.wd_aliases[wi]:
                var under = False
                for t in targets:
                    if path_starts_with(alias.path, t.path):
                        under = True
                        break
                if not under or self._root_index(alias.path) >= 0:
                    continue
                var kept = False
                for p in range(len(preserved_wd)):
                    if preserved_wd[p] == wd and preserved_path[p] == alias.path:
                        kept = True
                        break
                if not kept:
                    disp_wd.append(wd)
                    disp_path.append(alias.path)
        self.detach_alias_batch(fd, disp_wd, disp_path)
        if len(att_wd) > 0:
            self.next_generation = max(self.next_generation, move_generation) + 1
            var cur_gen = self.next_generation
            for k in range(len(att_wd)):
                var wd = att_wd[k]
                var dest = att_path[k]
                var ki = self._key_index(dest)
                if ki >= 0 and self.key_wds[ki] != wd:
                    self.detach_alias(fd, self.key_wds[ki], dest)
                var wi = self._wd_index(wd)
                if wi < 0:
                    self.wd_ids.append(wd)
                    self.wd_aliases.append(List[Alias]())
                    wi = len(self.wd_ids) - 1
                var found = False
                for j in range(len(self.wd_aliases[wi])):
                    if self.wd_aliases[wi][j].path == dest:
                        self.wd_aliases[wi][j].recursive = True
                        self.wd_aliases[wi][j].generation = cur_gen
                        found = True
                        break
                if not found:
                    self.wd_aliases[wi].append(Alias(dest, True, cur_gen))
                self._key_set(dest, wd)
        for from_path in from_paths:
            self.retire_subtree_inner(fd, from_path, move_generation, True)
        var out = List[String]()
        if not had_recursive_source:
            for t in targets:
                if t.recursive:
                    out.append(t.path)
        return out^

    def retire_subtree(mut self, fd: Int, moved_dir: String, move_generation: Int):
        self.retire_subtree_inner(fd, moved_dir, move_generation, False)

    def retire_subtree_inner(mut self, fd: Int, moved_dir: String, move_generation: Int, include_roots: Bool):
        var wds = List[Int]()
        var paths = List[String]()
        for wi in range(len(self.wd_ids)):
            for alias in self.wd_aliases[wi]:
                if path_starts_with(alias.path, moved_dir) and alias.generation <= move_generation:
                    if include_roots or self._root_index(alias.path) < 0:
                        wds.append(self.wd_ids[wi])
                        paths.append(alias.path)
        self.detach_alias_batch(fd, wds, paths)

    def remove_ignored(mut self, wd: Int):
        var wi = self._wd_index(wd)
        if wi < 0:
            return
        var mine = List[String]()
        for alias in self.wd_aliases[wi]:
            mine.append(alias.path)
        for p in mine:
            var ki = self._key_index(p)
            if ki >= 0 and self.key_wds[ki] == wd:
                self._key_remove(p)
        _ = self.wd_ids.pop(wi)
        _ = self.wd_aliases.pop(wi)

    def detach_alias_batch(mut self, fd: Int, wds: List[Int], paths: List[String]):
        if len(wds) == 0:
            return
        if self.follow_symlinks:
            self.reparent_surviving_descendants(wds, paths)
        for k in range(len(wds)):
            self.detach_alias(fd, wds[k], paths[k])

    def _detaching(self, wds: List[Int], paths: List[String], wd: Int, path: String) -> Bool:
        for k in range(len(wds)):
            if wds[k] == wd and paths[k] == path:
                return True
        return False

    def reparent_surviving_descendants(mut self, wds: List[Int], paths: List[String]):
        var rep_from = List[String]()
        var rep_to = List[String]()
        for k in range(len(wds)):
            var wi = self._wd_index(wds[k])
            if wi < 0:
                continue
            var found = False
            var smallest = String()
            for alias in self.wd_aliases[wi]:
                if (
                    alias.recursive
                    and not self._detaching(wds, paths, wds[k], alias.path)
                    and not path_starts_with(alias.path, paths[k])
                    and not path_starts_with(paths[k], alias.path)
                ):
                    if not found or path_cmp(alias.path, smallest) < 0:
                        smallest = alias.path
                        found = True
            if found:
                rep_from.append(paths[k])
                rep_to.append(smallest)
        if len(rep_from) == 0:
            return
        var re_wd = List[Int]()
        var re_path = List[String]()
        for k in range(len(wds)):
            var wi = self._wd_index(wds[k])
            if wi < 0:
                continue
            var was_recursive = False
            for alias in self.wd_aliases[wi]:
                if alias.path == paths[k] and alias.recursive:
                    was_recursive = True
            if not was_recursive:
                continue
            var other = False
            for alias in self.wd_aliases[wi]:
                if alias.recursive and not self._detaching(wds, paths, wds[k], alias.path):
                    other = True
            if other:
                continue
            var best_len = -1
            var best_idx = -1
            var best_rel = String()
            for r in range(len(rep_from)):
                var sp = strip_prefix(paths[k], rep_from[r])
                if not sp[0] or sp[1].byte_length() == 0:
                    continue
                var l = rep_from[r].byte_length()
                if l >= best_len:
                    best_len = l
                    best_idx = r
                    best_rel = sp[1]
            if best_idx >= 0:
                var dest = join_rel(rep_to[best_idx], best_rel)
                var ki = self._key_index(dest)
                var free_slot = ki < 0 or self.key_wds[ki] == wds[k]
                if free_slot and not self._detaching(wds, paths, wds[k], dest):
                    re_wd.append(wds[k])
                    re_path.append(dest)
        self.attach_recursive_aliases(re_wd, re_path)

    def clone_descendant_aliases(mut self, source: String, dest_root: String):
        var att_wd = List[Int]()
        var att_path = List[String]()
        for wi in range(len(self.wd_ids)):
            var wd = self.wd_ids[wi]
            for alias in self.wd_aliases[wi]:
                if not alias.recursive:
                    continue
                var sp = strip_prefix(alias.path, source)
                if not sp[0] or sp[1].byte_length() == 0:
                    continue
                var dest = join_rel(dest_root, sp[1])
                var ki = self._key_index(dest)
                if ki >= 0 and self.key_wds[ki] != wd:
                    continue
                var blocked = False
                for a in self.wd_aliases[wi]:
                    if path_starts_with(dest, a.path) and (not path_eq(a.path, dest) or a.recursive):
                        blocked = True
                        break
                if blocked:
                    continue
                att_wd.append(wd)
                att_path.append(dest)
        self.attach_recursive_aliases(att_wd, att_path)

    def attach_recursive_aliases(mut self, wds: List[Int], paths: List[String]):
        if len(wds) == 0:
            return
        self.next_generation = self.next_generation + 1
        var cur_gen = self.next_generation
        for k in range(len(wds)):
            var wd = wds[k]
            var dest = paths[k]
            var ki = self._key_index(dest)
            if ki >= 0 and self.key_wds[ki] != wd:
                continue
            var wi = self._wd_index(wd)
            if wi < 0:
                self.wd_ids.append(wd)
                self.wd_aliases.append(List[Alias]())
                wi = len(self.wd_ids) - 1
            var found = False
            for j in range(len(self.wd_aliases[wi])):
                if self.wd_aliases[wi][j].path == dest:
                    self.wd_aliases[wi][j].recursive = True
                    self.wd_aliases[wi][j].generation = cur_gen
                    found = True
                    break
            if not found:
                self.wd_aliases[wi].append(Alias(dest, True, cur_gen))
            self._key_set(dest, wd)

    def prune_uncovered(mut self, fd: Int):
        var wds = List[Int]()
        var paths = List[String]()
        for wi in range(len(self.wd_ids)):
            for j in range(len(self.wd_aliases[wi])):
                var cov = coverage(self.wd_aliases[wi][j].path, self.root_paths, self.root_recursive)
                if cov[0]:
                    self.wd_aliases[wi][j].recursive = cov[1]
                else:
                    wds.append(self.wd_ids[wi])
                    paths.append(self.wd_aliases[wi][j].path)
        self.detach_alias_batch(fd, wds, paths)
