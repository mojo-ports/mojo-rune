# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/lazy/raw.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Timing phase, retry planning and attempt counter behind rune_core.lazy.LazySlot.

Deviations:
- `RawLazySlot` holds no mailbox. Rust passes a `&dyn LazyMailbox` (a trait object) into each transition; here
  the caller (lazy/mod.mojo) syncs the shared active attempt and drains the mailbox after each transition.
- Phase is a comptime UInt8 tag plus fields (Rust enum with payloads).
- Rust `Option<LazyStep>`-returning helpers keep their shape; `catch_unwind` (drop_quietly, wake_quietly) cannot
  be expressed in Mojo 1.3 (an abort cannot be caught); deviation: no unwind isolation around drops or wakes.
- `drop_quietly`, `wake_quietly`, `finish_drop`, `finish_complete` and `decide_poll_mailbox` take closures in
  Rust; they live in lazy/mod.mojo as explicit code, not here.
- Duration is UInt64 nanoseconds (see lazy/types.mojo).
"""

from rune_core.lazy.types import (
    Attempt,
    LazyEffect,
    LazyOptions,
    LazyStep,
    is_finite,
    as_secs_f64,
    DURATION_MAX,
)
from rune_core.machine import Effects

comptime PHASE_SETTLED: UInt8 = 0
comptime PHASE_IN_FLIGHT: UInt8 = 1
comptime PHASE_BACKOFF: UInt8 = 2

comptime TIMER_NONE: UInt8 = 0
comptime TIMER_TIMED_OUT: UInt8 = 1
comptime TIMER_RETRY: UInt8 = 2

comptime RETRY_SETTLE: UInt8 = 0
comptime RETRY_IMMEDIATE: UInt8 = 1
comptime RETRY_BACKOFF: UInt8 = 2


def next_attempt(mut counter: UInt64) -> Attempt:
    """Next non-zero monotonic 64-bit fencing attempt (wraps past u64::MAX to 1, never issues 0).

    Mojo 1.3 has no wrapping `+`, so the wrap is written out (the Rust `wrapping_add`)."""
    var next = UInt64(0) if counter == DURATION_MAX else counter + 1
    if next == 0:
        next = 1
    counter = next
    return Attempt(next)


def deadline_at(now: Float64, deadline: Optional[UInt64]) -> Optional[Float64]:
    """`now + deadline` on the logical clock; None when there is no deadline or a value is not finite."""
    if not is_finite(now):
        return Optional[Float64]()
    if not deadline:
        return Optional[Float64]()
    var due = now + as_secs_f64(deadline.value())
    if not is_finite(due):
        return Optional[Float64]()
    return Optional[Float64](due)


def settled_step(had_timer: Bool) -> LazyStep:
    """A settle (Ready, Failed, reset): visible change, cancelling any armed wake."""
    if had_timer:
        return LazyStep(True, Effects[LazyEffect].one(LazyEffect.cancel_wake()))
    return LazyStep(True, Effects[LazyEffect]())


@fieldwise_init
struct RetryPlan(Copyable):
    var tag: UInt8
    var retries_used: UInt32
    var retry_at: Float64


def plan_retry(options: LazyOptions, retries_used: UInt32, now: Float64, allow_retry: Bool) -> RetryPlan:
    """Settle when retries are off or exhausted; otherwise retry now, or after the backoff delay."""
    if not allow_retry or retries_used >= options.max_retries:
        return RetryPlan(RETRY_SETTLE, retries_used, 0.0)
    var next_retry = retries_used + 1
    var backoff = options.backoff_for(next_retry)
    if backoff != 0 and is_finite(now):
        var retry_at = now + as_secs_f64(backoff)
        if is_finite(retry_at):
            return RetryPlan(RETRY_BACKOFF, next_retry, retry_at)
    return RetryPlan(RETRY_IMMEDIATE, next_retry, 0.0)


struct Phase(Copyable):
    """Timing phase paired with LazyState. Fields are meaningful only in the phase given by `tag`."""

    var tag: UInt8
    var attempt: Attempt  # IN_FLIGHT
    var deadline: Optional[Float64]  # IN_FLIGHT
    var retries_used: UInt32  # IN_FLIGHT, BACKOFF
    var retry_at: Float64  # BACKOFF

    def __init__(out self, tag: UInt8, attempt: Attempt, deadline: Optional[Float64], retries_used: UInt32, retry_at: Float64):
        self.tag = tag
        self.attempt = attempt
        self.deadline = deadline.copy()
        self.retries_used = retries_used
        self.retry_at = retry_at

    @staticmethod
    def settled() -> Phase:
        return Phase(PHASE_SETTLED, Attempt(0), Optional[Float64](), 0, 0.0)

    @staticmethod
    def in_flight(attempt: Attempt, deadline: Optional[Float64], retries_used: UInt32) -> Phase:
        return Phase(PHASE_IN_FLIGHT, attempt, deadline, retries_used, 0.0)

    @staticmethod
    def backoff(retry_at: Float64, retries_used: UInt32) -> Phase:
        return Phase(PHASE_BACKOFF, Attempt(0), Optional[Float64](), retries_used, retry_at)

    def active_attempt(self) -> Optional[Attempt]:
        if self.tag == PHASE_IN_FLIGHT:
            return Optional[Attempt](self.attempt)
        return Optional[Attempt]()

    def next_wake_at(self) -> Optional[Float64]:
        if self.tag == PHASE_IN_FLIGHT:
            return self.deadline.copy()
        if self.tag == PHASE_BACKOFF:
            return Optional[Float64](self.retry_at)
        return Optional[Float64]()

    def matches_in_flight(self, attempt: Attempt) -> Bool:
        return attempt.v != 0 and self.tag == PHASE_IN_FLIGHT and self.attempt == attempt


struct RawLazySlot(Copyable):
    var options: LazyOptions
    var settled_attempt: Optional[Attempt]
    var phase: Phase

    def __init__(out self, options: LazyOptions):
        self.options = options.copy()
        self.settled_attempt = Optional[Attempt]()
        self.phase = Phase.settled()

    def set_options(mut self, options: LazyOptions):
        self.options = options.copy()

    def active_attempt(self) -> Optional[Attempt]:
        return self.phase.active_attempt()

    def next_wake_at(self) -> Optional[Float64]:
        return self.phase.next_wake_at()

    def retries_used(self) -> UInt32:
        if self.phase.tag == PHASE_SETTLED:
            return 0
        return self.phase.retries_used

    def is_waiting_retry(self) -> Bool:
        return self.phase.tag == PHASE_BACKOFF

    def matches_in_flight(self, attempt: Attempt) -> Bool:
        return self.phase.matches_in_flight(attempt)

    def poll_probe(self, now: Float64) -> Tuple[Optional[Attempt], Bool]:
        """The in-flight attempt, and whether its deadline has elapsed at `now`."""
        if self.phase.tag != PHASE_IN_FLIGHT:
            return (Optional[Attempt](), False)
        if self.phase.deadline:
            var due = self.phase.deadline.value()
            return (Optional[Attempt](self.phase.attempt), is_finite(now) and now >= due)
        return (Optional[Attempt](self.phase.attempt), False)

    def timer_action(self, now: Float64, timed_out: Bool) -> Tuple[UInt8, Attempt, UInt32]:
        """Which timer (if any) fired: TIMER_TIMED_OUT with its attempt and retries, or TIMER_RETRY."""
        if not is_finite(now):
            return (TIMER_NONE, Attempt(0), 0)
        if self.phase.tag == PHASE_IN_FLIGHT and self.phase.deadline and timed_out:
            return (TIMER_TIMED_OUT, self.phase.attempt, self.phase.retries_used)
        if self.phase.tag == PHASE_BACKOFF and now >= self.phase.retry_at:
            return (TIMER_RETRY, Attempt(0), self.phase.retries_used)
        return (TIMER_NONE, Attempt(0), 0)

    def match_outcome(self, attempt: Attempt) -> Tuple[Bool, Bool, UInt32]:
        """(matched, had_deadline_timer, retries_used) when `attempt` is the in-flight one."""
        if attempt.v == 0 or self.phase.tag != PHASE_IN_FLIGHT or self.phase.attempt != attempt:
            return (False, False, 0)
        return (True, self.phase.deadline.__bool__(), self.phase.retries_used)

    def start_attempt(mut self, attempt: Attempt, now: Float64, retries_used: UInt32, was_loading: Bool) -> LazyStep:
        """Enters IN_FLIGHT with `attempt`; emits StartLoad and the deadline wake (or cancels a stale one)."""
        var deadline = deadline_at(now, self.options.deadline)
        var had_timer = self.phase.next_wake_at().__bool__()
        self.phase = Phase.in_flight(attempt, deadline.copy(), retries_used)
        self.settled_attempt = Optional[Attempt]()
        var effects = Effects[LazyEffect].one(LazyEffect.start_load(attempt))
        if deadline:
            effects.push(LazyEffect.wake_at(deadline.value()))
        elif had_timer:
            effects.push(LazyEffect.cancel_wake())
        return LazyStep(not was_loading, effects^)

    def reset(mut self, is_idle: Bool) -> Optional[LazyStep]:
        """Settles to SETTLED. None (no change) when already idle and settled."""
        if is_idle and self.phase.tag == PHASE_SETTLED:
            return Optional[LazyStep]()
        var had_timer = self.phase.next_wake_at().__bool__()
        self.phase = Phase.settled()
        self.settled_attempt = Optional[Attempt]()
        return Optional[LazyStep](settled_step(had_timer))

    def begin_terminal(mut self, attempt: Attempt):
        self.phase = Phase.settled()
        self.settled_attempt = Optional[Attempt](attempt)

    def enter_backoff(mut self, retry_at: Float64, retries_used: UInt32) -> LazyStep:
        self.phase = Phase.backoff(retry_at, retries_used)
        self.settled_attempt = Optional[Attempt]()
        return LazyStep(False, Effects[LazyEffect].one(LazyEffect.wake_at(retry_at)))
