# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-time/src/civil.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Proleptic Gregorian calendar arithmetic and Unix timestamp conversion."""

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
    var m = Int(month)
    if m <= 2:
        y -= 1
    var era = y // 400
    var yoe = y - era * 400
    var shifted_month = m - 3 if m > 2 else m + 9
    var doy = (153 * shifted_month + 2) // 5 + Int(day) - 1
    var doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
    return era * 146097 + doe - 719468


def civil_from_days(days: Int) -> Tuple[Int32, UInt8, UInt8]:
    """Converts epoch days whose Gregorian year fits in Int32."""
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
    return (Int32(year), UInt8(month), UInt8(day))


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

    def validate(self) raises:
        if self.day == 0 or self.day > days_in_month(self.year, self.month):
            raise Error("calendar date is out of range")
        if self.hour > 23 or self.minute > 59 or self.second > 59 or self.nanosecond >= 1000000000:
            raise Error("time of day is out of range")
        if self.offset_secs < -86340 or self.offset_secs > 86340:
            raise Error("UTC offset is out of range")

    def to_unix_secs(self) raises -> Int:
        self.validate()
        return (
            days_from_civil(self.year, self.month, self.day) * 86400
            + Int(self.hour) * 3600 + Int(self.minute) * 60 + Int(self.second)
            - Int(self.offset_secs)
        )

    @staticmethod
    def from_unix_timestamp(secs: Int, nanosecond: UInt32) raises -> CivilDateTime:
        if nanosecond >= 1000000000:
            raise Error("time of day is out of range")
        var days = secs // 86400
        if days < days_from_civil(-2147483648, 1, 1) or days > days_from_civil(2147483647, 12, 31):
            raise Error("timestamp is outside the representable range")
        var date = civil_from_days(days)
        var sod = secs - days * 86400
        return CivilDateTime(
            date[0], date[1], date[2], UInt8(sod // 3600),
            UInt8((sod % 3600) // 60), UInt8(sod % 60), nanosecond, 0,
        )

    @staticmethod
    def from_unix_secs(secs: Int) raises -> CivilDateTime:
        return CivilDateTime.from_unix_timestamp(secs, 0)

    @staticmethod
    def from_unix_millis(millis: Int) raises -> CivilDateTime:
        var rem = millis % 1000
        if rem < 0:
            rem += 1000
        return CivilDateTime.from_unix_timestamp(millis // 1000, UInt32(rem) * 1000000)


def _digit(byte: UInt8) raises -> Int:
    if byte < 48 or byte > 57:
        raise Error("invalid RFC 3339 timestamp syntax")
    return Int(byte) - 48


def _two_digits(first: UInt8, second: UInt8) raises -> UInt8:
    return UInt8(_digit(first) * 10 + _digit(second))


def parse_rfc3339(input: String) raises -> CivilDateTime:
    var b = input.as_bytes()
    if len(b) < 20:
        raise Error("invalid RFC 3339 timestamp syntax")
    if b[4] != 45 or b[7] != 45 or (b[10] != 84 and b[10] != 116) or b[13] != 58 or b[16] != 58:
        raise Error("invalid RFC 3339 timestamp syntax")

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
        if i == start or i == len(b):
            raise Error("invalid RFC 3339 timestamp syntax")

    var offset = Int32(0)
    if b[i] == 90 or b[i] == 122:
        if i + 1 != len(b):
            raise Error("invalid RFC 3339 timestamp syntax")
    elif b[i] == 43 or b[i] == 45:
        if i + 6 != len(b) or b[i + 3] != 58:
            raise Error("invalid RFC 3339 timestamp syntax")
        var hours = _two_digits(b[i + 1], b[i + 2])
        var minutes = _two_digits(b[i + 4], b[i + 5])
        if hours > 23 or minutes > 59:
            raise Error("UTC offset is out of range")
        offset = Int32(hours) * 3600 + Int32(minutes) * 60
        if b[i] == 45:
            offset = -offset
    else:
        raise Error("invalid RFC 3339 timestamp syntax")
    var date = CivilDateTime(year, month, day, hour, minute, second, nanos, offset)
    date.validate()
    return date
