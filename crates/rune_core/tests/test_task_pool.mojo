# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/task/pool_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports the deterministic pool state-machine tests: timer action, two-tier worker action, delayed
# job ordering, the overflowing spawn_after deadline, and the pool's Tidy transition scenario.
# The Tidy unit cases are in test_task.mojo. Thread spawn races, linger timing, panic rollback and
# the real timer thread need threads or unwinding and are deferred to step 158.
from std.testing import assert_equal, assert_true, TestSuite
from rune_core.task.mod import Tidy
from rune_core.task.pool import (
    KeepPolicy,
    LINGER_NS,
    WORKER_EXIT,
    WORKER_TIDY,
    WORKER_WAIT,
    State,
    checked_add_ns,
    next_worker_action,
    remove_job,
    worker_exit_due,
)
from rune_core.task.pool_timer import (
    TIMER_DISPATCH,
    TIMER_STOP,
    TIMER_WAIT,
    TimerState,
    next_timer_action,
    pop_earliest,
    push_delayed,
)


def test_timer_action_waits_for_linger_then_stops() raises:
    var t0: UInt64 = 1_000_000_000_000
    var linger = Optional[UInt64](t0 + 10_000_000_000)

    var a = next_timer_action(None, t0, linger)
    assert_equal(a.kind, TIMER_WAIT)
    assert_equal(a.wait_ns, 10_000_000_000)
    var b = next_timer_action(None, t0 + 10_000_000_000, linger)
    assert_equal(b.kind, TIMER_STOP)

    # An overflowed linger deadline waits LINGER_NS rather than stopping early.
    var c = next_timer_action(None, t0, None)
    assert_equal(c.kind, TIMER_WAIT)
    assert_equal(c.wait_ns, LINGER_NS)


def test_timer_action_pending_timer_overrides_elapsed_linger() raises:
    var t0: UInt64 = 1_000_000_000_000
    var at_linger = t0 + 10_000_000_000
    var due = at_linger + 5_000_000_000
    var linger = Optional[UInt64](t0 + 10_000_000_000)

    var a = next_timer_action(Optional[UInt64](due), at_linger, linger)
    assert_equal(a.kind, TIMER_WAIT)
    assert_equal(a.wait_ns, 5_000_000_000)

    var b = next_timer_action(Optional[UInt64](due), due, linger)
    assert_equal(b.kind, TIMER_DISPATCH)
    var c = next_timer_action(Optional[UInt64](due), due + 1_000_000, linger)
    assert_equal(c.kind, TIMER_DISPATCH)


def test_worker_action_two_tier_transitions() raises:
    var t0: UInt64 = 1_000_000_000_000
    var linger: UInt64 = 10_000_000_000
    var hibernate = Optional[UInt64](60_000_000_000)
    var default_policy = KeepPolicy(False, 2)
    var explicit_policy = KeepPolicy(True, 2)

    # Overflow workers (> keep) retire after linger under both policies.
    var overflow_default = worker_exit_due(3, default_policy, t0, linger, hibernate)
    var overflow_explicit = worker_exit_due(3, explicit_policy, t0, linger, hibernate)
    assert_equal(overflow_default.value(), t0 + linger)
    assert_equal(overflow_explicit.value(), t0 + linger)

    # Baseline workers hibernate under Default and never under Explicit.
    var kept_default = worker_exit_due(2, default_policy, t0, linger, hibernate)
    var kept_explicit = worker_exit_due(2, explicit_policy, t0, linger, hibernate)
    assert_equal(kept_default.value(), t0 + 60_000_000_000)
    assert_true(not kept_explicit)

    # Default baseline worker waits past linger, then exits at keep_idle_exit.
    var past_linger = next_worker_action(kept_default, None, t0 + linger)
    assert_equal(past_linger.kind, WORKER_WAIT)
    assert_true(past_linger.has_wait)
    assert_equal(past_linger.wait_ns, 50_000_000_000)
    var at_hibernate = next_worker_action(kept_default, None, t0 + 60_000_000_000)
    assert_equal(at_hibernate.kind, WORKER_EXIT)

    # Explicit baseline worker with no tidy waits untimed.
    var untimed = next_worker_action(kept_explicit, None, t0 + 60_000_000_000)
    assert_equal(untimed.kind, WORKER_WAIT)
    assert_true(not untimed.has_wait)

    # Periodic tidy runs before hibernation; Exit wins when both are due together.
    var tidy_due = Optional[UInt64](t0 + 15_000_000_000)
    var early = next_worker_action(kept_default, tidy_due, t0 + 5_000_000_000)
    assert_equal(early.kind, WORKER_WAIT)
    assert_equal(early.wait_ns, 10_000_000_000)
    var tidy_now = next_worker_action(kept_default, tidy_due, t0 + 15_000_000_000)
    assert_equal(tidy_now.kind, WORKER_TIDY)
    var both = next_worker_action(kept_default, Optional[UInt64](t0 + 60_000_000_000), t0 + 60_000_000_000)
    assert_equal(both.kind, WORKER_EXIT)


def test_delayed_jobs_pop_by_due_then_fifo_seq() raises:
    var t0: UInt64 = 1_000_000_000_000
    var t1 = t0 + 10_000_000
    var t = TimerState()
    # Payloads encode the label: (due, seq) as inserted.
    push_delayed(t, t1, 10)
    push_delayed(t, t0, 20)
    push_delayed(t, t0, 21)
    push_delayed(t, t1, 11)
    push_delayed(t, t0, 22)

    var expected: List[Int32] = [20, 21, 22, 10, 11]
    for i in range(len(expected)):
        var job = pop_earliest(t)
        assert_true(Bool(job))
        assert_equal(job.value().payload, expected[i])
    assert_true(not pop_earliest(t))


def test_spawn_after_overflowing_deadline_is_rejected() raises:
    # Duration::MAX cannot be added to an Instant; the pool maps that to InvalidInput.
    var now: UInt64 = 1_000_000_000_000
    var max_u64: UInt64 = 0xFFFFFFFFFFFFFFFF
    assert_true(not checked_add_ns(now, max_u64))
    assert_equal(checked_add_ns(now, 5).value(), now + 5)


def test_state_enqueue_wraps_job_ids_at_u64_boundary() raises:
    var s = State(KeepPolicy(True, 2))
    s.next_job_id = 0xFFFFFFFFFFFFFFFF
    var last = s.enqueue(10)
    var first = s.enqueue(11)
    assert_equal(last, 0xFFFFFFFFFFFFFFFF)
    assert_equal(first, UInt64(0))
    assert_equal(s.jobs[0].id, last)
    assert_equal(s.jobs[1].id, first)


def test_release_spawning_notifies_only_after_last_reservation_with_waiters() raises:
    var s = State(KeepPolicy(True, 0))
    s.spawning = 2
    s.spawn_waiters = 1
    assert_true(not s.release_spawning())
    assert_equal(s.spawning, 1)
    assert_true(s.release_spawning())
    assert_equal(s.spawning, 0)

    s.threads = 1
    s.spawning = 1
    assert_true(not s.release_spawning())


def test_set_keep_changes_explicit_policy_and_notifies_only_when_idle() raises:
    var s = State(KeepPolicy(False, 2))
    assert_true(not s.set_keep(2))
    assert_true(s.keep_policy.explicit)
    assert_equal(s.keep_count(), 2)
    assert_true(not s.set_keep(2))

    s.idle = 1
    assert_true(s.set_keep(3))
    assert_equal(s.keep_count(), 3)
    assert_true(not s.set_keep(3))


def test_remove_job_returns_only_the_requested_payload() raises:
    var s = State(KeepPolicy(True, 1))
    var keep_id = s.enqueue(10)
    var remove_id = s.enqueue(20)
    var removed = remove_job(s.jobs, remove_id)
    assert_true(Bool(removed))
    assert_equal(removed.value(), Int32(20))
    assert_equal(len(s.jobs), 1)
    assert_equal(s.jobs[0].id, keep_id)
    assert_true(not remove_job(s.jobs, remove_id))


def test_tidy_state_machine_transitions() raises:
    var t0: UInt64 = 1_000_000_000_000
    var idle: UInt64 = 10_000_000_000
    var min_gap: UInt64 = 180_000_000_000
    var tidy = Tidy()

    # Fresh worker: no timer, no exit tidy.
    assert_true(not tidy.wait(t0, True))
    assert_true(not tidy.take_due(t0, True))
    assert_true(not tidy.take_on_exit(True))

    # After work: without a hook no timer arms; with a hook the timer arms at idle.
    tidy.on_work_with(t0, idle, min_gap)
    assert_true(not tidy.wait(t0, False))
    assert_true(not tidy.take_on_exit(False))
    assert_equal(tidy.wait(t0, True).value(), idle)
    assert_true(not tidy.take_due(t0 + 9_000_000_000, True))

    # At due time the tidy fires once and returns to idle.
    var t1 = t0 + idle
    assert_true(tidy.take_due(t1, True))
    assert_true(not tidy.wait(t1, True))
    assert_true(not tidy.take_on_exit(True))

    # Second work respects min_gap for the scheduled tidy, but take_on_exit still fires at once.
    var t2 = t1 + 5_000_000_000
    tidy.on_work_with(t2, idle, min_gap)
    assert_equal(tidy.wait(t2, True).value(), min_gap - 5_000_000_000)
    assert_true(not tidy.take_due(t2 + idle, True))
    assert_true(tidy.take_on_exit(True))
    assert_true(not tidy.take_on_exit(True))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
