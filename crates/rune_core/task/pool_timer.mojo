# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/task/pool_timer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Policy section of the pool's single lazy timer: delayed-job heap, timer thread state, and the
pure dispatch/wait/stop decision.

The `rune-timer` thread loop, its spawn guards and unwind recovery are deferred to 57.17b.
Generations and sequence numbers are u64 counters, as upstream. Due instants are unsigned
nanoseconds from the caller's monotonic clock.
"""

from rune_core.task.pool import LINGER_NS


comptime _MAX_U64: UInt64 = 0xFFFFFFFFFFFFFFFF
comptime TIMER_STOPPED: Int = 0
comptime TIMER_SPAWNING: Int = 1
comptime TIMER_SPAWN_EXITED: Int = 2
comptime TIMER_RUNNING: Int = 3
comptime TIMER_DISPATCH: Int = 0
comptime TIMER_WAIT: Int = 1
comptime TIMER_STOP: Int = 2


struct DelayedJob(Copyable, ImplicitlyCopyable):
    """A delayed entry; ordered by (due, seq) so the earliest due pops first (upstream's reversed
    BinaryHeap ordering)."""

    var due: UInt64
    var seq: UInt64
    var payload: Int32

    def __init__(out self, due: UInt64, seq: UInt64, payload: Int32):
        self.due = due
        self.seq = seq
        self.payload = payload


struct TimerThread(Copyable, ImplicitlyCopyable):
    """Lifecycle of the single timer thread. `id` is the reservation generation for the
    Spawning, SpawnExited and Running kinds, and is ignored for Stopped."""

    var kind: Int
    var id: UInt64

    def __init__(out self, kind: Int, id: UInt64):
        self.kind = kind
        self.id = id

    def __eq__(self, other: Self) -> Bool:
        if self.kind != other.kind:
            return False
        return self.kind == TIMER_STOPPED or self.id == other.id


struct TimerAction(Copyable, ImplicitlyCopyable):
    """Pure decision for the timer loop (upstream `TimerAction`)."""

    var kind: Int
    var wait_ns: UInt64

    def __init__(out self, kind: Int, wait_ns: UInt64):
        self.kind = kind
        self.wait_ns = wait_ns


struct TimerState(Movable):
    var pending: List[DelayedJob]
    var next_seq: UInt64
    var next_gen: UInt64
    var thread: TimerThread

    def __init__(out self):
        self.pending = List[DelayedJob]()
        self.next_seq = 0
        self.next_gen = 0
        self.thread = TimerThread(TIMER_STOPPED, 0)


def next_timer_action(
    next_due: Optional[UInt64],
    now: UInt64,
    linger_due: Optional[UInt64],
) -> TimerAction:
    if next_due:
        var due = next_due.value()
        if now >= due:
            return TimerAction(TIMER_DISPATCH, 0)
        return TimerAction(TIMER_WAIT, due - now)
    if linger_due:
        var due = linger_due.value()
        if now >= due:
            return TimerAction(TIMER_STOP, 0)
        return TimerAction(TIMER_WAIT, due - now)
    return TimerAction(TIMER_WAIT, LINGER_NS)


def alloc_gen(mut t: TimerState) -> UInt64:
    var id = t.next_gen
    if t.next_gen == _MAX_U64:
        t.next_gen = 0
    else:
        t.next_gen += 1
    return id


def push_delayed(mut t: TimerState, due: UInt64, payload: Int32):
    var seq = t.next_seq
    if t.next_seq == _MAX_U64:
        t.next_seq = 0
    else:
        t.next_seq += 1
    t.pending.append(DelayedJob(due, seq, payload))


def pop_earliest(mut t: TimerState) -> Optional[DelayedJob]:
    """Removes the entry with the smallest (due, seq), as `BinaryHeap::pop` does."""
    if len(t.pending) == 0:
        return None
    var best = 0
    for i in range(1, len(t.pending)):
        var cand = t.pending[i]
        var cur = t.pending[best]
        if cand.due < cur.due or (cand.due == cur.due and cand.seq < cur.seq):
            best = i
    var job = t.pending.pop(best)
    return Optional[DelayedJob](job)
