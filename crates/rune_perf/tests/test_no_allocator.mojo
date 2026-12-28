# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf/tests/no_allocator.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""A binary without procwatch::alloc::Counting installed: allocation figures stay unknown."""
from std.testing import TestSuite, assert_true, assert_false
from rune_perf.lib import take_allocated_bytes
from rune_perf.live import LatencyHistogram, RssTrend, quantile_p995


def test_allocation_bytes_are_unknown_without_the_counting_allocator() raises:
    for _ in range(3):
        var block = List[UInt8](length=64, fill=0)
        _ = block[0]
        assert_false(take_allocated_bytes())


def test_live_reducers_work_without_counting_allocator_and_do_not_touch_watermark() raises:
    var hist = LatencyHistogram(5_000_000)
    var trend = RssTrend(30_000_000_000, 2_000_000_000)
    for i in range(250):
        hist.push(1_000_000 + i * 10_000)
        trend.push(i * 1_000_000_000, 100_000_000 + i * 1024)
    assert_true(hist.quantile(quantile_p995()))
    assert_true(trend.bytes_per_second())
    assert_false(take_allocated_bytes())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
