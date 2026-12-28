# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fs-watch/src/linux/table.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unit tests of the Linux watch table (table.rs tests module). The fd argument is -1 as in Rust:
inotify_rm_watch(-1) fails harmlessly. Runs only on Linux; other platforms return at once."""

from std.ffi import external_call
from std.sys import CompilationTarget
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_objc.runtime.mod import cstr
from rune_fs_watch.fsw_event import RecursiveMode
from rune_fs_watch.fsw_linux_table import (
    Alias, Target, VisitedMap, WatchTable, ACT_ALIAS_ONLY, ACT_DESCEND, ACT_SKIP,
    canonical_path, classify_follow_dir,
)

comptime TMP_BASE = "scratch/step142b/tmp"


def shell(cmd: String):
    var c = cstr(cmd)
    _ = external_call["system", Int32](c.unsafe_ptr())


def insert_alias(mut t: WatchTable, wd: Int, path: String, rec: Bool, gen: Int):
    var wi = t._wd_index(wd)
    if wi < 0:
        t.wd_ids.append(wd)
        t.wd_aliases.append(List[Alias]())
        wi = len(t.wd_ids) - 1
    t.wd_aliases[wi].append(Alias(path, rec, gen))
    t._key_set(path, wd)


def set_root(mut t: WatchTable, path: String, rec: Bool):
    var idx = t._root_index(path)
    if idx >= 0:
        t.root_recursive[idx] = rec
    else:
        t.root_paths.append(path)
        t.root_recursive.append(rec)


def root_mode(t: WatchTable, path: String) -> Int:
    """-1 not a root, 0 non-recursive, 1 recursive."""
    var idx = t._root_index(path)
    if idx < 0:
        return -1
    return 1 if t.root_recursive[idx] else 0


def wd_of(t: WatchTable, path: String) -> Int:
    """Looks path up in path_to_wd; returns -1 when absent."""
    var ki = t._key_index(path)
    if ki < 0:
        return -1
    return t.key_wds[ki]


def resolve_str(t: WatchTable, wd: Int, name: String) -> String:
    var out = String()
    for tg in t.resolve_targets(wd, name):
        if out.byte_length() > 0:
            out += ";"
        out += tg.path + "|" + ("1" if tg.recursive else "0")
    return out


def all_gen_above(t: WatchTable, wd: Int, g: Int) -> Bool:
    var wi = t._wd_index(wd)
    if wi < 0:
        return False
    for a in t.wd_aliases[wi]:
        if a.generation <= g:
            return False
    return True


def no_targets(to: List[String]) -> Bool:
    return len(to) == 0


def test_relocate_moved_subtree_detaches_displaced_preserves_newer_and_handles_aliases() raises:
    comptime if not CompilationTarget.is_linux():
        return
    var t = WatchTable(False)
    set_root(t, "/r", True)
    set_root(t, "/r/pinned", False)
    insert_alias(t, 1, "/r/src", True, 1)
    insert_alias(t, 2, "/r/src/child", True, 2)
    insert_alias(t, 3, "/r/dst", True, 3)
    insert_alias(t, 4, "/r/dst/stale", True, 4)
    insert_alias(t, 5, "/r/src/recreated", True, 10)
    t.next_generation = 10
    var from1: List[String] = ["/r/src"]
    var tg1: List[Target] = [Target("/r/dst", True)]
    var to = t.relocate_moved_subtree(-1, from1, tg1, 4)
    assert_true(no_targets(to))
    assert_false(t.has_watch_path("/r/src"))
    assert_false(t.has_watch_path("/r/src/child"))
    assert_false(t.has_watch_path("/r/dst/stale"))
    assert_true(t._wd_index(3) < 0)
    assert_true(t._wd_index(4) < 0)
    assert_equal(resolve_str(t, 1, "f"), "/r/dst/f|1")
    assert_equal(resolve_str(t, 2, "g"), "/r/dst/child/g|1")
    assert_true(all_gen_above(t, 1, 4))
    assert_true(all_gen_above(t, 2, 4))
    assert_equal(wd_of(t, "/r/src/recreated"), 5)
    assert_false(t.has_watch_path("/r/dst/recreated"))

    var move_gen = t.generation()
    var from2: List[String] = ["/r/dst"]
    var tg2: List[Target] = [Target("/r/dst", True)]
    to = t.relocate_moved_subtree(-1, from2, tg2, move_gen)
    assert_true(no_targets(to))
    assert_equal(wd_of(t, "/r/dst"), 1)
    assert_true(all_gen_above(t, 1, move_gen))

    insert_alias(t, 6, "/r/pinned", False, 20)
    insert_alias(t, 7, "/r/moving", True, 21)
    t.next_generation = 21
    var from3: List[String] = ["/r/moving"]
    var tg3: List[Target] = [Target("/r/pinned", False)]
    to = t.relocate_moved_subtree(-1, from3, tg3, 21)
    assert_true(no_targets(to))
    assert_true(t._wd_index(7) < 0)
    assert_equal(wd_of(t, "/r/pinned"), 6)

    insert_alias(t, 8, "/a/s", True, 22)
    insert_alias(t, 8, "/b/s", True, 22)
    t.next_generation = 22
    var from4: List[String] = ["/a/s", "/b/s"]
    var tg4: List[Target] = [Target("/a/t", True), Target("/b/t", True)]
    to = t.relocate_moved_subtree(-1, from4, tg4, 22)
    assert_true(no_targets(to))
    assert_false(t.has_watch_path("/a/s"))
    assert_false(t.has_watch_path("/b/s"))
    assert_equal(wd_of(t, "/a/t"), 8)
    assert_equal(wd_of(t, "/b/t"), 8)

    var from5: List[String] = ["/unwatched/dir"]
    var tg5: List[Target] = [Target("/r/new_rec", True), Target("/r/new_flat", False)]
    to = t.relocate_moved_subtree(-1, from5, tg5, 23)
    assert_equal(len(to), 1)
    assert_equal(to[0], "/r/new_rec")


def test_relocate_moved_subtree_requests_registration_without_recursive_source_root() raises:
    comptime if not CompilationTarget.is_linux():
        return
    var t = WatchTable(False)
    set_root(t, "/r", True)
    set_root(t, "/flat/src", False)
    insert_alias(t, 1, "/flat/src", False, 1)
    t.next_generation = 1
    var from1: List[String] = ["/flat/src"]
    var tg1: List[Target] = [Target("/r/dst", True), Target("/flat/dst", False)]
    var to = t.relocate_moved_subtree(-1, from1, tg1, 1)
    assert_equal(len(to), 1)
    assert_equal(to[0], "/r/dst")
    assert_false(t.has_watch_path("/flat/src"))
    assert_equal(resolve_str(t, 1, "f"), "/r/dst/f|1")
    assert_equal(root_mode(t, "/flat/src"), 0)

    insert_alias(t, 2, "/flat/partial/child", True, 5)
    t.next_generation = 5
    var from2: List[String] = ["/flat/partial"]
    var tg2: List[Target] = [Target("/r/partial_dst", True)]
    to = t.relocate_moved_subtree(-1, from2, tg2, 5)
    assert_equal(len(to), 1)
    assert_equal(to[0], "/r/partial_dst")
    assert_false(t.has_watch_path("/flat/partial/child"))
    assert_equal(resolve_str(t, 2, "g"), "/r/partial_dst/child/g|1")


def test_relocate_moved_subtree_detaches_explicit_root_source_aliases() raises:
    comptime if not CompilationTarget.is_linux():
        return
    var t = WatchTable(False)
    set_root(t, "/r", True)
    set_root(t, "/r/src", True)
    set_root(t, "/r/src/sub", False)
    insert_alias(t, 1, "/r/src", True, 1)
    insert_alias(t, 2, "/r/src/sub", True, 1)
    t.next_generation = 1
    var from1: List[String] = ["/r/src"]
    var tg1: List[Target] = [Target("/r/dst", True)]
    var to = t.relocate_moved_subtree(-1, from1, tg1, 1)
    assert_true(no_targets(to))
    assert_false(t.has_watch_path("/r/src"))
    assert_false(t.has_watch_path("/r/src/sub"))
    assert_equal(resolve_str(t, 1, "f"), "/r/dst/f|1")
    assert_equal(resolve_str(t, 2, "g"), "/r/dst/sub/g|1")
    assert_equal(root_mode(t, "/r/src"), 1)
    assert_equal(root_mode(t, "/r/src/sub"), 0)

    set_root(t, "/r/dst", True)
    var move_gen = t.generation()
    var from2: List[String] = ["/r/dst"]
    var tg2: List[Target] = [Target("/r/dst", True)]
    to = t.relocate_moved_subtree(-1, from2, tg2, move_gen)
    assert_true(no_targets(to))
    assert_equal(wd_of(t, "/r/dst"), 1)

    t.retire_subtree(-1, "/r/dst", t.generation())
    assert_equal(wd_of(t, "/r/dst"), 1)


def test_dual_symlink_aliases_keep_wd_and_descendants_until_last_alias_removed() raises:
    comptime if not CompilationTarget.is_linux():
        return
    var t = WatchTable(True)
    set_root(t, "/r", True)
    insert_alias(t, 1, "/r", True, 1)
    insert_alias(t, 2, "/r/link_a", True, 2)
    insert_alias(t, 2, "/r/link_b", True, 3)
    insert_alias(t, 3, "/r/link_a/nested", True, 4)
    t.next_generation = 4

    var gen1 = t.generation()
    t.retire_subtree(-1, "/r/link_a", gen1)
    assert_false(t.has_watch_path("/r/link_a"))
    assert_false(t.has_watch_path("/r/link_a/nested"))
    assert_equal(wd_of(t, "/r/link_b"), 2)
    assert_equal(wd_of(t, "/r/link_b/nested"), 3)
    assert_equal(resolve_str(t, 2, "a.txt"), "/r/link_b/a.txt|1")
    assert_equal(resolve_str(t, 3, "b.txt"), "/r/link_b/nested/b.txt|1")

    var gen2 = t.generation()
    t.retire_subtree(-1, "/r/link_b", gen2)
    assert_true(t._wd_index(2) < 0)
    assert_true(t._wd_index(3) < 0)
    assert_false(t.has_watch_path("/r/link_b"))
    assert_false(t.has_watch_path("/r/link_b/nested"))
    assert_true(t._wd_index(1) >= 0)

    insert_alias(t, 4, "/r/link_rec", True, 10)
    insert_alias(t, 4, "/flat", False, 11)
    insert_alias(t, 5, "/r/link_rec/nested", True, 12)
    t.next_generation = 12
    t.retire_subtree(-1, "/r/link_rec", 12)
    assert_equal(wd_of(t, "/flat"), 4)
    assert_true(t._wd_index(5) < 0)
    assert_false(t.has_watch_path("/flat/nested"))

    set_root(t, "/flat_nested", False)
    insert_alias(t, 8, "/r/s1", True, 15)
    insert_alias(t, 8, "/r/s2", True, 16)
    insert_alias(t, 9, "/r/s1/nested", True, 17)
    insert_alias(t, 9, "/flat_nested", False, 18)
    t.next_generation = 18
    t.retire_subtree(-1, "/r/s1", 18)
    assert_equal(wd_of(t, "/r/s2/nested"), 9)
    assert_equal(wd_of(t, "/flat_nested"), 9)
    assert_true(Bool(resolve_str(t, 9, "f").find("/r/s2/nested/f|1")))

    set_root(t, "/r1", True)
    set_root(t, "/r2", True)
    insert_alias(t, 6, "/r1/link_a", True, 20)
    insert_alias(t, 6, "/r2/link_b", True, 21)
    insert_alias(t, 7, "/r1/link_a/deep", True, 22)
    t.next_generation = 22
    t.remove_root(-1, "/r1")
    assert_equal(wd_of(t, "/r2/link_b"), 6)
    assert_equal(wd_of(t, "/r2/link_b/deep"), 7)

    insert_alias(t, 10, "/r1", True, 30)
    insert_alias(t, 10, "/r2/to_r1", True, 31)
    insert_alias(t, 11, "/r1/sub", True, 32)
    insert_alias(t, 12, "/r2", True, 33)
    insert_alias(t, 12, "/r1/to_r2", True, 34)
    t.clone_descendant_aliases("/r1", "/r2/to_r1")
    assert_equal(wd_of(t, "/r2/to_r1/sub"), 11)
    assert_false(t.has_watch_path("/r2/to_r1/to_r2"))


def test_classify_follow_dir_tracks_sibling_aliases_and_skips_ancestor_cycles() raises:
    comptime if not CompilationTarget.is_linux():
        return
    var base = String(TMP_BASE) + "/table-aliases"
    shell("rm -rf " + base + " && mkdir -p " + base)
    var root = base + "/root"
    var shared = base + "/shared"
    var nested = shared + "/nested"
    var link_a = root + "/link_a"
    var link_b = root + "/link_b"
    var flat = base + "/flat"
    shell("mkdir -p " + root + " " + nested)
    shell("ln -s " + shared + " " + link_a + " && ln -s " + shared + " " + link_b)
    shell("ln -s " + shared + " " + flat + " && ln -s " + root + " " + shared + "/cycle")
    shell("ln -s " + shared + " " + shared + "/self")

    var visited = VisitedMap(True)
    visited.record(canonical_path(root), root, True)
    visited.record(canonical_path(flat), flat, False)

    var c1 = classify_follow_dir(visited, link_a)
    assert_equal(c1.action, ACT_DESCEND)
    visited.record(c1.canon, link_a, True)

    var c2 = classify_follow_dir(visited, link_b)
    assert_equal(c2.action, ACT_ALIAS_ONLY)
    assert_equal(c2.source, link_a)
    assert_false(c2.has_canon)

    var flat_only = VisitedMap(True)
    flat_only.record(canonical_path(flat), flat, False)
    assert_equal(classify_follow_dir(flat_only, flat).action, ACT_DESCEND)

    assert_equal(classify_follow_dir(visited, link_a + "/cycle").action, ACT_SKIP)
    assert_equal(classify_follow_dir(visited, link_a + "/self").action, ACT_SKIP)
    var c3 = classify_follow_dir(visited, link_a + "/nested")
    assert_equal(c3.action, ACT_DESCEND)
    assert_true(c3.has_canon)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
