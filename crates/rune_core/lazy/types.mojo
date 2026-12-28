# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/lazy/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Data types for rune_core.lazy: Attempt, LazyOptions, LazyState, LazyError, LazyEffect, LazyStep.

Deviations (see the header of lazy/mod.mojo for the slot itself):
- Duration is a UInt64 count of nanoseconds. Duration::MAX is the UInt64 maximum (0xFFFF...). Deadlines and
  backoff are nanoseconds; `as_secs_f64` matches Rust (`secs + nanos / 1e9`).
- Enum tags are comptime UInt8 constants (Mojo 1.3 enums cannot carry the generic payloads used here).
- LazyState::map and map_err take closures and are not ported; callers build the mapped state directly.
- LazyError Display: the timeout text is `timeout_message()`; a loader error is read with `as_load()`
  (Mojo has no Display bound on a generic E).
- Error::source has no Mojo analogue and is not ported.
"""

from rune_core.machine import Effects

comptime NANOS_PER_SEC: UInt64 = 1_000_000_000
comptime DURATION_MAX: UInt64 = 0xFFFF_FFFF_FFFF_FFFF
"""Stand-in for Rust's `Duration::MAX` (the largest nanosecond count)."""
comptime DEFAULT_DEADLINE: UInt64 = 30 * NANOS_PER_SEC
comptime DEFAULT_INITIAL_BACKOFF: UInt64 = 250_000_000
comptime DEFAULT_MAX_BACKOFF: UInt64 = 8 * NANOS_PER_SEC

comptime LAZY_TIMEOUT_TEXT = "lazy load timed out"


def timeout_message() -> String:
    """Display text of `LazyError::TimedOut`."""
    return String(LAZY_TIMEOUT_TEXT)


def is_finite(x: Float64) -> Bool:
    """False for NaN and +-inf (`x - x` is NaN or inf, never 0)."""
    return x - x == 0.0


def as_secs_f64(ns: UInt64) -> Float64:
    """`Duration::as_secs_f64`: whole seconds plus nanoseconds / 1e9."""
    return Float64(ns // NANOS_PER_SEC) + Float64(ns % NANOS_PER_SEC) / 1e9


@fieldwise_init
struct Attempt(Copyable, ImplicitlyCopyable, Equatable):
    """Monotonic 64-bit fencing token identifying one LazySlot load attempt. `Attempt(0)` is the reserved
    disarmed sentinel: never issued, always rejected."""

    var v: UInt64

    def __eq__(self, o: Attempt) -> Bool:
        return self.v == o.v

    def __ne__(self, o: Attempt) -> Bool:
        return self.v != o.v


struct LazyOptions(Copyable):
    """Per-attempt deadline (None disables it), bounded automatic retries and exponential backoff (ns)."""

    var deadline: Optional[UInt64]
    var max_retries: UInt32
    var initial_backoff: UInt64
    var max_backoff: UInt64

    def __init__(out self):
        """Default options: 30 s deadline, no automatic retries, 250 ms .. 8 s backoff."""
        self.deadline = Optional[UInt64](DEFAULT_DEADLINE)
        self.max_retries = 0
        self.initial_backoff = DEFAULT_INITIAL_BACKOFF
        self.max_backoff = DEFAULT_MAX_BACKOFF

    def with_deadline(var self, deadline: Optional[UInt64]) -> Self:
        self.deadline = deadline
        return self^

    def with_max_retries(var self, max_retries: UInt32) -> Self:
        self.max_retries = max_retries
        return self^

    def with_backoff(var self, initial: UInt64, max: UInt64) -> Self:
        self.initial_backoff = initial
        self.max_backoff = max
        return self^

    def backoff_for(self, retry_index: UInt32) -> UInt64:
        """Capped exponential delay for a 1-based retry index (1 -> initial, 2 -> 2 * initial, ...)."""
        if self.initial_backoff == 0 or self.max_backoff == 0 or retry_index == 0:
            return 0
        var delay = self.initial_backoff
        if delay >= self.max_backoff:
            return self.max_backoff
        for _ in range(1, Int(retry_index)):
            # saturating_mul(2)
            var next: UInt64 = DURATION_MAX
            if delay <= DURATION_MAX // 2:
                next = delay * 2
            if next >= self.max_backoff:
                return self.max_backoff
            delay = next
        return delay


struct LazyError[E: Copyable & Deinitable](Copyable):
    """Failure reason: a loader error (`load`) or a deadline timeout."""

    var timed_out: Bool
    var load: Optional[Self.E]

    def __init__(out self, timed_out: Bool, var load: Optional[Self.E]):
        self.timed_out = timed_out
        self.load = load^

    @staticmethod
    def timeout() -> LazyError[Self.E]:
        return LazyError[Self.E](True, Optional[Self.E]())

    @staticmethod
    def from_load(var err: Self.E) -> LazyError[Self.E]:
        return LazyError[Self.E](False, Optional[Self.E](err^))

    def is_timeout(self) -> Bool:
        return self.timed_out

    def as_load(self) -> Optional[Self.E]:
        return self.load.copy()

    def into_load(self) -> Optional[Self.E]:
        return self.load.copy()


comptime STATE_IDLE: UInt8 = 0
comptime STATE_LOADING: UInt8 = 1
comptime STATE_READY: UInt8 = 2
comptime STATE_FAILED: UInt8 = 3


struct LazyState[T: Copyable & Deinitable, E: Copyable & Deinitable](Copyable):
    """Visible loading state. `tag` is one of STATE_*; `value` is set only when Ready, `error` only when Failed."""

    var tag: UInt8
    var value: Optional[Self.T]
    var error: Optional[LazyError[Self.E]]

    def __init__(out self):
        self.tag = STATE_IDLE
        self.value = Optional[Self.T]()
        self.error = Optional[LazyError[Self.E]]()

    @staticmethod
    def loading() -> LazyState[Self.T, Self.E]:
        var s = LazyState[Self.T, Self.E]()
        s.tag = STATE_LOADING
        return s^

    @staticmethod
    def ready(var v: Self.T) -> LazyState[Self.T, Self.E]:
        var s = LazyState[Self.T, Self.E]()
        s.tag = STATE_READY
        s.value = Optional[Self.T](v^)
        return s^

    @staticmethod
    def failed(var e: LazyError[Self.E]) -> LazyState[Self.T, Self.E]:
        var s = LazyState[Self.T, Self.E]()
        s.tag = STATE_FAILED
        s.error = Optional[LazyError[Self.E]](e^)
        return s^

    def is_idle(self) -> Bool:
        return self.tag == STATE_IDLE

    def is_loading(self) -> Bool:
        return self.tag == STATE_LOADING

    def is_ready(self) -> Bool:
        return self.tag == STATE_READY

    def is_failed(self) -> Bool:
        return self.tag == STATE_FAILED

    def as_ready(self) -> Optional[Self.T]:
        return self.value.copy()

    def as_failed(self) -> Optional[LazyError[Self.E]]:
        return self.error.copy()


comptime EFFECT_START_LOAD: UInt8 = 0
comptime EFFECT_WAKE_AT: UInt8 = 1
comptime EFFECT_CANCEL_WAKE: UInt8 = 2


@fieldwise_init
struct LazyEffect(Copyable, ImplicitlyCopyable):
    """Side effect for the host: `kind` is one of EFFECT_*; `attempt` is set for START_LOAD, `due` for WAKE_AT."""

    var kind: UInt8
    var attempt: Attempt
    var due: Float64

    @staticmethod
    def start_load(attempt: Attempt) -> LazyEffect:
        return LazyEffect(EFFECT_START_LOAD, attempt, 0.0)

    @staticmethod
    def wake_at(due: Float64) -> LazyEffect:
        return LazyEffect(EFFECT_WAKE_AT, Attempt(0), due)

    @staticmethod
    def cancel_wake() -> LazyEffect:
        return LazyEffect(EFFECT_CANCEL_WAKE, Attempt(0), 0.0)


struct LazyStep(Copyable):
    """Result of a transition: `changed` is true only for a visible state change; `effects` in emission order."""

    var changed: Bool
    var effects: Effects[LazyEffect]

    def __init__(out self):
        self.changed = False
        self.effects = Effects[LazyEffect]()

    def __init__(out self, changed: Bool, var effects: Effects[LazyEffect]):
        self.changed = changed
        self.effects = effects^

    def started_attempt(self) -> Optional[Attempt]:
        """The fenced attempt started by this step (the last StartLoad), if any."""
        var found = Optional[Attempt]()
        for i in range(len(self.effects.items)):
            var e = self.effects.items[i]
            if e.kind == EFFECT_START_LOAD:
                found = Optional[Attempt](e.attempt)
        return found

    def wake_at(self) -> Optional[Float64]:
        """The logical-clock wake deadline requested by this step (the last WakeAt), if any."""
        var found = Optional[Float64]()
        for i in range(len(self.effects.items)):
            var e = self.effects.items[i]
            if e.kind == EFFECT_WAKE_AT:
                found = Optional[Float64](e.due)
        return found

    def cancels_wake(self) -> Bool:
        for i in range(len(self.effects.items)):
            if self.effects.items[i].kind == EFFECT_CANCEL_WAKE:
                return True
        return False
