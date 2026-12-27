# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-toml/src/datetime.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 3339 date, time, UTC offset, and combined TOML v1.0 datetime types."""

from rune_toml.toml_error import TomlError, TomlErrorKind


def pad_int(n: Int, width: Int) -> String:
    var s = String(n)
    while s.byte_length() < width:
        s = String("0", s)
    return s


@fieldwise_init
struct Date(Copyable, Equatable, Writable):
    var year: Int
    var month: Int
    var day: Int

    def __eq__(self, other: Self) -> Bool:
        return self.year == other.year and self.month == other.month and self.day == other.day

    def write_to(self, mut writer: Some[Writer]):
        writer.write(pad_int(self.year, 4), "-", pad_int(self.month, 2), "-", pad_int(self.day, 2))


@fieldwise_init
struct Time(Copyable, Equatable, Writable):
    var hour: Int
    var minute: Int
    var second: Int
    var nanosecond: Int

    def __eq__(self, other: Self) -> Bool:
        return (
            self.hour == other.hour
            and self.minute == other.minute
            and self.second == other.second
            and self.nanosecond == other.nanosecond
        )

    def write_to(self, mut writer: Some[Writer]):
        writer.write(pad_int(self.hour, 2), ":", pad_int(self.minute, 2), ":", pad_int(self.second, 2))
        if self.nanosecond > 0:
            var frac = pad_int(self.nanosecond, 9)
            var n = frac.byte_length()
            var bytes = frac.as_bytes()
            while n > 0 and bytes[n - 1] == 48:
                n -= 1
            if n > 0:
                writer.write(".", String(unsafe_from_utf8=bytes[:n]))


enum OffsetKind(Copyable, ImplicitlyCopyable, Equatable):
    case Z
    case UnknownUtc
    case Custom


@fieldwise_init
struct Offset(Copyable, Equatable, Writable):
    """Z, -00:00 (UnknownUtc), or Custom with signed `minutes` east of UTC."""

    var kind: OffsetKind
    var minutes: Int

    @staticmethod
    def z() -> Self:
        return Self(OffsetKind.Z, 0)

    @staticmethod
    def unknown_utc() -> Self:
        return Self(OffsetKind.UnknownUtc, 0)

    @staticmethod
    def custom(minutes: Int) -> Self:
        return Self(OffsetKind.Custom, minutes)

    def __eq__(self, other: Self) -> Bool:
        return self.kind == other.kind and self.minutes == other.minutes

    def write_to(self, mut writer: Some[Writer]):
        match self.kind:
            case OffsetKind.Z:
                writer.write("Z")
            case OffsetKind.UnknownUtc:
                writer.write("-00:00")
            case OffsetKind.Custom:
                var sign = "-" if self.minutes < 0 else "+"
                var a = -self.minutes if self.minutes < 0 else self.minutes
                writer.write(sign, pad_int(a // 60, 2), ":", pad_int(a % 60, 2))


@fieldwise_init
struct Datetime(Copyable, Equatable, Writable):
    var date: Optional[Date]
    var time: Optional[Time]
    var offset: Optional[Offset]

    def is_offset_datetime(self) -> Bool:
        return Bool(self.date) and Bool(self.time) and Bool(self.offset)

    def is_local_datetime(self) -> Bool:
        return Bool(self.date) and Bool(self.time) and not Bool(self.offset)

    def is_local_date(self) -> Bool:
        return Bool(self.date) and not Bool(self.time) and not Bool(self.offset)

    def is_local_time(self) -> Bool:
        return not Bool(self.date) and Bool(self.time) and not Bool(self.offset)

    def is_valid(self) -> Bool:
        if self.date:
            var d = self.date.value().copy()
            if d.year > 9999 or d.year < 0 or d.month == 0 or d.month > 12 or d.day == 0 or d.day > days_in_month(d.year, d.month):
                return False
        if self.time:
            var t = self.time.value().copy()
            if t.hour > 23 or t.minute > 59 or t.second > 60 or t.nanosecond > 999999999:
                return False
        if self.offset:
            var o = self.offset.value().copy()
            if o.kind == OffsetKind.Custom and (o.minutes < -1439 or o.minutes > 1439):
                return False
        return (
            self.is_offset_datetime()
            or self.is_local_datetime()
            or self.is_local_date()
            or self.is_local_time()
        )

    def __eq__(self, other: Self) -> Bool:
        return self.date == other.date and self.time == other.time and self.offset == other.offset

    def write_to(self, mut writer: Some[Writer]):
        if self.date:
            writer.write(self.date.value())
            if self.time:
                writer.write("T")
        if self.time:
            writer.write(self.time.value())
        if self.offset:
            writer.write(self.offset.value())


def is_leap_year(year: Int) -> Bool:
    return (year % 4 == 0 and year % 100 != 0) or year % 400 == 0


def days_in_month(year: Int, month: Int) -> Int:
    if month == 1 or month == 3 or month == 5 or month == 7 or month == 8 or month == 10 or month == 12:
        return 31
    if month == 4 or month == 6 or month == 9 or month == 11:
        return 30
    if month == 2:
        return 29 if is_leap_year(year) else 28
    return 0


def is_digit(b: UInt8) -> Bool:
    return b >= 48 and b <= 57


def parse_u8_2(b: Span[mut=False, UInt8, _], i: Int) -> Int:
    """Two ASCII digits at i, or -1."""
    if i + 1 >= len(b) or i < 0:
        return -1
    if not is_digit(b[i]) or not is_digit(b[i + 1]):
        return -1
    return Int(b[i] - 48) * 10 + Int(b[i + 1] - 48)


def parse_u16_4(b: Span[mut=False, UInt8, _], i: Int) -> Int:
    var hi = parse_u8_2(b, i)
    if hi < 0:
        return -1
    var lo = parse_u8_2(b, i + 2)
    if lo < 0:
        return -1
    return hi * 100 + lo


def parse_date(b: Span[mut=False, UInt8, _]) -> Optional[Date]:
    if len(b) < 10 or b[4] != 45 or b[7] != 45:
        return None
    var year = parse_u16_4(b, 0)
    var month = parse_u8_2(b, 5)
    var day = parse_u8_2(b, 8)
    if year < 0 or month < 0 or day < 0:
        return None
    if month == 0 or month > 12 or day == 0 or day > days_in_month(year, month):
        return None
    return Date(year, month, day)


def parse_time(b: Span[mut=False, UInt8, _], start: Int) -> Optional[Tuple[Time, Int]]:
    if len(b) < start + 8 or b[start + 2] != 58 or b[start + 5] != 58:
        return None
    var hour = parse_u8_2(b, start)
    var minute = parse_u8_2(b, start + 3)
    var second = parse_u8_2(b, start + 6)
    if hour < 0 or minute < 0 or second < 0:
        return None
    if hour > 23 or minute > 59 or second > 60:
        return None
    var i = start + 8
    var nanosecond = 0
    if i < len(b) and b[i] == 46:
        i += 1
        var frac_start = i
        var scale = 100000000
        while i < len(b) and is_digit(b[i]):
            if scale > 0:
                nanosecond += Int(b[i] - 48) * scale
                scale //= 10
            i += 1
        if i == frac_start:
            return None
    return (Time(hour, minute, second, nanosecond), i)


def parse_offset(b: Span[mut=False, UInt8, _], start: Int) -> Optional[Tuple[Offset, Int]]:
    if start >= len(b):
        return None
    var c = b[start]
    if c == 90 or c == 122:
        return (Offset.z(), start + 1)
    if c == 43 or c == 45:
        if len(b) < start + 6 or b[start + 3] != 58:
            return None
        var hour = parse_u8_2(b, start + 1)
        var minute = parse_u8_2(b, start + 4)
        if hour < 0 or minute < 0 or hour > 23 or minute > 59:
            return None
        var total = hour * 60 + minute
        if c == 45 and total == 0:
            return (Offset.unknown_utc(), start + 6)
        var minutes = -total if c == 45 else total
        return (Offset.custom(minutes), start + 6)
    return None


def parse_datetime(s: String) raises TomlError -> Datetime:
    """Parses a single RFC 3339 / TOML v1.0 date, time, or date-time literal."""
    var b = s.as_bytes()
    if len(b) >= 3 and is_digit(b[0]) and is_digit(b[1]) and b[2] == 58:
        var t = parse_time(b, 0)
        if not t:
            raise TomlError.at(TomlErrorKind.InvalidDatetime, s, 0)
        var tv = t.value().copy()
        if tv[1] != len(b):
            raise TomlError.at(TomlErrorKind.InvalidDatetime, s, tv[1])
        return Datetime(None, tv[0].copy(), None)
    var d = parse_date(b)
    if not d:
        raise TomlError.at(TomlErrorKind.InvalidDatetime, s, 0)
    if len(b) == 10:
        return Datetime(d.value().copy(), None, None)
    if not (b[10] == 84 or b[10] == 116 or b[10] == 32):
        raise TomlError.at(TomlErrorKind.InvalidDatetime, s, 10)
    var t2 = parse_time(b, 11)
    if not t2:
        raise TomlError.at(TomlErrorKind.InvalidDatetime, s, 11)
    var t2v = t2.value().copy()
    var after_time = t2v[1]
    if after_time == len(b):
        return Datetime(d.value().copy(), t2v[0].copy(), None)
    var o = parse_offset(b, after_time)
    if not o:
        raise TomlError.at(TomlErrorKind.InvalidDatetime, s, after_time)
    var ov = o.value().copy()
    if ov[1] != len(b):
        raise TomlError.at(TomlErrorKind.InvalidDatetime, s, ov[1])
    return Datetime(d.value().copy(), t2v[0].copy(), ov[0].copy())
