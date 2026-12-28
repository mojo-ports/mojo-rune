# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/lazy.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Reusable on-demand loading state machine: fencing by Attempt, a deadline and bounded exponential-backoff
retries on the caller's logical clock (seconds, Float64), and a one-shot wake.

Deviations (Mojo 1.3 has no closures, no trait objects and no threads here):
- Closures become explicit values. `retry_if` is a thin function value (`def(E) thin -> Bool`, no captures),
  stored as Optional.
- Waker: Rust `Arc<dyn Fn()>`. Here a `Waker` is a shared wake counter (ArcPointer to WakeCount); a fire
  increments it. A host maps it to LiveStore.wake_fire (see latest.mojo) or reads `fires()`.
- Shared mailbox: Rust `Arc<Shared>` with a Mutex. Here an ArcPointer cell with no lock. Single-threaded:
  a LazyCompleter is a value that can be used from the same thread (the Rust cross-thread path is thread-only).
- Drop: Rust `Drop for LazySlot`. Mojo `__deinit__` disarms the active attempt, drops a queued reply and
  clears the waker, so a completer minted earlier is not current and wakes nothing.
- catch_unwind (drop_quietly, wake_quietly) cannot be expressed in Mojo 1.3 (an abort cannot be caught).
  Deviation: a panicking loader or waker is not contained; no unwind isolation.
- LazyState::map / map_err (closures) are not ported; callers build the mapped state directly.
- Debug formatting (fmt_debug, fmt_completer) is not ported.
- Attempt is issued by a plain counter (`next_attempt`) and a u64 wrap that skips 0.
- Mojo 1.3 has no wrapping `+`; the u64 wrap in next_attempt is written as an explicit check.
"""

from std.memory import ArcPointer
from rune_core.lazy.types import (
    Attempt,
    LazyEffect,
    LazyError,
    LazyOptions,
    LazyState,
    LazyStep,
)
from rune_core.lazy.raw import (
    RawLazySlot,
    next_attempt,
    plan_retry,
    settled_step,
    TIMER_TIMED_OUT,
    TIMER_RETRY,
    RETRY_SETTLE,
    RETRY_IMMEDIATE,
)


struct WakeCount(Movable):
    """The counter behind a Waker."""

    var fires: Int

    def __init__(out self):
        self.fires = 0


struct Waker(Copyable, ImplicitlyCopyable):
    """Wake handle (Rust `Waker`): copies share one counter."""

    var cell: ArcPointer[WakeCount]

    def __init__(out self):
        self.cell = ArcPointer[WakeCount](WakeCount())

    def fire(self):
        self.cell[].fires += 1

    def fires(self) -> Int:
        return self.cell[].fires


struct LazyOutcome[T: Copyable & Deinitable, E: Copyable & Deinitable](Copyable):
    """A load result (Rust `Result<T, E>`): `is_ok` selects `value` or `err`."""

    var is_ok: Bool
    var value: Optional[Self.T]
    var err: Optional[Self.E]

    @staticmethod
    def ok(var v: Self.T) -> LazyOutcome[Self.T, Self.E]:
        return LazyOutcome[Self.T, Self.E](True, Optional[Self.T](v^), Optional[Self.E]())

    @staticmethod
    def error(var e: Self.E) -> LazyOutcome[Self.T, Self.E]:
        return LazyOutcome[Self.T, Self.E](False, Optional[Self.T](), Optional[Self.E](e^))

    def __init__(out self, is_ok: Bool, var value: Optional[Self.T], var err: Optional[Self.E]):
        self.is_ok = is_ok
        self.value = value^
        self.err = err^


struct Pending[T: Copyable & Deinitable, E: Copyable & Deinitable](Copyable):
    var attempt: Attempt
    var outcome: LazyOutcome[Self.T, Self.E]

    def __init__(out self, attempt: Attempt, var outcome: LazyOutcome[Self.T, Self.E]):
        self.attempt = attempt
        self.outcome = outcome^


struct Shared[T: Copyable & Deinitable, E: Copyable & Deinitable](Movable):
    """The slot's mailbox: `active` is the armed attempt (0 when disarmed), `pending` a queued reply."""

    var active: UInt64
    var pending: Optional[Pending[Self.T, Self.E]]
    var waker: Optional[Waker]

    def __init__(out self):
        self.active = 0
        self.pending = Optional[Pending[Self.T, Self.E]]()
        self.waker = Optional[Waker]()


struct LazyCompleter[T: Copyable & Deinitable, E: Copyable & Deinitable](Copyable):
    """One-shot completion handle bound to one Attempt. Superseded, settled or dropped slots reject it."""

    var attempt: Attempt
    var armed: Bool
    var shared: ArcPointer[Shared[Self.T, Self.E]]

    def __init__(out self, attempt: Attempt, armed: Bool, shared: ArcPointer[Shared[Self.T, Self.E]]):
        self.attempt = attempt
        self.armed = armed
        self.shared = shared.copy()

    def is_current(self) -> Bool:
        return self.armed and self.attempt.v != 0 and self.shared[].active == self.attempt.v

    def complete(self, var outcome: LazyOutcome[Self.T, Self.E]) -> Bool:
        """Delivers `outcome`. True if accepted (queued for poll, one wake); False if rejected (no wake)."""
        if self.armed and self.attempt.v != 0 and self.shared[].active == self.attempt.v:
            # Disarm before queueing or waking, so a second completer sees it disarmed.
            self.shared[].active = 0
            self.shared[].pending = Optional[Pending[Self.T, Self.E]](Pending[Self.T, Self.E](self.attempt, outcome^))
            if self.shared[].waker:
                self.shared[].waker.value().fire()
            return True
        return False

    def resolve(self, var value: Self.T) -> Bool:
        return self.complete(LazyOutcome[Self.T, Self.E].ok(value^))

    def reject(self, var err: Self.E) -> Bool:
        return self.complete(LazyOutcome[Self.T, Self.E].error(err^))


struct LazySlot[T: Copyable & Deinitable, E: Copyable & Deinitable](Movable):
    """Loading state machine for one on-demand value."""

    var raw: RawLazySlot
    var retry_if: Optional[def(Self.E) thin -> Bool]
    var next_gen: UInt64
    var state: LazyState[Self.T, Self.E]
    var shared: ArcPointer[Shared[Self.T, Self.E]]

    def __init__(out self, options: LazyOptions):
        """An Idle slot with `options` and no waker."""
        self.raw = RawLazySlot(options)
        self.retry_if = Optional[def(Self.E) thin -> Bool]()
        self.next_gen = 0
        self.state = LazyState[Self.T, Self.E]()
        self.shared = ArcPointer[Shared[Self.T, Self.E]](Shared[Self.T, Self.E]())

    @staticmethod
    def with_waker(options: LazyOptions, waker: Waker) -> LazySlot[Self.T, Self.E]:
        var s = LazySlot[Self.T, Self.E](options)
        s.shared[].waker = Optional[Waker](waker)
        return s^

    def __deinit__(deinit self):
        """Drop: disarm, drop a queued reply and clear the waker, so no late completer wakes."""
        self.shared[].active = 0
        self.shared[].pending = Optional[Pending[Self.T, Self.E]]()
        self.shared[].waker = Optional[Waker]()

    def with_retry_if(var self, pred: def(Self.E) thin -> Bool) -> LazySlot[Self.T, Self.E]:
        """Predicate for LazyError::Load: False skips backoff and settles at once (timeouts always retry)."""
        self.retry_if = Optional[def(Self.E) thin -> Bool](pred)
        return self^

    def set_retry_if(mut self, pred: Optional[def(Self.E) thin -> Bool]):
        self.retry_if = pred.copy()

    def set_waker(mut self, w: Waker):
        self.shared[].waker = Optional[Waker](w)

    def clear_waker(mut self):
        self.shared[].waker = Optional[Waker]()

    def options(self) -> LazyOptions:
        return self.raw.options.copy()

    def set_options(mut self, options: LazyOptions):
        self.raw.set_options(options)

    def state_now(self) -> LazyState[Self.T, Self.E]:
        return self.state.copy()

    def is_idle(self) -> Bool:
        return self.state.is_idle()

    def is_loading(self) -> Bool:
        return self.state.is_loading()

    def is_ready(self) -> Bool:
        return self.state.is_ready()

    def is_failed(self) -> Bool:
        return self.state.is_failed()

    def value(self) -> Optional[Self.T]:
        return self.state.as_ready()

    def error(self) -> Optional[LazyError[Self.E]]:
        return self.state.as_failed()

    def active_attempt(self) -> Optional[Attempt]:
        return self.raw.active_attempt()

    def settled_attempt(self) -> Optional[Attempt]:
        return self.raw.settled_attempt.copy()

    def next_wake_at(self) -> Optional[Float64]:
        return self.raw.next_wake_at()

    def retries_used(self) -> UInt32:
        return self.raw.retries_used()

    def is_waiting_retry(self) -> Bool:
        return self.raw.is_waiting_retry()

    # ------------------------------------------------------------------ transitions

    def sync_transition(mut self):
        """After a raw transition: the shared armed attempt follows the phase, and a queued reply is dropped."""
        var a = self.raw.active_attempt()
        if a:
            self.shared[].active = a.value().v
        else:
            self.shared[].active = 0
        self.shared[].pending = Optional[Pending[Self.T, Self.E]]()

    def replace_state(mut self, var next: LazyState[Self.T, Self.E]):
        self.state = next^

    def start_attempt(mut self, now: Float64, retries_used: UInt32) -> LazyStep:
        var attempt = next_attempt(self.next_gen)
        var was_loading = self.state.is_loading()
        var step = self.raw.start_attempt(attempt, now, retries_used, was_loading)
        self.sync_transition()
        self.replace_state(LazyState[Self.T, Self.E].loading())
        return step^

    def load(mut self, now: Float64) -> LazyStep:
        """Starts loading only from Idle. No-op otherwise."""
        if not self.state.is_idle():
            return LazyStep()
        return self.start_attempt(now, 0)

    def retry(mut self, now: Float64) -> LazyStep:
        """Starts a fresh attempt from any state except Ready (resets the retry counter)."""
        if self.state.is_ready():
            return LazyStep()
        return self.start_attempt(now, 0)

    def reload(mut self, now: Float64) -> LazyStep:
        """Starts a fresh attempt from any state, superseding the in-flight one."""
        return self.start_attempt(now, 0)

    def reset(mut self) -> LazyStep:
        """Back to Idle, superseding the in-flight attempt and dropping any queued reply."""
        var was_idle = self.state.is_idle()
        var maybe = self.raw.reset(was_idle)
        if not maybe:
            return LazyStep()
        self.sync_transition()
        self.replace_state(LazyState[Self.T, Self.E]())
        return maybe.value().copy()

    def completer(self, attempt: Attempt) -> LazyCompleter[Self.T, Self.E]:
        """A completer for `attempt`. Armed only if `attempt` is the in-flight one; otherwise permanently disarmed."""
        var armed = self.raw.matches_in_flight(attempt) and self.shared[].active == attempt.v
        return LazyCompleter[Self.T, Self.E](attempt, armed, self.shared)

    def complete(mut self, attempt: Attempt, var outcome: LazyOutcome[Self.T, Self.E], now: Float64) -> LazyStep:
        return self.apply_outcome(attempt, outcome^, now, False)

    def resolve(mut self, attempt: Attempt, var value: Self.T) -> LazyStep:
        return self.apply_outcome(attempt, LazyOutcome[Self.T, Self.E].ok(value^), 0.0, False)

    def fail(mut self, attempt: Attempt, var err: Self.E, now: Float64) -> LazyStep:
        return self.apply_outcome(attempt, LazyOutcome[Self.T, Self.E].error(err^), now, False)

    def poll(mut self, now: Float64) -> LazyStep:
        """Drains a queued off-thread reply, then checks the deadline, then the retry backoff."""
        var probe = self.raw.poll_probe(now)
        var in_flight = probe[0].copy()
        var deadline_due = probe[1]
        var timed_out = False
        var has_pending = self.shared[].pending.__bool__()
        if has_pending:
            if in_flight:
                _ = self.try_claim(in_flight.value())
        elif deadline_due and in_flight:
            timed_out = self.try_claim(in_flight.value())
        if has_pending:
            var p = self.shared[].pending.take()
            if self.raw.matches_in_flight(p.attempt):
                return self.apply_outcome(p.attempt, p.outcome.copy(), now, True)

        var tk = self.raw.timer_action(now, timed_out)
        if tk[0] == TIMER_TIMED_OUT:
            var attempt = tk[1]
            var plan = plan_retry(self.raw.options.copy(), tk[2], now, True)
            if plan.tag == RETRY_SETTLE:
                self.raw.begin_terminal(attempt)
                self.sync_transition()
                self.replace_state(LazyState[Self.T, Self.E].failed(LazyError[Self.E].timeout()))
                return self.finish_terminal(True, False)
            if plan.tag == RETRY_IMMEDIATE:
                return self.start_attempt(now, plan.retries_used)
            var step = self.raw.enter_backoff(plan.retry_at, plan.retries_used)
            self.sync_transition()
            return step^
        if tk[0] == TIMER_RETRY:
            return self.start_attempt(now, tk[2])
        return LazyStep()

    # ------------------------------------------------------------------ settling

    def try_claim(mut self, attempt: Attempt) -> Bool:
        """Atomically disarms `attempt` if it is still the armed one (Rust compare_exchange)."""
        if self.shared[].active == attempt.v:
            self.shared[].active = 0
            return True
        return False

    def fire_waker(self):
        if self.shared[].waker:
            self.shared[].waker.value().fire()

    def finish_terminal(self, had_timer: Bool, already_woken: Bool) -> LazyStep:
        if not already_woken:
            self.fire_waker()
        return settled_step(had_timer)

    def apply_outcome(mut self, attempt: Attempt, var outcome: LazyOutcome[Self.T, Self.E], now: Float64, already_woken: Bool) -> LazyStep:
        var m = self.raw.match_outcome(attempt)
        if not m[0]:
            return LazyStep()
        if not already_woken:
            if not self.try_claim(attempt):
                return LazyStep()
        var had_timer = m[1]
        var retries_used = m[2]
        if outcome.is_ok:
            var v = outcome.value.value().copy()
            return self.settle_terminal(attempt, LazyState[Self.T, Self.E].ready(v^), had_timer, already_woken)
        var err = outcome.err.value().copy()
        var allow_retry = True
        if self.retry_if:
            var pred = self.retry_if.value()
            allow_retry = pred(err)
        return self.settle_failure(attempt, LazyError[Self.E].from_load(err^), now, retries_used, had_timer, already_woken, allow_retry)

    def settle_failure(mut self, attempt: Attempt, var err: LazyError[Self.E], now: Float64, retries_used: UInt32, had_timer: Bool, already_woken: Bool, allow_retry: Bool) -> LazyStep:
        var plan = plan_retry(self.raw.options.copy(), retries_used, now, allow_retry)
        if plan.tag == RETRY_SETTLE:
            return self.settle_terminal(attempt, LazyState[Self.T, Self.E].failed(err^), had_timer, already_woken)
        if plan.tag == RETRY_IMMEDIATE:
            return self.start_attempt(now, plan.retries_used)
        var step = self.raw.enter_backoff(plan.retry_at, plan.retries_used)
        self.sync_transition()
        return step^

    def settle_terminal(mut self, attempt: Attempt, var next: LazyState[Self.T, Self.E], had_timer: Bool, already_woken: Bool) -> LazyStep:
        self.raw.begin_terminal(attempt)
        self.sync_transition()
        self.replace_state(next^)
        return self.finish_terminal(had_timer, already_woken)
