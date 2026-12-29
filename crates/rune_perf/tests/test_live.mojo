# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf/src/live_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Live reducers and the non-macOS footprint rule. Durations are Int nanoseconds.

Not ported (reason: CacheCounts is not in live.mojo, which is owned by 149.5):
  cache_counts_computes_exact_hit_rates_and_returns_none_when_empty.
Not ported (reason: layout rule): size_of(LatencyHistogram) <= 4736 B.
Layout rule, value checks instead: live_reducers_allocate_zero_bytes_and_preserve_take_allocated_bytes_watermark
  checks the reducer values and the clear() state. Its zero-allocation count and the
  take_allocated_bytes watermark (Some(256)) are not ported (no counting allocator in Mojo 1.3).
The non-macOS test drops its cfg(not wasm32) gate; `Detector.process` takes the footprint
directly (see incident.mojo).
"""
from std.testing import TestSuite, assert_true, assert_false, assert_equal
from rune_perf.incident import Detector
from rune_perf.live import (
    BinRange,
    LATENCY_WINDOW,
    LatencyHistogram,
    Quantile,
    RssTrend,
    VERDICT_BREACH,
    VERDICT_CALM,
    VERDICT_WARMING,
    quantile_p50,
    quantile_p95,
    quantile_p99,
    quantile_p995,
)

comptime S: Int = 1_000_000_000


def _next(mut seed: UInt64) -> UInt64:
    seed ^= seed << 13
    seed ^= seed >> 7
    seed ^= seed << 17
    return seed


def _contains(r: BinRange, d: Int) -> Bool:
    return d >= r.lower_ns and (r.upper_ns == -1 or d < r.upper_ns)


def _sorted(values: List[Int]) -> List[Int]:
    var out = List[Int]()
    for v in values:
        var pos = len(out)
        while pos > 0 and out[pos - 1] > v:
            pos -= 1
        out.insert(pos, v)
    return out^


def _is_check_step(n: Int) -> Bool:
    return (
        n == 1 or n == 2 or n == 199 or n == 200 or n == 201 or n == 999 or n == 1000 or n == 1001 or n == 1350
    )


def test_latency_histogram_matches_exact_sorted_nearest_rank_through_evictions() raises:
    var budget = 5_000_000
    var hist = LatencyHistogram(budget)
    var reference = List[Int]()

    assert_true(hist.is_empty())
    assert_equal(hist.count(), 0)
    assert_true(not hist.mean())
    assert_true(not hist.max())
    assert_true(not hist.quantile(quantile_p50()))
    assert_equal(hist.verdict_at(quantile_p995(), 200), VERDICT_WARMING)

    # Deterministic pseudo-random stream covering fine, coarse, ties, edges, and overflow.
    var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
    for step in range(1350):
        var m = step % 23
        var d: Int
        if m == 0:
            d = 0
        elif m == 1:
            d = 49_999
        elif m == 2:
            d = 50_000
        elif m == 3:
            d = 9_999_999
        elif m == 4:
            d = 10_000_000
        elif m == 5:
            d = 64_999_999
        elif m == 6:
            d = 65_000_000
        elif m == 7:
            d = 600_000_000
        elif m == 8:
            d = 4_999_000
        elif m == 9:
            d = 5_000_000
        else:
            d = Int(_next(seed) % 20_000) * 1000
        hist.push(d)
        if len(reference) == LATENCY_WINDOW:
            _ = reference.pop(0)
        reference.append(d)

        # Verify at key boundaries and periodically across the full eviction window.
        if _is_check_step(step + 1) or step % 37 == 0:
            assert_equal(hist.count(), len(reference))
            var sorted = _sorted(reference)
            var qs = List[Quantile]()
            qs.append(quantile_p50())
            qs.append(quantile_p95())
            qs.append(quantile_p99())
            qs.append(quantile_p995())
            for q in qs:
                var expected = sorted[q.rank(len(sorted)) - 1]
                var r = hist.quantile(q)
                assert_true(r.__bool__())
                assert_true(_contains(r.value(), expected))
            var expected_max = sorted[len(sorted) - 1]
            assert_equal(hist.max().value(), expected_max)
            var expected_breaches = 0
            var sum = 0
            for v in reference:
                if v >= budget:
                    expected_breaches += 1
                sum += v
            assert_equal(hist.breaches_count(), expected_breaches)
            assert_equal(hist.mean().value(), sum // len(reference))

    hist.clear()
    assert_true(hist.is_empty())
    assert_equal(hist.breaches_count(), 0)
    assert_true(not hist.max())
    assert_true(not hist.mean())
    assert_true(not hist.quantile(quantile_p995()))


def test_latency_histogram_bin_edges_and_overflow_bounds() raises:
    var samples = List[Int]()
    var lowers = List[Int]()
    var uppers = List[Int]()
    samples.append(0); lowers.append(0); uppers.append(50_000)
    samples.append(49_999); lowers.append(0); uppers.append(50_000)
    samples.append(50_000); lowers.append(50_000); uppers.append(100_000)
    samples.append(9_999_999); lowers.append(9_950_000); uppers.append(10_000_000)
    samples.append(10_000_000); lowers.append(10_000_000); uppers.append(11_000_000)
    samples.append(64_999_999); lowers.append(64_000_000); uppers.append(65_000_000)
    samples.append(65_000_000); lowers.append(65_000_000); uppers.append(-1)
    samples.append(600_000_000); lowers.append(65_000_000); uppers.append(-1)
    for i in range(len(samples)):
        var h = LatencyHistogram(5_000_000)
        h.push(samples[i])
        var r = h.quantile(quantile_p995())
        assert_true(r.__bool__())
        assert_equal(r.value().lower_ns, lowers[i])
        assert_equal(r.value().upper_ns, uppers[i])
        assert_equal(h.max().value(), samples[i])


def test_latency_histogram_exact_verdict_inside_bin_and_five_vs_six_breaches() raises:
    # Budget falls strictly inside bin [5.00 ms, 5.05 ms).
    var budget = 5_025_000
    var h = LatencyHistogram(budget)
    # 995 samples at 5.010 ms (same bin as budget, but strictly below budget).
    for _ in range(995):
        h.push(5_010_000)
    # 5 samples at 5.030 ms (same bin as budget, at/above budget).
    for _ in range(5):
        h.push(5_030_000)
    assert_equal(h.count(), 1000)
    assert_equal(h.breaches_count(), 5)
    # At n=1,000, rank 995 is still below budget (1000 - 5 == 995).
    assert_equal(h.verdict_at(quantile_p995(), 200), VERDICT_CALM)

    # A 6th breach evicts one 5.010 ms sample: now rank 995 breaches.
    h.push(5_030_000)
    assert_equal(h.breaches_count(), 6)
    assert_equal(h.verdict_at(quantile_p995(), 200), VERDICT_BREACH)

    # Warming and a single-frame breach coexist cleanly.
    var warming = LatencyHistogram(5_000_000)
    warming.push(12_000_000)
    assert_equal(warming.breaches_count(), 1)
    assert_equal(warming.verdict_at(quantile_p995(), 200), VERDICT_WARMING)


def test_latency_histogram_evicts_exact_max() raises:
    var h = LatencyHistogram(5_000_000)
    h.push(600_000_000)
    for _ in range(999):
        h.push(2_000_000)
    assert_equal(h.max().value(), 600_000_000)
    # Next push evicts the 600 ms stall.
    h.push(3_000_000)
    assert_equal(h.max().value(), 3_000_000)


def test_rss_trend_computes_exact_slopes_on_irregular_timestamps() raises:
    var trend = RssTrend(30 * S, 2 * S)
    assert_true(not trend.bytes_per_second())

    # Fewer than 3 points or insufficient span -> None.
    trend.push(0, 100_000_000)
    trend.push(500_000_000, 100_500_000)
    assert_true(not trend.bytes_per_second())
    trend.push(1_500_000_000, 101_500_000)
    assert_true(not trend.bytes_per_second())

    # Exact +1,000,000 bytes/s on irregular timestamps spanning >= 2 s.
    trend.push(3_250_000_000, 103_250_000)
    var slope = trend.bytes_per_second().value()
    assert_true(abs(slope - 1_000_000.0) < 1e-6)

    # Out-of-order older timestamp is ignored.
    trend.push(2_000_000_000, 999_999_999)
    var slope2 = trend.bytes_per_second().value()
    assert_true(abs(slope2 - 1_000_000.0) < 1e-6)

    # Duplicate timestamp replaces the latest sample in place.
    trend.push(3_250_000_000, 103_250_000)
    assert_equal(trend.count(), 4)

    # Flat samples return exact 0.0.
    var flat = RssTrend(30 * S, 2 * S)
    for s in [0, 1, 3, 5]:
        flat.push(s * S, 512 << 20)
    assert_equal(flat.bytes_per_second().value(), 0.0)

    # Negative slope (-2 MiB/s).
    var falling = RssTrend(30 * S, 2 * S)
    var base = 500 << 20
    for s in [0, 2, 7]:
        falling.push(s * S, base - s * (2 << 20))
    var neg = falling.bytes_per_second().value()
    assert_true(abs(neg + Float64(2 << 20)) < 1e-3)

    # Long gap evicts stale entries beyond horizon.
    falling.push(100 * S, base)
    assert_equal(falling.count(), 1)
    assert_true(not falling.bytes_per_second())

    falling.clear()
    assert_true(falling.is_empty())


def test_live_reducers_allocate_zero_bytes_and_preserve_take_allocated_bytes_watermark() raises:
    # Value checks only (see module docstring for the allocation and watermark parts).
    var hist = LatencyHistogram(5_000_000)
    var trend = RssTrend(30 * S, 2 * S)
    for i in range(1200):
        hist.push(500_000 + (i % 50) * 150_000)
        _ = hist.quantile(quantile_p995())
        _ = hist.verdict_at(quantile_p995(), 200)
        if i % 50 == 0:
            trend.push(Int(i // 50) * S, 100_000_000 + i * 4096)
            _ = trend.bytes_per_second()
    _ = hist.mean()
    _ = hist.max()
    assert_equal(hist.count(), LATENCY_WINDOW)
    assert_true(hist.quantile(quantile_p995()).__bool__())
    assert_true(trend.bytes_per_second().__bool__())
    hist.clear()
    trend.clear()
    assert_equal(hist.count(), 0)
    assert_true(not hist.mean())
    assert_equal(trend.count(), 0)


def test_non_macos_rss_never_substitutes_for_footprint_growth_incident() raises:
    # The footprint stays None off macOS, so resident memory never raises a growth finding.
    var detector = Detector()
    for minute in range(7):
        var findings = detector.process(UInt64(minute) * 60_000, None, None)
        assert_equal(len(findings), 0)


def test_rss_trend_preserves_precision_above_f64_exact_integer_limit() raises:
    var trend = RssTrend(30 * S, 2 * S)
    var base = (1 << 54) + 123
    trend.push(0, base)
    trend.push(1 * S, base + 1)
    trend.push(3 * S, base + 3)
    var slope = trend.bytes_per_second().value()
    assert_true(abs(slope - 1.0) < 1e-9)


def test_latency_histogram_u32_ns_saturation_eviction() raises:
    var h = LatencyHistogram(5_000_000)
    var sat = 4_294_967_295
    h.push(10 * S)
    assert_equal(h.max().value(), sat)
    assert_equal(h.mean().value(), sat)
    assert_equal(h.breaches_count(), 1)
    # Evicting the saturated sample leaves exact zero drift in mean, max, and breaches.
    for _ in range(LATENCY_WINDOW):
        h.push(2_000_000)
    assert_equal(h.count(), LATENCY_WINDOW)
    assert_equal(h.breaches_count(), 0)
    assert_equal(h.max().value(), 2_000_000)
    assert_equal(h.mean().value(), 2_000_000)

    # Breach parity holds even when both budget and sample exceed u32::MAX ns.
    var long_budget = LatencyHistogram(5 * S)
    long_budget.push(6 * S)
    assert_equal(long_budget.breaches_count(), 1)
    assert_equal(long_budget.verdict_at(quantile_p995(), 1), VERDICT_BREACH)
    for _ in range(LATENCY_WINDOW):
        long_budget.push(S)
    assert_equal(long_budget.breaches_count(), 0)
    assert_equal(long_budget.verdict_at(quantile_p995(), 1), VERDICT_CALM)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
