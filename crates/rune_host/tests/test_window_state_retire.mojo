# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/retire.rs
# Upstream has no tests for retire.rs; these cover the retry state machine and the poll planners.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.pacing_time import from_millis
from rune_host.window.retire import (
    Retire,
    RetireEvent,
    RetireEffect,
    VisibleRestPoll,
    plan_visible_rest_poll,
    should_poll_trim_unused,
    initial_retry,
    max_retry,
)


def test_constants() raises:
    assert_equal(initial_retry(), from_millis(16))
    assert_equal(max_retry(), from_millis(250))


def test_busy_arms_then_due_polls_at_deadline() raises:
    var r = Retire()
    _ = r.step(RetireEvent.busy(False, 1000))
    assert_true(r.is_active())
    assert_equal(r.deadline().value(), 1000 + initial_retry())
    var early = r.step(RetireEvent.due(1000))
    assert_equal(len(early), 0)
    var at = r.step(RetireEvent.due(1000 + initial_retry()))
    assert_equal(len(at), 1)
    assert_true(at.items[0] == RetireEffect.PollNow)


def test_still_busy_backs_off_to_max() raises:
    var r = Retire()
    _ = r.step(RetireEvent.busy(False, 0))
    var prev = r.delay
    for _ in range(8):
        _ = r.step(RetireEvent.still_busy(r.due))
        assert_true(r.delay >= prev)
        prev = r.delay
    assert_equal(r.delay, max_retry())


def test_mark_done_clears_on_due() raises:
    var r = Retire()
    _ = r.step(RetireEvent.busy(False, 0))
    r.mark_done()
    assert_false(r.is_active())
    assert_false(r.deadline())
    var e = r.step(RetireEvent.due(1 << 40))
    assert_equal(len(e), 0)
    assert_false(r.is_pending())


def test_finished_resets_to_idle() raises:
    var r = Retire()
    _ = r.step(RetireEvent.busy(False, 0))
    _ = r.step(RetireEvent.finished())
    assert_false(r.is_pending())


def test_retire_now_outcomes() raises:
    # Lost device clears.
    var a = Retire()
    _ = a.step(RetireEvent.busy(False, 0))
    a.retire_now_with(True, True, False, 5)
    assert_false(a.is_pending())
    # Poll found the queue empty: nothing to arm.
    var b = Retire()
    b.retire_now_with(False, False, False, 5)
    assert_false(b.is_pending())
    # Work in flight: arms a deferred retry.
    var c = Retire()
    c.retire_now_with(False, True, False, 5)
    assert_true(c.is_active())
    assert_equal(c.deadline().value(), 5 + initial_retry())
    # Work-done fired synchronously: no retry armed.
    var d = Retire()
    d.retire_now_with(False, True, True, 5)
    assert_false(d.is_pending())


def test_run_visible_rest_poll_reports_polls() raises:
    var r = Retire()
    assert_false(r.run_visible_rest_poll(VisibleRestPoll.Skip, False, False, 0))
    assert_true(r.run_visible_rest_poll(VisibleRestPoll.PollOnce, False, False, 0))
    assert_false(r.is_pending())
    assert_true(r.run_visible_rest_poll(VisibleRestPoll.RetireNow, True, False, 0))
    assert_true(r.is_active())
    assert_false(r.run_visible_rest_poll(VisibleRestPoll.ClearLost, True, False, 0))
    assert_false(r.is_pending())


def test_poll_due_finishes_when_gone_or_lost() raises:
    var a = Retire()
    _ = a.step(RetireEvent.busy(False, 0))
    assert_true(a.poll_due(1 << 40, True, False, True))
    assert_false(a.is_pending())
    var b = Retire()
    _ = b.step(RetireEvent.busy(False, 0))
    assert_true(b.poll_due(1 << 40, False, True, True))
    assert_false(b.is_pending())


def test_poll_due_backs_off_then_finishes() raises:
    var r = Retire()
    _ = r.step(RetireEvent.busy(False, 0))
    var t = r.due
    # Still busy at the deadline: back off, stay pending.
    assert_false(r.poll_due(t, False, False, True))
    assert_true(r.is_active())
    assert_true(r.due > t)
    # Idle at the next deadline: finishes.
    assert_true(r.poll_due(r.due, False, False, False))
    assert_false(r.is_pending())


def test_plan_visible_rest_poll_table() raises:
    assert_true(plan_visible_rest_poll(True, False, False, True, False) == VisibleRestPoll.ClearLost)
    assert_true(plan_visible_rest_poll(False, False, False, False, True) == VisibleRestPoll.RetireNow)
    assert_true(plan_visible_rest_poll(False, True, False, False, False) == VisibleRestPoll.PollOnce)
    assert_true(plan_visible_rest_poll(True, True, False, False, False) == VisibleRestPoll.Skip)
    assert_true(plan_visible_rest_poll(False, False, False, False, False) == VisibleRestPoll.Skip)


def test_should_poll_trim_unused_any_source() raises:
    assert_true(should_poll_trim_unused(False, False, False, False, False, True))
    assert_true(should_poll_trim_unused(False, False, False, True, False, False))
    assert_true(should_poll_trim_unused(False, False, False, False, True, False))
    assert_true(should_poll_trim_unused(False, True, False, False, False, False))
    assert_false(should_poll_trim_unused(True, True, True, True, True, True))
    assert_false(should_poll_trim_unused(False, False, False, False, False, False))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
