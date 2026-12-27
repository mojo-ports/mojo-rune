# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/latest/tests.rs and latest/refusal_tests.rs
# (the tests that do not need threads, drop ordering or a concurrency limiter; see the list at the end of the file).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Build: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_core/tests/test_latest.mojo
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_core.live_store import LiveStore
from rune_core.latest import Latest, Job


def ident(x: UInt64) -> Optional[UInt64]:
    return Optional[UInt64](x)


def plus10(x: UInt64) -> Optional[UInt64]:
    return Optional[UInt64](x + 10)


def plus20(x: UInt64) -> Optional[UInt64]:
    return Optional[UInt64](x + 20)


def times10(x: UInt64) -> Optional[UInt64]:
    return Optional[UInt64](x * 10)


def nothing(x: UInt64) -> Optional[UInt64]:
    return Optional[UInt64]()


def take_or(mut l: Latest[UInt64]) -> Int:
    """`take()` as an Int, -1 for None."""
    var o = l.take()
    if o:
        return Int(o.value())
    return -1


def no_job(mut l: Latest[UInt64], now: Float64) raises:
    assert_false(l.start(now).__bool__())


def test_an_answer_lands_only_while_its_attempt_still_runs() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.request(0.0, 1)
    var first = l.start(0.0).value()
    l.request(0.0, 2)
    l.land(s, first.attempt, Optional[UInt64](1))
    assert_true(l.is_pending())
    assert_equal(s.wake_fires[Int(w)], 0)
    var second = l.start(0.0).value()
    l.land(s, first.attempt, Optional[UInt64](1))
    assert_equal(s.wake_fires[Int(w)], 0)
    l.land(s, second.attempt, Optional[UInt64](2))
    assert_equal(s.wake_fires[Int(w)], 1)
    assert_equal(take_or(l), 2)
    l.land(s, second.attempt, Optional[UInt64](3))
    assert_equal(take_or(l), -1)
    assert_equal(s.wake_fires[Int(w)], 1)


def test_an_answer_after_a_cancel_changes_nothing() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.request(0.0, 1)
    var running = l.start(0.0).value()
    l.cancel()
    l.land(s, running.attempt, Optional[UInt64](1))
    assert_equal(take_or(l), -1)
    l.request(0.0, 2)
    l.cancel()
    no_job(l, 0.0)


def test_a_waiting_request_starts_once_and_drops_the_untaken_answer() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.request(0.0, 1)
    var first = l.start(0.0).value()
    no_job(l, 0.0)
    l.land(s, first.attempt, Optional[UInt64](1))
    assert_true(l.has_ready())
    l.request(0.0, 2)
    assert_false(l.has_ready())
    assert_equal(take_or(l), -1)


def test_nothing_or_a_panic_settles_without_a_wake() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.request(0.0, 1)
    var a = l.start(0.0).value()
    l.land(s, a.attempt, Optional[UInt64]())
    assert_false(l.is_busy())
    l.request(0.0, 2)
    var b = l.start(0.0).value()
    l.land(s, b.attempt, Optional[UInt64]())
    assert_false(l.is_busy())
    assert_equal(s.wake_fires[Int(w)], 0)


def test_the_newest_answer_wins_when_an_older_one_finishes_last() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.request(0.0, 1)
    var a = l.start(0.0).value()
    l.request(0.0, 2)
    var ab = l.start(0.0).value()
    l.land(s, ab.attempt, Optional[UInt64](2))
    assert_equal(take_or(l), 2)
    l.land(s, a.attempt, Optional[UInt64](1))
    assert_equal(take_or(l), -1)
    assert_equal(s.wake_fires[Int(w)], 1)
    assert_equal(l.landings, 2)


def test_a_newer_request_drops_an_answer_not_yet_taken() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    assert_true(l.advance(s, 0.0, ident) == False)
    l.request(0.0, 1)
    assert_true(l.advance(s, 0.0, ident))
    assert_equal(s.wake_fires[Int(w)], 1)
    l.request(0.0, 2)
    assert_equal(take_or(l), -1)
    assert_true(l.is_pending())
    assert_true(l.advance(s, 0.0, ident))
    assert_equal(s.wake_fires[Int(w)], 2)
    assert_equal(take_or(l), 2)
    assert_false(l.is_pending())


def test_an_answer_is_taken_once_and_each_landing_wakes_once() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    for n in range(1, 21):
        l.request(0.0, UInt64(n))
        assert_true(l.advance(s, 0.0, times10))
        assert_equal(s.wake_fires[Int(w)], n)
        assert_equal(take_or(l), n * 10)
        assert_equal(take_or(l), -1)
    assert_equal(s.wake_fires[Int(w)], 20)


def test_debounce_runs_only_the_last_request_of_a_burst_after_a_quiet_wait() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.set_debounce(0.25)
    l.request(0.0, 1)
    l.request(0.01, 2)
    l.request(0.02, 3)
    assert_false(l.advance(s, 0.2, ident))
    assert_false(l.advance(s, 0.02 + 0.25 - 0.001, ident))
    assert_true(l.advance(s, 0.02 + 0.25, ident))
    assert_equal(s.wake_fires[Int(w)], 1)
    assert_equal(take_or(l), 3)


def test_debounce_waits_before_a_lone_request() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.set_debounce(0.03)
    l.request(0.0, 5)
    assert_true(l.is_pending())
    assert_false(l.advance(s, 0.0, ident))
    assert_true(l.advance(s, 0.03, ident))
    assert_equal(s.wake_fires[Int(w)], 1)
    assert_equal(take_or(l), 5)


def test_cancel_drops_pending_and_running_requests() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.set_debounce(0.02)
    l.request(0.0, 1)
    var job = l.start(0.02).value()
    l.cancel()
    assert_false(l.is_pending())
    l.land(s, job.attempt, Optional[UInt64](1))
    assert_equal(take_or(l), -1)
    assert_equal(s.wake_fires[Int(w)], 0)
    l.request(0.0, 2)
    l.cancel()
    assert_false(l.advance(s, 10.0, ident))
    assert_equal(take_or(l), -1)
    assert_equal(s.wake_fires[Int(w)], 0)


def test_dropping_it_cancels_and_nothing_wakes_after() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.request(0.0, 1)
    var job = l.start(0.0).value()
    l.close()
    l.land(s, job.attempt, Optional[UInt64](1))
    assert_equal(s.wake_fires[Int(w)], 0)
    assert_equal(take_or(l), -1)
    assert_equal(l.landings, 1)


def test_a_panicking_request_settles_and_the_worker_carries_on() raises:
    # Deviation: Mojo cannot catch a panic in work; the host's `None` gives the settled, no-wake result.
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.request(0.0, 0)
    assert_true(l.advance(s, 0.0, nothing))
    assert_false(l.is_pending())
    assert_equal(s.wake_fires[Int(w)], 0)
    l.request(0.0, 7)
    assert_true(l.advance(s, 0.0, ident))
    assert_equal(s.wake_fires[Int(w)], 1)
    assert_equal(take_or(l), 7)


def test_cancel_long_debounce_then_zero_debounce_runs_immediately() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.set_debounce(60.0)
    l.request(0.0, 1)
    assert_true(l.is_pending())
    l.cancel()
    l.set_debounce(0.0)
    l.request(0.0, 42)
    assert_true(l.advance(s, 0.0, ident))
    assert_equal(s.wake_fires[Int(w)], 1)
    assert_equal(take_or(l), 42)


def test_set_waker_keeps_the_debounce_and_a_pending_request() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](-1)
    l.set_debounce(0.03)
    l.request(0.0, 7)
    assert_true(l.is_pending())
    l.set_waker(Int(w))
    assert_true(l.is_pending())
    assert_equal(l.pending_due().value(), 0.03)
    assert_false(l.advance(s, 0.02, ident))
    assert_true(l.advance(s, 0.03, ident))
    assert_equal(take_or(l), 7)
    assert_equal(s.wake_fires[Int(w)], 1)
    l.request(1.0, 8)
    assert_equal(l.pending_due().value(), 1.03)
    assert_false(l.advance(s, 1.02, ident))
    assert_true(l.advance(s, 1.03, ident))
    assert_equal(take_or(l), 8)
    assert_equal(s.wake_fires[Int(w)], 2)


def test_set_waker_replaces_the_old_waker() raises:
    var s = LiveStore()
    var old = s.new_wake()
    var new = s.new_wake()
    var l = Latest[UInt64](Int(old))
    l.set_waker(Int(new))
    l.request(0.0, 1)
    assert_true(l.advance(s, 0.0, ident))
    assert_equal(s.wake_fires[Int(new)], 1)
    assert_equal(s.wake_fires[Int(old)], 0)


def test_request_if_changed_ignores_an_unchanged_key() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    for _ in range(5):
        l.request_if_changed(0.0, 1)
    assert_true(l.advance(s, 0.0, ident))
    assert_equal(l.landings, 1)
    assert_equal(s.wake_fires[Int(w)], 1)
    l.request_if_changed(0.0, 1)
    assert_false(l.is_pending())
    assert_false(l.advance(s, 0.0, ident))
    assert_equal(l.landings, 1)
    assert_equal(take_or(l), 1)
    l.request_if_changed(0.0, 2)
    assert_true(l.advance(s, 0.0, ident))
    assert_equal(s.wake_fires[Int(w)], 2)
    assert_equal(take_or(l), 2)


def test_request_if_changed_does_not_push_back_the_debounce() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.set_debounce(60.0)
    l.request_if_changed(0.0, 1)
    var first_due = l.pending_due().value()
    for k in range(5):
        l.request_if_changed(0.001 * Float64(k + 1), 1)
        assert_equal(l.pending_due().value(), first_due)
    l.cancel()
    l.set_debounce(0.02)
    l.request_if_changed(0.0, 1)
    l.request_if_changed(0.0, 1)
    assert_true(l.advance(s, 0.02, ident))
    assert_equal(s.wake_fires[Int(w)], 1)
    assert_equal(take_or(l), 1)


def test_cancel_and_request_forget_the_key() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.request_if_changed(0.0, 1)
    assert_true(l.advance(s, 0.0, ident))
    l.cancel()
    l.request_if_changed(0.0, 1)
    assert_true(l.advance(s, 0.0, plus10))
    assert_equal(s.wake_fires[Int(w)], 2)
    assert_equal(take_or(l), 11)
    l.request(0.0, 5)
    assert_true(l.advance(s, 0.0, ident))
    assert_equal(take_or(l), 5)
    l.request_if_changed(0.0, 1)
    assert_true(l.advance(s, 0.0, plus20))
    assert_equal(s.wake_fires[Int(w)], 4)
    assert_equal(take_or(l), 21)


def test_request_opt_none_lands_nothing_and_wakes_nothing() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.request_opt(0.0, 3)
    assert_true(l.advance(s, 0.0, nothing))
    assert_false(l.is_pending())
    assert_equal(take_or(l), -1)
    assert_equal(s.wake_fires[Int(w)], 0)
    l.request_opt(0.0, 4)
    assert_true(l.advance(s, 0.0, ident))
    assert_equal(s.wake_fires[Int(w)], 1)
    assert_equal(take_or(l), 4)


def test_request_opt_none_still_supersedes_older_answers() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.request(0.0, 1)
    var older = l.start(0.0).value()
    l.request_opt(0.0, 2)
    assert_true(l.advance(s, 0.0, nothing))
    assert_false(l.is_pending())
    l.land(s, older.attempt, Optional[UInt64](1))
    assert_equal(take_or(l), -1)
    assert_equal(s.wake_fires[Int(w)], 0)
    assert_equal(l.landings, 2)


def test_a_debounce_past_the_clock_waits_instead_of_panicking() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.set_debounce(1.7976931348623157e308)
    l.request(0.0, 5)
    assert_true(l.pending_due().__bool__())
    assert_true(l.pending_due().value() >= 0.0)
    assert_true(l.is_pending())
    assert_equal(s.wake_fires[Int(w)], 0)
    l.cancel()


def test_a_refused_worker_leaves_the_request_for_the_next_submit() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.refuse = True
    l.request(0.0, 7)
    assert_false(l.is_pending())
    assert_false(l.has_ready())
    assert_false(l.is_busy())
    assert_equal(s.wake_fires[Int(w)], 0)
    l.refuse = False
    l.request(0.0, 8)
    assert_true(l.advance(s, 0.0, ident))
    assert_equal(s.wake_fires[Int(w)], 1)
    assert_equal(take_or(l), 8)


def test_refused_request_if_changed_clears_key() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.refuse = True
    l.request_if_changed(0.0, 7)
    assert_false(l.is_busy())
    assert_equal(s.wake_fires[Int(w)], 0)
    l.refuse = False
    l.request_if_changed(0.0, 7)
    assert_true(l.is_pending())
    assert_true(l.advance(s, 0.0, times10))
    assert_equal(take_or(l), 70)


def test_state_predicates_distinguish_idle_pending_ready_and_taken() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.set_debounce(0.02)
    assert_false(l.is_pending())
    assert_false(l.has_ready())
    assert_false(l.is_busy())
    l.request(0.0, 42)
    assert_true(l.is_pending())
    assert_false(l.has_ready())
    assert_true(l.is_busy())
    var job = l.start(0.02).value()
    assert_true(l.is_pending())
    assert_false(l.has_ready())
    assert_true(l.is_busy())
    l.land(s, job.attempt, Optional[UInt64](42))
    assert_false(l.is_pending())
    assert_true(l.has_ready())
    assert_true(l.is_busy())
    assert_true(l.has_ready())
    assert_true(l.is_busy())
    assert_equal(take_or(l), 42)
    assert_false(l.is_pending())
    assert_false(l.has_ready())
    assert_false(l.is_busy())
    assert_equal(take_or(l), -1)


def test_state_predicates_across_supersede_cancel_none_and_panic() raises:
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    l.request(0.0, 1)
    assert_true(l.advance(s, 0.0, ident))
    assert_false(l.is_pending())
    assert_true(l.has_ready())
    assert_true(l.is_busy())
    l.request(0.0, 2)
    assert_true(l.is_pending())
    assert_false(l.has_ready())
    assert_true(l.is_busy())
    assert_equal(take_or(l), -1)
    var running = l.start(0.0).value()
    l.cancel()
    assert_false(l.is_pending())
    assert_false(l.has_ready())
    assert_false(l.is_busy())
    l.land(s, running.attempt, Optional[UInt64](2))
    assert_false(l.is_pending())
    assert_false(l.has_ready())
    assert_false(l.is_busy())
    l.request(0.0, 3)
    assert_true(l.advance(s, 0.0, ident))
    assert_true(l.has_ready())
    assert_true(l.is_busy())
    l.cancel()
    assert_false(l.is_pending())
    assert_false(l.has_ready())
    assert_false(l.is_busy())
    assert_equal(take_or(l), -1)
    l.request_if_changed(0.0, 4)
    assert_true(l.advance(s, 0.0, ident))
    l.request_if_changed(0.0, 4)
    assert_false(l.is_pending())
    assert_true(l.has_ready())
    assert_true(l.is_busy())
    assert_equal(take_or(l), 4)
    assert_false(l.is_busy())
    l.request_opt(0.0, 5)
    assert_true(l.is_pending() and not l.has_ready() and l.is_busy())
    assert_true(l.advance(s, 0.0, nothing))
    assert_false(l.is_pending())
    assert_false(l.has_ready())
    assert_false(l.is_busy())
    l.request(0.0, 6)
    assert_true(l.advance(s, 0.0, nothing))
    assert_false(l.has_ready())
    assert_false(l.is_busy())
    l.set_debounce(60.0)
    l.request(0.0, 1)
    assert_true(l.is_pending() and not l.has_ready() and l.is_busy())
    l.cancel()
    assert_false(l.is_pending() or l.has_ready() or l.is_busy())


def test_is_busy_never_flickers_false_across_worker_landing_or_supersede() raises:
    # Thread-race test ported as its single-threaded sequence: each transition is checked in order.
    var s = LiveStore()
    var w = s.new_wake()
    var l = Latest[UInt64](Int(w))
    for i in range(1, 17):
        var n = UInt64(i)
        l.request(0.0, n * 2 - 1)
        var a = l.start(0.0).value()
        assert_true(l.is_busy())
        l.land(s, a.attempt, Optional[UInt64](n * 2 - 1))
        assert_true(l.has_ready())
        assert_true(l.is_busy())
        l.request(0.0, n * 2)
        assert_true(l.is_busy())
        assert_true(l.advance(s, 0.0, ident))
        assert_true(l.has_ready())
        assert_true(l.is_busy())
        assert_false(l.is_pending())
        assert_equal(take_or(l), i * 2)
        assert_false(l.is_pending())
        assert_false(l.has_ready())
        assert_false(l.is_busy())


# Not ported (threads, drop order or a concurrency limiter; step 56 "Left out" list):
# requests_respect_concurrency_cap_and_drain_when_idle, debounced_requests_do_not_hold_concurrency_slots_while_waiting,
# a_panicking_key_drop_leaves_the_slot_usable, cancel_and_drop_release_slot_lock_before_dropping_panicking_key,
# superseded_answer_drops_outside_the_slot_lock, panicking_waker_does_not_leak_pool_workers,
# refused_scale_up_spawn_keeps_request_queued_for_live_worker, unwinding_pool_drive_decrements_threads_and_respawns,
# bounded_reaper_offloads_drops_and_falls_back_inline_when_full, refusal tests on Schedule/Drive/handle_submit_failure
# and the limiter rollback (no worker tasks exist in the synchronous design).


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
