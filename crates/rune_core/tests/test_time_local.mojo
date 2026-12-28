# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/time/local_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Not ported: local_time_picks_up_tz_changes_across_dst_seasons and tz_change_child (needs setting
# TZ in the process and a re-executed child process guarded by /proc thread counts; LocalTime.at
# is not in this port, see time/local.mojo).
# Ported: localtime_stat_tracks_symlink_target_replacement_and_removal, on a temp dir (the stat
# fingerprint is time/local.mojo localtime_stat_at, macOS arm64 only). Not ported: the two
# assert_ne checks that compare a copy with one nanosecond field changed (Mojo structs have no
# equality here; the field comparison in _same_stat covers the same ground).
from std.ffi import external_call
from std.memory import Pointer
from std.os import getenv
from std.pathlib import Path
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_core.time.local import LocalTime, LocaltimeStat, localtime_stat_at


def test_at_offset_splits_epoch_leap_day_and_pre_epoch_dates() raises:
    var epoch = LocalTime.at_offset(0, 0)
    assert_equal(epoch.year, 1970)
    assert_equal(epoch.month, 1)
    assert_equal(epoch.day, 1)
    assert_equal(epoch.hour, 0)
    assert_equal(epoch.minute, 0)
    assert_equal(epoch.second, 0)
    assert_equal(epoch.offset, 0)

    # 2024-02-29 23:30:45 UTC shifted +02:00 rolls into 2024-03-01 01:30:45.
    var leap = LocalTime.at_offset(1709249445000, 7200)
    assert_equal(leap.year, 2024)
    assert_equal(leap.month, 3)
    assert_equal(leap.day, 1)
    assert_equal(leap.hour, 1)
    assert_equal(leap.minute, 30)
    assert_equal(leap.second, 45)
    assert_equal(leap.offset, 7200)

    # 1969-12-31 23:59:59 UTC.
    var pre = LocalTime.at_offset(-1000, 0)
    assert_equal(pre.year, 1969)
    assert_equal(pre.month, 12)
    assert_equal(pre.day, 31)
    assert_equal(pre.hour, 23)
    assert_equal(pre.minute, 59)
    assert_equal(pre.second, 59)
    assert_equal(pre.offset, 0)


def _same_stat(a: LocaltimeStat, b: LocaltimeStat) -> Bool:
    return (
        a.dev == b.dev
        and a.ino == b.ino
        and a.size == b.size
        and a.mtime == b.mtime
        and a.mtime_nsec == b.mtime_nsec
        and a.ctime == b.ctime
        and a.ctime_nsec == b.ctime_nsec
    )


def _cptr(s: String) -> Pointer[UInt8, MutAnyOrigin]:
    # Only valid inside one call expression: the caller keeps the String alive after the call.
    return Pointer[UInt8, MutAnyOrigin](unsafe_from_address=Int((s + String("\0")).unsafe_ptr()))


def _unlink(path: String) -> Int32:
    var c = path + String("\0")
    var r = external_call["unlink", Int32, Pointer[UInt8, MutAnyOrigin]](
        Pointer[UInt8, MutAnyOrigin](unsafe_from_address=Int(c.unsafe_ptr()))
    )
    _ = c.byte_length()
    return r


def _rmdir(path: String) -> Int32:
    var c = path + String("\0")
    var r = external_call["rmdir", Int32, Pointer[UInt8, MutAnyOrigin]](
        Pointer[UInt8, MutAnyOrigin](unsafe_from_address=Int(c.unsafe_ptr()))
    )
    _ = c.byte_length()
    return r


def _mkdir(path: String) -> Int32:
    var c = path + String("\0")
    var r = external_call["mkdir", Int32, Pointer[UInt8, MutAnyOrigin], Int](
        Pointer[UInt8, MutAnyOrigin](unsafe_from_address=Int(c.unsafe_ptr())), 493
    )
    _ = c.byte_length()
    return r


def _symlink(target: String, link: String) -> Int32:
    var a = target + String("\0")
    var b = link + String("\0")
    var r = external_call["symlink", Int32, Pointer[UInt8, MutAnyOrigin], Pointer[UInt8, MutAnyOrigin]](
        Pointer[UInt8, MutAnyOrigin](unsafe_from_address=Int(a.unsafe_ptr())),
        Pointer[UInt8, MutAnyOrigin](unsafe_from_address=Int(b.unsafe_ptr())),
    )
    _ = a.byte_length()
    _ = b.byte_length()
    return r


def _rename(src: String, dst: String) -> Int32:
    var a = src + String("\0")
    var b = dst + String("\0")
    var r = external_call["rename", Int32, Pointer[UInt8, MutAnyOrigin], Pointer[UInt8, MutAnyOrigin]](
        Pointer[UInt8, MutAnyOrigin](unsafe_from_address=Int(a.unsafe_ptr())),
        Pointer[UInt8, MutAnyOrigin](unsafe_from_address=Int(b.unsafe_ptr())),
    )
    _ = a.byte_length()
    _ = b.byte_length()
    return r


def test_localtime_stat_tracks_symlink_target_replacement_and_removal() raises:
    var tmp = getenv("TMPDIR", "/tmp")
    var pid = Int(external_call["getpid", Int32]())
    var dir = tmp + "/rune_localtime_stat_" + String(pid)
    _ = _unlink(dir + "/zone_a")
    _ = _unlink(dir + "/zone_b")
    _ = _unlink(dir + "/localtime")
    _ = _rmdir(dir)
    _ = _mkdir(dir)
    var zone_a = dir + "/zone_a"
    var zone_b = dir + "/zone_b"
    var link = dir + "/localtime"
    var link_tmp = dir + "/localtime.tmp"
    Path(zone_a).write_text("UTC")
    Path(zone_b).write_text("America/New_York")

    assert_false(localtime_stat_at(link))

    _ = _symlink(zone_a, link)
    var stat_a = localtime_stat_at(link).value()
    assert_true(_same_stat(stat_a, localtime_stat_at(link).value()))

    _ = _symlink(zone_b, link_tmp)
    _ = _rename(link_tmp, link)
    var stat_b = localtime_stat_at(link).value()
    assert_false(_same_stat(stat_a, stat_b))

    # In-place target content change also invalidates the metadata fingerprint.
    Path(zone_b).write_text("Asia/Tokyo")
    var stat_c = localtime_stat_at(link).value()
    assert_false(_same_stat(stat_b, stat_c))

    _ = _unlink(link)
    assert_false(localtime_stat_at(link))

    _ = _unlink(zone_a)
    _ = _unlink(zone_b)
    _ = _rmdir(dir)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
