# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/task/queue.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Caller-owned FIFO for the portable part of Rune's serial task queue.

The Rust queue schedules a native worker (or a web drain) and uses sender clones whose last drop
lets queued work finish. Mojo 1.3 has no executor/thread handoff or observable last-sender Drop
semantics, so this module exposes the queue state directly: send in order, take in order, close to
reject later sends, and drain already queued messages. The caller decides when to run each item.
"""


@fieldwise_init
struct QueueSendResult[T: Copyable & Deinitable](Copyable):
    """A successful enqueue, or the payload returned unchanged when the queue is closed."""

    var accepted: Bool
    var returned: Optional[Self.T]

    @staticmethod
    def queued() -> QueueSendResult[Self.T]:
        return QueueSendResult[Self.T](True, Optional[Self.T]())

    @staticmethod
    def rejected(var value: Self.T) -> QueueSendResult[Self.T]:
        return QueueSendResult[Self.T](False, Optional[Self.T](value^))


struct Queue[T: Copyable & Deinitable](Movable):
    """Single-threaded FIFO with explicit close and drain operations."""

    var items: List[Self.T]
    var head: Int
    var closed: Bool

    def __init__(out self):
        self.items = List[Self.T]()
        self.head = 0
        self.closed = False

    def send(mut self, var value: Self.T) -> QueueSendResult[Self.T]:
        """Appends `value`; when closed, returns it in `returned` without changing the queue."""
        if self.closed:
            return QueueSendResult[Self.T].rejected(value^)
        self.items.append(value^)
        return QueueSendResult[Self.T].queued()

    def take(mut self) -> Optional[Self.T]:
        """Removes the oldest queued item, or returns None when the FIFO is empty."""
        if self.head >= len(self.items):
            return None
        var value = self.items[self.head].copy()
        self.head += 1
        if self.head == len(self.items):
            self.items = List[Self.T]()
            self.head = 0
        elif self.head >= 32 and self.head * 2 >= len(self.items):
            var remaining = List[Self.T]()
            for i in range(self.head, len(self.items)):
                remaining.append(self.items[i].copy())
            self.items = remaining^
            self.head = 0
        return Optional[Self.T](value^)

    def close(mut self):
        """Rejects future sends while leaving queued messages available to `take`."""
        self.closed = True

    def is_closed(self) -> Bool:
        return self.closed

    def pending(self) -> Int:
        """The number of messages not yet taken."""
        return len(self.items) - self.head

    def is_drained(self) -> Bool:
        """True after close once all messages already accepted have been taken."""
        return self.closed and self.pending() == 0
