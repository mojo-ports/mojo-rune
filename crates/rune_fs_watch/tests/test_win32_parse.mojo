# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-fs-watch/src/win32.rs (tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Parser tests for the Windows notification buffer. Pure byte logic, runs on any host."""

from std.testing import assert_equal, assert_true, TestSuite
from rune_fs_watch.fsw_event import EventKind, WatchEvent
from rune_fs_watch.fsw_win32 import (
    FILE_ACTION_ADDED, FILE_ACTION_MODIFIED, FILE_ACTION_RENAMED_NEW_NAME,
    FILE_ACTION_RENAMED_OLD_NAME, FILE_NOTIFY_HEADER_BYTES, parse_notify_buffer,
)


def put_u32(mut buf: List[UInt8], v: Int):
    buf.append(UInt8(v & 0xFF))
    buf.append(UInt8((v >> 8) & 0xFF))
    buf.append(UInt8((v >> 16) & 0xFF))
    buf.append(UInt8((v >> 24) & 0xFF))


def push_record(mut buf: List[UInt8], action: Int, name: String, has_next: Bool):
    """One FILE_NOTIFY_INFORMATION record; padded to 4 bytes when another record follows."""
    var units = List[Int]()
    for cp in name.codepoints():
        units.append(Int(cp.to_u32()))
    var name_len = len(units) * 2
    var record_len = FILE_NOTIFY_HEADER_BYTES + name_len
    var aligned = ((record_len + 3) // 4) * 4
    put_u32(buf, aligned if has_next else 0)
    put_u32(buf, action)
    put_u32(buf, name_len)
    for u in units:
        buf.append(UInt8(u & 0xFF))
        buf.append(UInt8((u >> 8) & 0xFF))
    if has_next:
        for _ in range(aligned - record_len):
            buf.append(UInt8(0))


def wide_of(s: String) -> List[Int]:
    var out = List[Int]()
    for cp in s.codepoints():
        out.append(Int(cp.to_u32()))
    return out^


def check_event(ev: WatchEvent, kind: EventKind, path: String) raises:
    assert_true(ev.kind == kind)
    assert_equal(len(ev.paths), 1)
    assert_equal(ev.paths[0], path)


def test_parse_notify_buffer_flushes_pending_rename_on_rejected_records() raises:
    var base = String("C:\\watched")
    var filter = wide_of("target.txt")
    var filtered = List[UInt8]()
    push_record(filtered, FILE_ACTION_RENAMED_OLD_NAME, "target.txt", True)
    push_record(filtered, FILE_ACTION_RENAMED_NEW_NAME, "other.txt", True)
    push_record(filtered, FILE_ACTION_RENAMED_NEW_NAME, "target.txt", False)
    var events = List[WatchEvent]()
    parse_notify_buffer(base, True, filter, filtered, events)
    assert_equal(len(events), 2)
    check_event(events[0], EventKind.Rename, "C:\\watched\\target.txt")
    check_event(events[1], EventKind.Rename, "C:\\watched\\target.txt")

    var empty = List[UInt8]()
    push_record(empty, FILE_ACTION_RENAMED_OLD_NAME, "a.txt", True)
    push_record(empty, FILE_ACTION_MODIFIED, "", True)
    push_record(empty, FILE_ACTION_RENAMED_NEW_NAME, "b.txt", False)
    var events2 = List[WatchEvent]()
    parse_notify_buffer(base, False, List[Int](), empty, events2)
    assert_equal(len(events2), 2)
    check_event(events2[0], EventKind.Rename, "C:\\watched\\a.txt")
    check_event(events2[1], EventKind.Rename, "C:\\watched\\b.txt")


def test_parse_notify_buffer_maps_add_remove_modify() raises:
    var base = String("C:\\w")
    var buf = List[UInt8]()
    push_record(buf, FILE_ACTION_ADDED, "n.txt", True)
    push_record(buf, FILE_ACTION_MODIFIED, "m.txt", False)
    var events = List[WatchEvent]()
    parse_notify_buffer(base, False, List[Int](), buf, events)
    assert_equal(len(events), 2)
    check_event(events[0], EventKind.Create, "C:\\w\\n.txt")
    check_event(events[1], EventKind.Modify, "C:\\w\\m.txt")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
