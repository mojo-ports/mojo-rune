# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/tz_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream time zone tests (all 7), ported as-is.

Port notes: `Result<_, TimeZoneError>` is typed raises; the helpers `_parse_kind`, `_map_kind` and the
`_kind_*` functions return the error kind or `-1` for success. `assert_send_sync` has no counterpart.
`"UTC".parse::<IanaTimeZone>()` is `IanaTimeZone.parse`. `CivilDateTime` equality is field equality
(`_same`). `map_local_with_probe`'s closure is the `SpanSource` struct `DateLineProbe`. NaN and infinity
are `nan[DType.float64]()` and `inf[DType.float64]()`. `os_zones_and_dst_transitions` reads the host
tzdata and returns early on `Unavailable`, like upstream.
"""

from std.math import inf, nan
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_i18n.format.datetime import DateSkeleton, TimeZone
from rune_i18n.format.locale_formats import LocaleFormats
from rune_i18n.tz.mod import (
    Disambiguation,
    IanaTimeZone,
    MAP_AMBIGUOUS,
    MAP_GAP,
    MAP_SINGLE,
    SpanCache,
    SpanSource,
    decode_icu_transition,
    is_valid_iana_id,
    map_local_with_probe,
    u_failure,
)
from rune_i18n.tz.tzif import find_android_entry, parse_posix_tz, parse_tzif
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
from rune_time.civil import CivilDateTime


def _be32(mut out: List[UInt8], v: Int):
    var u = v
    if u < 0:
        u += 0x100000000
    out.append(UInt8((u >> 24) & 0xFF))
    out.append(UInt8((u >> 16) & 0xFF))
    out.append(UInt8((u >> 8) & 0xFF))
    out.append(UInt8(u & 0xFF))


def _be64(mut out: List[UInt8], v: Int):
    var u = UInt64(v) if v >= 0 else UInt64(v + 9223372036854775807 + 1) + UInt64(0x8000000000000000)
    for shift in range(56, -8, -8):
        out.append(UInt8(Int((u >> UInt64(shift)) & 0xFF)))


def _bytes(s: String) -> List[UInt8]:
    return List[UInt8](s.as_bytes())


def _write_hdr(mut out: List[UInt8], ver: Int, leapcnt: Int, tcnt: Int, tycnt: Int):
    out.extend(_bytes("TZif"))
    out.append(UInt8(ver))
    for _ in range(15):
        out.append(0)
    _be32(out, 0)
    _be32(out, 0)
    _be32(out, leapcnt)
    _be32(out, tcnt)
    _be32(out, tycnt)
    _be32(out, 1)


def _build_tzif_v2(default_off: Int, times: List[Int], offs: List[Int], footer: String) -> List[UInt8]:
    var offsets = List[Int]()
    offsets.append(default_off)
    var idxs = List[UInt8]()
    for k in range(len(offs)):
        var pos = -1
        for j in range(len(offsets)):
            if offsets[j] == offs[k]:
                pos = j
                break
        if pos < 0:
            offsets.append(offs[k])
            pos = len(offsets) - 1
        idxs.append(UInt8(pos))
    var out = List[UInt8]()
    # Minimal v1 block (0 transitions, 1 ttinfo).
    _write_hdr(out, 50, 0, 0, 1)
    _be32(out, default_off)
    out.append(0)
    out.append(0)
    out.append(0)
    # v2 block (64-bit transitions).
    _write_hdr(out, 50, 0, len(times), len(offsets))
    for t in times:
        _be64(out, t)
    out.extend(idxs^)
    for off in offsets:
        _be32(out, off)
        out.append(0)
        out.append(0)
    out.append(0)  # NUL abbreviation byte
    out.append(10)
    out.extend(_bytes(footer))
    out.append(10)
    return out^


def _pair(t: Int, off: Int) -> Tuple[Int, Int]:
    return (t, off)


def _tzif(default_off: Int, pairs: List[Tuple[Int, Int]], footer: String) -> List[UInt8]:
    var times = List[Int]()
    var offs = List[Int]()
    for p in pairs:
        times.append(p[0])
        offs.append(p[1])
    return _build_tzif_v2(default_off, times, offs, footer)


def _parse_kind(id: String) -> Int:
    try:
        _ = IanaTimeZone.parse(id)
        return -1
    except e:
        return e.kind


def _tzif_kind(bytes: List[UInt8]) -> Int:
    try:
        _ = parse_tzif(bytes)
        return -1
    except e:
        return e.kind


def _same(a: CivilDateTime, b: CivilDateTime) -> Bool:
    return (
        a.year == b.year and a.month == b.month and a.day == b.day and a.hour == b.hour
        and a.minute == b.minute and a.second == b.second and a.nanosecond == b.nanosecond
        and a.offset_secs == b.offset_secs
    )


def _dt(y: Int, mo: Int, d: Int, h: Int, mi: Int, s: Int) raises -> CivilDateTime:
    return CivilDateTime.new(Int32(y), UInt8(mo), UInt8(d), UInt8(h), UInt8(mi), UInt8(s))


def _unix(d: CivilDateTime) raises -> Int:
    return d.to_unix_secs()


def _to_utc_kind(tz: IanaTimeZone, local: CivilDateTime, dis: Disambiguation) -> Int:
    try:
        _ = tz.to_utc_with(local, dis)
        return -1
    except e:
        return e.kind


def _to_utc_secs(tz: IanaTimeZone, local: CivilDateTime, dis: Disambiguation) raises -> Int:
    return tz.to_utc_with(local, dis).to_unix_secs()


def test_utc_fast_path_and_traits() raises:
    var utc = IanaTimeZone.UTC()
    assert_equal(utc.as_str(), "UTC")
    assert_equal(String(utc), "UTC")
    assert_true(IanaTimeZone.default() == utc)
    assert_true(IanaTimeZone.parse("UTC") == utc)

    var etc = IanaTimeZone.parse("Etc/UTC")
    assert_equal(etc.as_str(), "Etc/UTC")
    assert_equal(etc.offset_secs_at(1768478400), 0)
    assert_true(etc.to_time_zone_at(0) == TimeZone.utc())

    var dt = utc.to_local(1768478400, 123456789)
    assert_equal(Int(dt.year), 2026)
    assert_equal(Int(dt.month), 1)
    assert_equal(Int(dt.day), 15)
    assert_equal(Int(dt.hour), 12)
    assert_equal(Int(dt.minute), 0)
    assert_equal(Int(dt.second), 0)
    assert_equal(Int(dt.offset_secs), 0)
    assert_equal(Int(dt.nanosecond), 123456789)
    assert_true(_same(utc.to_utc(dt), dt))
    assert_equal(utc.to_epoch_ms(dt, Disambiguation.Reject), 1768478400123)

    # Invalid wall-clock date is rejected.
    var bad = CivilDateTime(2026, 2, 30, 0, 0, 0, 0, 0)
    var kind = -1
    try:
        _ = utc.map_local(bad)
    except e:
        kind = e.kind
    assert_equal(kind, TZE_INVALID_DATE_TIME)


def test_rejects_invalid_iana_names() raises:
    var bads = List[String]()
    for b in ["", "../UTC", "/UTC", "UTC/", "America//New_York", "America\\New_York", "America/./New_York", "+05:30", "-04:00", "GMT+05:00", "America/New York"]:
        bads.append(b)
    for bad in bads:
        assert_false(is_valid_iana_id(bad))
        assert_equal(_parse_kind(bad), TZE_INVALID_NAME)
    assert_false(is_valid_iana_id(String("A") * 256))


def test_os_zones_and_dst_transitions() raises:
    # Skip only in bare containers without host tzdata.
    if _parse_kind("America/New_York") == TZE_UNAVAILABLE:
        return
    var ny = IanaTimeZone.parse("America/New_York")
    assert_equal(_parse_kind("Mars/Olympus"), TZE_INVALID_NAME)
    assert_equal(ny.offset_secs_at(1768478400), -18000)  # Jan EST
    assert_equal(ny.offset_secs_at(1784116800), -14400)  # Jul EDT
    var ny_jan = ny.to_local_ms(1768478400000)
    assert_equal(Int(ny_jan.year), 2026)
    assert_equal(Int(ny_jan.month), 1)
    assert_equal(Int(ny_jan.day), 15)
    assert_equal(Int(ny_jan.hour), 7)
    assert_equal(Int(ny_jan.offset_secs), -18000)
    var lt = ny.to_local_time(1768478400000)
    assert_equal(lt.hour, 7)
    assert_equal(lt.offset, -18000)
    var fixed = ny.to_time_zone_at(1768478400000)
    assert_true(fixed == TimeZone.fixed_offset(-18000))
    assert_equal(LocaleFormats("en-US").time(1768478400000, DateSkeleton.Hm, fixed), "07:00")

    # America/New_York 2026-03-08 spring-forward gap: 01:59:59-05:00 -> 03:00:00-04:00 (07:00Z).
    var gap_mid = _dt(2026, 3, 8, 2, 30, 0)
    var gap = ny.map_local(gap_mid)
    assert_equal(gap.kind, MAP_GAP)
    assert_equal(gap.before_offset_secs, -18000)
    assert_equal(gap.after_offset_secs, -14400)
    assert_equal(gap.earlier.to_unix_secs(), 1772951400)  # 06:30Z (01:30-05:00)
    assert_equal(Int(gap.earlier.hour), 1)
    assert_equal(Int(gap.earlier.minute), 30)
    assert_equal(Int(gap.earlier.offset_secs), -18000)
    assert_equal(gap.later.to_unix_secs(), 1772955000)  # 07:30Z (03:30-04:00)
    assert_equal(Int(gap.later.hour), 3)
    assert_equal(Int(gap.later.minute), 30)
    assert_equal(Int(gap.later.offset_secs), -14400)
    assert_equal(ny.to_utc(gap_mid).to_unix_secs(), 1772955000)
    assert_equal(_to_utc_secs(ny, gap_mid, Disambiguation.Earlier), 1772951400)
    assert_equal(_to_utc_secs(ny, gap_mid, Disambiguation.Later), 1772955000)
    assert_equal(_to_utc_kind(ny, gap_mid, Disambiguation.Reject), TZE_NON_EXISTENT)
    # Exact gap edges: 02:00:00 is inside the gap, 03:00:00 is the first valid EDT instant.
    assert_equal(ny.to_utc(_dt(2026, 3, 8, 2, 0, 0)).to_unix_secs(), 1772953200)
    var edge = ny.map_local(_dt(2026, 3, 8, 3, 0, 0))
    assert_equal(edge.kind, MAP_SINGLE)
    assert_equal(edge.single_value().to_unix_secs(), 1772953200)

    # America/New_York 2026-11-01 fall-back fold: 01:00..02:00 occurs at -04:00 (05:00Z) and -05:00 (06:00Z).
    var fold_mid = _dt(2026, 11, 1, 1, 30, 0)
    var fold = ny.map_local(fold_mid)
    assert_equal(fold.kind, MAP_AMBIGUOUS)
    assert_equal(fold.earlier.to_unix_secs(), 1793511000)
    assert_equal(Int(fold.earlier.offset_secs), -14400)
    assert_equal(fold.later.to_unix_secs(), 1793514600)
    assert_equal(Int(fold.later.offset_secs), -18000)
    assert_equal(ny.to_utc(fold_mid).to_unix_secs(), 1793511000)
    assert_equal(_to_utc_secs(ny, fold_mid, Disambiguation.Earlier), 1793511000)
    assert_equal(_to_utc_secs(ny, fold_mid, Disambiguation.Later), 1793514600)
    assert_equal(_to_utc_kind(ny, fold_mid, Disambiguation.Reject), TZE_AMBIGUOUS)
    # Exact fold edges: 01:00:00 is ambiguous, 02:00:00 is unique EST (07:00Z).
    assert_equal(ny.map_local(_dt(2026, 11, 1, 1, 0, 0)).kind, MAP_AMBIGUOUS)
    var after_fold = ny.map_local(_dt(2026, 11, 1, 2, 0, 0))
    assert_equal(after_fold.kind, MAP_SINGLE)
    assert_equal(after_fold.single_value().to_unix_secs(), 1793516400)

    # Europe/Lisbon, Australia/Sydney (southern hemisphere), Asia/Kolkata (+05:30), Pacific/Chatham (+12:45/+13:45).
    var lisbon = IanaTimeZone.parse("Europe/Lisbon")
    assert_equal(lisbon.offset_secs_at(1768478400), 0)
    assert_equal(lisbon.offset_secs_at(1784116800), 3600)

    var sydney = IanaTimeZone.parse("Australia/Sydney")
    assert_equal(sydney.offset_secs_at(1768478400), 39600)  # Jan AEDT
    assert_equal(sydney.offset_secs_at(1784116800), 36000)  # Jul AEST
    assert_equal(_to_utc_secs(sydney, _dt(2026, 4, 5, 2, 30, 0), Disambiguation.Earlier), 1775316600)
    assert_equal(_to_utc_secs(sydney, _dt(2026, 4, 5, 2, 30, 0), Disambiguation.Later), 1775320200)
    assert_equal(sydney.to_utc(_dt(2026, 10, 4, 2, 30, 0)).to_unix_secs(), 1791045000)

    var kolkata = IanaTimeZone.parse("Asia/Kolkata")
    assert_equal(kolkata.offset_secs_at(1768478400), 19800)
    assert_equal(kolkata.offset_secs_at(1784116800), 19800)

    var chatham = IanaTimeZone.parse("Pacific/Chatham")
    assert_equal(chatham.offset_secs_at(1768478400), 49500)  # Jan +13:45
    assert_equal(chatham.offset_secs_at(1784116800), 45900)  # Jul +12:45


def test_tzif_parser_posix_footer_and_android_index() raises:
    var pairs = List[Tuple[Int, Int]]()
    pairs.append(_pair(0, -18000))
    var raw = _tzif(-17762, pairs, "EST5EDT,M3.2.0,M11.1.0")
    var data = parse_tzif(raw)
    assert_equal(data.span_at(-1).offset_secs, -17762)
    assert_equal(data.span_at(1772953199).offset_secs, -18000)
    assert_equal(data.span_at(1772953200).offset_secs, -14400)
    assert_equal(data.span_at(1793512800).offset_secs, -18000)

    # Chatham POSIX footer with angle-bracket abbr and sub-hour transition times.
    var ch = parse_posix_tz("<+1245>-12:45<+1345>,M9.5.0/2:45,M4.1.0/3:45").value()
    assert_equal(ch.span_at(1775311199).value().offset_secs, 49500)
    assert_equal(ch.span_at(1775311200).value().offset_secs, 45900)
    assert_equal(ch.span_at(1790431200).value().offset_secs, 49500)

    # Julian J60 always lands on March 1 regardless of leap year.
    var jul = parse_posix_tz("UTC0DST,J60/0,J300/0").value()
    assert_equal(jul.span_at(1709251199).value().offset_secs, 0)  # 2024 leap
    assert_equal(jul.span_at(1709251200).value().offset_secs, 3600)
    assert_equal(jul.span_at(1740787199).value().offset_secs, 0)  # 2025 non-leap
    assert_equal(jul.span_at(1740787200).value().offset_secs, 3600)

    # Fixed offset without DST.
    var ist = parse_posix_tz("IST-5:30").value()
    assert_equal(ist.span_at(0).value().offset_secs, 19800)

    # Malformed TZif and POSIX strings fail closed.
    assert_equal(_tzif_kind(_bytes("nope")), TZE_INVALID_NAME)
    assert_equal(_tzif_kind(List[UInt8](raw[0:30])), TZE_INVALID_NAME)
    assert_false(Bool(parse_posix_tz("BAD")))
    assert_false(Bool(parse_posix_tz("EST5EDT,M13.1.0,M11.1.0")))

    # Android tzdata 52-byte index entry parsing.
    var index = List[UInt8](length=104, fill=0)
    var name = _bytes("Etc/UTC")
    for i in range(len(name)):
        index[i] = name[i]
    var off = List[UInt8]()
    _be32(off, 128)
    var length = List[UInt8]()
    _be32(length, 56)
    for i in range(4):
        index[40 + i] = off[i]
        index[44 + i] = length[i]
    var found = find_android_entry(index, "Etc/UTC").value()
    assert_equal(found[0], 128)
    assert_equal(found[1], 56)
    assert_false(Bool(find_android_entry(index, "Missing/Zone")))
    assert_false(Bool(find_android_entry(List[UInt8](index[0:50]), "Etc/UTC")))

    var tz = IanaTimeZone.from_tzif_for_test("Test/NY", data^)
    assert_equal(tz.offset_secs_at(1772953200), -14400)


def _span(start: Int, end: Int, off: Int) -> OffsetSpan:
    return OffsetSpan(Optional[Int](start), Optional[Int](end), off)


struct DateLineProbe(SpanSource):
    """24-hour date-line jump (-10:00 -> +14:00 at `t`)."""

    var t: Int

    def __init__(out self, t: Int):
        self.t = t

    def span_at(self, utc_secs: Int) raises TimeZoneError -> OffsetSpan:
        if utc_secs < self.t:
            return OffsetSpan(None, Optional[Int](self.t), -36000)
        return OffsetSpan(Optional[Int](self.t), None, 50400)


def test_span_cache_merges_and_bounds_and_24h_gap() raises:
    var cache = SpanCache()
    cache.insert(_span(0, 86400, -18000))
    cache.insert(_span(86400, 172800, -18000))
    assert_equal(cache.len(), 1)
    assert_true(cache.get(100000).value() == _span(0, 172800, -18000))
    cache.insert(_span(172800, 259200, -14400))
    assert_equal(cache.len(), 2)
    for i in range(100):
        cache.insert(_span(i * 10, i * 10 + 10, (i % 2) * 3600))
    assert_true(cache.len() <= 64)

    var t = 1000000
    var mid_gap = t  # strictly between t - 36_000 and t + 50_400
    var mapping = map_local_with_probe(mid_gap, 0, mid_gap - 90000, mid_gap + 90000, DateLineProbe(t))
    assert_equal(mapping.kind, MAP_GAP)
    assert_equal(mapping.before_offset_secs, -36000)
    assert_equal(mapping.after_offset_secs, 50400)


def test_tzif_rejects_leap_seconds_and_duplicate_transitions() raises:
    # Valid-sized TZif v1 payload with leapcnt = 1 (4-byte occur + 4-byte corr).
    var v1_leap = List[UInt8]()
    _write_hdr(v1_leap, 0, 1, 0, 1)
    _be32(v1_leap, 0)
    v1_leap.append(0)
    v1_leap.append(0)
    v1_leap.append(0)
    _be32(v1_leap, 78796800)
    _be32(v1_leap, 1)
    assert_equal(_tzif_kind(v1_leap), TZE_UNAVAILABLE)

    # Valid-sized TZif v2 payload with h2.leap = 1 (8-byte occur + 4-byte corr).
    var v2_leap = List[UInt8]()
    _write_hdr(v2_leap, 50, 0, 0, 1)
    _be32(v2_leap, 0)
    v2_leap.append(0)
    v2_leap.append(0)
    v2_leap.append(0)
    _write_hdr(v2_leap, 50, 1, 0, 1)
    _be32(v2_leap, 0)
    v2_leap.append(0)
    v2_leap.append(0)
    v2_leap.append(0)
    _be64(v2_leap, 78796800)
    _be32(v2_leap, 1)
    v2_leap.extend(_bytes("\nUTC0\n"))
    assert_equal(_tzif_kind(v2_leap), TZE_UNAVAILABLE)

    # Duplicate and decreasing transition timestamps are rejected; strictly ascending succeeds.
    var dup = List[Tuple[Int, Int]]()
    dup.append(_pair(1000, 3600))
    dup.append(_pair(1000, 7200))
    assert_equal(_tzif_kind(_tzif(0, dup, "UTC0")), TZE_INVALID_NAME)
    var dec = List[Tuple[Int, Int]]()
    dec.append(_pair(2000, 3600))
    dec.append(_pair(1000, 7200))
    assert_equal(_tzif_kind(_tzif(0, dec, "UTC0")), TZE_INVALID_NAME)
    var asc = List[Tuple[Int, Int]]()
    asc.append(_pair(1000, 3600))
    asc.append(_pair(1001, 7200))
    assert_equal(_tzif_kind(_tzif(0, asc, "UTC0")), -1)


def _icu_kind(found: Int, status: Int, tr_ms: Float64) -> Int:
    try:
        var r = decode_icu_transition(found, status, tr_ms)
        if r:
            return 1_000_000 + r.value()
        return -1
    except e:
        return e.kind


def test_windows_icu_transition_query_propagates_errors_instead_of_none() raises:
    assert_false(u_failure(0))
    assert_false(u_failure(-128))
    assert_true(u_failure(1))

    # ICU failure (status > 0) must return Err, never Ok(None) (which would cache unbounded spans).
    assert_equal(_icu_kind(0, 1, 0.0), TZE_UNAVAILABLE)
    assert_equal(_icu_kind(1, 1, 1000.0), TZE_UNAVAILABLE)

    # Only status <= 0 with found == 0 represents an absent transition.
    assert_equal(_icu_kind(0, 0, 0.0), -1)
    assert_equal(_icu_kind(0, -128, 0.0), -1)

    # Valid transitions (including negative ICU warning codes and sub-second negative ms).
    assert_equal(_icu_kind(1, 0, 1772953200000.0), 1_000_000 + 1772953200)
    assert_equal(_icu_kind(1, -128, -1.0), 1_000_000 - 1)

    # Non-finite or out-of-range reported transitions must not be coerced to Ok(None).
    assert_equal(_icu_kind(1, 0, nan[DType.float64]()), TZE_OUT_OF_RANGE)
    assert_equal(_icu_kind(1, 0, inf[DType.float64]()), TZE_OUT_OF_RANGE)
    assert_equal(_icu_kind(1, 0, 9.0e15), TZE_OUT_OF_RANGE)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
