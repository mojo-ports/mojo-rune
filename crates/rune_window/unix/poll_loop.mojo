# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/unix/poll_loop.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Poll multiplexer over the display fd, a wake pipe and an optional extra fd, plus the timer heap.

Deviations from Rust:
- `Duration` is a signed Int of nanoseconds (the rune_time convention). Negative values are
  treated as zero.
- `poll_fds` takes `Optional[Int32]` and `Optional[Int]` (nanoseconds) instead of `Option<_>`.
  It calls rune_unix.poll and retries on EINTR, recomputing the remaining time from the deadline.
- `WakePipe` uses rune_unix.fd (`pipe_cloexec_nonblock`, `read`, `write`). The fds are
  `OwnedFd` values closed by an explicit `close()` (Mojo 1.3 has no drop-time close here).
- `TimerQueue` is a hand-written binary min-heap over `List[ScheduledTimer]`, with a
  `Set[UInt64]` for lazily cancelled ids. Rust's BinaryHeap is not used.
- Map and heap capacity reuse (`capacity()` assertions in the Rust tests) is not modelled.
- The `#[cfg(test)]` helper `pop_due` is not ported; tests use `pop_due_into`.
"""

from std.collections import Optional, Set
from rune_time.clock import Instant
from rune_unix.err import is_eintr
from rune_unix.fd import OwnedFd, pipe_cloexec_nonblock, read, write
from rune_unix.poll import PollFd, POLLIN, POLLERR, POLLHUP, POLLNVAL, poll


@fieldwise_init
struct PollReady(Copyable, ImplicitlyCopyable, Equatable, Writable):
    """Readiness flags returned by `poll_fds`."""

    var display_readable: Bool
    var display_error: Bool
    var wake_readable: Bool
    var extra_readable: Bool

    def __eq__(self, other: Self) -> Bool:
        return (
            self.display_readable == other.display_readable
            and self.display_error == other.display_error
            and self.wake_readable == other.wake_readable
            and self.extra_readable == other.extra_readable
        )

    def write_to[W: Writer](self, mut writer: W):
        writer.write(
            "PollReady(display_readable=", self.display_readable,
            ", display_error=", self.display_error,
            ", wake_readable=", self.wake_readable,
            ", extra_readable=", self.extra_readable, ")",
        )


def duration_to_poll_ms(rem_nanos: Int) -> Int32:
    """Converts a remaining wait into a non-negative poll(2) millisecond timeout, rounding
    fractional milliseconds up so poll does not wake before the deadline. Saturates at Int32.max.
    """
    if rem_nanos <= 0:
        return 0
    var ms = (rem_nanos + 999_999) // 1_000_000
    var max_ms = Int(Int32.max)
    if ms > max_ms:
        return Int32.max
    return Int32(ms)


def poll_fds(
    display_fd: Int32,
    wake_fd: Int32,
    extra_fd: Optional[Int32],
    timeout_nanos: Optional[Int],
) raises -> PollReady:
    """Waits on [display_fd, wake_fd] (and `extra_fd` when given) until readable or the timeout
    elapses. `timeout_nanos = None` waits forever."""
    var fds = List[PollFd]()
    fds.append(PollFd(display_fd, POLLIN))
    fds.append(PollFd(wake_fd, POLLIN))
    var has_extra = False
    if extra_fd:
        fds.append(PollFd(extra_fd.value(), POLLIN))
        has_extra = True

    var deadline = Optional[Instant]()
    if timeout_nanos:
        deadline = Instant.now().checked_add(timeout_nanos.value())

    while True:
        var timeout_ms: Int32 = -1
        if timeout_nanos:
            if deadline:
                var rem = deadline.value().checked_duration_since(Instant.now())
                if rem:
                    timeout_ms = duration_to_poll_ms(rem.value())
                else:
                    timeout_ms = 0
            else:
                timeout_ms = duration_to_poll_ms(timeout_nanos.value())
        try:
            _ = poll(fds, timeout_ms)
            break
        except e:
            if not is_eintr():
                raise e^

    var d_rev = fds[0]
    var w_rev = fds[1]
    var extra_readable = False
    if has_extra:
        extra_readable = fds[2].intersects(POLLIN | POLLERR | POLLHUP | POLLNVAL)
    return PollReady(
        d_rev.has(POLLIN),
        d_rev.intersects(POLLERR | POLLHUP | POLLNVAL),
        w_rev.has(POLLIN),
        extra_readable,
    )


struct WakePipe(Movable):
    """Non-blocking, close-on-exec self-pipe that wakes a poll call."""

    var read_end: OwnedFd
    var write_end: OwnedFd

    def __init__(out self) raises:
        var ends = pipe_cloexec_nonblock()
        self.read_end = ends[0]
        self.write_end = ends[1]

    def read_fd(self) -> Int32:
        return self.read_end.raw()

    def wake(self):
        """Writes one byte. EAGAIN and other errors are ignored; EINTR retries."""
        var buf = List[UInt8]()
        buf.append(1)
        while True:
            try:
                _ = write(self.write_end.raw(), buf)
                return
            except e:
                if not is_eintr():
                    return

    def drain(self):
        """Reads all queued wake bytes without blocking."""
        var buf = List[UInt8](length=64, fill=0)
        while True:
            try:
                var n = read(self.read_end.raw(), buf)
                if n > 0:
                    continue
                return
            except e:
                if is_eintr():
                    continue
                return

    def close(self):
        self.read_end.close()
        self.write_end.close()


@fieldwise_init
struct TimerId(Copyable, ImplicitlyCopyable, Equatable, Writable):
    var value: UInt64

    def __eq__(self, other: Self) -> Bool:
        return self.value == other.value

    def write_to[W: Writer](self, mut writer: W):
        writer.write("TimerId(", self.value, ")")


@fieldwise_init
struct ScheduledTimer(Copyable, ImplicitlyCopyable):
    """Heap entry ordered by (deadline, id)."""

    var deadline: Instant
    var id: TimerId

    def less(self, other: Self) -> Bool:
        if self.deadline.nanos != other.deadline.nanos:
            return self.deadline.nanos < other.deadline.nanos
        return self.id.value < other.id.value


struct TimerQueue(Movable):
    """Min-heap timer queue with lazy cancellation (used for Wayland key repeat)."""

    var next_id: UInt64
    var heap: List[ScheduledTimer]
    var cancelled: Set[UInt64]

    def __init__(out self):
        self.next_id = 0
        self.heap = List[ScheduledTimer]()
        self.cancelled = Set[UInt64]()

    def insert(mut self, deadline: Instant) -> TimerId:
        """Schedules a one-shot timer firing at `deadline` and returns its id."""
        self.next_id = self.next_id + 1
        var id = TimerId(self.next_id)
        self.heap.append(ScheduledTimer(deadline, id))
        self._sift_up(len(self.heap) - 1)
        return id

    def is_empty(self) -> Bool:
        return len(self.heap) == 0

    def cancel(mut self, id: TimerId):
        _ = self.cancelled.add(id.value)

    def next_deadline(mut self) -> Optional[Instant]:
        """Discards cancelled entries at the top and returns the next active deadline."""
        while len(self.heap) > 0:
            var top = self.heap[0]
            if self.cancelled.__contains__(top.id.value):
                _ = self.cancelled.discard(top.id.value)
                self._pop_top()
            else:
                return Optional[Instant](top.deadline)
        self.cancelled.clear()
        return Optional[Instant]()

    def pop_due_into(mut self, now: Instant, mut out: List[TimerId]):
        """Clears `out` and appends all active timer ids whose deadline is <= now, earliest first."""
        out.clear()
        while len(self.heap) > 0:
            var top = self.heap[0]
            if self.cancelled.__contains__(top.id.value):
                _ = self.cancelled.discard(top.id.value)
                self._pop_top()
                continue
            if top.deadline.nanos <= now.nanos:
                self._pop_top()
                out.append(top.id)
            else:
                break
        if len(self.heap) == 0:
            self.cancelled.clear()

    def _pop_top(mut self):
        var last = self.heap.pop()
        if len(self.heap) > 0:
            self.heap[0] = last
            self._sift_down(0)

    def _sift_up(mut self, start: Int):
        var i = start
        while i > 0:
            var parent = (i - 1) // 2
            if self.heap[i].less(self.heap[parent]):
                var tmp = self.heap[i]
                self.heap[i] = self.heap[parent]
                self.heap[parent] = tmp
                i = parent
            else:
                break

    def _sift_down(mut self, start: Int):
        var i = start
        var n = len(self.heap)
        while True:
            var left = 2 * i + 1
            var right = left + 1
            var smallest = i
            if left < n and self.heap[left].less(self.heap[smallest]):
                smallest = left
            if right < n and self.heap[right].less(self.heap[smallest]):
                smallest = right
            if smallest == i:
                return
            var tmp = self.heap[i]
            self.heap[i] = self.heap[smallest]
            self.heap[smallest] = tmp
            i = smallest
