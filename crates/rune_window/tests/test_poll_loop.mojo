from std.collections import Optional
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_time.clock import Instant
from rune_window.unix.poll_loop import (
    PollReady,
    TimerId,
    TimerQueue,
    WakePipe,
    duration_to_poll_ms,
    poll_fds,
)


def test_duration_to_poll_ms_rounds_up_and_saturates() raises:
    assert_equal(duration_to_poll_ms(0), 0)
    assert_equal(duration_to_poll_ms(-5), 0)
    assert_equal(duration_to_poll_ms(1), 1)
    assert_equal(duration_to_poll_ms(1_000_000), 1)
    assert_equal(duration_to_poll_ms(1_000_001), 2)
    assert_equal(duration_to_poll_ms(1_500_000_000), 1500)
    assert_equal(duration_to_poll_ms(Int(Int32.max) * 1_000_000 + 1), Int32.max)


def test_poll_fds_wake_pipe_timeout_and_drain() raises:
    var pipe = WakePipe()
    var quiet = poll_fds(pipe.read_fd(), pipe.read_fd(), Optional[Int32](), Optional[Int](0))
    assert_equal(quiet, PollReady(False, False, False, False))

    pipe.wake()
    pipe.wake()
    var ready = poll_fds(pipe.read_fd(), pipe.read_fd(), Optional[Int32](), Optional[Int](0))
    assert_true(ready.wake_readable)
    assert_false(ready.display_readable)

    pipe.drain()
    var drained = poll_fds(pipe.read_fd(), pipe.read_fd(), Optional[Int32](), Optional[Int](0))
    assert_false(drained.wake_readable)
    pipe.close()


def test_timer_queue_orders_by_deadline_then_id_and_pops_due() raises:
    var base = Instant.now()
    var q = TimerQueue()
    assert_true(q.is_empty())

    var t2 = q.insert(Instant(base.nanos + 20_000_000))
    var t1 = q.insert(Instant(base.nanos + 10_000_000))
    var t2b = q.insert(Instant(base.nanos + 20_000_000))
    var t3 = q.insert(Instant(base.nanos + 15_000_000))
    var t4 = q.insert(Instant(base.nanos + 30_000_000))
    assert_false(q.is_empty())
    q.cancel(t3)
    q.cancel(TimerId(999))

    var buf = List[TimerId]()
    q.pop_due_into(Instant(base.nanos + 20_000_000), buf)
    assert_equal(len(buf), 3)
    assert_equal(buf[0], t1)
    assert_equal(buf[1], t2)
    assert_equal(buf[2], t2b)
    assert_false(q.is_empty())

    q.cancel(t4)
    q.pop_due_into(Instant(base.nanos + 25_000_000), buf)
    assert_equal(len(buf), 0)
    assert_true(q.is_empty())
    assert_equal(len(q.cancelled), 0)


def test_timer_queue_next_deadline_skips_cancelled() raises:
    var base = Instant.now()
    var q = TimerQueue()
    var a = q.insert(Instant(base.nanos + 5))
    _ = q.insert(Instant(base.nanos + 9))
    q.cancel(a)
    var next = q.next_deadline()
    assert_true(Bool(next))
    assert_equal(next.value().nanos, base.nanos + 9)
    var empty = TimerQueue()
    assert_false(Bool(empty.next_deadline()))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
