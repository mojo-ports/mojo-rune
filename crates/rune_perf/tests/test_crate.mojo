# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf/src/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Stats, detector and frame-timing tests.

Not ported (reason: threads): the spawned-thread half of
allocation_deltas_start_from_a_baseline_and_stay_on_this_thread. Mojo 1.3 has no threads, and
take_allocated_bytes has no counting allocator to report bytes, so only the baseline is checked.
"""
from std.math import inf, nan
from std.testing import TestSuite, assert_true, assert_equal
from rune_json.value import Value
from rune_perf.incident import Detector, Finding, rule_fd_growth, rule_long_frames, rule_memory_growth, rule_stall
from rune_perf.lib import Frame, Outcome, RECENT, take_allocated_bytes
from rune_perf.stats import Sample, Stats


def _untimed(at_ms: UInt64) -> Sample:
    return Sample(at_ms, Frame(0, 0, Outcome(2)))


def _timed(at_ms: UInt64, work: Float64) -> Sample:
    var f = Frame(0, 0, Outcome(2))
    f.update_ms = Optional[Float64](work)
    f.render_ms = Optional[Float64](0.0)
    return Sample(at_ms, f)


def _get(v: Value, key: String) raises -> Value:
    return v.get(key).value().copy()


def _is_null(v: Value, key: String) raises -> Bool:
    var got = v.get(key)
    if not got:
        return False
    return got.value().is_null()


def _f(v: Value, key: String) raises -> Float64:
    return _get(v, key).as_f64().value()


def _u(v: Value, key: String) raises -> UInt64:
    return _get(v, key).as_u64().value()


def test_optional_counters_stay_unavailable_and_invalid_timings_are_rejected() raises:
    var stats = Stats()
    _ = stats.accept(_untimed(0))
    var j = stats.json()
    for name in ["work_ms", "ui_allocated_bytes", "gpu_ms", "input_to_frame_ms", "lifetime_max_ui_allocated_bytes"]:
        assert_true(_is_null(j, String(name)))

    var f = Frame(1, 1, Outcome(0))
    f.update_ms = Optional[Float64](nan[DType.float64]())
    f.render_ms = Optional[Float64](-1.0)
    f.gpu_ms = Optional[Float64](inf[DType.float64]())
    f.sanitize()
    assert_true(not f.update_ms)
    assert_true(not f.render_ms)
    assert_true(not f.gpu_ms)

    var big = Frame(0, 0, Outcome(2))
    big.update_ms = Optional[Float64](1.7976931348623157e308)
    big.render_ms = Optional[Float64](1.7976931348623157e308)
    assert_true(not big.work_ms())

    var ok = Frame(1, 1, Outcome(0))
    ok.update_ms = Optional[Float64](2.0)
    ok.render_ms = Optional[Float64](1.0)
    assert_equal(ok.work_ms().value(), 3.0)


def test_history_is_bounded_and_idle_is_not_work() raises:
    var stats = Stats()
    for n in range(10_000):
        _ = stats.accept(_timed(UInt64(n), Float64(n)))
    var j = stats.json()
    assert_equal(_u(j, "recent_count"), UInt64(RECENT))
    assert_equal(_f(_get(j, "work_ms"), "p50"), 9699.0)
    assert_equal(_f(_get(j, "work_ms"), "p95"), 9969.0)
    assert_equal(_get(j, "recent_anomalies").len(), 20)
    stats.prune(70_000)
    assert_true(_is_null(stats.json(), "work_ms"))
    assert_equal(_f(stats.json(), "lifetime_max_work_ms"), 9999.0)


def test_anomalies_rate_limit_logs_but_keep_counts() raises:
    var stats = Stats()
    for _ in range(10):
        assert_true(stats.accept(_timed(0, 20.0)))
    assert_true(not stats.accept(_timed(999, 20.0)))
    assert_true(stats.accept(_timed(1000, 20.0)))
    var j = stats.json()
    assert_equal(_u(j, "anomalies"), 12)
    assert_equal(_u(j, "log_suppressed"), 1)


def test_long_frames_require_repetition_and_do_not_mix_windows() raises:
    var stats = Stats()
    var d = Detector()
    for n in range(3):
        var s = _timed(UInt64(n), 20.0)
        s.frame.window = UInt64(n)
        _ = stats.accept(s)
        assert_true(not d.frame(s, stats))
    for n in range(3, 5):
        _ = stats.accept(_timed(UInt64(n), 20.0))
    var long_frame = d.frame(_timed(5, 20.0), stats)
    assert_true(long_frame.__bool__())
    assert_true(long_frame.value().rule == rule_long_frames())
    assert_true(not d.frame(_untimed(5000), stats))
    var stall = d.frame(_timed(5001, 250.0), stats)
    assert_true(stall.__bool__())
    assert_true(stall.value().rule == rule_stall())


def test_incident_cooldown_requires_worsening() raises:
    var d = Detector()
    var f = Finding(rule_stall(), 0, None, 250.0, Value.null())
    assert_true(d.admit(0, f))
    assert_true(not d.admit(60_001, f))
    f.severity = 400.0
    assert_true(not d.admit(59_999, f))
    assert_true(d.admit(60_001, f))


def test_growth_uses_completed_floors_and_rejects_plateaus_spikes_gaps_and_missing_reads() raises:
    var base: UInt64 = 100 << 20
    for scenario in range(5):
        var d = Detector()
        var findings = List[Finding]()
        for minute in range(6):
            var m = UInt64(minute)
            var value = base
            if scenario == 0 or scenario == 3 or scenario == 4:
                value = base + m * (20 << 20)
            elif scenario == 2 and minute == 2:
                value = base * 3
            var at = m
            if scenario == 3 and minute > 2:
                at = m + 2
            var footprint: Optional[UInt64] = Optional[UInt64](value)
            if scenario == 4 and minute == 2:
                footprint = None
            findings = d.process(at * 60_000, footprint, Optional[UInt32](100))
        var expected = 1 if scenario == 0 else 0
        assert_equal(len(findings), expected)
        if scenario == 0:
            assert_true(findings[0].rule == rule_memory_growth())

    var d = Detector()
    for n in range(5):
        var none_found = d.process(UInt64(n) * 60_000, None, Optional[UInt32](UInt32(100 + n * 10)))
        assert_equal(len(none_found), 0)
    var fds = d.process(300_000, None, Optional[UInt32](150))
    assert_equal(len(fds), 1)
    assert_true(fds[0].rule == rule_fd_growth())


def test_allocation_deltas_start_from_a_baseline() raises:
    assert_true(not take_allocated_bytes())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
