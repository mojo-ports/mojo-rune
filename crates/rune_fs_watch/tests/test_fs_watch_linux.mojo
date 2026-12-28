# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fs-watch/tests/fs_watch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Linux-only tests from fs_watch.rs (inotify aliases, symlink following, rename over a watched
directory). Each test returns at once on other platforms. Filesystem changes use the shell, as
the Rust tests use std::fs."""

from std.ffi import external_call
from std.os import mkdir
from std.sys import CompilationTarget
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from std.time import perf_counter_ns, sleep
from rune_objc.runtime.mod import cstr
from rune_fs_watch.fsw_event import EventKind, RecursiveMode, WatchEvent, path_parts
from rune_fs_watch.fsw_watcher import Watcher, WatchConfig

comptime TIMEOUT_S = 3.0
comptime TMP_BASE = "scratch/step142b/tmp"


def shell(cmd: String):
    var c = cstr(cmd)
    _ = external_call["system", Int32](c.unsafe_ptr())


def make_tmp(label: String) raises -> String:
    var pid = Int(external_call["getpid", Int32]())
    var p = String(TMP_BASE) + "/" + label + "-" + String(pid)
    shell("rm -rf " + p + " && mkdir -p " + p)
    return p


def write_file(path: String, text: String) raises:
    with open(path, "w") as f:
        f.write(text)


def file_name_of(path: String) -> String:
    var parts = path_parts(path)
    if len(parts) == 0:
        return String()
    return parts[len(parts) - 1]


def has_file_name(ev: WatchEvent, expected: String) -> Bool:
    for p in ev.paths:
        if file_name_of(p) == expected:
            return True
    return False


def kind_match(ev: WatchEvent, code: Int) -> Bool:
    """Code 0 any, 1 create, 2 modify (modify or rename), 3 remove, 4 create or modify, 5 rename."""
    if code == 0:
        return True
    if code == 5:
        return ev.kind.is_rename()
    if code == 1:
        return ev.kind.is_create()
    if code == 2:
        return ev.kind.is_modify()
    if code == 3:
        return ev.kind.is_remove()
    return ev.kind.is_create() or ev.kind.is_modify()




def ends_with_any(ev: WatchEvent, suffix: String) -> Bool:
    for p in ev.paths:
        if p.endswith(suffix):
            return True
    return False


def wait_suffix(mut w: Watcher, kind_code: Int, suffix: String) raises -> List[WatchEvent]:
    """Drains until an event of kind_code has a path ending in suffix. Returns all seen events."""
    var seen = List[WatchEvent]()
    var deadline = perf_counter_ns() + Int(Float64(TIMEOUT_S) * 1000000000.0)
    while perf_counter_ns() < deadline:
        var evs = w.take_events()
        for ev in evs:
            seen.append(ev.copy())
            if kind_match(ev, kind_code) and ends_with_any(ev, suffix):
                return seen^
        sleep(0.01)
    raise Error("timed out waiting for event ending in " + suffix)


def wait_both(mut w: Watcher, a: String, b: String) raises:
    """Waits until events ending in a and in b have both been seen."""
    var got_a = False
    var got_b = False
    var deadline = perf_counter_ns() + Int(Float64(TIMEOUT_S) * 1000000000.0)
    while perf_counter_ns() < deadline and not (got_a and got_b):
        var evs = w.take_events()
        for ev in evs:
            if ends_with_any(ev, a):
                got_a = True
            if ends_with_any(ev, b):
                got_b = True
        sleep(0.01)
    assert_true(got_a and got_b)


def test_linux_alias_unwatch_and_moved_out_subtree_retirement() raises:
    comptime if not CompilationTarget.is_linux():
        return
    var root = make_tmp("linux-edge")
    var real = root + "/real"
    var watched = root + "/watched"
    var moving = watched + "/moving"
    var outside = root + "/outside"
    shell("mkdir -p " + real + " " + moving + " " + outside)
    shell("ln -s " + real + " " + root + "/alias_a && ln -s " + real + " " + root + "/alias_b")
    var w = Watcher()
    w.watch(root + "/alias_a", RecursiveMode.NonRecursive)
    w.watch(root + "/alias_b", RecursiveMode.NonRecursive)
    w.watch(watched, RecursiveMode.Recursive)
    w.unwatch(root + "/alias_a")
    write_file(real + "/shared.txt", "ok")
    _ = wait_suffix(w, 0, "alias_b/shared.txt")
    shell("mv " + moving + " " + outside + "/moving")
    _ = wait_suffix(w, 5, "moving")
    sleep(0.12)
    _ = w.take_events()
    write_file(outside + "/moving/leaked.txt", "nope")
    write_file(watched + "/sentinel.txt", "yes")
    var saw_sentinel = False
    var deadline = perf_counter_ns() + Int(Float64(TIMEOUT_S) * 1000000000.0)
    while not saw_sentinel and perf_counter_ns() < deadline:
        var evs = w.take_events()
        for ev in evs:
            assert_false(has_file_name(ev, "leaked.txt"))
            if has_file_name(ev, "sentinel.txt"):
                saw_sentinel = True
        sleep(0.01)
    assert_true(saw_sentinel)
    w.close()


def test_linux_follow_symlinks_watches_linked_dir_and_skips_cycles() raises:
    comptime if not CompilationTarget.is_linux():
        return
    var tmp = make_tmp("linux-follow-symlinks")
    var root = tmp + "/root"
    var shared = tmp + "/shared"
    var added = tmp + "/added"
    shell("mkdir -p " + root + " " + shared + " " + added)
    shell("ln -s " + shared + " " + root + "/shared && ln -s " + root + " " + shared + "/cycle")
    var w = Watcher(WatchConfig(True))
    assert_true(w.is_event_driven())
    w.watch(root, RecursiveMode.Recursive)
    write_file(shared + "/hello.ts", "export const x = 1;\n")
    _ = wait_suffix(w, 0, "hello.ts")
    shell("ln -s " + added + " " + root + "/added")
    write_file(added + "/later.ts", "export const y = 2;\n")
    _ = wait_suffix(w, 0, "later.ts")
    w.close()


def test_linux_rename_over_watched_dir_relocates_subtree_and_detaches_target() raises:
    comptime if not CompilationTarget.is_linux():
        return
    var root = make_tmp("linux-rename-overwrite")
    var src = root + "/src"
    var dst = root + "/dst"
    shell("mkdir -p " + src + "/nested " + dst)
    var w = Watcher()
    w.watch(root, RecursiveMode.Recursive)
    shell("mv -T " + src + " " + dst)
    _ = wait_suffix(w, 5, "dst")
    write_file(dst + "/nested/after.txt", "ok")
    var seen = wait_suffix(w, 0, "dst/nested/after.txt")
    for ev in seen:
        assert_false(ends_with_any(ev, "src/nested/after.txt"))
    w.close()


def test_linux_follow_symlinks_dual_aliases_survive_first_symlink_removal() raises:
    comptime if not CompilationTarget.is_linux():
        return
    var tmp = make_tmp("linux-dual-symlinks")
    var root = tmp + "/root"
    var shared = tmp + "/shared"
    var shared_nested = shared + "/nested"
    var shared2 = tmp + "/shared2"
    var outside_pair = tmp + "/outside_pair"
    shell("mkdir -p " + root + " " + shared_nested + " " + shared2 + " " + outside_pair)
    shell("ln -s " + shared + " " + root + "/link_a && ln -s " + shared + " " + root + "/link_b")
    shell("ln -s " + root + " " + shared + "/cycle")
    shell("ln -s " + shared2 + " " + outside_pair + "/d1 && ln -s " + shared2 + " " + outside_pair + "/d2")
    var w = Watcher(WatchConfig(True))
    w.watch(root, RecursiveMode.Recursive)
    write_file(shared_nested + "/before_a.txt", "both")
    wait_both(w, "link_a/nested/before_a.txt", "link_b/nested/before_a.txt")
    var flat_target = tmp + "/flat_target"
    var flat_deep = flat_target + "/deep"
    shell("mkdir -p " + flat_deep)
    w.watch(flat_target, RecursiveMode.NonRecursive)
    shell("ln -s " + flat_target + " " + root + "/link_flat")
    _ = wait_suffix(w, 1, "link_flat")
    write_file(flat_deep + "/nested.txt", "ok")
    _ = wait_suffix(w, 0, "link_flat/deep/nested.txt")
    shell("rm " + root + "/link_a")
    _ = wait_suffix(w, 3, "link_a")
    write_file(shared + "/after_a.txt", "ok")
    _ = wait_suffix(w, 0, "link_b/after_a.txt")
    write_file(shared_nested + "/after_a_nested.txt", "ok")
    _ = wait_suffix(w, 0, "link_b/nested/after_a_nested.txt")
    shell("mv " + outside_pair + " " + root + "/pair")
    _ = wait_suffix(w, 5, "pair")
    shell("rm " + root + "/pair/d1")
    _ = wait_suffix(w, 3, "d1")
    write_file(shared2 + "/pair_ok.txt", "ok")
    _ = wait_suffix(w, 0, "pair/d2/pair_ok.txt")
    shell("rm " + root + "/link_b")
    _ = wait_suffix(w, 3, "link_b")
    write_file(shared + "/after_b.txt", "nope")
    write_file(shared_nested + "/after_b_nested.txt", "nope")
    write_file(root + "/sentinel.txt", "done")
    var seen = wait_suffix(w, 0, "sentinel.txt")
    for ev in seen:
        assert_false(has_file_name(ev, "after_b.txt"))
        assert_false(has_file_name(ev, "after_b_nested.txt"))
    w.close()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
