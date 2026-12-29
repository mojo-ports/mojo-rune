# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/task/reply_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Covers explicit single-thread reply transitions and wake tokens. Worker threads, catch_unwind,
# automatic JobGuard/Reply drop behavior, and scheduler submission failure are represented by
# explicit `fail`, `disconnect`, `mark_submitted`, and `close` calls.
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_core.lazy.mod import Waker
from rune_core.task.reply import (
    ReplyState,
    ReplyError,
    reply_channel,
)


def test_reply_pending_ready_and_take_are_one_shot() raises:
    var waker = Waker()
    var wakes = waker.copy()
    var (sender, reply) = reply_channel[Int32](Optional[Waker](waker.copy()))

    assert_true(reply.is_pending())
    assert_false(reply.is_ready())
    assert_false(reply.is_closed())
    assert_equal(wakes.fires(), 0)
    assert_true(not reply.take())
    assert_true(reply.is_pending())

    reply.mark_submitted()
    assert_true(sender.send(42))
    assert_equal(wakes.fires(), 1)
    assert_false(reply.is_pending())
    assert_true(reply.is_ready())
    assert_true(not sender.send(99))
    assert_equal(wakes.fires(), 1)

    var got = reply.take()
    assert_true(Bool(got))
    assert_true(got.value().is_ok)
    assert_equal(got.value().as_value().value(), 42)
    assert_true(reply.is_closed())
    assert_true(not reply.take())
    assert_false(sender.send(100))
    assert_equal(wakes.fires(), 1)


def test_fast_completion_before_submission_wakes_once() raises:
    var waker = Waker()
    var wakes = waker.copy()
    var (sender, reply) = reply_channel[String](Optional[Waker](waker.copy()))

    # A worker can finish while the submit call is still returning.
    assert_true(sender.send("done"))
    assert_equal(wakes.fires(), 1)
    reply.mark_submitted()
    assert_equal(wakes.fires(), 1)
    assert_equal(reply.take().value().as_value().value(), "done")


def test_pre_submit_disconnect_defers_wake_until_submission() raises:
    var waker = Waker()
    var wakes = waker.copy()
    var (sender, reply) = reply_channel[UInt32](Optional[Waker](waker.copy()))

    assert_true(sender.disconnect())
    assert_true(reply.is_ready())
    assert_equal(wakes.fires(), 0)
    reply.mark_submitted()
    assert_equal(wakes.fires(), 1)
    var got = reply.take()
    assert_false(got.value().is_ok)
    assert_true(got.value().as_error().value() == ReplyError.Disconnected)
    assert_equal(wakes.fires(), 1)
    assert_true(not reply.take())


def test_failure_and_close_suppress_late_delivery() raises:
    var waker = Waker()
    var wakes = waker.copy()
    var (sender, reply) = reply_channel[Int32](Optional[Waker](waker.copy()))
    reply.mark_submitted()
    assert_true(sender.fail(ReplyError.Panicked))
    assert_equal(wakes.fires(), 1)
    var failed = reply.take()
    assert_false(failed.value().is_ok)
    assert_true(failed.value().as_error().value() == ReplyError.Panicked)
    assert_true(reply.is_closed())
    assert_false(sender.disconnect())
    assert_equal(wakes.fires(), 1)

    var (late_sender, closed_reply) = reply_channel[Int32](Optional[Waker](waker.copy()))
    closed_reply.close()
    assert_true(closed_reply.state() == ReplyState.Closed)
    assert_false(late_sender.send(7))
    assert_equal(wakes.fires(), 1)


def test_explicit_state_tags_cover_pending_ready_closed() raises:
    var (_, reply) = reply_channel[Int32](Optional[Waker]())
    assert_true(reply.state() == ReplyState.Pending)
    reply.mark_submitted()
    # The reply is ready once a sender delivers. Use a fresh pair so the state progression is clear.
    var (sender, ready_reply) = reply_channel[Int32](Optional[Waker]())
    assert_true(sender.send(1))
    assert_true(ready_reply.state() == ReplyState.Ready)
    _ = ready_reply.take()
    assert_true(ready_reply.state() == ReplyState.Closed)


def test_reply_without_waker_still_delivers_and_takes_once() raises:
    var (sender, reply) = reply_channel[Int32](Optional[Waker]())
    assert_true(sender.send(73))
    assert_equal(reply.take().value().as_value().value(), 73)
    assert_true(reply.is_closed())
    assert_true(not reply.take())


def test_close_after_delivery_discards_result_and_suppresses_late_send() raises:
    var waker = Waker()
    var wakes = waker.copy()
    var (sender, reply) = reply_channel[Int32](Optional[Waker](waker.copy()))
    assert_true(sender.send(5))
    assert_equal(wakes.fires(), 1)
    reply.close()
    assert_true(reply.is_closed())
    assert_true(not reply.take())
    assert_false(sender.send(6))
    assert_equal(wakes.fires(), 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
