# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-time/tests/time.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false, assert_raises
from rune_time.civil import (
    CivilDateTime, civil_from_days, days_from_civil, days_in_month, is_leap_year, parse_rfc3339,
)


def test_hinnant_calendar_key_dates() raises:
    assert_equal(days_from_civil(1970, 1, 1), 0)
    assert_equal(days_from_civil(2000, 2, 29), 11016)
    var d = civil_from_days(11016)
    assert_equal(d[0], 2000)
    assert_equal(d[1], 2)
    assert_equal(d[2], 29)
    assert_true(is_leap_year(0))
    assert_true(is_leap_year(2000))
    assert_true(is_leap_year(2024))
    assert_false(is_leap_year(1900))
    assert_false(is_leap_year(2100))
    assert_equal(days_in_month(2000, 2), 29)
    assert_equal(days_in_month(2025, 2), 28)
    assert_equal(days_in_month(2100, 2), 28)
    assert_equal(days_in_month(2026, 0), 0)
    assert_equal(days_in_month(2026, 13), 0)


def test_rfc3339_round_trip_and_nanos() raises:
    var sub100 = parse_rfc3339("2026-12-16T00:00:00.123456789Z")
    assert_equal(sub100.nanosecond, 123456789)
    assert_equal(sub100.format_rfc3339(), "2026-12-16T00:00:00.123456789Z")
    assert_equal(CivilDateTime.from_unix_timestamp(1797379200, 123456789).offset_secs, 0)
    assert_equal(CivilDateTime.from_unix_timestamp(1797379200, 123456789).nanosecond, 123456789)
    var y0 = parse_rfc3339("0000-01-01T00:00:00Z")
    assert_equal(y0.to_unix_secs(), -62167219200)
    assert_equal(y0.format_rfc3339(), "0000-01-01T00:00:00Z")
    var lower = parse_rfc3339("2026-12-16t00:00:00.000000001z")
    assert_equal(lower.nanosecond, 1)
    assert_equal(lower.format_rfc3339(), "2026-12-16T00:00:00.000000001Z")
    var neg_zero = parse_rfc3339("2026-12-16T00:00:00-00:00")
    assert_equal(neg_zero.offset_secs, 0)
    assert_equal(neg_zero.format_rfc3339(), "2026-12-16T00:00:00Z")


def test_rfc3339_offsets() raises:
    var plus = parse_rfc3339("2026-12-16T01:30:00+05:30")
    assert_equal(plus.offset_secs, 5 * 3600 + 30 * 60)
    assert_equal(plus.format_rfc3339(), "2026-12-16T01:30:00+05:30")
    var plus_utc = parse_rfc3339("2026-12-15T20:00:00Z")
    assert_equal(plus.format_rfc3339_utc(), "2026-12-15T20:00:00Z")
    assert_equal(plus_utc.to_offset(plus.offset_secs).format_rfc3339(), "2026-12-16T01:30:00+05:30")
    var minus = parse_rfc3339("2026-12-16T22:15:30.25-05:00")
    assert_equal(minus.offset_secs, -5 * 3600)
    assert_equal(minus.nanosecond, 250000000)
    assert_equal(minus.format_rfc3339(), "2026-12-16T22:15:30.25-05:00")
    var max_off = parse_rfc3339("2026-12-16T00:00:00+23:59")
    assert_equal(max_off.offset_secs, 86340)
    var min_off = parse_rfc3339("2026-12-16T00:00:00-23:59")
    assert_equal(min_off.offset_secs, -86340)


def test_rfc3339_error_names() raises:
    with assert_raises(contains="InvalidDate"):
        _ = parse_rfc3339("2025-02-29T00:00:00Z")
    with assert_raises(contains="InvalidDate"):
        _ = parse_rfc3339("2026-04-31T00:00:00Z")
    with assert_raises(contains="InvalidTime"):
        _ = parse_rfc3339("2026-12-16T24:00:00Z")
    with assert_raises(contains="InvalidTime"):
        _ = parse_rfc3339("2026-12-16T00:00:60Z")
    with assert_raises(contains="InvalidOffset"):
        _ = parse_rfc3339("2026-12-16T00:00:00+24:00")
    with assert_raises(contains="InvalidOffset"):
        _ = parse_rfc3339("2026-12-16T00:00:00+00:60")
    with assert_raises(contains="InvalidFormat"):
        _ = parse_rfc3339("2026-12-16T00:00:00.Z")
    with assert_raises(contains="InvalidFormat"):
        _ = parse_rfc3339("2026-12-16T00:00:00Zx")
    with assert_raises(contains="InvalidOffset"):
        _ = parse_rfc3339("2026-12-16T00:00:00+24:00X")
    with assert_raises(contains="OutOfRange"):
        _ = CivilDateTime.from_unix_secs(9223372036854775807)


def test_format_and_offset_errors() raises:
    var sub_minute = CivilDateTime(2026, 12, 16, 0, 0, 0, 0, 90)
    with assert_raises(contains="InvalidOffset"):
        _ = sub_minute.format_rfc3339()
    var too_late = CivilDateTime(10000, 1, 1, 0, 0, 0, 0, 0)
    with assert_raises(contains="OutOfRange"):
        _ = too_late.format_rfc3339()
    var invalid_lit = CivilDateTime(2025, 2, 29, 0, 0, 0, 0, 0)
    assert_false(invalid_lit.is_valid())
    with assert_raises(contains="InvalidDate"):
        _ = invalid_lit.format_rfc3339()
    assert_true(CivilDateTime.new(2026, 12, 16, 0, 0, 0).is_valid())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
