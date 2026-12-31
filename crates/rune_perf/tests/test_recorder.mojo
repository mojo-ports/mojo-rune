# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf/src/recorder/tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Recorder tests: bounded overflow with drop counts, and shutdown/drop waking a parked worker.

Not ported: the report-path zero-allocation assertion (no counting allocator in Mojo 1.3) and the
ignored overhead benchmark.
"""
from std.testing import TestSuite, assert_equal, assert_true
from rune_perf.lib import Config, Frame, Outcome, QUEUE
from rune_perf.recorder.mod import Recorder, park_until_stop
from rune_thread.job import spawn_job


def _frame(window: UInt64, seq: UInt64) -> Frame:
    var f = Frame(window, seq, Outcome(0))
    f.update_ms = Float64(1.0)
    f.render_ms = Float64(1.0)
    return f^


def test_report_path_overflow_is_bounded_and_counted() raises:
    var rec = Recorder(Config("", "app"))
    assert_true(rec.record(_frame(1, 0)))
    assert_equal(rec.drain_count(), 1)
    for n in range(1000):
        _ = rec.record(_frame(1, UInt64(n)))
    assert_equal(rec.dropped_samples(), UInt64(1000 - QUEUE))
    assert_equal(rec.drain_count(), QUEUE)


def test_shutdown_wakes_a_parked_worker() raises:
    var rec = Recorder(Config("", "app"))
    var sh = rec.shared_address()

    def worker() raises {var sh} -> Int:
        park_until_stop(sh)
        return 0

    rec.attach(spawn_job(worker))
    assert_true(rec.shutdown())


def _start_and_drop() raises:
    var rec = Recorder(Config("", "app"))
    var sh = rec.shared_address()

    def worker() raises {var sh} -> Int:
        park_until_stop(sh)
        return 0

    rec.attach(spawn_job(worker))
    # `rec` goes out of scope here: its drop signals stop and joins the parked worker.


def test_drop_wakes_a_parked_worker() raises:
    _start_and_drop()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
