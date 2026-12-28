# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/main_queue.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from rune_core.main_queue import MainJob, MainQueue, run_main_job, dispatch_delta_ns


def test_main_queue_job_that_panics_is_contained_in_run() raises:
    # Without the containment, the failure would propagate out of the queue drain.
    var tally = 0
    assert_true(not run_main_job(MainJob.Fail("boom"), tally))
    assert_equal(tally, 0)


def test_main_queue_run_calls_and_frees_each_job_once() raises:
    var q = MainQueue()
    q.post(MainJob.Add(1))
    q.post(MainJob.Fail("boom"))
    q.post(MainJob.Add(2))
    var tally = 0
    assert_equal(q.drain(0, tally), 3)
    assert_equal(tally, 3, "each Add ran once; the failing job did not stop the rest")
    assert_equal(q.drain(0, tally), 0, "a drained queue runs nothing again")
    assert_equal(tally, 3)


def test_dispatch_delta_ns_converts_and_saturates() raises:
    assert_equal(dispatch_delta_ns(Int128(0)), Int64(0))
    assert_equal(dispatch_delta_ns(Int128(16_000_000)), Int64(16_000_000))
    assert_equal(dispatch_delta_ns(Int128(9223372036854775807) * 4), Int64(9223372036854775807))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
