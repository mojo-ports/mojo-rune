# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/task.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Synchronous task-idle schedule state for the later task-pool port.

This module keeps the upstream idle intervals and `Tidy` transition logic as caller-owned values.
The worker pool, callbacks and future executor remain outside this explicit-state port; queue and one-shot
reply state are in `queue.mojo` and `reply.mojo`. Mojo 1.3 has no thread-safe Future/Waker protocol or
runtime closures with which to reproduce `block_on`.
Timestamps and intervals are unsigned nanoseconds from the caller's monotonic clock.
"""

from std.collections import Optional


comptime IDLE_NS: UInt64 = 10_000_000_000
comptime IDLE_MIN_GAP_NS: UInt64 = 180_000_000_000
comptime _MAX_U64: UInt64 = 0xFFFFFFFFFFFFFFFF


def _saturating_add(a: UInt64, b: UInt64) -> UInt64:
    if b > _MAX_U64 - a:
        return _MAX_U64
    return a + b


struct Tidy(Copyable, ImplicitlyCopyable):
    """Explicit form of upstream's per-thread `Idle`/`Pending` tidy schedule."""

    var has_last: Bool
    var last_ns: UInt64
    var pending: Bool
    var due_ns: UInt64

    def __init__(out self):
        self.has_last = False
        self.last_ns = 0
        self.pending = False
        self.due_ns = 0

    def on_work_with(mut self, now_ns: UInt64, idle_ns: UInt64, min_gap_ns: UInt64):
        """Starts/resets the pending quiet-period timer, respecting the last tidy gap."""
        var due = _saturating_add(now_ns, idle_ns)
        if self.has_last:
            var min_due = _saturating_add(self.last_ns, min_gap_ns)
            if min_due > due:
                due = min_due
        self.pending = True
        self.due_ns = due

    def on_work(mut self, now_ns: UInt64):
        self.on_work_with(now_ns, IDLE_NS, IDLE_MIN_GAP_NS)

    def due(self, has_hook: Bool) -> Optional[UInt64]:
        """The scheduled tidy instant, only when a hook exists and work is pending."""
        if not has_hook or not self.pending:
            return None
        return Optional[UInt64](self.due_ns)

    def wait(self, now_ns: UInt64, has_hook: Bool) -> Optional[UInt64]:
        """Remaining nanoseconds until a pending tidy, with zero for an elapsed deadline."""
        var scheduled = self.due(has_hook)
        if not scheduled:
            return None
        if scheduled.value() <= now_ns:
            return Optional[UInt64](0)
        return Optional[UInt64](scheduled.value() - now_ns)

    def take_due(mut self, now_ns: UInt64, has_hook: Bool) -> Bool:
        """Consumes a deadline that elapsed and records when the hook ran."""
        if not has_hook or not self.pending or now_ns < self.due_ns:
            return False
        self.has_last = True
        self.last_ns = now_ns
        self.pending = False
        self.due_ns = 0
        return True

    def take_on_exit(mut self, has_hook: Bool) -> Bool:
        """Consumes pending work during worker exit and clears the prior tidy timestamp."""
        if not has_hook or not self.pending:
            return False
        self.has_last = False
        self.last_ns = 0
        self.pending = False
        self.due_ns = 0
        return True
