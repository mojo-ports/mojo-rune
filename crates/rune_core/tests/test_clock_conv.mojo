# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/clock_conv.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Upstream has no tests for clock_conv; these pin its documented behaviour.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.clock_conv import *


def test_ms_ns_round_trip_and_floor() raises:
    assert_equal(unix_ms_to_unix_ns(1500), 1_500_000_000)
    assert_equal(unix_ns_to_unix_ms(1_500_999_999), 1500)
    # Negative values floor (div_euclid), not truncate.
    assert_equal(unix_ns_to_unix_ms(-1), -1)
    assert_equal(unix_ns_to_unix_ms(-1_000_000), -1)
    assert_equal(unix_ns_to_unix_ms(-1_000_001), -2)
    var ms: List[Int64] = [0, 1, -1, 1700000000123, -1700000000123, Int64.max, Int64.min]
    for i in range(len(ms)):
        assert_equal(unix_ns_to_unix_ms(unix_ms_to_unix_ns(ms[i])), ms[i])


def test_ns_to_unix_ms_saturates() raises:
    assert_equal(unix_ns_to_unix_ms(Int128.max), Int64.max)
    assert_equal(unix_ns_to_unix_ms(Int128.min), Int64.min)


def test_system_time_split() raises:
    assert_equal(system_time_to_unix_ns(2, 5, False), 2_000_000_005)
    assert_equal(system_time_to_unix_ns(2, 5, True), -2_000_000_005)
    var s = unix_ns_to_system_time(3_000_000_007)
    assert_true(s == UnixSplit(3, 7, False))
    var n = unix_ns_to_system_time(-3_000_000_007)
    assert_true(n == UnixSplit(3, 7, True))
    assert_equal(system_time_to_unix_ns(Int64(n.secs), n.sub_ns, n.before_epoch), -3_000_000_007)
    assert_equal(saturating_neg(Int128.min), Int128.max)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
