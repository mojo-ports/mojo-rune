# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/task/reply.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Single-threaded one-shot reply slot for work scheduled by a host.

`reply_channel` returns a sender and reply sharing a Pending/Ready/Closed slot. The host calls
`Reply.mark_submitted()` after accepting work; a sender can deliver a value or explicit error, and
a wake fires at most once. A delivered job can wake before `mark_submitted`, matching a fast worker
that finishes before submission returns. An explicit pre-submit disconnect settles the reply but
defers its wake until submission succeeds.

The Rust implementation also starts jobs, catches panics, disconnects on JobGuard/Reply Drop, and
shares the slot across threads. Mojo 1.3 has no thread-safe executor, closure wakers, or reliable
Drop ordering here. Callers explicitly invoke `disconnect`/`close`; `Waker` is the shared counter
from `rune_core.lazy.mod`, not a callback into a scheduler.
"""

from std.memory import ArcPointer
from rune_core.lazy.mod import Waker

enum ReplyState(Copyable, ImplicitlyCopyable, Equatable):
    case Pending
    case Ready
    case Closed


enum ReplyError(Copyable, ImplicitlyCopyable, Equatable):
    case Panicked
    case Disconnected


@fieldwise_init
struct ReplyResult[T: Copyable & Deinitable](Copyable):
    """One successful reply value or one terminal reply error."""

    var is_ok: Bool
    var value: Optional[Self.T]
    var error: Optional[ReplyError]

    @staticmethod
    def success(var value: Self.T) -> ReplyResult[Self.T]:
        return ReplyResult[Self.T](True, Optional[Self.T](value^), Optional[ReplyError]())

    @staticmethod
    def failure(error: ReplyError) -> ReplyResult[Self.T]:
        return ReplyResult[Self.T](False, Optional[Self.T](), Optional[ReplyError](error))

    def as_value(self) -> Optional[Self.T]:
        if not self.is_ok or not self.value:
            return None
        return Optional[Self.T](self.value.value().copy())

    def as_error(self) -> Optional[ReplyError]:
        if self.is_ok:
            return None
        return self.error


struct ReplySlot[T: Copyable & Deinitable](Movable):
    """Shared one-shot state. There is no lock: this port is driven on one thread."""

    var state: ReplyState
    var result: Optional[ReplyResult[Self.T]]
    var submitted: Bool
    var wake: Optional[Waker]

    def __init__(out self, wake: Optional[Waker]):
        self.state = ReplyState.Pending
        self.result = Optional[ReplyResult[Self.T]]()
        self.submitted = False
        self.wake = wake

    def fire_once(mut self):
        if self.wake:
            self.wake.value().fire()
            self.wake = Optional[Waker]()


struct ReplySender[T: Copyable & Deinitable](Movable):
    """The one-shot producer half returned by `reply_channel`."""

    var shared: ArcPointer[ReplySlot[Self.T]]

    def __init__(out self, shared: ArcPointer[ReplySlot[Self.T]]):
        self.shared = shared.copy()

    def send(mut self, var value: Self.T) -> Bool:
        """Delivers once and wakes once; returns false after close or an earlier delivery."""
        if self.shared[].state != ReplyState.Pending:
            return False
        self.shared[].result = Optional[ReplyResult[Self.T]](
            ReplyResult[Self.T].success(value^)
        )
        self.shared[].state = ReplyState.Ready
        # The work actually ran, so this wake is valid even if submission is still returning.
        self.shared[].fire_once()
        return True

    def fail(mut self, error: ReplyError) -> Bool:
        """Delivers an explicit terminal error once and wakes once."""
        if self.shared[].state != ReplyState.Pending:
            return False
        self.shared[].result = Optional[ReplyResult[Self.T]](
            ReplyResult[Self.T].failure(error)
        )
        self.shared[].state = ReplyState.Ready
        self.shared[].fire_once()
        return True

    def disconnect(mut self) -> Bool:
        """Settles as Disconnected; a pre-submit disconnect waits for `mark_submitted` to wake."""
        if self.shared[].state != ReplyState.Pending:
            return False
        self.shared[].result = Optional[ReplyResult[Self.T]](
            ReplyResult[Self.T].failure(ReplyError.Disconnected)
        )
        self.shared[].state = ReplyState.Ready
        if self.shared[].submitted:
            self.shared[].fire_once()
        return True


struct Reply[T: Copyable & Deinitable](Movable):
    """One-shot receiver for a task result. `take` moves Ready to Closed."""

    var shared: ArcPointer[ReplySlot[Self.T]]

    def __init__(out self, shared: ArcPointer[ReplySlot[Self.T]]):
        self.shared = shared.copy()

    def is_pending(self) -> Bool:
        return self.shared[].state == ReplyState.Pending

    def is_ready(self) -> Bool:
        return self.shared[].state == ReplyState.Ready

    def is_closed(self) -> Bool:
        return self.shared[].state == ReplyState.Closed

    def state(self) -> ReplyState:
        return self.shared[].state

    def mark_submitted(mut self):
        """Marks work accepted and releases any deferred pre-submit disconnect wake."""
        self.shared[].submitted = True
        if self.shared[].state == ReplyState.Ready:
            self.shared[].fire_once()

    def take(mut self) -> Optional[ReplyResult[Self.T]]:
        """Takes a Ready result once; Pending and already Closed both return None."""
        if self.shared[].state != ReplyState.Ready:
            return None
        var result = self.shared[].result.value().copy()
        self.shared[].result = Optional[ReplyResult[Self.T]]()
        self.shared[].state = ReplyState.Closed
        self.shared[].wake = Optional[Waker]()
        return Optional[ReplyResult[Self.T]](result^)

    def close(mut self):
        """Closes the receiver, discarding any result and suppressing later delivery and wakes."""
        self.shared[].result = Optional[ReplyResult[Self.T]]()
        self.shared[].wake = Optional[Waker]()
        self.shared[].state = ReplyState.Closed


def reply_channel[T: Copyable & Deinitable](wake: Optional[Waker]) -> Tuple[ReplySender[T], Reply[T]]:
    """Creates a pending one-shot pair with an optional shared wake counter."""
    var shared = ArcPointer[ReplySlot[T]](ReplySlot[T](wake))
    var sender = ReplySender[T](shared.copy())
    var reply = Reply[T](shared.copy())
    return (sender^, reply^)
