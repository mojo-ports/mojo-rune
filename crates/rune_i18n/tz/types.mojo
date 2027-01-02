# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/tz.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`TimeZoneError` and `OffsetSpan` of upstream `tz.rs`, in their own file so `tz/tzif.mojo` and
`tz/mod.mojo` can both import them (Rust modules may import each other in a cycle, Mojo modules
cannot). `tz/mod.mojo` re-exports both names.

Port notes: the `#[non_exhaustive]` enum `TimeZoneError` is a struct over a kind constant; the payload of
`InvalidDateTime(CivilError)` is the text of the `rune_time` error (`"InvalidDate"`, `"InvalidTime"`,
`"InvalidOffset"`, ...). Fallible functions use typed raises (`raises TimeZoneError`). `Option<i64>` span
ends are `Optional[Int]`.
"""

comptime TZE_INVALID_NAME = 0
comptime TZE_UNAVAILABLE = 1
comptime TZE_INVALID_DATE_TIME = 2
comptime TZE_AMBIGUOUS = 3
comptime TZE_NON_EXISTENT = 4
comptime TZE_OUT_OF_RANGE = 5


struct TimeZoneError(Copyable, Equatable, ImplicitlyCopyable, Writable):
    var kind: Int
    var civil: String

    def __init__(out self, kind: Int, civil: String = String()):
        self.kind = kind
        self.civil = civil

    @staticmethod
    def invalid_name() -> TimeZoneError:
        return TimeZoneError(TZE_INVALID_NAME)

    @staticmethod
    def unavailable() -> TimeZoneError:
        return TimeZoneError(TZE_UNAVAILABLE)

    @staticmethod
    def invalid_date_time(civil: String) -> TimeZoneError:
        return TimeZoneError(TZE_INVALID_DATE_TIME, civil)

    @staticmethod
    def ambiguous() -> TimeZoneError:
        return TimeZoneError(TZE_AMBIGUOUS)

    @staticmethod
    def non_existent() -> TimeZoneError:
        return TimeZoneError(TZE_NON_EXISTENT)

    @staticmethod
    def out_of_range() -> TimeZoneError:
        return TimeZoneError(TZE_OUT_OF_RANGE)

    def message(self) -> String:
        if self.kind == TZE_INVALID_NAME:
            return "invalid or unknown IANA time zone identifier"
        if self.kind == TZE_UNAVAILABLE:
            return "system time zone data is unavailable"
        if self.kind == TZE_INVALID_DATE_TIME:
            return civil_message(self.civil)
        if self.kind == TZE_AMBIGUOUS:
            return "local wall-clock time is ambiguous (DST fold)"
        if self.kind == TZE_NON_EXISTENT:
            return "local wall-clock time does not exist (DST gap)"
        return "timestamp is outside the supported time zone range"

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.message())

    def __eq__(self, other: TimeZoneError) -> Bool:
        return self.kind == other.kind and self.civil == other.civil


def civil_message(civil: String) -> String:
    """Display text of the `rune_time` `CivilError` named `civil`."""
    if civil == "InvalidFormat":
        return "invalid RFC 3339 timestamp syntax"
    if civil == "InvalidDate":
        return "calendar date is out of range"
    if civil == "InvalidTime":
        return "time of day is out of range"
    if civil == "InvalidOffset":
        return "UTC offset is out of range or not aligned to minutes"
    if civil == "OutOfRange":
        return "timestamp is outside the representable range"
    return civil


def _opt_eq(a: Optional[Int], b: Optional[Int]) -> Bool:
    if Bool(a) != Bool(b):
        return False
    if a:
        return a.value() == b.value()
    return True


struct OffsetSpan(Copyable, Equatable, ImplicitlyCopyable):
    """Half-open UTC epoch-second interval `[start, end)` with a constant offset; `None` is infinity."""

    var start: Optional[Int]
    var end: Optional[Int]
    var offset_secs: Int

    def __init__(out self, start: Optional[Int], end: Optional[Int], offset_secs: Int):
        self.start = start
        self.end = end
        self.offset_secs = offset_secs

    def contains(self, utc_secs: Int) -> Bool:
        var after_start = True
        if self.start:
            after_start = utc_secs >= self.start.value()
        var before_end = True
        if self.end:
            before_end = utc_secs < self.end.value()
        return after_start and before_end

    def __eq__(self, other: OffsetSpan) -> Bool:
        return (
            _opt_eq(self.start, other.start)
            and _opt_eq(self.end, other.end)
            and self.offset_secs == other.offset_secs
        )
