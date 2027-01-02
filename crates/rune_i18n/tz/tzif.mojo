# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/tz/tzif.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure RFC 8536 TZif v1-v4 reader and POSIX TZ footer evaluator (plus Android `tzdata` index lookup).

Port notes: `Result<_, TimeZoneError>` is typed raises (`raises TimeZoneError`); `&[u8]` is
`List[UInt8]`; `Option<i64>` is `Optional[Int]`. `load` reads the host zoneinfo directories (and
`$TZDIR`) with the std file API; the Android `tzdata` archive reader (`read_android_tzdata_file`, Android
only) is not ported, its entry lookup `find_android_entry` is. The POSIX event sort is
`rune_core.sort.small_sort_unstable_by` over `PosixEvent` values.
"""

from std.os import getenv
from std.pathlib import Path
from rune_alloc.alloc_sort import small_sort_unstable_by
from rune_i18n.tz.types import OffsetSpan, TimeZoneError
from rune_time.civil import CivilDateTime, days_from_civil, days_in_month, is_leap_year

comptime MAX_TZIF_BYTES = 256 * 1024
comptime MAX_ANDROID_INDEX_BYTES = 512 * 1024
comptime ANDROID_ENTRY_BYTES = 52
comptime ANDROID_NAME_BYTES = 40

comptime RULE_JULIAN_NO_LEAP = 0
comptime RULE_JULIAN_ZERO = 1
comptime RULE_MONTH_WEEK_DAY = 2


def zoneinfo_dirs() -> List[String]:
    var out = List[String]()
    out.append("/usr/share/zoneinfo")
    out.append("/var/db/timezone/zoneinfo")
    out.append("/usr/share/lib/zoneinfo")
    out.append("/etc/zoneinfo")
    return out^


@fieldwise_init
struct DstRule(Copyable, ImplicitlyCopyable):
    """`JulianNoLeap(a)`, `JulianZero(a)` or `MonthWeekDay { month: a, week: b, weekday: c }`."""

    var kind: Int
    var a: Int
    var b: Int
    var c: Int


@fieldwise_init
struct DstSpec(Copyable, ImplicitlyCopyable):
    var offset: Int
    var start_rule: DstRule
    var start_time: Int
    var end_rule: DstRule
    var end_time: Int


@fieldwise_init
struct PosixEvent(Copyable, ImplicitlyCopyable):
    var at: Int
    var offset_after: Int
    var offset_before: Int


def _event_lt(a: PosixEvent, b: PosixEvent) -> Bool:
    return a.at < b.at


struct PosixRule(Copyable, ImplicitlyCopyable):
    var std_offset: Int
    var has_dst: Bool
    var dst: DstSpec

    def __init__(out self, std_offset: Int, has_dst: Bool, dst: DstSpec):
        self.std_offset = std_offset
        self.has_dst = has_dst
        self.dst = dst

    def span_at(self, utc_secs: Int) -> Optional[OffsetSpan]:
        if not self.has_dst:
            return Optional[OffsetSpan](OffsetSpan(None, None, self.std_offset))
        var dst = self.dst
        var year: Int
        try:
            year = Int(CivilDateTime.from_unix_secs(utc_secs).year)
        except:
            return None
        var events = List[PosixEvent]()
        for delta in range(-1, 2):
            var y = year + delta
            if y < -2147483648 or y > 2147483647:
                continue
            var ts = rule_to_utc(y, dst.start_rule, dst.start_time, self.std_offset)
            if ts:
                events.append(PosixEvent(ts.value(), dst.offset, self.std_offset))
            var te = rule_to_utc(y, dst.end_rule, dst.end_time, dst.offset)
            if te:
                events.append(PosixEvent(te.value(), self.std_offset, dst.offset))
        if len(events) == 0:
            return None
        small_sort_unstable_by[PosixEvent](events, _event_lt)
        # If two transitions share the exact same instant (e.g. permanent-DST rule), collapse.
        var deduped = List[PosixEvent]()
        for ev in events:
            if len(deduped) > 0 and deduped[len(deduped) - 1].at == ev.at:
                deduped[len(deduped) - 1].offset_after = ev.offset_after
            else:
                deduped.append(ev)
        events = deduped^
        var idx = 0
        while idx < len(events) and events[idx].at <= utc_secs:
            idx += 1
        if idx == 0:
            return Optional[OffsetSpan](OffsetSpan(None, Optional[Int](events[0].at), events[0].offset_before))
        if idx < len(events):
            return Optional[OffsetSpan](
                OffsetSpan(
                    Optional[Int](events[idx - 1].at),
                    Optional[Int](events[idx].at),
                    events[idx - 1].offset_after,
                )
            )
        return Optional[OffsetSpan](OffsetSpan(Optional[Int](events[idx - 1].at), None, events[idx - 1].offset_after))


struct TzifData(Copyable):
    """Parsed TZif transition table and optional POSIX TZ rule for instants after the last transition."""

    var default_offset: Int
    var transition_times: List[Int]
    var transition_offsets: List[Int]
    var footer: Optional[PosixRule]

    def __init__(
        out self,
        default_offset: Int,
        var transition_times: List[Int],
        var transition_offsets: List[Int],
        footer: Optional[PosixRule],
    ):
        self.default_offset = default_offset
        self.transition_times = transition_times^
        self.transition_offsets = transition_offsets^
        self.footer = footer

    def span_at(self, utc_secs: Int) raises TimeZoneError -> OffsetSpan:
        var n = len(self.transition_times)
        if n == 0:
            if self.footer:
                var s = self.footer.value().span_at(utc_secs)
                if not s:
                    raise TimeZoneError.out_of_range()
                return s.value()
            return OffsetSpan(None, None, self.default_offset)
        var idx = 0
        while idx < n and self.transition_times[idx] <= utc_secs:
            idx += 1
        if idx == 0:
            return OffsetSpan(None, Optional[Int](self.transition_times[0]), self.default_offset)
        if idx < n:
            return OffsetSpan(
                Optional[Int](self.transition_times[idx - 1]),
                Optional[Int](self.transition_times[idx]),
                self.transition_offsets[idx - 1],
            )
        var last_t = self.transition_times[idx - 1]
        var last_off = self.transition_offsets[idx - 1]
        if self.footer:
            var s = self.footer.value().span_at(utc_secs)
            if not s:
                raise TimeZoneError.out_of_range()
            var span = s.value()
            if span.start:
                span.start = Optional[Int](max(span.start.value(), last_t))
            else:
                span.start = Optional[Int](last_t)
            return span
        return OffsetSpan(Optional[Int](last_t), None, last_off)


def _read_file(path: String) -> Optional[List[UInt8]]:
    if not Path(path).is_file():
        return None
    try:
        with open(path, "r") as f:
            var bytes = f.read_bytes()
            if len(bytes) > MAX_TZIF_BYTES:
                return None
            return Optional[List[UInt8]](bytes^)
    except:
        return None


def load(id: String) raises TimeZoneError -> TzifData:
    """Loads `id` from `$TZDIR` or the host zoneinfo directories."""
    var saw_root = False
    var env_dir = getenv("TZDIR")
    if env_dir.byte_length() > 0:
        if Path(env_dir).is_dir():
            saw_root = True
            var bytes = _read_file(env_dir + "/" + id)
            if bytes:
                return parse_tzif(bytes.value())
    for dir in zoneinfo_dirs():
        if not Path(dir).is_dir():
            continue
        saw_root = True
        var bytes = _read_file(dir + "/" + id)
        if bytes:
            return parse_tzif(bytes.value())
    if saw_root:
        raise TimeZoneError.invalid_name()
    raise TimeZoneError.unavailable()


def find_android_entry(index: List[UInt8], id: String) -> Optional[Tuple[Int, Int]]:
    if len(index) % ANDROID_ENTRY_BYTES != 0:
        return None
    var want = List[UInt8](id.as_bytes())
    var at = 0
    while at + ANDROID_ENTRY_BYTES <= len(index):
        var nul = ANDROID_NAME_BYTES
        for k in range(ANDROID_NAME_BYTES):
            if index[at + k] == 0:
                nul = k
                break
        var same = nul == len(want)
        if same:
            for k in range(nul):
                if index[at + k] != want[k]:
                    same = False
                    break
        if same:
            var off = _be_u32(index, at + 40).value()
            var length = _be_u32(index, at + 44).value()
            if length <= MAX_TZIF_BYTES:
                return Optional[Tuple[Int, Int]]((off, length))
            return None
        at += ANDROID_ENTRY_BYTES
    return None


@fieldwise_init
struct Header(Copyable, ImplicitlyCopyable):
    var version: Int
    var isut: Int
    var isstd: Int
    var leap: Int
    var time: Int
    var ty: Int
    var chars: Int


def _be_u32(bytes: List[UInt8], at: Int) -> Optional[Int]:
    if at < 0 or at + 4 > len(bytes):
        return None
    return Optional[Int](
        (Int(bytes[at]) << 24) | (Int(bytes[at + 1]) << 16) | (Int(bytes[at + 2]) << 8) | Int(bytes[at + 3])
    )


def _be_i32(bytes: List[UInt8], at: Int) -> Optional[Int]:
    var v = _be_u32(bytes, at)
    if not v:
        return None
    var x = v.value()
    if x >= 0x80000000:
        x -= 0x100000000
    return Optional[Int](x)


def _be_i64(bytes: List[UInt8], at: Int) -> Optional[Int]:
    if at < 0 or at + 8 > len(bytes):
        return None
    var v = UInt64(0)
    for k in range(8):
        v = (v << 8) | UInt64(bytes[at + k])
    return Optional[Int](Int(Int64(v.cast[DType.int64]())))


def _slice(bytes: List[UInt8], lo: Int, hi: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(lo, hi):
        out.append(bytes[i])
    return out^


def parse_header(bytes: List[UInt8]) -> Optional[Header]:
    if len(bytes) < 44:
        return None
    if bytes[0] != 84 or bytes[1] != 90 or bytes[2] != 105 or bytes[3] != 102:  # "TZif"
        return None
    var version = Int(bytes[4])
    if not (version == 0 or version == 50 or version == 51 or version == 52):  # 0, '2', '3', '4'
        return None
    var h = Header(
        version,
        _be_u32(bytes, 20).value(),
        _be_u32(bytes, 24).value(),
        _be_u32(bytes, 28).value(),
        _be_u32(bytes, 32).value(),
        _be_u32(bytes, 36).value(),
        _be_u32(bytes, 40).value(),
    )
    if h.ty >= 1:
        return Optional[Header](h)
    return None


def body_len(h: Header, time_size: Int) -> Int:
    """Total body length in bytes (counts are 32-bit, so no overflow on a 64-bit `Int`)."""
    var leap_size = time_size + 4
    var a = h.time * time_size + h.time
    var b = h.ty * 6 + h.chars
    var c = h.leap * leap_size + h.isstd + h.isut
    return a + b + c


def parse_tzif(bytes: List[UInt8]) raises TimeZoneError -> TzifData:
    """Parses an RFC 8536 TZif v1-v4 payload under POSIX UTC semantics (no leap seconds)."""
    if len(bytes) > MAX_TZIF_BYTES:
        raise TimeZoneError.invalid_name()
    var h1o = parse_header(bytes)
    if not h1o:
        raise TimeZoneError.invalid_name()
    var h1 = h1o.value()
    var v1_end = 44 + body_len(h1, 4)
    if v1_end > len(bytes):
        raise TimeZoneError.invalid_name()
    var h: Header
    var body: List[UInt8]
    var time_size: Int
    var footer_bytes: Optional[List[UInt8]]
    if h1.version == 0:
        h = h1
        body = _slice(bytes, 44, v1_end)
        time_size = 4
        footer_bytes = None
    else:
        var rest = _slice(bytes, v1_end, len(bytes))
        var h2o = parse_header(rest)
        if not h2o:
            raise TimeZoneError.invalid_name()
        var h2 = h2o.value()
        if h2.version == 0:
            raise TimeZoneError.invalid_name()
        var v2_end = 44 + body_len(h2, 8)
        if v2_end > len(rest):
            raise TimeZoneError.invalid_name()
        h = h2
        body = _slice(rest, 44, v2_end)
        time_size = 8
        footer_bytes = Optional[List[UInt8]](_slice(rest, v2_end, len(rest)))
    if h.leap > 0:
        raise TimeZoneError.unavailable()

    var times_len = h.time * time_size
    var idxs_off = times_len
    var tt_off = idxs_off + h.time
    var offsets = List[Int]()
    for i in range(h.ty):
        var o = _be_i32(body, tt_off + i * 6)
        if not o:
            raise TimeZoneError.invalid_name()
        offsets.append(o.value())
    var default_offset = offsets[0]
    var times = List[Int]()
    var offs = List[Int]()
    for i in range(h.time):
        var t: Int
        if time_size == 8:
            var v = _be_i64(body, i * 8)
            if not v:
                raise TimeZoneError.invalid_name()
            t = v.value()
        else:
            var v = _be_i32(body, i * 4)
            if not v:
                raise TimeZoneError.invalid_name()
            t = v.value()
        var ti = Int(body[idxs_off + i])
        if ti >= len(offsets):
            raise TimeZoneError.invalid_name()
        var off = offsets[ti]
        if len(times) > 0 and t <= times[len(times) - 1]:
            raise TimeZoneError.invalid_name()
        times.append(t)
        offs.append(off)
    var footer = Optional[PosixRule](None)
    if footer_bytes:
        var fb = footer_bytes.value().copy()
        if len(fb) < 2 or fb[0] != 10 or fb[len(fb) - 1] != 10:
            raise TimeZoneError.invalid_name()
        var inner = _slice(fb, 1, len(fb) - 1)
        if len(inner) > 0:
            if not _valid_utf8_ascii_or_multibyte(inner):
                raise TimeZoneError.invalid_name()
            var rule = parse_posix_tz(String(unsafe_from_utf8=inner))
            if not rule:
                raise TimeZoneError.invalid_name()
            footer = rule
    return TzifData(default_offset, times^, offs^, footer)


def _valid_utf8_ascii_or_multibyte(bs: List[UInt8]) -> Bool:
    var i = 0
    var n = len(bs)
    while i < n:
        var b = Int(bs[i])
        if b < 0x80:
            i += 1
            continue
        var need: Int
        if b >= 0xC2 and b <= 0xDF:
            need = 1
        elif b >= 0xE0 and b <= 0xEF:
            need = 2
        elif b >= 0xF0 and b <= 0xF4:
            need = 3
        else:
            return False
        if i + need >= n:
            return False
        for k in range(1, need + 1):
            if Int(bs[i + k]) & 0xC0 != 0x80:
                return False
        i += need + 1
    return True


def rule_to_utc(year: Int, rule: DstRule, time_secs: Int, offset_before: Int) -> Optional[Int]:
    var days: Int
    var y32 = Int32(year)
    if rule.kind == RULE_JULIAN_NO_LEAP:
        var jan1 = days_from_civil(y32, 1, 1)
        var leap_adj = 0
        if is_leap_year(y32) and rule.a >= 60:
            leap_adj = 1
        days = jan1 + (rule.a - 1) + leap_adj
    elif rule.kind == RULE_JULIAN_ZERO:
        days = days_from_civil(y32, 1, 1) + rule.a
    else:
        var month = UInt8(rule.a)
        var week = rule.b
        var weekday = rule.c
        var dim = Int(days_in_month(y32, month))
        if dim == 0:
            return None
        var first = days_from_civil(y32, month, 1)
        var first_dow = (first % 7 + 4) % 7
        var first_match = 1 + (weekday + 7 - first_dow) % 7
        var day: Int
        if week == 5:
            var d = first_match + 28
            if d > dim:
                day = d - 7
            else:
                day = d
        else:
            day = first_match + (week - 1) * 7
        if day > dim:
            return None
        days = first + (day - 1)
    return Optional[Int](days * 86400 + time_secs - offset_before)


struct Cursor(Copyable):
    var b: List[UInt8]
    var i: Int

    def __init__(out self, var b: List[UInt8]):
        self.b = b^
        self.i = 0

    def peek(self) -> Int:
        if self.i < len(self.b):
            return Int(self.b[self.i])
        return -1

    def take_byte(mut self, want: Int) -> Bool:
        if self.peek() == want:
            self.i += 1
            return True
        return False

    def skip_name(mut self) -> Bool:
        if self.take_byte(60):  # '<'
            var start = self.i
            while self.peek() >= 0:
                var c = self.peek()
                if c == 62:  # '>'
                    self.i += 1
                    return self.i - 1 - start >= 1
                if not (_is_alnum(c) or c == 43 or c == 45):
                    return False
                self.i += 1
            return False
        var start = self.i
        while self.peek() >= 0 and _is_alpha(self.peek()):
            self.i += 1
        return self.i - start >= 3

    def take_u32(mut self, max_digits: Int) -> Optional[Int]:
        var start = self.i
        var val = 0
        while self.i - start < max_digits and self.peek() >= 0 and _is_digit(self.peek()):
            val = val * 10 + (self.peek() - 48)
            if val > 0xFFFFFFFF:
                return None
            self.i += 1
        if self.i > start:
            return Optional[Int](val)
        return None

    def take_signed_hms(mut self, max_hours: Int) -> Optional[Int]:
        var neg = False
        if self.take_byte(45):
            neg = True
        else:
            _ = self.take_byte(43)
        var hh = self.take_u32(3)
        if not hh:
            return None
        if hh.value() > max_hours:
            return None
        var mm = 0
        if self.take_byte(58):
            var m = self.take_u32(2)
            if not m:
                return None
            if m.value() >= 60:
                return None
            mm = m.value()
        var ss = 0
        if self.take_byte(58):
            var s = self.take_u32(2)
            if not s:
                return None
            if s.value() >= 60:
                return None
            ss = s.value()
        var total = hh.value() * 3600 + mm * 60 + ss
        if neg:
            return Optional[Int](-total)
        return Optional[Int](total)

    def take_rule(mut self) -> Optional[Tuple[DstRule, Int]]:
        var rule: DstRule
        if self.take_byte(77):  # 'M'
            var month = self.take_u32(2)
            if not month:
                return None
            if not self.take_byte(46) or month.value() < 1 or month.value() > 12:
                return None
            var week = self.take_u32(1)
            if not week:
                return None
            if not self.take_byte(46) or week.value() < 1 or week.value() > 5:
                return None
            var weekday = self.take_u32(1)
            if not weekday:
                return None
            if weekday.value() > 6:
                return None
            rule = DstRule(RULE_MONTH_WEEK_DAY, month.value(), week.value(), weekday.value())
        elif self.take_byte(74):  # 'J'
            var j = self.take_u32(3)
            if not j:
                return None
            if j.value() < 1 or j.value() > 365:
                return None
            rule = DstRule(RULE_JULIAN_NO_LEAP, j.value(), 0, 0)
        else:
            var j = self.take_u32(3)
            if not j:
                return None
            if j.value() > 365:
                return None
            rule = DstRule(RULE_JULIAN_ZERO, j.value(), 0, 0)
        var time = 7200
        if self.take_byte(47):  # '/'
            var t = self.take_signed_hms(167)
            if not t:
                return None
            time = t.value()
        return Optional[Tuple[DstRule, Int]]((rule, time))


def _is_digit(c: Int) -> Bool:
    return c >= 48 and c <= 57


def _is_alpha(c: Int) -> Bool:
    return (c >= 65 and c <= 90) or (c >= 97 and c <= 122)


def _is_alnum(c: Int) -> Bool:
    return _is_digit(c) or _is_alpha(c)


def _no_dst() -> DstSpec:
    return DstSpec(0, DstRule(0, 0, 0, 0), 0, DstRule(0, 0, 0, 0), 0)


def parse_posix_tz(s: String) -> Optional[PosixRule]:
    var cur = Cursor(List[UInt8](s.as_bytes()))
    if not cur.skip_name():
        return None
    # POSIX offsets are positive west of UTC; invert to seconds east of UTC.
    var std_west = cur.take_signed_hms(24)
    if not std_west:
        return None
    var std_offset = -std_west.value()
    if cur.peek() < 0:
        return Optional[PosixRule](PosixRule(std_offset, False, _no_dst()))
    if not cur.skip_name():
        return None
    var dst_offset: Int
    if cur.peek() == 44 or cur.peek() < 0:
        dst_offset = std_offset + 3600
    else:
        var d = cur.take_signed_hms(24)
        if not d:
            return None
        dst_offset = -d.value()
    if not cur.take_byte(44):
        return None
    var start = cur.take_rule()
    if not start:
        return None
    if not cur.take_byte(44):
        return None
    var end = cur.take_rule()
    if not end:
        return None
    if cur.peek() >= 0:
        return None
    return Optional[PosixRule](
        PosixRule(std_offset, True, DstSpec(dst_offset, start.value()[0], start.value()[1], end.value()[0], end.value()[1]))
    )
