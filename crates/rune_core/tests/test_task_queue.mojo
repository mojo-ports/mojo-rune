# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/task/queue_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Covers portable FIFO, close/drain, and rejected-payload behavior. Worker scheduling, sender clone
# lifetime, thread handoff, and handler panic isolation are not represented in the single-threaded port.
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_core.task.queue import Queue


def test_queue_preserves_fifo_order_across_drains() raises:
    var q = Queue[Int32]()
    assert_true(q.send(1).accepted)
    assert_true(q.send(2).accepted)
    assert_true(q.send(3).accepted)
    assert_equal(q.pending(), 3)

    assert_equal(q.take().value(), 1)
    assert_equal(q.take().value(), 2)
    assert_equal(q.pending(), 1)
    assert_equal(q.take().value(), 3)
    assert_true(not q.take())
    assert_equal(q.pending(), 0)

    # An idle FIFO accepts a later burst in order too.
    assert_true(q.send(4).accepted)
    assert_true(q.send(5).accepted)
    assert_equal(q.take().value(), 4)
    assert_equal(q.take().value(), 5)
    assert_true(not q.take())


def test_closed_queue_drains_accepted_items_and_returns_rejected_payload() raises:
    var q = Queue[String]()
    assert_true(q.send("first").accepted)
    assert_true(q.send("second").accepted)
    q.close()
    assert_true(q.is_closed())
    assert_false(q.is_drained())

    var rejected = q.send("late")
    assert_false(rejected.accepted)
    assert_equal(rejected.returned.value(), "late")
    assert_equal(q.pending(), 2)
    assert_equal(q.take().value(), "first")
    assert_false(q.is_drained())
    assert_equal(q.take().value(), "second")
    assert_true(q.is_drained())
    assert_true(not q.take())

    q.close()
    assert_true(q.is_drained())
    var rejected_again = q.send("after-close")
    assert_false(rejected_again.accepted)
    assert_equal(rejected_again.returned.value(), "after-close")


def test_empty_closed_queue_is_drained_immediately() raises:
    var q = Queue[Int32]()
    assert_false(q.is_drained())
    q.close()
    assert_true(q.is_drained())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
