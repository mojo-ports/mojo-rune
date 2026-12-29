# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/task.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports the synchronous Tidy state transitions. Upstream block_on tests need Future/Poll/Waker,
# runtime closures and, for one case, a background thread; Mojo 1.3 has no equivalent protocol.
from std.testing import assert_equal, assert_true, TestSuite
from rune_core.task.mod import IDLE_NS, IDLE_MIN_GAP_NS, Tidy


def test_idle_schedule_is_unarmed_until_work_and_hook() raises:
    var tidy = Tidy()
    assert_true(not tidy.due(True))
    assert_true(not tidy.wait(0, True))
    assert_true(not tidy.due(False))
    assert_true(not tidy.take_due(0, True))
    assert_true(not tidy.take_on_exit(True))


def test_first_work_arms_idle_deadline_and_only_when_hook_is_set() raises:
    var tidy = Tidy()
    tidy.on_work(100)
    assert_equal(tidy.due(True).value(), 100 + IDLE_NS)
    assert_true(not tidy.due(False))
    assert_equal(tidy.wait(100, True).value(), IDLE_NS)
    assert_equal(tidy.wait(100 + IDLE_NS + 1, True).value(), 0)
    assert_true(not tidy.take_due(100 + IDLE_NS - 1, True))
    assert_true(tidy.take_due(100 + IDLE_NS, True))
    assert_true(tidy.has_last)
    assert_equal(tidy.last_ns, 100 + IDLE_NS)
    assert_true(not tidy.pending)


def test_work_bursts_reset_due_without_purging_after_each_message() raises:
    var tidy = Tidy()
    tidy.on_work_with(100, 10, 100)
    assert_equal(tidy.due(True).value(), 110)
    tidy.on_work_with(108, 10, 100)
    assert_equal(tidy.due(True).value(), 118)
    assert_true(not tidy.take_due(117, True))
    assert_true(tidy.take_due(118, True))


def test_minimum_gap_limits_tidy_frequency_after_a_previous_tidy() raises:
    var tidy = Tidy()
    tidy.on_work_with(0, 10, 100)
    assert_true(tidy.take_due(10, True))

    tidy.on_work_with(11, 10, 100)
    assert_equal(tidy.due(True).value(), 110)
    tidy.on_work_with(80, 10, 100)
    assert_equal(tidy.due(True).value(), 110)
    assert_true(tidy.take_due(110, True))
    assert_equal(tidy.last_ns, 110)


def test_exit_runs_pending_work_and_resets_minimum_gap() raises:
    var tidy = Tidy()
    tidy.on_work_with(0, 10, 100)
    assert_true(tidy.take_on_exit(True))
    assert_true(not tidy.has_last)
    assert_true(not tidy.pending)

    tidy.on_work_with(20, 10, 100)
    assert_equal(tidy.due(True).value(), 30)


def test_no_hook_never_takes_a_timer_or_exit_tidy() raises:
    var tidy = Tidy()
    tidy.on_work(10)
    assert_true(not tidy.wait(10, False))
    assert_true(not tidy.take_due(10 + IDLE_NS, False))
    assert_true(not tidy.take_on_exit(False))


def test_default_idle_intervals_match_upstream_seconds() raises:
    assert_equal(IDLE_NS, 10_000_000_000)
    assert_equal(IDLE_MIN_GAP_NS, 180_000_000_000)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
