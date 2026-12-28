# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/poll.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`poll(2)` wait with an optional deadline, the `Wakeup` descriptor, and the wake channel.

Deviations from Rust:
- Single-threaded: there is no `Arc`/`Mutex`. `WakeChannel` is one value holding the queue and
  its wakeup descriptor; Rust's separate `WakeSender` and `WakeReceiver` halves (with sender
  counting and drop-time close) are not modelled. `send` returns False once the receiver is gone.
- `try_recv` returns `Optional[T]` (None means empty); there is no `Closed` state.
- `PollSource` uses `fd = -1` for Rust's `None` descriptor."""

from rune_time.clock import Instant
from rune_unix.err import is_eintr
from rune_unix.poll import PollFd, poll

from rune_dbus.sys import POLLERR, POLLHUP, POLLIN, WakeupFd, remaining_poll_ms


struct Wakeup(Movable):
    var fd: WakeupFd

    def __init__(out self) raises:
        self.fd = WakeupFd()

    def wake(self):
        self.fd.wake()

    def clear(self):
        self.fd.clear()

    def as_fd(self) -> Int32:
        return self.fd.as_fd()

    def close(self):
        self.fd.close()


@fieldwise_init
struct PollSource(Copyable, ImplicitlyCopyable):
    """One descriptor for `poll_until`. `fd == -1` polls nothing (Rust `None`)."""

    var fd: Int32
    var events: Int16
    var revents: Int16

    @staticmethod
    def read(fd: Int32) -> PollSource:
        return PollSource(fd, POLLIN, 0)

    @staticmethod
    def optional_read(fd: Int32) -> PollSource:
        return PollSource(fd, POLLIN, 0)

    def is_readable(self) -> Bool:
        return (Int(self.revents) & (Int(POLLIN) | Int(POLLHUP) | Int(POLLERR))) != 0

    def is_hup_or_err(self) -> Bool:
        return (Int(self.revents) & (Int(POLLHUP) | Int(POLLERR))) != 0


def poll_until(mut sources: List[PollSource], deadline: Optional[Instant]) raises -> Bool:
    """Sleeps in `poll(2)` until a descriptor is ready (True) or `deadline` passes (False).
    Retries on EINTR. A `None` deadline waits forever."""
    while True:
        var timeout_ms: Int32 = -1
        if deadline:
            var cur = Instant.now()
            if cur.nanos >= deadline.value().nanos:
                for i in range(len(sources)):
                    sources[i].revents = 0
                return False
            timeout_ms = remaining_poll_ms(deadline)
        var fds = List[PollFd]()
        for s in sources:
            if s.fd < 0:
                fds.append(PollFd.ignored())
            else:
                fds.append(PollFd(s.fd, s.events))
        try:
            var ready = poll(fds, timeout_ms)
            for i in range(len(sources)):
                sources[i].revents = fds[i].revents
            return ready > 0
        except:
            if is_eintr():
                continue
            raise Error("poll failed")


struct WakeChannel[T: Copyable & Deinitable](Movable):
    """Single-consumer queue whose `send` makes the wakeup descriptor readable."""

    var queue: List[Self.T]
    var receiver_alive: Bool
    var wakeup: Wakeup

    def __init__(out self) raises:
        self.queue = List[Self.T]()
        self.receiver_alive = True
        self.wakeup = Wakeup()

    def send(mut self, var item: Self.T) -> Bool:
        """Enqueues `item` and wakes the receiver. False (item dropped) once the receiver is gone."""
        if not self.receiver_alive:
            return False
        self.queue.append(item^)
        self.wakeup.wake()
        return True

    def clear_wakeup(self):
        self.wakeup.clear()

    def rearm_wakeup(self):
        self.wakeup.wake()

    def try_recv(mut self) -> Optional[Self.T]:
        if len(self.queue) == 0:
            return None
        var item = self.queue[0].copy()
        _ = self.queue.pop(0)
        return Optional[Self.T](item^)

    def as_fd(self) -> Int32:
        return self.wakeup.as_fd()

    def close_receiver(mut self):
        self.receiver_alive = False
        self.queue = List[Self.T]()
