# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fs-watch/tests/fs_watch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests from fs_watch.rs on macOS. Skipped, Rust-only: public_types_are_send (Send bound),
macos_reentrant_unwatch_and_drop_do_not_deadlock and macos_callback_panic_does_not_silence_watcher
(they need a handler callback running on the watcher thread; the Mojo backend queues events).
The four Linux-only tests of fs_watch.rs are in test_fs_watch_linux.mojo.
"""



from std.ffi import external_call
from std.sys import CompilationTarget
from std.os import mkdir, remove
from std.testing import assert_equal, assert_true, assert_false, assert_raises, TestSuite
from std.time import perf_counter_ns, sleep
from rune_objc.runtime.mod import cstr
from rune_fs_watch.fsw_event import ErrorKind, EventKind, RecursiveMode, WatchError, WatchEvent, path_parts
from rune_fs_watch.fsw_poll import PollWatcher
from rune_fs_watch.fsw_walk import WalkDir, DirEntry, FilterEntry, EntryPredicate
from rune_fs_watch.fsw_watcher import Watcher, WatchConfig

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


def append_file(path: String, text: String) raises:
    with open(path, "a") as f:
        f.write(text)


def rel_posix(root: String, path: String) -> String:
    """Components of path below root, joined with '/'."""
    var rp = path_parts(root)
    var pp = path_parts(path)
    var out = String()
    for i in range(len(rp), len(pp)):
        if out.byte_length() > 0:
            out += "/"
        out += pp[i]
    return out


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


def wait_for(mut w: Watcher, code: Int, name: String, secs: Float64) raises -> List[WatchEvent]:
    """Drains the watcher until an event of `code` naming `name` shows up. Returns everything seen
    (last element is the match). Fails on timeout."""
    var seen = List[WatchEvent]()
    var deadline = perf_counter_ns() + Int(secs * 1000000000.0)
    while perf_counter_ns() < deadline:
        var evs = w.take_events()
        for ev in evs:
            seen.append(ev.copy())
            if kind_match(ev, code) and has_file_name(ev, name):
                return seen^
        sleep(0.01)
    raise Error("timed out waiting for expected watch event for " + name)


def wait_for_poll(mut w: PollWatcher, code: Int, name: String, secs: Float64) raises -> List[WatchEvent]:
    var seen = List[WatchEvent]()
    var deadline = perf_counter_ns() + Int(secs * 1000000000.0)
    while perf_counter_ns() < deadline:
        var evs = w.take_events()
        for ev in evs:
            seen.append(ev.copy())
            if kind_match(ev, code) and has_file_name(ev, name):
                return seen^
        sleep(0.01)
    raise Error("timed out waiting for poll event for " + name)


def drain(mut w: Watcher):
    sleep(0.05)
    _ = w.take_events()


def walk_all(root: String, min_depth: Int, max_depth: Int, has_max: Bool) raises -> List[String]:
    var walker = WalkDir(root).sorted(True).with_min_depth(min_depth)
    if has_max:
        walker = walker^.with_max_depth(max_depth)
    var it = walker.iter()
    var out = List[String]()
    while True:
        var item = it.next()
        if not item:
            break
        if item.value().is_err:
            raise Error("walk entry error")
        out.append(rel_posix(root, item.value().entry.path))
    return out^


def test_walkdir_depth_and_sorting() raises:
    var root = make_tmp("walk-depth")
    shell("mkdir -p " + root + "/b_dir/deep " + root + "/a_dir")
    write_file(root + "/z.txt", "z")
    write_file(root + "/a.txt", "a")
    write_file(root + "/a_dir/inner.txt", "i")
    write_file(root + "/b_dir/deep/leaf.txt", "l")
    var all = walk_all(root, 0, 0, False)
    var want: List[String] = ["", "a.txt", "a_dir", "a_dir/inner.txt", "b_dir", "b_dir/deep", "b_dir/deep/leaf.txt", "z.txt"]
    assert_equal(len(all), len(want))
    for i in range(len(want)):
        assert_equal(all[i], want[i])
    var d0 = WalkDir(root).sorted(True).with_max_depth(0).iter()
    var n0 = 0
    while True:
        var item = d0.next()
        if not item:
            break
        n0 += 1
    assert_equal(n0, 1)
    var d1 = walk_all(root, 1, 1, True)
    assert_equal(len(d1), 4)
    assert_equal(d1[0], "a.txt")
    assert_equal(d1[1], "a_dir")
    assert_equal(d1[2], "b_dir")
    assert_equal(d1[3], "z.txt")
    var d2 = walk_all(root, 1, 2, True)
    var want2: List[String] = ["a.txt", "a_dir", "a_dir/inner.txt", "b_dir", "b_dir/deep", "z.txt"]
    assert_equal(len(d2), len(want2))
    for i in range(len(want2)):
        assert_equal(d2[i], want2[i])


@fieldwise_init
struct RejectName(EntryPredicate):
    var name: String

    def keep(mut self, entry: DirEntry) -> Bool:
        return entry.file_name() != self.name


def walk_filtered(root: String, min_depth: Int, max_depth: Int, has_max: Bool, reject: String) raises -> List[String]:
    var walker = WalkDir(root).sorted(True).with_min_depth(min_depth)
    if has_max:
        walker = walker^.with_max_depth(max_depth)
    var it = FilterEntry[RejectName](walker.iter(), RejectName(reject))
    var out = List[String]()
    while True:
        var item = it.next()
        if not item:
            break
        if item.value().is_err:
            raise Error("walk entry error")
        out.append(rel_posix(root, item.value().entry.path))
    return out^


def test_walkdir_filter_entry_prunes_subtrees_and_respects_max_depth() raises:
    var root = make_tmp("walk-filter")
    shell("mkdir -p " + root + "/target/debug " + root + "/src")
    write_file(root + "/target/debug/bin", "x")
    write_file(root + "/src/lib.rs", "pub fn f() {}")
    write_file(root + "/Cargo.toml", "[package]")
    var kept = walk_filtered(root, 1, 0, False, "target")
    var want: List[String] = ["Cargo.toml", "src", "src/lib.rs"]
    assert_equal(len(kept), len(want))
    for i in range(len(want)):
        assert_equal(kept[i], want[i])
    # Rejecting a directory at max_depth must not skip its following sibling.
    var at_cap = walk_filtered(root, 1, 1, True, "src")
    assert_equal(len(at_cap), 2)
    assert_equal(at_cap[0], "Cargo.toml")
    assert_equal(at_cap[1], "target")


def test_walkdir_single_file_and_missing_root() raises:
    var tmp = make_tmp("walk-single")
    var file = tmp + "/only.txt"
    write_file(file, "hello")
    var it = WalkDir(file).iter()
    var item = it.next()
    assert_true(Bool(item))
    assert_false(item.value().is_err)
    assert_equal(item.value().entry.path, file)
    assert_equal(item.value().entry.depth, 0)
    var after = it.next()
    assert_false(Bool(after))
    var missing = tmp + "/does-not-exist"
    var it2 = WalkDir(missing).iter()
    var first = it2.next()
    assert_true(Bool(first))
    assert_true(first.value().is_err)
    var second = it2.next()
    assert_false(Bool(second))


def test_walkdir_unix_symlink_cycle_guard() raises:
    var root = make_tmp("walk-symlink")
    shell("mkdir -p " + root + "/sub")
    write_file(root + "/sub/file.txt", "ok")
    shell("ln -s " + root + " " + root + "/sub/loop")
    var no_follow = walk_all(root, 1, 0, False)
    var want: List[String] = ["sub", "sub/file.txt", "sub/loop"]
    assert_equal(len(no_follow), len(want))
    for i in range(len(want)):
        assert_equal(no_follow[i], want[i])
    var it = WalkDir(root).with_follow_links(True).sorted(True).iter()
    var count = 0
    var saw_err = False
    while True:
        var item = it.next()
        if not item:
            break
        count += 1
        assert_true(count < 32)
        if item.value().is_err:
            saw_err = True
    assert_true(saw_err)


def test_watcher_create_modify_delete_and_shutdown() raises:
    var root = make_tmp("live")
    var w = Watcher()
    with assert_raises():
        w.watch(root + "/missing", RecursiveMode.Recursive)
    with assert_raises():
        w.unwatch(root)
    w.watch(root, RecursiveMode.Recursive)
    var file = root + "/alpha.txt"
    write_file(file, "v1")
    _ = wait_for(w, 1, "alpha.txt", 5.0)
    write_file(file, "version-two-longer")
    _ = wait_for(w, 2, "alpha.txt", 5.0)
    remove(file)
    _ = wait_for(w, 3, "alpha.txt", 5.0)
    var nested = root + "/nested"
    mkdir(nested)
    _ = wait_for(w, 1, "nested", 5.0)
    write_file(nested + "/beta.txt", "hi")
    _ = wait_for(w, 4, "beta.txt", 5.0)
    w.close()


def test_watcher_unwatch_and_unknown_path() raises:
    var root = make_tmp("unwatch")
    var w = Watcher()
    w.watch(root, RecursiveMode.NonRecursive)
    w.unwatch(root)
    with assert_raises(contains="no watch registered"):
        w.unwatch(root)
    w.close()


def test_event_and_error_helpers() raises:
    var names: List[String] = ["a"]
    var rename = WatchEvent(EventKind.Rename, names)
    assert_true(rename.kind.is_rename())
    assert_true(rename.kind.is_modify())
    assert_false(rename.need_rescan())
    var rescan = WatchEvent.make_rescan()
    assert_true(rescan.kind.is_other())
    assert_true(rescan.need_rescan())
    assert_equal(len(rescan.paths), 0)
    var err = WatchError.io("gone")
    assert_true(err.is_io())
    assert_true("gone" in err.message())


def test_poll_watcher_create_modify_delete_and_shutdown() raises:
    var root = make_tmp("poll")
    var w = PollWatcher(25, False)
    w.watch(root, RecursiveMode.Recursive)
    var file = root + "/item.txt"
    write_file(file, "a")
    _ = wait_for_poll(w, 1, "item.txt", 3.0)
    write_file(file, "much-longer-payload")
    _ = wait_for_poll(w, 2, "item.txt", 3.0)
    remove(file)
    _ = wait_for_poll(w, 3, "item.txt", 3.0)
    w.close()


def test_macos_fsevents_is_event_driven_and_filters_non_recursive_and_single_file() raises:
    comptime if not CompilationTarget.is_macos():
        return
    var root = make_tmp("macos-fsevents")
    var sub = root + "/sub"
    mkdir(sub)
    var w = Watcher()
    assert_true(w.is_event_driven())
    w.watch(root, RecursiveMode.NonRecursive)
    sleep(0.05)
    _ = w.take_events()
    write_file(sub + "/ignored.txt", "deep")
    write_file(root + "/direct.txt", "top")
    var seen = wait_for(w, 4, "direct.txt", 5.0)
    for ev in seen:
        assert_false(has_file_name(ev, "ignored.txt"))
    w.unwatch(root)
    var target = root + "/target.txt"
    var sibling = root + "/sibling.txt"
    write_file(target, "v1")
    write_file(sibling, "s1")
    w.watch(target, RecursiveMode.NonRecursive)
    sleep(0.05)
    _ = w.take_events()
    write_file(sibling, "s2")
    write_file(target, "v2")
    var seen2 = wait_for(w, 4, "target.txt", 5.0)
    for ev in seen2:
        assert_false(has_file_name(ev, "sibling.txt"))
    remove(target)
    w.unwatch(target)
    with assert_raises(contains="no watch registered"):
        w.unwatch(target)
    w.close()


def test_macos_follow_symlinks_selects_poll_backend() raises:
    comptime if not CompilationTarget.is_macos():
        return
    var default_w = Watcher(WatchConfig(False))
    assert_true(default_w.is_event_driven())
    var symlink_w = Watcher(WatchConfig(True))
    assert_false(symlink_w.is_event_driven())
    default_w.close()
    symlink_w.close()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
