# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-time/tests/time.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_time.civil import CivilDateTime, parse_rfc3339
from rune_time.clock import Instant, SystemTime, UNIX_EPOCH


def test_instant_arithmetic() raises:
    var t0 = Instant.now()
    var later = t0.checked_add(1000).value()
    assert_equal(later.checked_duration_since(t0).value(), 1000)
    assert_false(t0.checked_duration_since(later).__bool__())
    assert_equal(t0.duration_since(later), 0)
    assert_equal(later.checked_sub(1000).value().nanos, t0.nanos)
    assert_true(t0.nanos <= Instant.now().nanos)


def test_system_time_epoch_and_civil_bridge() raises:
    assert_equal(UNIX_EPOCH.nanos, 0)
    var now = SystemTime.now()
    assert_true(now.duration_since_epoch().__bool__())
    var epoch = parse_rfc3339("1970-01-01T00:00:00Z")
    assert_equal(epoch.to_system_time(), 0)
    var pre = parse_rfc3339("1969-12-31T23:59:59.5Z")
    assert_equal(pre.to_system_time(), -500000000)
    var back = CivilDateTime.from_system_time(pre.to_system_time())
    assert_equal(back.to_unix_secs(), -1)
    assert_equal(back.nanosecond, 500000000)
    var sub100 = parse_rfc3339("2026-12-16T00:00:00.123456789Z")
    var round = CivilDateTime.from_system_time(sub100.to_system_time())
    assert_equal(round.nanosecond, 123456789)
    assert_equal(round.to_unix_secs(), sub100.to_unix_secs())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
