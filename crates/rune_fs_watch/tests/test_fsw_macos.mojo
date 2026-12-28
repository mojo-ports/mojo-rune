# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fs-watch/src/macos/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_fs_watch.fsw_event import EventKind, WatchEvent
from rune_fs_watch.fsw_macos import (
    EVENT_FLAG_HISTORY_DONE,
    EVENT_FLAG_ITEM_CREATED,
    EVENT_FLAG_ITEM_IS_DIR,
    EVENT_FLAG_ITEM_MODIFIED,
    EVENT_FLAG_ITEM_REMOVED,
    EVENT_FLAG_MUST_SCAN_SUBDIRS,
    EVENT_FLAG_USER_DROPPED,
    MacosFilter,
    push_event_for_flags,
    resolve_event_path,
)


def dir_filter(recursive: Bool) -> MacosFilter:
    return MacosFilter("/private/var/root", True, "/var/root", recursive, "")


def file_filter() -> MacosFilter:
    return MacosFilter("/private/var/root", False, "/var/root/target.txt", False, "target.txt")


def kind_text(k: EventKind) -> String:
    if k == EventKind.Create:
        return "create"
    if k == EventKind.Modify:
        return "modify"
    if k == EventKind.Remove:
        return "remove"
    if k == EventKind.Rename:
        return "rename"
    return "other"


def render(events: List[WatchEvent]) -> String:
    var out = String()
    for e in events:
        out += kind_text(e.kind) + " " + e.paths[0] + ";"
    return out


def test_resolve_event_path_maps_logical_prefix_and_filters_scope() raises:
    var rec = dir_filter(True)
    var r1 = resolve_event_path(rec, "/private/var/root")
    assert_true(r1.ok)
    assert_equal(r1.path, "/var/root")
    assert_true(r1.is_root)
    var r2 = resolve_event_path(rec, "/private/var/root/a/b.txt")
    assert_true(r2.ok)
    assert_equal(r2.path, "/var/root/a/b.txt")
    assert_false(r2.is_root)
    assert_false(resolve_event_path(rec, "/private/var/root-other/a.txt").ok)

    var flat = dir_filter(False)
    var r3 = resolve_event_path(flat, "/private/var/root/direct.txt")
    assert_true(r3.ok)
    assert_equal(r3.path, "/var/root/direct.txt")
    assert_false(resolve_event_path(flat, "/private/var/root/sub/deep.txt").ok)

    var single = file_filter()
    var r4 = resolve_event_path(single, "/private/var/root/target.txt")
    assert_true(r4.ok)
    assert_equal(r4.path, "/var/root/target.txt")
    assert_false(r4.is_root)
    assert_false(resolve_event_path(single, "/private/var/root/other.txt").ok)
    assert_false(resolve_event_path(single, "/private/var/root/sub/target.txt").ok)
    assert_false(resolve_event_path(single, "/private/var/root").ok)


def test_push_event_for_flags_handles_coalesced_bits_and_rescans() raises:
    var rec = dir_filter(True)
    var events = List[WatchEvent]()
    var rescan = False

    push_event_for_flags(
        rec, "/private/var/root/a.txt", EVENT_FLAG_ITEM_CREATED | EVENT_FLAG_ITEM_MODIFIED, events, rescan
    )
    assert_false(rescan)
    assert_equal(render(events), "create /var/root/a.txt;modify /var/root/a.txt;")

    events = List[WatchEvent]()
    push_event_for_flags(
        rec,
        "/private/var/root/a.txt",
        EVENT_FLAG_ITEM_CREATED | EVENT_FLAG_ITEM_MODIFIED | EVENT_FLAG_ITEM_REMOVED,
        events,
        rescan,
    )
    # The path does not exist on disk, so the stale create and modify bits are suppressed.
    assert_equal(render(events), "remove /var/root/a.txt;")

    # Use /dev as the root so the existence check sees a real path.
    events = List[WatchEvent]()
    var devf = MacosFilter("/dev", True, "/dev", True, "")
    push_event_for_flags(devf, "/dev/null", EVENT_FLAG_ITEM_CREATED | EVENT_FLAG_ITEM_REMOVED, events, rescan)
    assert_equal(render(events), "remove /dev/null;create /dev/null;")

    events = List[WatchEvent]()
    push_event_for_flags(rec, "/private/var/root", EVENT_FLAG_ITEM_CREATED | EVENT_FLAG_ITEM_IS_DIR, events, rescan)
    assert_equal(len(events), 0)

    push_event_for_flags(rec, "/private/var/root", EVENT_FLAG_ITEM_REMOVED | EVENT_FLAG_ITEM_IS_DIR, events, rescan)
    assert_equal(render(events), "remove /var/root;")

    events = List[WatchEvent]()
    rescan = False
    push_event_for_flags(rec, "/private/var/root/a.txt", EVENT_FLAG_HISTORY_DONE, events, rescan)
    assert_equal(len(events), 0)
    assert_false(rescan)

    push_event_for_flags(dir_filter(False), "/private/var/root/sub/deep", EVENT_FLAG_MUST_SCAN_SUBDIRS, events, rescan)
    assert_false(rescan)

    push_event_for_flags(file_filter(), "/", EVENT_FLAG_USER_DROPPED, events, rescan)
    assert_true(rescan)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
