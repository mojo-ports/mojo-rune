# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-time/src/civil.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Proleptic Gregorian calendar arithmetic, Unix timestamp conversion and strict RFC 3339 parse/format.

Deviations: to_unix_nanos and SystemTime nanoseconds use Int128 (Rust i128). Errors are raised as `Error` whose message is the Rust `CivilError` variant name
(InvalidFormat, InvalidDate, InvalidTime, InvalidOffset, OutOfRange), matching the Rust `{:?}` text.
"""

comptime NANOS_PER_SEC: UInt32 = 1000000000
comptime MAX_OFFSET_SECS: Int32 = 23 * 3600 + 59 * 60
comptime MAX_RFC3339_LEN = 35
comptime MAX_RFC3339_UTC_LEN = 30


def is_leap_year(year: Int32) -> Bool:
    return (year % 4 == 0 and year % 100 != 0) or year % 400 == 0


def days_in_month(year: Int32, month: UInt8) -> UInt8:
    if month == 2:
        return 29 if is_leap_year(year) else 28
    if month == 4 or month == 6 or month == 9 or month == 11:
        return 30
    if month >= 1 and month <= 12:
        return 31
    return 0


def days_from_civil(year: Int32, month: UInt8, day: UInt8) -> Int:
    """Returns days since 1970-01-01 for a valid Gregorian date."""
    var y = Int(year)
    if month <= 2:
        y -= 1
    var era = y // 400
    var yoe = y - era * 400
    var shifted_month = Int(month) - 3 if month > 2 else Int(month) + 9
    var doy = (153 * shifted_month + 2) // 5 + Int(day) - 1
    var doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
    return era * 146097 + doe - 719468


def _civil_parts(days: Int) -> Tuple[Int, UInt8, UInt8]:
    """Wide-year form of civil_from_days (year not truncated to Int32)."""
    var z = days + 719468
    var era = z // 146097
    var doe = z - era * 146097
    var yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
    var doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
    var mp = (5 * doy + 2) // 153
    var day = doy - (153 * mp + 2) // 5 + 1
    var month = mp + 3 if mp < 10 else mp - 9
    var year = era * 400 + yoe
    if month <= 2:
        year += 1
    return (year, UInt8(month), UInt8(day))


def civil_from_days(days: Int) -> Tuple[Int32, UInt8, UInt8]:
    """Converts epoch days whose Gregorian year fits in Int32."""
    var parts = _civil_parts(days)
    return (Int32(parts[0]), parts[1], parts[2])


@fieldwise_init
struct CivilDateTime(Copyable, ImplicitlyCopyable):
    var year: Int32
    var month: UInt8
    var day: UInt8
    var hour: UInt8
    var minute: UInt8
    var second: UInt8
    var nanosecond: UInt32
    var offset_secs: Int32

    @staticmethod
    def new(
        year: Int32, month: UInt8, day: UInt8, hour: UInt8, minute: UInt8, second: UInt8
    ) raises -> CivilDateTime:
        var dt = CivilDateTime(year, month, day, hour, minute, second, 0, 0)
        dt.validate()
        return dt^

    def with_nanosecond(self, nanosecond: UInt32) raises -> CivilDateTime:
        if nanosecond >= NANOS_PER_SEC:
            raise Error("InvalidTime")
        var dt = self
        dt.nanosecond = nanosecond
        return dt^

    def with_offset_secs(self, offset_secs: Int32) raises -> CivilDateTime:
        validate_offset(offset_secs)
        var dt = self
        dt.offset_secs = offset_secs
        return dt^

    def is_valid(self) -> Bool:
        try:
            self.validate()
            return True
        except:
            return False

    def validate(self) raises:
        var max_day = days_in_month(self.year, self.month)
        if max_day == 0 or self.day == 0 or self.day > max_day:
            raise Error("InvalidDate")
        if self.hour > 23 or self.minute > 59 or self.second > 59 or self.nanosecond >= NANOS_PER_SEC:
            raise Error("InvalidTime")
        validate_offset(self.offset_secs)

    @staticmethod
    def from_unix_timestamp(secs: Int, nanosecond: UInt32) raises -> CivilDateTime:
        if nanosecond >= NANOS_PER_SEC:
            raise Error("InvalidTime")
        var days = secs // 86400
        var sod = secs - days * 86400
        var parts = _civil_parts(days)
        if parts[0] < -2147483648 or parts[0] > 2147483647:
            raise Error("OutOfRange")
        return CivilDateTime(
            Int32(parts[0]), parts[1], parts[2], UInt8(sod // 3600),
            UInt8((sod % 3600) // 60), UInt8(sod % 60), nanosecond, 0,
        )

    @staticmethod
    def from_unix_secs(secs: Int) raises -> CivilDateTime:
        return CivilDateTime.from_unix_timestamp(secs, 0)

    @staticmethod
    def from_unix_millis(millis: Int) raises -> CivilDateTime:
        var secs = millis // 1000
        var rem = millis - secs * 1000
        return CivilDateTime.from_unix_timestamp(secs, UInt32(rem) * 1000000)

    def to_unix_secs(self) raises -> Int:
        self.validate()
        var days = days_from_civil(self.year, self.month, self.day)
        var sod = Int(self.hour) * 3600 + Int(self.minute) * 60 + Int(self.second)
        return days * 86400 + sod - Int(self.offset_secs)

    def to_unix_nanos(self) raises -> Int128:
        return Int128(self.to_unix_secs()) * 1000000000 + Int128(self.nanosecond)

    def to_system_time(self) raises -> Int128:
        """Nanoseconds since the epoch, as SystemTime.nanos (never out of range for years 0..9999)."""
        return self.to_unix_nanos()

    @staticmethod
    def from_system_time(nanos: Int128) raises -> CivilDateTime:
        """Floor division, matching Rust's rounding of pre-epoch times to whole seconds."""
        var secs = nanos // 1000000000
        var sub = nanos - secs * 1000000000
        if secs < -9223372036854775808 or secs > 9223372036854775807:
            raise Error("OutOfRange")
        return CivilDateTime.from_unix_timestamp(Int(secs), UInt32(sub))

    def to_utc(self) raises -> CivilDateTime:
        var secs = self.to_unix_secs()
        return CivilDateTime.from_unix_timestamp(secs, self.nanosecond)

    def to_offset(self, offset_secs: Int32) raises -> CivilDateTime:
        validate_offset(offset_secs)
        var utc_secs = self.to_unix_secs()
        var local_secs = utc_secs + Int(offset_secs)
        var dt = CivilDateTime.from_unix_timestamp(local_secs, self.nanosecond)
        dt.offset_secs = offset_secs
        return dt^

    def format_rfc3339(self) raises -> String:
        return _write_rfc3339(self)

    def format_rfc3339_utc(self) raises -> String:
        return _write_rfc3339(self.to_utc())


def validate_offset(offset_secs: Int32) raises:
    if offset_secs < -MAX_OFFSET_SECS or offset_secs > MAX_OFFSET_SECS:
        raise Error("InvalidOffset")


def _digit(byte: UInt8) raises -> Int:
    if byte < 48 or byte > 57:
        raise Error("InvalidFormat")
    return Int(byte) - 48


def _two_digits(first: UInt8, second: UInt8) raises -> UInt8:
    return UInt8(_digit(first) * 10 + _digit(second))


def parse_rfc3339(input: String) raises -> CivilDateTime:
    """Strict RFC 3339 parse (see Rust civil.rs for the accepted forms)."""
    var b = input.as_bytes()
    if len(b) < 20:
        raise Error("InvalidFormat")
    if b[4] != 45 or b[7] != 45 or (b[10] != 84 and b[10] != 116) or b[13] != 58 or b[16] != 58:
        raise Error("InvalidFormat")

    var year = Int32(_two_digits(b[0], b[1])) * 100 + Int32(_two_digits(b[2], b[3]))
    var month = _two_digits(b[5], b[6])
    var day = _two_digits(b[8], b[9])
    var hour = _two_digits(b[11], b[12])
    var minute = _two_digits(b[14], b[15])
    var second = _two_digits(b[17], b[18])
    var i = 19
    var nanos = UInt32(0)
    if b[i] == 46:
        i += 1
        var start = i
        var place = UInt32(100000000)
        while i < len(b) and b[i] >= 48 and b[i] <= 57:
            nanos += UInt32(b[i] - 48) * place
            place = place // 10
            i += 1
        if i == start:
            raise Error("InvalidFormat")

    if i >= len(b):
        raise Error("InvalidFormat")
    var offset = Int32(0)
    if b[i] == 90 or b[i] == 122:
        i += 1
    elif b[i] == 43 or b[i] == 45:
        if len(b) - i < 6 or b[i + 3] != 58:
            raise Error("InvalidFormat")
        var hours = _two_digits(b[i + 1], b[i + 2])
        var minutes = _two_digits(b[i + 4], b[i + 5])
        if hours > 23 or minutes > 59:
            raise Error("InvalidOffset")
        i += 6
        offset = Int32(hours) * 3600 + Int32(minutes) * 60
        if b[i - 6] == 45:
            offset = -offset
    else:
        raise Error("InvalidFormat")
    if i != len(b):
        raise Error("InvalidFormat")

    var date = CivilDateTime(year, month, day, hour, minute, second, nanos, offset)
    date.validate()
    return date^


def _write_rfc3339(dt: CivilDateTime) raises -> String:
    dt.validate()
    if dt.year < 0 or dt.year > 9999:
        raise Error("OutOfRange")
    if Int(dt.offset_secs) % 60 != 0:
        raise Error("InvalidOffset")
    var out = List[UInt8]()
    _push_2_or_4(out, Int(dt.year), 4)
    out.append(45)
    _push_2_or_4(out, Int(dt.month), 2)
    out.append(45)
    _push_2_or_4(out, Int(dt.day), 2)
    out.append(84)
    _push_2_or_4(out, Int(dt.hour), 2)
    out.append(58)
    _push_2_or_4(out, Int(dt.minute), 2)
    out.append(58)
    _push_2_or_4(out, Int(dt.second), 2)
    if dt.nanosecond > 0:
        out.append(46)
        var digits = List[UInt8]()
        for _ in range(9):
            digits.append(48)
        var rem = Int(dt.nanosecond)
        for idx in range(8, -1, -1):
            digits[idx] = UInt8(48 + rem % 10)
            rem = rem // 10
        var frac_len = 9
        while frac_len > 1 and digits[frac_len - 1] == 48:
            frac_len -= 1
        for k in range(frac_len):
            out.append(digits[k])
    if dt.offset_secs == 0:
        out.append(90)
    else:
        var off = Int(dt.offset_secs)
        var sign = UInt8(43) if off > 0 else UInt8(45)
        if off < 0:
            off = -off
        var total_mins = off // 60
        out.append(sign)
        _push_2_or_4(out, total_mins // 60, 2)
        out.append(58)
        _push_2_or_4(out, total_mins % 60, 2)
    return String(unsafe_from_utf8=out)


def _push_2_or_4(mut out: List[UInt8], value: Int, width: Int):
    var pow = 1
    for _ in range(width - 1):
        pow *= 10
    var rem = value
    for _ in range(width):
        out.append(UInt8(48 + (rem // pow) % 10))
        pow = pow // 10
