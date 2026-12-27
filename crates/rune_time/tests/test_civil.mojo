# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-time/src/civil.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal
from rune_time.civil import CivilDateTime, civil_from_days, days_from_civil, days_in_month, parse_rfc3339


def test_epoch_and_gregorian_roundtrips() raises:
    assert_equal(days_from_civil(1970, 1, 1), 0)
    assert_equal(days_from_civil(1969, 12, 31), -1)
    assert_equal(days_in_month(1900, 2), 28)
    assert_equal(days_in_month(2000, 2), 29)
    for year in range(-800, 2401):
        for month in range(1, 13):
            var m = UInt8(month)
            var y = Int32(year)
            var day = days_in_month(y, m)
            var date = civil_from_days(days_from_civil(y, m, day))
            assert_equal(date[0], y)
            assert_equal(date[1], m)
            assert_equal(date[2], day)


def test_negative_fractional_epoch() raises:
    var date = CivilDateTime.from_unix_millis(-1)
    assert_equal(date.year, 1969)
    assert_equal(date.month, 12)
    assert_equal(date.day, 31)
    assert_equal(date.hour, 23)
    assert_equal(date.minute, 59)
    assert_equal(date.second, 59)
    assert_equal(date.nanosecond, 999000000)
    assert_equal(date.to_unix_secs(), -1)


def test_timestamp_offset_and_fraction() raises:
    var local = parse_rfc3339("1970-01-01t01:30:00.1234567899+01:30")
    assert_equal(local.to_unix_secs(), 0)
    assert_equal(local.offset_secs, 5400)
    assert_equal(local.nanosecond, 123456789)
    var utc = parse_rfc3339("1970-01-01T00:00:00z")
    assert_equal(utc.to_unix_secs(), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
