# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/latest.rs and latest/core.rs
# (single-threaded redesign; threads: step 158). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Latest-wins background request, run synchronously by the host.

Design (chosen for step 56; reasons in the report):
- No worker threads, limiter or timers. The slot holds the newest request as one state: SETTLED (answer or
  nothing), WAITING (debounce deadline `due`, input) or RUNNING (its attempt). The host drives the queue:
  `advance(s, now, work)` starts a due WAITING request, calls `work(input)` on the caller's thread and lands
  the answer. Work never runs inside `request`, so a request never blocks its caller. A host that wants the
  split (or to interleave work with other events) calls `start(now)` and `land(...)` itself.
- Attempts are a counter. An answer lands only while its attempt is still the newest RUNNING one; a stale
  answer is dropped, counts as a landing, and wakes nothing.
- Debounce is a deadline: a request sets `due = now + debounce`; a newer request moves it. `now` is passed in
  (seconds, Float64), so tests and goldens are deterministic.
- Wake: the Rust `Waker` is a wake handle in `LiveStore`; a landing with an answer calls `wake_fire`.
- Spawn refusal maps to `refuse`: while it is set, a submitted request settles to SETTLED(None) at once and its
  key is forgotten (the Rust submit-failure path), so `is_pending` and `is_busy` are false and nothing wakes.
- Work is one function per call (`def(UInt64) thin -> Optional[Self.T]`), not a closure per request. A panicking work
  function cannot be caught in Mojo 1.3; the host signals "nothing" with `None`, which gives the same result as
  the Rust panic path (settled, no wake).
- The key of `request_if_changed` is a `UInt64` compared by `==` (Rust: any `PartialEq` value).
- Dropping a `Latest` is `close()`: cancel and clear the waker. Mojo has no drop-order or drop-thread semantics
  to observe, so the Rust drop-ordering rules are not ported.
Build with `--fp-mode contract=off` for bit-exact comparisons.
"""
from rune_core.live_store import LiveStore

comptime REQ_SETTLED: UInt8 = 0
comptime REQ_WAITING: UInt8 = 1
comptime REQ_RUNNING: UInt8 = 2


@fieldwise_init
struct Job(Copyable, ImplicitlyCopyable):
    """A started request: its attempt (to land against) and the input to run the work on."""
    var attempt: UInt64
    var input: UInt64


struct Latest[T: Copyable & Deinitable](Movable):
    var kind: UInt8
    var seq: UInt64  # attempt counter; `attempt` is the newest request's value
    var attempt: UInt64
    var due: Float64
    var input: UInt64
    var answer: Optional[Self.T]
    var key: Optional[UInt64]
    var debounce: Float64
    var waker: Int  # wake handle in the LiveStore; -1 for none
    var landings: Int
    var refuse: Bool

    def __init__(out self, waker: Int):
        self.kind = REQ_SETTLED
        self.seq = 0
        self.attempt = 0
        self.due = 0.0
        self.input = 0
        self.answer = Optional[Self.T]()
        self.key = Optional[UInt64]()
        self.debounce = 0.0
        self.waker = waker
        self.landings = 0
        self.refuse = False

    def set_debounce(mut self, wait: Float64):
        """Starts each request only after `wait` passes with no newer one. Zero (default) runs at the next advance."""
        self.debounce = wait

    def set_waker(mut self, w: Int):
        """Replaces the waker; pending work, an untaken answer, the debounce and the key all stay."""
        self.waker = w

    # ------------------------------------------------------------------ requests

    def enqueue(mut self, now: Float64, input: UInt64, key: Optional[UInt64]):
        """A request supersedes every earlier one: its answer (landed or not) is dropped and the key is replaced."""
        self.key = key
        self.seq += 1
        self.attempt = self.seq
        self.answer = Optional[Self.T]()
        if self.refuse:
            # Spawn refused: settle to nothing and forget the key, as the Rust submit-failure path does.
            self.kind = REQ_SETTLED
            self.key = Optional[UInt64]()
            return
        self.kind = REQ_WAITING
        self.input = input
        self.due = now + self.debounce

    def request(mut self, now: Float64, input: UInt64):
        """`Latest::request` and `request_opt` (the work decides `None` at advance): forgets the key."""
        self.enqueue(now, input, Optional[UInt64]())

    def request_opt(mut self, now: Float64, input: UInt64):
        """Same as `request`: the work returns `None` to land nothing (no wake, still supersedes)."""
        self.request(now, input)

    def request_if_changed(mut self, now: Float64, key: UInt64):
        """Does nothing when `key` equals the key of the last request made this way; otherwise requests it and remembers it."""
        if self.key and self.key.value() == key:
            return
        self.enqueue(now, key, Optional[UInt64](key))

    def pending_due(self) -> Optional[Float64]:
        if self.kind == REQ_WAITING:
            return Optional[Float64](self.due)
        return Optional[Float64]()

    def cancel(mut self):
        """Drops the newest request, running or not; a running job's answer is dropped when it lands."""
        self.kind = REQ_SETTLED
        self.answer = Optional[Self.T]()
        self.key = Optional[UInt64]()

    def close(mut self):
        """`Drop for Latest`: cancel, and clear the waker so nothing wakes afterwards."""
        self.cancel()
        self.waker = -1

    # ------------------------------------------------------------------ driving

    def start(mut self, now: Float64) -> Optional[Job]:
        """The waiting request, once its debounce is due: it becomes RUNNING and is returned for the host to run."""
        if self.kind != REQ_WAITING or self.due > now:
            return Optional[Job]()
        self.kind = REQ_RUNNING
        return Optional[Job](Job(self.attempt, self.input))

    def land(mut self, mut s: LiveStore, attempt: UInt64, var answer: Optional[Self.T]):
        """A request's outcome. Lands (and wakes once when there is an answer) only while it is still the running
        newest request; otherwise the answer is dropped. Every landing counts, as in `record_landing`."""
        self.landings += 1
        if self.kind == REQ_RUNNING and attempt == self.attempt:
            if answer and self.waker >= 0:
                s.wake_fire(UInt32(self.waker))
            self.kind = REQ_SETTLED
            self.answer = answer^

    def advance(mut self, mut s: LiveStore, now: Float64, work: def(UInt64) thin -> Optional[Self.T]) -> Bool:
        """Starts the due request, runs `work` on it and lands the result. True when a job ran."""
        var job = self.start(now)
        if not job:
            return False
        var j = job.value()
        self.land(s, j.attempt, work(j.input))
        return True

    # ------------------------------------------------------------------ reads

    def take(mut self) -> Optional[Self.T]:
        """The newest answer, once: `Some` after it lands, then `None` until another does."""
        if self.kind != REQ_SETTLED or not self.answer:
            return Optional[Self.T]()
        return self.answer.take()

    def is_pending(self) -> Bool:
        """The newest request is waiting out its debounce or running."""
        return self.kind != REQ_SETTLED

    def has_ready(self) -> Bool:
        """An answer to the newest request landed and is not yet taken."""
        return self.kind == REQ_SETTLED and Bool(self.answer)

    def is_busy(self) -> Bool:
        """Pending, or a landed answer waiting to be taken."""
        return self.kind != REQ_SETTLED or Bool(self.answer)
