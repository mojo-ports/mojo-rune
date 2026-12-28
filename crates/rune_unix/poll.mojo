# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unix/src/poll.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Wrapper over POSIX `poll(2)`.

Deviations from Rust:
- `PollFd` is a plain struct (fd, events, revents). The `poll` call packs the entries into C
  `struct pollfd` layout (8 bytes each) in a `List[Int32]` and unpacks `revents` afterwards.
- `PollFd<'fd>` borrowed-fd lifetime is not modelled: the fd is a number.
- `poll` takes `mut fds: List[PollFd]` and a timeout as `Int32`."""

from std.ffi import external_call
from rune_unix.err import cv_neg, errno, is_eintr, os_error

comptime POLLIN: Int16 = 0x1
comptime POLLPRI: Int16 = 0x2
comptime POLLOUT: Int16 = 0x4
comptime POLLERR: Int16 = 0x8
comptime POLLHUP: Int16 = 0x10
comptime POLLNVAL: Int16 = 0x20


struct PollFd(Copyable, ImplicitlyCopyable):
    var fd: Int32
    var events: Int16
    var revents: Int16

    def __init__(out self, fd: Int32, events: Int16):
        self.fd = fd
        self.events = events
        self.revents = 0

    @staticmethod
    def ignored() -> PollFd:
        return PollFd(-1, 0)

    def has(self, flag: Int16) -> Bool:
        """True if every bit of `flag` is set in `revents`."""
        return (self.revents & flag) == flag

    def intersects(self, flags: Int16) -> Bool:
        return (self.revents & flags) != 0


def poll(mut fds: List[PollFd], timeout_ms: Int32) raises -> Int:
    """One poll(2) call. Returns the number of entries with non-zero revents (0 on timeout).
    Raises InvalidInput-kind errors on EINTR-free failures; EINTR is raised as Interrupted so
    deadline-managing callers can recompute the timeout."""
    var words = List[Int32]()
    for e in fds:
        words.append(e.fd)
        # struct pollfd { int fd; short events; short revents; }: events in the low half-word.
        words.append(Int32(Int(e.events) & 0xFFFF))
    var n = Int(len(fds))
    var ready = external_call["poll", Int32, Int, Int, Int32](
        Int(words.unsafe_ptr()), n, timeout_ms
    )
    # Keep `words` alive across the call (raw address above).
    _ = len(words)
    if ready < 0:
        raise os_error("poll failed")
    for i in range(n):
        var rev = (Int(words[2 * i + 1]) >> 16) & 0xFFFF
        fds[i].revents = Int16(rev)
    return Int(ready)


def poll_retry(mut fds: List[PollFd], timeout_ms: Int32) raises -> Int:
    """`poll` retried on EINTR (each retry restarts the full timeout, as in Rust)."""
    while True:
        try:
            return poll(fds, timeout_ms)
        except e:
            if not is_eintr():
                raise e^
