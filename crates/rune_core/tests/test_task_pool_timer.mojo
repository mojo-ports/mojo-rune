# Ported timer-state tests for task/pool_timer_tests (57.19).
# Upstream thread-spawn, Condvar wait, panic-unwind and timer respawn races need a timer worker
# shell; this file covers the portable TimerState, generation, and sequence-ordering behavior.
from std.testing import TestSuite, assert_equal, assert_true
from rune_core.task.pool_timer import (
    TIMER_RUNNING,
    TIMER_STOPPED,
    TimerState,
    TimerThread,
    alloc_gen,
    pop_earliest,
    push_delayed,
)


def test_timer_state_starts_empty_and_stopped() raises:
    var t = TimerState()
    assert_equal(t.next_seq, UInt64(0))
    assert_equal(t.next_gen, UInt64(0))
    assert_equal(len(t.pending), 0)
    assert_equal(t.thread.kind, TIMER_STOPPED)
    assert_equal(t.thread.id, UInt64(0))


def test_timer_thread_identity_uses_generation_except_when_stopped() raises:
    var stopped_a = TimerThread(TIMER_STOPPED, 3)
    var stopped_b = TimerThread(TIMER_STOPPED, 9)
    assert_true(stopped_a == stopped_b)

    var running_a = TimerThread(TIMER_RUNNING, 3)
    var running_b = TimerThread(TIMER_RUNNING, 9)
    assert_true(not (running_a == running_b))
    assert_true(not (running_a == stopped_a))


def test_timer_generation_wraps_without_skipping_u64_max() raises:
    var t = TimerState()
    assert_equal(alloc_gen(t), UInt64(0))
    assert_equal(alloc_gen(t), UInt64(1))

    t.next_gen = 0xFFFFFFFFFFFFFFFF
    assert_equal(alloc_gen(t), UInt64(0xFFFFFFFFFFFFFFFF))
    assert_equal(t.next_gen, UInt64(0))
    assert_equal(alloc_gen(t), UInt64(0))


def test_delayed_sequence_wraps_and_pop_uses_due_then_sequence() raises:
    var t = TimerState()
    t.next_seq = 0xFFFFFFFFFFFFFFFF
    push_delayed(t, UInt64(100), Int32(10))
    push_delayed(t, UInt64(100), Int32(20))
    push_delayed(t, UInt64(90), Int32(30))

    var first = pop_earliest(t)
    assert_true(Bool(first))
    assert_equal(first.value().payload, Int32(30))
    var second = pop_earliest(t)
    assert_true(Bool(second))
    assert_equal(second.value().seq, UInt64(0))
    assert_equal(second.value().payload, Int32(20))
    var third = pop_earliest(t)
    assert_true(Bool(third))
    assert_equal(third.value().seq, UInt64(0xFFFFFFFFFFFFFFFF))
    assert_equal(third.value().payload, Int32(10))
    assert_true(not pop_earliest(t))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
