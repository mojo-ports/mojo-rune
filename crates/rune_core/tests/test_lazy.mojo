# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/lazy_tests.rs (17 tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Build: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_core/tests/test_lazy.mojo
#
# Result: 16 of 17 ported, 1 skipped (reasons below). Ported tests run with the lazy/mod.mojo deviations
# (closures become thin function values, the Rust Waker becomes a shared counter, no catch_unwind; see its header).
#
# Thread-rule equivalent:
# - concurrent_completers_for_same_attempt_accept_and_wake_exactly_once: 8 std::thread completers and a Barrier
#   become 8 sequential resolve calls per round (same accept/wake counts).
#
# Skipped:
# - lazy_slot_with_retry_if_stays_send_and_sync: compile-time Send + Sync bound; no Mojo analogue (deviation).
#
# Partial deviation:
# - lazy_state_and_error_helpers_behave_consistently: LazyState::map and map_err take closures, so the mapped
#   states are built directly; Display of LazyError is checked for the timeout text only (as_load for the load error).

from std.testing import assert_equal, assert_true, assert_false, TestSuite
from rune_core.lazy.mod import LazySlot, LazyOutcome, Waker
from rune_core.lazy.types import (
    Attempt,
    LazyError,
    LazyOptions,
    LazyState,
    LazyStep,
    DURATION_MAX,
    timeout_message,
)
from rune_core.lazy.raw import next_attempt

comptime NS: UInt64 = 1_000_000_000


def secs(n: UInt64) -> UInt64:
    return n * NS


def ms(n: UInt64) -> UInt64:
    return n * 1_000_000


def some_ns(n: UInt64) -> Optional[UInt64]:
    return Optional[UInt64](n)


def opt_attempt_is(o: Optional[Attempt], want: UInt64) -> Bool:
    if not o:
        return False
    return o.value().v == want


def opt_f64_is(o: Optional[Float64], want: Float64) -> Bool:
    if not o:
        return False
    return o.value() == want


def opt_u32_is(o: Optional[UInt32], want: UInt32) -> Bool:
    if not o:
        return False
    return o.value() == want


def opt_value_is(o: Optional[UInt32], want: UInt32) -> Bool:
    return opt_u32_is(o, want)


def drop_slot(var s: LazySlot[UInt32, String]):
    """Consumes the slot: its destructor (Drop) runs when this call ends."""
    pass


def is_retryable(err: String) -> Bool:
    return err != "stale"


def test_idle_to_loading_to_ready_and_wake_fires_once() raises:
    var waker = Waker()
    var wakes = waker.copy()
    var opts = LazyOptions().with_deadline(some_ns(secs(5)))
    var slot = LazySlot[String, String].with_waker(opts, waker.copy())

    assert_true(slot.is_idle())
    assert_true(not slot.active_attempt())
    assert_true(not slot.next_wake_at())
    assert_equal(wakes.fires(), 0)

    var start = slot.load(1.0)
    assert_true(start.changed)
    var attempt = start.started_attempt().value()
    assert_true(opt_f64_is(start.wake_at(), 6.0))
    assert_true(slot.is_loading())
    assert_true(opt_attempt_is(slot.active_attempt(), attempt.v))
    assert_true(opt_f64_is(slot.next_wake_at(), 6.0))
    assert_equal(wakes.fires(), 0)

    # Repeated load while already in flight is a no-op.
    var again = slot.load(1.5)
    assert_false(again.changed)
    assert_equal(len(again.effects), 0)
    assert_true(opt_attempt_is(slot.active_attempt(), attempt.v))

    # Poll before deadline changes nothing and emits no wakes.
    var mid = slot.poll(5.99)
    assert_false(mid.changed)
    assert_equal(len(mid.effects), 0)
    assert_equal(wakes.fires(), 0)

    # Resolving transitions Loading -> Ready, cancels deadline, and fires wake once.
    var done = slot.resolve(attempt, String("feature-pack"))
    assert_true(done.changed)
    assert_true(done.cancels_wake())
    assert_true(slot.is_ready())
    assert_equal(slot.value().value(), "feature-pack")
    assert_true(not slot.active_attempt())
    assert_true(not slot.next_wake_at())
    assert_equal(wakes.fires(), 1)

    # Duplicate resolution for the same attempt is ignored and never wakes again.
    var dup = slot.resolve(attempt, String("duplicate"))
    assert_false(dup.changed)
    assert_equal(len(dup.effects), 0)
    assert_equal(slot.value().value(), "feature-pack")
    assert_equal(wakes.fires(), 1)


def test_deadline_timeout_transitions_to_failed_and_retry_recovers() raises:
    var waker = Waker()
    var wakes = waker.copy()
    var opts = LazyOptions().with_deadline(some_ns(secs(3))).with_max_retries(0)
    var slot = LazySlot[UInt32, String].with_waker(opts, waker.copy())

    var start = slot.load(2.0)
    var attempt1 = start.started_attempt().value()
    assert_true(opt_f64_is(start.wake_at(), 5.0))

    # Just before deadline: still loading.
    var before = slot.poll(4.999)
    assert_false(before.changed)
    assert_true(slot.is_loading())
    assert_equal(wakes.fires(), 0)

    # At deadline: Loading -> Failed(TimedOut), cancels timer, wakes once.
    var timed_out = slot.poll(5.0)
    assert_true(timed_out.changed)
    assert_true(timed_out.cancels_wake())
    assert_true(slot.is_failed())
    assert_true(slot.error().value().is_timeout())
    assert_true(not slot.active_attempt())
    assert_true(not slot.next_wake_at())
    assert_equal(wakes.fires(), 1)

    # Subsequent polls while Failed do nothing and do not re-wake.
    var after = slot.poll(20.0)
    assert_false(after.changed)
    assert_equal(len(after.effects), 0)
    assert_equal(wakes.fires(), 1)

    # Late reply for timed-out attempt 1 is rejected.
    var late = slot.resolve(attempt1, 999)
    assert_false(late.changed)
    assert_true(slot.is_failed())
    assert_equal(wakes.fires(), 1)

    # Explicit retry() starts a new attempt and recovers to Ready.
    var retry = slot.retry(6.0)
    assert_true(retry.changed)
    var attempt2 = retry.started_attempt().value()
    assert_true(attempt2 != attempt1)
    assert_true(opt_f64_is(retry.wake_at(), 9.0))
    assert_true(slot.is_loading())

    var recovered = slot.resolve(attempt2, 42)
    assert_true(recovered.changed)
    assert_true(opt_value_is(slot.value(), 42))
    assert_equal(wakes.fires(), 2)

    # retry() on Ready is a no-op.
    var noop_retry = slot.retry(10.0)
    assert_false(noop_retry.changed)
    assert_equal(len(noop_retry.effects), 0)
    assert_true(opt_value_is(slot.value(), 42))


def test_stale_reply_from_superseded_attempt_is_ignored() raises:
    var waker = Waker()
    var wakes = waker.copy()
    var opts = LazyOptions().with_deadline(some_ns(secs(10)))
    var slot = LazySlot[String, String].with_waker(opts, waker.copy())

    var step1 = slot.load(0.0)
    var attempt1 = step1.started_attempt().value()
    var completer1 = slot.completer(attempt1)
    assert_true(completer1.is_current())

    # Supersede in-flight attempt 1 via reload().
    var step2 = slot.reload(1.0)
    assert_false(step2.changed)
    var attempt2 = step2.started_attempt().value()
    assert_true(attempt2 != attempt1)
    assert_false(completer1.is_current())

    # Both the stale completer and a direct resolve(attempt1, ..) are ignored with zero wakes.
    assert_false(completer1.resolve(String("stale-off-thread")))
    assert_equal(wakes.fires(), 0)

    var stale_sync = slot.resolve(attempt1, String("stale-sync"))
    assert_false(stale_sync.changed)
    assert_equal(len(stale_sync.effects), 0)
    assert_equal(wakes.fires(), 0)
    assert_true(slot.is_loading())
    assert_true(opt_attempt_is(slot.active_attempt(), attempt2.v))

    # Attempt 2 completes cleanly via its completer, firing wake once total.
    var completer2 = slot.completer(attempt2)
    assert_true(completer2.is_current())
    assert_true(completer2.resolve(String("fresh")))
    assert_equal(wakes.fires(), 1)

    var drained = slot.poll(2.0)
    assert_true(drained.changed)
    assert_true(drained.cancels_wake())
    assert_equal(slot.value().value(), "fresh")
    assert_equal(wakes.fires(), 1)


def test_reset_cancels_inflight_load_and_rejects_late_replies() raises:
    var waker = Waker()
    var wakes = waker.copy()
    var opts = LazyOptions().with_deadline(some_ns(secs(4)))
    var slot = LazySlot[UInt32, String].with_waker(opts, waker.copy())

    var a1 = slot.load(0.0).started_attempt().value()
    var c1 = slot.completer(a1)
    assert_true(c1.is_current())

    var reset = slot.reset()
    assert_true(reset.changed)
    assert_true(reset.cancels_wake())
    assert_true(slot.is_idle())
    assert_true(not slot.active_attempt())
    assert_true(not slot.next_wake_at())
    assert_false(c1.is_current())

    # Late off-thread and sync replies are both ignored.
    assert_false(c1.resolve(7))
    var late = slot.resolve(a1, 7)
    assert_false(late.changed)
    assert_true(slot.is_idle())
    assert_equal(wakes.fires(), 0)

    # Resetting an already-Idle slot is a no-op.
    var reset_again = slot.reset()
    assert_false(reset_again.changed)
    assert_equal(len(reset_again.effects), 0)


def test_bounded_automatic_retries_with_exponential_backoff() raises:
    var waker = Waker()
    var wakes = waker.copy()
    var opts = (
        LazyOptions()
        .with_deadline(some_ns(secs(2)))
        .with_max_retries(2)
        .with_backoff(ms(250), ms(400))
    )
    assert_equal(opts.backoff_for(0), 0)
    assert_equal(opts.backoff_for(1), ms(250))
    assert_equal(opts.backoff_for(2), ms(400))
    assert_equal(opts.backoff_for(10), ms(400))

    var slot = LazySlot[String, String].with_waker(opts, waker.copy())
    var a1 = slot.load(0.0).started_attempt().value()
    assert_equal(slot.retries_used(), 0)

    # Failure 1 -> stays Loading, enters 250 ms backoff, zero wakes.
    var f1 = slot.fail(a1, String("net-1"), 1.0)
    assert_false(f1.changed)
    assert_true(opt_f64_is(f1.wake_at(), 1.25))
    assert_true(slot.is_loading())
    assert_true(slot.is_waiting_retry())
    assert_equal(slot.retries_used(), 1)
    assert_true(not slot.active_attempt())
    assert_equal(wakes.fires(), 0)

    # Poll before backoff expires does nothing.
    var early = slot.poll(1.2)
    assert_false(early.changed)
    assert_equal(len(early.effects), 0)
    assert_true(slot.is_waiting_retry())

    # Poll at backoff expiry launches attempt 2 with a fresh deadline (1.25 + 2.0 = 3.25).
    var launch2 = slot.poll(1.25)
    assert_false(launch2.changed)
    var a2 = launch2.started_attempt().value()
    assert_true(a2 != a1)
    assert_true(opt_f64_is(launch2.wake_at(), 3.25))
    assert_false(slot.is_waiting_retry())
    assert_equal(slot.retries_used(), 1)

    # Attempt 2 times out at 3.25 -> enters capped 400 ms backoff until 3.65.
    var t2 = slot.poll(3.25)
    assert_false(t2.changed)
    assert_true(opt_f64_is(t2.wake_at(), 3.65))
    assert_true(slot.is_waiting_retry())
    assert_equal(slot.retries_used(), 2)
    assert_equal(wakes.fires(), 0)

    # Poll at 3.65 launches the final retry (attempt 3).
    var launch3 = slot.poll(3.65)
    var a3 = launch3.started_attempt().value()
    assert_true(a3 != a2)
    assert_equal(slot.retries_used(), 2)

    # Attempt 3 fails -> retries exhausted -> Loading -> Failed and wakes once.
    var f3 = slot.fail(a3, String("net-final"), 4.0)
    assert_true(f3.changed)
    assert_true(f3.cancels_wake())
    assert_equal(slot.error().value().as_load().value(), "net-final")
    assert_equal(wakes.fires(), 1)

    # Manual retry resets the retry counter back to 0.
    var manual = slot.retry(5.0)
    assert_true(manual.changed)
    var a4 = manual.started_attempt().value()
    assert_equal(slot.retries_used(), 0)
    var done = slot.resolve(a4, String("ok"))
    assert_true(done.changed)
    assert_equal(slot.value().value(), "ok")
    assert_equal(wakes.fires(), 2)


def test_zero_backoff_retries_immediately_and_dropping_slot_suppresses_late_wake() raises:
    var waker = Waker()
    var wakes = waker.copy()
    var opts = (
        LazyOptions()
        .with_deadline(Optional[UInt64]())
        .with_max_retries(1)
        .with_backoff(0, 0)
    )
    var slot = LazySlot[UInt32, String].with_waker(opts, waker.copy())

    var a1 = slot.load(0.0).started_attempt().value()
    var step = slot.fail(a1, String("transient"), 0.5)
    assert_false(step.changed)
    var a2 = step.started_attempt().value()
    assert_true(a2 != a1)
    assert_equal(slot.retries_used(), 1)
    assert_equal(wakes.fires(), 0)

    # Drop the slot while attempt 2 is in flight; the completer must neither accept nor wake.
    var completer2 = slot.completer(a2)
    drop_slot(slot^)
    assert_false(completer2.is_current())
    assert_false(completer2.resolve(123))
    assert_equal(wakes.fires(), 0)


def test_off_thread_completion_precedes_timeout_when_already_delivered() raises:
    var waker = Waker()
    var wakes = waker.copy()
    var opts = LazyOptions().with_deadline(some_ns(secs(2)))
    var slot = LazySlot[UInt32, String].with_waker(opts, waker.copy())

    var a1 = slot.load(0.0).started_attempt().value()
    var c1 = slot.completer(a1)
    assert_true(c1.resolve(77))
    assert_equal(wakes.fires(), 1)

    # Even if poll() runs after the deadline, the already-delivered reply wins cleanly.
    var step = slot.poll(5.0)
    assert_true(step.changed)
    assert_true(step.cancels_wake())
    assert_true(opt_value_is(slot.value(), 77))
    assert_equal(wakes.fires(), 1)


def test_lazy_state_and_error_helpers_behave_consistently() raises:
    # Deviation: LazyState::map(|n| n * 2) and map_err(str::to_owned) take closures; the mapped states are built directly.
    var ready = LazyState[UInt32, String].ready(20)
    assert_true(opt_value_is(ready.as_ready(), 20))
    assert_true(not ready.as_failed())

    var failed = LazyState[UInt32, String].failed(LazyError[String].from_load(String("boom")))
    assert_equal(failed.as_failed().value().as_load().value(), "boom")
    assert_true(not failed.as_ready())

    var timeout = LazyError[String].timeout()
    assert_true(timeout.is_timeout())
    assert_equal(timeout_message(), "lazy load timed out")
    assert_true(not timeout.into_load())

    var load_err = LazyError[String].from_load(String("404"))
    assert_false(load_err.is_timeout())
    assert_equal(load_err.as_load().value(), "404")
    assert_equal(load_err.into_load().value(), "404")


def test_completer_is_atomic_one_shot_and_never_double_wakes() raises:
    var waker = Waker()
    var wakes = waker.copy()
    var opts = LazyOptions().with_deadline(some_ns(secs(5)))
    var slot = LazySlot[UInt32, String].with_waker(opts, waker.copy())

    var a1 = slot.load(0.0).started_attempt().value()
    var c1 = slot.completer(a1)
    var c2 = slot.completer(a1)
    assert_true(c1.is_current())
    assert_true(c2.is_current())

    # First completer atomically disarms the active token before storing/waking.
    assert_true(c1.resolve(10))
    assert_false(c2.is_current())
    assert_false(c2.resolve(20))
    assert_equal(wakes.fires(), 1)

    # A completer minted after completion is already disarmed, and a sync completion for it is ignored.
    var c3 = slot.completer(a1)
    assert_false(c3.is_current())
    assert_false(c3.resolve(30))
    var sync_dup = slot.resolve(a1, 40)
    assert_false(sync_dup.changed)
    assert_equal(len(sync_dup.effects), 0)
    assert_equal(wakes.fires(), 1)

    var drained = slot.poll(1.0)
    assert_true(drained.changed)
    assert_true(drained.cancels_wake())
    assert_true(opt_value_is(slot.value(), 10))
    assert_equal(wakes.fires(), 1)

    # Once a synchronous resolve claims the attempt, an existing completer fails.
    var a2 = slot.reload(2.0).started_attempt().value()
    var c_bg = slot.completer(a2)
    assert_true(c_bg.is_current())
    var sync_win = slot.resolve(a2, 99)
    assert_true(sync_win.changed)
    assert_equal(wakes.fires(), 2)
    assert_false(c_bg.is_current())
    assert_false(c_bg.resolve(100))
    assert_true(opt_value_is(slot.value(), 99))
    assert_equal(wakes.fires(), 2)


def test_attempt_zero_sentinel_is_rejected_on_idle_inflight_and_dropped_slots() raises:
    var waker = Waker()
    var wakes = waker.copy()
    var opts = LazyOptions().with_deadline(some_ns(secs(5)))
    var slot = LazySlot[UInt32, String].with_waker(opts, waker.copy())

    # Idle slot: Attempt(0) never matches, and a completer minted before an attempt starts stays disarmed.
    var c0_idle = slot.completer(Attempt(0))
    var c_future = slot.completer(Attempt(1))
    assert_equal(c0_idle.attempt.v, 0)
    assert_false(c0_idle.is_current())
    assert_false(c0_idle.resolve(1))
    assert_false(c_future.is_current())
    assert_false(slot.complete(Attempt(0), LazyOutcome[UInt32, String].ok(2), 0.0).changed)
    assert_false(slot.resolve(Attempt(0), 3).changed)
    assert_false(slot.fail(Attempt(0), String("boom"), 0.0).changed)
    assert_false(slot.poll(0.0).changed)
    assert_true(slot.is_idle())
    assert_equal(wakes.fires(), 0)

    # In-flight slot rejects Attempt(0) and pre-minted completers without disturbing the real attempt.
    var a1 = slot.load(0.0).started_attempt().value()
    assert_equal(a1.v, 1)
    assert_false(c_future.is_current())
    assert_false(c_future.resolve(9))
    var c0_inflight = slot.completer(Attempt(0))
    assert_false(c0_inflight.is_current())
    assert_false(c0_inflight.resolve(4))
    assert_true(slot.is_loading())
    assert_true(opt_attempt_is(slot.active_attempt(), a1.v))
    assert_equal(wakes.fires(), 0)

    # Dropped slot: Attempt(0) must still be rejected.
    var c0_before_drop = slot.completer(Attempt(0))
    drop_slot(slot^)
    assert_false(c0_before_drop.is_current())
    assert_false(c0_before_drop.resolve(5))
    assert_equal(wakes.fires(), 0)


def test_monotonic_u64_attempts_skip_zero_and_never_alias_past_u32_wrap() raises:
    var counter: UInt64 = 0
    assert_equal(next_attempt(counter).v, 1)

    var u32_edge: UInt64 = 0xFFFF_FFFF
    assert_equal(next_attempt(u32_edge).v, UInt64(1) << 32)
    assert_equal(next_attempt(u32_edge).v, (UInt64(1) << 32) + 1)

    var u64_edge: UInt64 = DURATION_MAX
    assert_equal(next_attempt(u64_edge).v, 1)

    # Past the 32-bit boundary, attempt IDs stay strictly monotonic 64-bit values, so an older
    # Attempt(1) never aliases Attempt((1 << 32) + 1).
    var waker = Waker()
    var wakes = waker.copy()
    var slot = LazySlot[UInt32, String].with_waker(LazyOptions(), waker.copy())
    var a1 = slot.load(0.0).started_attempt().value()
    assert_equal(a1.v, 1)
    var stale_c1 = slot.completer(a1)

    slot.next_gen = 0xFFFF_FFFF
    var a2 = slot.reload(1.0).started_attempt().value()
    assert_equal(a2.v, UInt64(1) << 32)
    var a3 = slot.reload(1.0).started_attempt().value()
    assert_equal(a3.v, (UInt64(1) << 32) + 1)
    assert_true(a3 != a1)

    assert_false(stale_c1.is_current())
    assert_false(stale_c1.resolve(111))
    var late_c1 = slot.completer(a1)
    assert_false(late_c1.is_current())
    assert_false(late_c1.resolve(112))
    assert_false(slot.resolve(a1, 113).changed)
    assert_false(slot.complete(a1, LazyOutcome[UInt32, String].ok(114), 1.0).changed)
    assert_false(slot.fail(a1, String("stale"), 1.0).changed)
    assert_true(slot.is_loading())
    assert_true(opt_attempt_is(slot.active_attempt(), a3.v))
    assert_equal(wakes.fires(), 0)

    var fresh_c3 = slot.completer(a3)
    assert_true(fresh_c3.is_current())
    assert_true(fresh_c3.resolve(222))
    assert_equal(wakes.fires(), 1)

    var step = slot.poll(1.1)
    assert_true(step.changed)
    assert_true(opt_value_is(slot.value(), 222))
    assert_equal(wakes.fires(), 1)


def test_backoff_reaches_max_past_shift_30_without_stalling_or_overflow() raises:
    var opts = LazyOptions().with_backoff(1, secs(10))
    assert_equal(opts.backoff_for(0), 0)
    assert_equal(opts.backoff_for(1), 1)
    assert_equal(opts.backoff_for(31), UInt64(1) << 30)
    assert_equal(opts.backoff_for(32), UInt64(1) << 31)
    assert_equal(opts.backoff_for(34), UInt64(1) << 33)
    assert_equal(opts.backoff_for(35), secs(10))
    assert_equal(opts.backoff_for(100), secs(10))
    assert_equal(opts.backoff_for(0xFFFF_FFFF), secs(10))

    var max_opts = LazyOptions().with_backoff(1, DURATION_MAX)
    assert_equal(max_opts.backoff_for(0xFFFF_FFFF), DURATION_MAX)

    var clamped = LazyOptions().with_backoff(secs(5), secs(1))
    assert_equal(clamped.backoff_for(1), secs(1))


def test_retry_if_false_skips_backoff_for_sync_fail_and_wakes_once() raises:
    var waker = Waker()
    var wakes = waker.copy()
    var opts = (
        LazyOptions()
        .with_deadline(some_ns(secs(10)))
        .with_max_retries(3)
        .with_backoff(ms(250), secs(2))
    )
    var slot = LazySlot[UInt32, String].with_waker(opts, waker.copy()).with_retry_if(is_retryable)

    var a1 = slot.load(1.0).started_attempt().value()
    assert_true(opt_f64_is(slot.next_wake_at(), 11.0))

    # Non-retryable error skips backoff, cancels the deadline timer, and wakes once.
    var step = slot.fail(a1, String("stale"), 1.5)
    assert_true(step.changed)
    assert_true(step.cancels_wake())
    assert_true(not step.wake_at())
    assert_true(not step.started_attempt())
    assert_false(slot.is_waiting_retry())
    assert_equal(slot.retries_used(), 0)
    assert_equal(slot.error().value().as_load().value(), "stale")
    assert_true(not slot.next_wake_at())
    assert_equal(wakes.fires(), 1)

    # Retryable error still enters exponential backoff while retries remain.
    var a2 = slot.retry(2.0).started_attempt().value()
    var step2 = slot.fail(a2, String("503"), 2.5)
    assert_false(step2.changed)
    assert_true(slot.is_loading())
    assert_true(slot.is_waiting_retry())
    assert_equal(slot.retries_used(), 1)
    assert_true(opt_f64_is(step2.wake_at(), 2.75))
    assert_equal(wakes.fires(), 1)

    # Clearing retry_if restores default retry behavior for previously rejected errors.
    slot.set_retry_if(Optional[def(String) thin -> Bool]())
    var a3 = slot.poll(2.75).started_attempt().value()
    var step3 = slot.fail(a3, String("stale"), 3.0)
    assert_false(step3.changed)
    assert_true(slot.is_waiting_retry())
    assert_equal(slot.retries_used(), 2)
    assert_true(opt_f64_is(step3.wake_at(), 3.5))


def test_retry_if_false_skips_backoff_for_off_thread_completer_reject_and_keeps_timeout_retryable() raises:
    var waker = Waker()
    var wakes = waker.copy()
    var opts = (
        LazyOptions()
        .with_deadline(some_ns(secs(2)))
        .with_max_retries(2)
        .with_backoff(ms(500), secs(2))
    )
    var slot = LazySlot[UInt32, String].with_waker(opts, waker.copy()).with_retry_if(is_retryable)

    # 1) Completer reject with predicate == false wakes once on deposit and settles on poll,
    #    without a second wake or backoff.
    var a1 = slot.load(0.0).started_attempt().value()
    var c1 = slot.completer(a1)
    assert_true(c1.reject(String("stale")))
    assert_equal(wakes.fires(), 1)

    var poll1 = slot.poll(0.5)
    assert_true(poll1.changed)
    assert_true(poll1.cancels_wake())
    assert_false(slot.is_waiting_retry())
    assert_equal(slot.error().value().as_load().value(), "stale")
    assert_equal(wakes.fires(), 1)

    # 2) Completer reject with predicate == true enters backoff instead of failing.
    var a2 = slot.retry(1.0).started_attempt().value()
    var c2 = slot.completer(a2)
    assert_true(c2.reject(String("network")))
    assert_equal(wakes.fires(), 2)

    var poll2 = slot.poll(1.2)
    assert_false(poll2.changed)
    assert_true(slot.is_loading())
    assert_true(slot.is_waiting_retry())
    assert_equal(slot.retries_used(), 1)
    assert_true(opt_f64_is(poll2.wake_at(), 1.7))

    # 3) A deadline timeout on the retried attempt stays retryable even with retry_if installed.
    var a3 = slot.poll(1.7).started_attempt().value()
    assert_true(opt_attempt_is(slot.active_attempt(), a3.v))
    assert_true(opt_f64_is(slot.next_wake_at(), 3.7))
    var poll3 = slot.poll(3.7)
    assert_false(poll3.changed)
    assert_true(slot.is_loading())
    assert_true(slot.is_waiting_retry())
    assert_equal(slot.retries_used(), 2)
    assert_true(opt_f64_is(poll3.wake_at(), 4.7))


def test_settled_attempt_tracks_terminal_settlement_across_backoff_retry_timeout_and_reset() raises:
    var opts = (
        LazyOptions()
        .with_deadline(some_ns(secs(1)))
        .with_max_retries(1)
        .with_backoff(ms(250), secs(1))
    )
    var slot = LazySlot[UInt32, String](opts)

    # Idle -> None.
    assert_true(not slot.settled_attempt())

    # Loading -> None.
    var a1 = slot.load(0.0).started_attempt().value()
    assert_equal(a1.v, 1)
    assert_true(not slot.settled_attempt())

    # Non-terminal failure entering backoff -> None.
    var backoff = slot.fail(a1, String("transient"), 0.2)
    assert_false(backoff.changed)
    assert_true(slot.is_waiting_retry())
    assert_true(not slot.settled_attempt())

    # Automatic retry launches Attempt(2) -> still None while loading.
    var a2 = slot.poll(0.45).started_attempt().value()
    assert_equal(a2.v, 2)
    assert_true(not slot.settled_attempt())

    # Exhausted retries via deadline timeout -> terminal Failed records Some(Attempt(2)).
    var timed_out = slot.poll(1.45)
    assert_true(timed_out.changed)
    assert_true(slot.error().value().is_timeout())
    assert_true(opt_attempt_is(slot.settled_attempt(), a2.v))

    # Manual retry clears settled_attempt back to None while Attempt(3) is in flight.
    var a3 = slot.retry(2.0).started_attempt().value()
    assert_equal(a3.v, 3)
    assert_true(not slot.settled_attempt())

    # Resolving Attempt(3) records Some(Attempt(3)).
    var resolved = slot.resolve(a3, 42)
    assert_true(resolved.changed)
    assert_true(opt_value_is(slot.value(), 42))
    assert_true(opt_attempt_is(slot.settled_attempt(), a3.v))

    # Resetting clears settled_attempt back to None.
    var reset = slot.reset()
    assert_true(reset.changed)
    assert_true(slot.is_idle())
    assert_true(not slot.settled_attempt())

    # Direct 0-retry lifecycle: None -> Some(Attempt(4)) (Failed) -> None (retry) -> Some(Attempt(5)) (Ready).
    slot.set_options(LazyOptions().with_deadline(Optional[UInt64]()).with_max_retries(0))
    var a4 = slot.load(3.0).started_attempt().value()
    assert_equal(a4.v, 4)
    assert_true(not slot.settled_attempt())
    assert_true(slot.fail(a4, String("offline"), 3.1).changed)
    assert_true(opt_attempt_is(slot.settled_attempt(), a4.v))

    var a5 = slot.retry(3.2).started_attempt().value()
    assert_true(not slot.settled_attempt())
    assert_true(slot.resolve(a5, 99).changed)
    assert_true(opt_attempt_is(slot.settled_attempt(), a5.v))


def test_concurrent_completers_for_same_attempt_accept_and_wake_exactly_once() raises:
    # Thread rule: the 8 racing completers become 8 sequential resolve calls on the same attempt.
    # Exactly one (the first) is accepted, and the waker fires once per round.
    for round in range(16):
        var waker = Waker()
        var wakes = waker.copy()
        var opts = LazyOptions().with_deadline(some_ns(secs(5)))
        var slot = LazySlot[UInt32, String].with_waker(opts, waker.copy())
        var attempt = slot.load(Float64(round)).started_attempt().value()
        var accepted = 0
        var winner = UInt32(0)
        for idx in range(8):
            var completer = slot.completer(attempt)
            if completer.resolve(UInt32(idx)):
                accepted += 1
                winner = UInt32(idx)
        assert_equal(accepted, 1)
        assert_equal(wakes.fires(), 1)

        var step = slot.poll(Float64(round) + 0.5)
        assert_true(step.changed)
        assert_equal(slot.value().value(), winner)
        assert_equal(wakes.fires(), 1)


def main() raises:
    print("test_lazy: skipped (no Mojo analogue) lazy_slot_with_retry_if_stays_send_and_sync")
    TestSuite.discover_tests[__functions_in_module()]().run()
