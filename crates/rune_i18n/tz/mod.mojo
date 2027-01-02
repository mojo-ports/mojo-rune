# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/tz.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Lightweight named IANA time zone conversions (`UTC <-> local wall-clock time`).

Kept separate from the `Copy` `TimeZone` used by `LocaleFormats` and `I18n`; call
`IanaTimeZone.to_time_zone_at` to convert a specific instant into a `TimeZone` for formatting.

Port notes: only the UTC fast path and the Unix TZif backend are ported (`tz/tzif.mojo`); the Windows
(`ucal_*`) and wasm32 (`Intl.DateTimeFormat`) backends have no Mojo target. `SpanCache` and
`decode_icu_transition`/`u_failure` (test-compiled upstream, and used by those two backends) are ported.
Errors are typed raises (`raises TimeZoneError`, `tz/types.mojo`, re-exported here). `Disambiguation` is
an enum; `LocalMapping` is a struct over a kind constant (`MAP_SINGLE`, `MAP_AMBIGUOUS`, `MAP_GAP`).
`map_local_with_probe` takes a `SpanSource` (the closure of upstream) instead of a function value.
`IanaTimeZone` hashes and compares by its identifier. `FromStr` is `IanaTimeZone.parse`.
"""

from rune_core.time.local import LocalTime
from rune_i18n.format.datetime import TimeZone
from rune_i18n.tz.tzif import TzifData, load as tzif_load
from rune_i18n.tz.types import (
    OffsetSpan,
    TZE_AMBIGUOUS,
    TZE_INVALID_DATE_TIME,
    TZE_INVALID_NAME,
    TZE_NON_EXISTENT,
    TZE_OUT_OF_RANGE,
    TZE_UNAVAILABLE,
    TimeZoneError,
)
from rune_time.civil import CivilDateTime, days_from_civil

comptime MAX_IANA_ID_LEN = 255
comptime MAX_PROBE_OFFSET = 90000
comptime MAX_CACHED_SPANS = 64
comptime MAP_SINGLE = 0
comptime MAP_AMBIGUOUS = 1
comptime MAP_GAP = 2


def u_failure(status: Int) -> Bool:
    """True when an ICU4C `UErrorCode` represents a failure (`U_FAILURE(status)`)."""
    return status > 0


def decode_icu_transition(found: Int, status: Int, tr_ms: Float64) raises TimeZoneError -> Optional[Int]:
    """Decodes a `ucal_getTimeZoneTransitionDate` outcome without conflating errors with an absent
    transition."""
    if u_failure(status):
        raise TimeZoneError.unavailable()
    if found == 0:
        return None
    var max_ms = 8.64e15
    var is_finite = tr_ms == tr_ms and tr_ms - tr_ms == 0.0
    var mag = tr_ms
    if mag < 0:
        mag = -mag
    if not is_finite or mag > max_ms:
        raise TimeZoneError.out_of_range()
    var ms = Int(tr_ms)
    return Optional[Int](ms // 1000)


def _lo128(start: Optional[Int]) -> Int128:
    if start:
        return Int128(start.value())
    return Int128.min


def _hi128(end: Optional[Int]) -> Int128:
    if end:
        return Int128(end.value())
    return Int128.max


struct SpanCache(Copyable):
    """Bounded sorted cache of non-overlapping constant-offset spans, merging adjacent equal-offset spans."""

    var spans: List[OffsetSpan]

    def __init__(out self):
        self.spans = List[OffsetSpan]()

    def get(self, utc_secs: Int) -> Optional[OffsetSpan]:
        var idx = 0
        while idx < len(self.spans):
            var s = self.spans[idx].start
            if s and s.value() > utc_secs:
                break
            idx += 1
        if idx == 0:
            return None
        var prev = self.spans[idx - 1]
        if prev.contains(utc_secs):
            return Optional[OffsetSpan](prev)
        return None

    def insert(mut self, span: OffsetSpan):
        var s_lo = _lo128(span.start)
        var s_hi = _hi128(span.end)
        if s_lo >= s_hi:
            return
        # Drop any existing span overlapping `span`.
        var kept = List[OffsetSpan]()
        for existing in self.spans:
            var e_lo = _lo128(existing.start)
            var e_hi = _hi128(existing.end)
            if e_hi <= s_lo or e_lo >= s_hi:
                kept.append(existing)
        self.spans = kept^
        var idx = 0
        while idx < len(self.spans) and _lo128(self.spans[idx].start) < s_lo:
            idx += 1
        self.spans.insert(idx, span)
        # Merge with successor if contiguous and equal offset.
        if idx + 1 < len(self.spans):
            if _opt_eq(self.spans[idx].end, self.spans[idx + 1].start) and self.spans[idx].offset_secs == self.spans[idx + 1].offset_secs:
                self.spans[idx].end = self.spans[idx + 1].end
                _ = self.spans.pop(idx + 1)
        # Merge with predecessor if contiguous and equal offset.
        if idx > 0:
            if _opt_eq(self.spans[idx - 1].end, self.spans[idx].start) and self.spans[idx - 1].offset_secs == self.spans[idx].offset_secs:
                self.spans[idx - 1].end = self.spans[idx].end
                _ = self.spans.pop(idx)
                idx -= 1
        if len(self.spans) > MAX_CACHED_SPANS:
            if idx * 2 >= len(self.spans):
                _ = self.spans.pop(0)
            else:
                _ = self.spans.pop()

    def len(self) -> Int:
        return len(self.spans)


def _opt_eq(a: Optional[Int], b: Optional[Int]) -> Bool:
    if Bool(a) != Bool(b):
        return False
    if a:
        return a.value() == b.value()
    return True


@fieldwise_init
struct Disambiguation(Copyable, ImplicitlyCopyable, Equatable):
    """How to resolve an ambiguous (fold) or non-existent (gap) local time."""

    var kind: Int

    comptime Compatible = Disambiguation(0)
    comptime Earlier = Disambiguation(1)
    comptime Later = Disambiguation(2)
    comptime Reject = Disambiguation(3)


struct LocalMapping(Copyable):
    """`Single(dt)`, `Ambiguous { earlier, later }` or `Gap { earlier, later, before_offset_secs,
    after_offset_secs }` (fields not used by a kind hold a copy of `earlier`)."""

    var kind: Int
    var earlier: CivilDateTime
    var later: CivilDateTime
    var before_offset_secs: Int
    var after_offset_secs: Int

    def __init__(
        out self,
        kind: Int,
        earlier: CivilDateTime,
        later: CivilDateTime,
        before_offset_secs: Int = 0,
        after_offset_secs: Int = 0,
    ):
        self.kind = kind
        self.earlier = earlier
        self.later = later
        self.before_offset_secs = before_offset_secs
        self.after_offset_secs = after_offset_secs

    @staticmethod
    def single(dt: CivilDateTime) -> LocalMapping:
        return LocalMapping(MAP_SINGLE, dt, dt)

    def single_value(self) -> CivilDateTime:
        return self.earlier

    def resolve(self, disambiguation: Disambiguation) raises TimeZoneError -> CivilDateTime:
        if self.kind == MAP_SINGLE:
            return self.earlier
        if self.kind == MAP_AMBIGUOUS:
            if disambiguation == Disambiguation.Compatible or disambiguation == Disambiguation.Earlier:
                return self.earlier
            if disambiguation == Disambiguation.Later:
                return self.later
            raise TimeZoneError.ambiguous()
        if disambiguation == Disambiguation.Compatible or disambiguation == Disambiguation.Later:
            return self.later
        if disambiguation == Disambiguation.Earlier:
            return self.earlier
        raise TimeZoneError.non_existent()


trait SpanSource:
    def span_at(self, utc_secs: Int) raises TimeZoneError -> OffsetSpan:
        ...


struct IanaTimeZone(Copyable, SpanSource, Writable):
    """A parsed, named IANA time zone. Equality compares the identifier."""

    var id: String
    var is_utc: Bool
    var tzif: Optional[TzifData]

    def __init__(out self, id: String, is_utc: Bool, var tzif: Optional[TzifData]):
        self.id = id
        self.is_utc = is_utc
        self.tzif = tzif^

    @staticmethod
    def UTC() -> IanaTimeZone:
        return IanaTimeZone("UTC", True, None)

    @staticmethod
    def default() -> IanaTimeZone:
        return IanaTimeZone.UTC()

    @staticmethod
    def parse(id: String) raises TimeZoneError -> IanaTimeZone:
        """Parses and validates an IANA time zone identifier against the host tzdb."""
        if id == "UTC":
            return IanaTimeZone.UTC()
        if id == "Etc/UTC":
            return IanaTimeZone("Etc/UTC", True, None)
        if not is_valid_iana_id(id):
            raise TimeZoneError.invalid_name()
        var data = tzif_load(id)
        return IanaTimeZone(id, False, Optional[TzifData](data^))

    @staticmethod
    def from_tzif_for_test(id: String, var data: TzifData) -> IanaTimeZone:
        return IanaTimeZone(id, False, Optional[TzifData](data^))

    def as_str(self) -> String:
        return self.id

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.id)

    def __eq__(self, other: IanaTimeZone) -> Bool:
        return self.id == other.id

    def span_at(self, utc_secs: Int) raises TimeZoneError -> OffsetSpan:
        if self.is_utc:
            return OffsetSpan(None, None, 0)
        return self.tzif.value().span_at(utc_secs)

    def offset_secs_at(self, utc_secs: Int) raises TimeZoneError -> Int:
        return self.span_at(utc_secs).offset_secs

    def offset_secs_at_ms(self, epoch_ms: Int) raises TimeZoneError -> Int:
        return self.offset_secs_at(epoch_ms // 1000)

    def to_time_zone_at(self, epoch_ms: Int) raises TimeZoneError -> TimeZone:
        if self.is_utc:
            return TimeZone.utc()
        return TimeZone.fixed_offset(self.offset_secs_at_ms(epoch_ms))

    def to_local(self, utc_secs: Int, nanosecond: UInt32) raises TimeZoneError -> CivilDateTime:
        var offset_secs = self.offset_secs_at(utc_secs)
        return make_zoned(utc_secs, nanosecond, offset_secs)

    def to_local_ms(self, epoch_ms: Int) raises TimeZoneError -> CivilDateTime:
        var secs = epoch_ms // 1000
        var nanos = UInt32((epoch_ms - secs * 1000) * 1000000)
        return self.to_local(secs, nanos)

    def to_local_time(self, epoch_ms: Int) raises TimeZoneError -> LocalTime:
        return LocalTime.at_offset(epoch_ms, self.offset_secs_at_ms(epoch_ms))

    def map_local(self, local: CivilDateTime) raises TimeZoneError -> LocalMapping:
        """Maps `local`'s calendar date and time as a wall-clock time in `self` (ignoring its offset),
        exposing DST folds and gaps explicitly."""
        try:
            local.validate()
        except e:
            raise TimeZoneError.invalid_date_time(String(e))
        var days = Int128(days_from_civil(local.year, local.month, local.day))
        var sod = Int128(local.hour) * 3600 + Int128(local.minute) * 60 + Int128(local.second)
        var total = days * 86400 + sod
        if total > Int128(9223372036854775807) or total < Int128(-9223372036854775807 - 1):
            raise TimeZoneError.out_of_range()
        var local_secs = Int(total)
        if self.is_utc:
            try:
                var dt = CivilDateTime.from_unix_timestamp(local_secs, local.nanosecond)
                return LocalMapping.single(dt)
            except:
                raise TimeZoneError.out_of_range()
        var mid = self.span_at(local_secs)
        var lo = _sat_sub(local_secs, MAX_PROBE_OFFSET)
        var hi = _sat_add(local_secs, MAX_PROBE_OFFSET)
        if mid.contains(lo) and mid.contains(hi):
            var utc_secs = local_secs - mid.offset_secs
            return LocalMapping.single(make_zoned(utc_secs, local.nanosecond, mid.offset_secs))
        return map_local_with_probe(local_secs, local.nanosecond, lo, hi, self)

    def resolve_local(self, local: CivilDateTime, disambiguation: Disambiguation) raises TimeZoneError -> CivilDateTime:
        return self.map_local(local).resolve(disambiguation)

    def to_utc(self, local: CivilDateTime) raises TimeZoneError -> CivilDateTime:
        return self.to_utc_with(local, Disambiguation.Compatible)

    def to_utc_with(self, local: CivilDateTime, disambiguation: Disambiguation) raises TimeZoneError -> CivilDateTime:
        var resolved = self.resolve_local(local, disambiguation)
        try:
            return resolved.to_utc()
        except:
            raise TimeZoneError.out_of_range()

    def to_epoch_ms(self, local: CivilDateTime, disambiguation: Disambiguation) raises TimeZoneError -> Int:
        var resolved = self.resolve_local(local, disambiguation)
        var secs: Int
        try:
            secs = resolved.to_unix_secs()
        except:
            raise TimeZoneError.out_of_range()
        var ms = Int128(secs) * 1000 + Int128(Int(resolved.nanosecond) // 1000000)
        if ms > Int128(9223372036854775807) or ms < Int128(-9223372036854775807 - 1):
            raise TimeZoneError.out_of_range()
        return Int(ms)


def _sat_sub(a: Int, b: Int) -> Int:
    var r = Int128(a) - Int128(b)
    if r < Int128(-9223372036854775807 - 1):
        return -9223372036854775807 - 1
    return Int(r)


def _sat_add(a: Int, b: Int) -> Int:
    var r = Int128(a) + Int128(b)
    if r > Int128(9223372036854775807):
        return 9223372036854775807
    return Int(r)


def make_zoned(utc_secs: Int, nanosecond: UInt32, offset_secs: Int) raises TimeZoneError -> CivilDateTime:
    try:
        var utc = CivilDateTime.from_unix_timestamp(utc_secs, nanosecond)
        return utc.to_offset(Int32(offset_secs))
    except:
        raise TimeZoneError.out_of_range()


struct _Match(Copyable, ImplicitlyCopyable):
    var utc: Int
    var offset: Int

    def __init__(out self, utc: Int, offset: Int):
        self.utc = utc
        self.offset = offset


def map_local_with_probe[S: SpanSource](
    local_secs: Int, nanosecond: UInt32, lo: Int, hi: Int, span_at: S
) raises TimeZoneError -> LocalMapping:
    var spans = List[OffsetSpan]()
    var probe = lo
    for _ in range(32):
        var sp: OffsetSpan
        try:
            sp = span_at.span_at(probe)
        except e:
            if e.kind == TZE_OUT_OF_RANGE and probe < local_secs:
                probe = local_secs
                continue
            if e.kind == TZE_OUT_OF_RANGE and probe > local_secs:
                break
            raise e
        spans.append(sp)
        if not sp.end:
            break
        var next = sp.end.value()
        if next > hi or next <= probe:
            break
        probe = next
    var matches = List[_Match]()
    for sp in spans:
        var cand = local_secs - sp.offset_secs
        if sp.contains(cand) and (len(matches) == 0 or matches[len(matches) - 1].utc != cand):
            matches.append(_Match(cand, sp.offset_secs))
    if len(matches) == 1:
        var m = matches[0]
        return LocalMapping.single(make_zoned(m.utc, nanosecond, m.offset))
    if len(matches) > 0:
        var first = matches[0]
        var last = matches[len(matches) - 1]
        var earlier = make_zoned(first.utc, nanosecond, first.offset)
        var later = make_zoned(last.utc, nanosecond, last.offset)
        return LocalMapping(MAP_AMBIGUOUS, earlier, later)
    var local_i128 = Int128(local_secs)
    for i in range(len(spans) - 1):
        var prev = spans[i]
        var next = spans[i + 1]
        if not prev.end:
            continue
        var t = prev.end.value()
        if not next.start or next.start.value() != t or prev.offset_secs >= next.offset_secs:
            continue
        var before_wall = Int128(t) + Int128(prev.offset_secs)
        var after_wall = Int128(t) + Int128(next.offset_secs)
        if local_i128 >= before_wall and local_i128 < after_wall:
            var earlier_utc = local_secs - next.offset_secs
            var later_utc = local_secs - prev.offset_secs
            var earlier_off = span_at.span_at(earlier_utc).offset_secs
            var later_off = span_at.span_at(later_utc).offset_secs
            return LocalMapping(
                MAP_GAP,
                make_zoned(earlier_utc, nanosecond, earlier_off),
                make_zoned(later_utc, nanosecond, later_off),
                prev.offset_secs,
                next.offset_secs,
            )
    raise TimeZoneError.out_of_range()


def is_valid_iana_id(id: String) -> Bool:
    """Validates IANA identifier syntax (no path traversal, empty segments, whitespace, or `:`)."""
    var bs = List[UInt8](id.as_bytes())
    if len(bs) == 0 or len(bs) > MAX_IANA_ID_LEN:
        return False
    var seg_start = 0
    var i = 0
    while i <= len(bs):
        if i == len(bs) or bs[i] == 47:
            var n = i - seg_start
            if n == 0:
                return False
            var first = bs[seg_start]
            if not _alnum(first):
                return False
            if n == 1 and bs[seg_start] == 46:
                return False
            for k in range(seg_start, i):
                var b = bs[k]
                if not (_alnum(b) or b == 95 or b == 43 or b == 45 or b == 46):
                    return False
            seg_start = i + 1
        i += 1
    return True


def _alnum(b: UInt8) -> Bool:
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
