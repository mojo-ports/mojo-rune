# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/time/local.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ported: LocalTime and LocalTime.at_offset (the calendar split, Hinnant civil_from_days).
# Ported: localtime_stat_at (upstream LocaltimeStat, stat(2) through FFI, follows symlinks like
# fs::metadata). The stat struct offsets are for macOS arm64 only (Mojo 1.3 has no other target here).
# LocalTime.at uses POSIX tzset/localtime_r on the supported Unix targets. The host call is
# single-threaded in this port; Windows and web timezone implementations are not ported.
"""An instant as a wall clock shows it, split into fields with a given offset from UTC."""

from std.ffi import external_call
from std.memory import Pointer


def _floor_div(a: Int, b: Int) -> Int:
    # Euclidean division for b > 0 (upstream div_euclid): the quotient rounds toward negative infinity.
    var q = a // b
    if a % b < 0:
        q -= 1
    return q


def _floor_mod(a: Int, b: Int) -> Int:
    # Euclidean remainder for b > 0 (upstream rem_euclid): always in 0..b.
    var r = a % b
    if r < 0:
        r += b
    return r


def _local_offset_at(epoch_ms: Int) -> Int:
    """Current POSIX time-zone offset east of UTC, or zero if localtime_r rejects the instant."""
    var seconds = List[Int64]()
    seconds.append(Int64(_floor_div(epoch_ms, 1000)))
    var tm = List[UInt8](length=56, fill=UInt8(0))
    # POSIX permits localtime_r to use the process zone state without refreshing it after TZ
    # changes. Refresh immediately before conversion; this port has no concurrent callers.
    _ = external_call["tzset", Int32]()
    var rc = external_call["localtime_r", Int, Int, Int](
        Int(seconds.unsafe_ptr()), Int(tm.unsafe_ptr())
    )
    _ = seconds.byte_length()
    _ = tm.byte_length()
    if rc == 0:
        return 0
    # Darwin and supported 64-bit Unix struct tm: tm_gmtoff is an i64 at byte offset 40.
    return Int(Pointer[Int64, MutAnyOrigin](unsafe_from_address=Int(tm.unsafe_ptr()) + 40)[])


struct LocalTime(Copyable, ImplicitlyCopyable):
    var year: Int
    var month: Int
    var day: Int
    var hour: Int
    var minute: Int
    var second: Int
    var offset: Int

    def __init__(
        out self,
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        second: Int,
        offset: Int,
    ):
        self.year = year
        self.month = month
        self.day = day
        self.hour = hour
        self.minute = minute
        self.second = second
        self.offset = offset

    @staticmethod
    def at(epoch_ms: Int) -> LocalTime:
        """Split an instant in the current OS time zone, including that date's DST offset."""
        return LocalTime.at_offset(epoch_ms, _local_offset_at(epoch_ms))

    @staticmethod
    def at_offset(epoch_ms: Int, offset: Int) -> LocalTime:
        """`epoch_ms` on a clock `offset` seconds east of UTC, whatever the OS time zone is."""
        var secs = _floor_div(epoch_ms, 1000) + offset
        var days = _floor_div(secs, 86400)
        var sod = _floor_mod(secs, 86400)
        # Days to a proleptic Gregorian date, from Howard Hinnant's civil_from_days.
        var z = days + 719468
        var era = _floor_div(z, 146097)
        var doe = _floor_mod(z, 146097)
        var yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
        var doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
        var mp = (5 * doy + 2) // 153
        var month = mp + 3 if mp < 10 else mp - 9
        var year = era * 400 + yoe + (1 if month <= 2 else 0)
        return LocalTime(
            year,
            month,
            doy - (153 * mp + 2) // 5 + 1,
            sod // 3600,
            sod % 3600 // 60,
            sod % 60,
            offset,
        )


struct LocaltimeStat(Copyable, ImplicitlyCopyable):
    """Metadata fingerprint of the zone file (upstream LocaltimeStat, macOS arm64 stat layout)."""

    var dev: Int
    var ino: Int
    var size: Int
    var mtime: Int
    var mtime_nsec: Int
    var ctime: Int
    var ctime_nsec: Int

    def __init__(
        out self,
        dev: Int,
        ino: Int,
        size: Int,
        mtime: Int,
        mtime_nsec: Int,
        ctime: Int,
        ctime_nsec: Int,
    ):
        self.dev = dev
        self.ino = ino
        self.size = size
        self.mtime = mtime
        self.mtime_nsec = mtime_nsec
        self.ctime = ctime
        self.ctime_nsec = ctime_nsec


def _load_i64(base: Int, offset: Int) -> Int:
    return Int(Pointer[Int64, MutAnyOrigin](unsafe_from_address=base + offset)[])


def localtime_stat_at(path: String) -> Optional[LocaltimeStat]:
    """stat(2) of `path` (symlinks followed), or None when it cannot be read."""
    # struct stat on Darwin arm64 is 144 bytes; offsets: st_dev i32 @0, st_ino u64 @8,
    # st_mtimespec @48, st_ctimespec @64, st_size i64 @96.
    var buf = List[UInt8](length=144, fill=UInt8(0))
    var c_path = path + String("\0")
    var r = external_call["stat", Int32, Pointer[UInt8, MutAnyOrigin], Pointer[UInt8, MutAnyOrigin]](
        Pointer[UInt8, MutAnyOrigin](unsafe_from_address=Int(c_path.unsafe_ptr())),
        Pointer[UInt8, MutAnyOrigin](unsafe_from_address=Int(buf.unsafe_ptr())),
    )
    _ = c_path.byte_length()
    if r != 0:
        return None
    var base = Int(buf.unsafe_ptr())
    _ = buf.byte_length()
    var dev = Int(Pointer[Int32, MutAnyOrigin](unsafe_from_address=base)[])
    return LocaltimeStat(
        dev,
        _load_i64(base, 8),
        _load_i64(base, 96),
        _load_i64(base, 48),
        _load_i64(base, 56),
        _load_i64(base, 64),
        _load_i64(base, 72),
    )
