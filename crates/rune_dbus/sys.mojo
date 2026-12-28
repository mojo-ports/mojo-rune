# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/sys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""OS leaf for the D-Bus transport: `geteuid`, deadline-to-poll conversion, non-blocking
`AF_UNIX` connect (path and Linux abstract names), and the wakeup descriptor.

Deviations from Rust:
- Socket send/recv with SCM_RIGHTS, `poll(2)`, and the cloexec and nonblocking helpers come from
  `rune_unix` (`send_with_fds`, `recv_with_fds`, `poll`, `set_cloexec`, `set_nonblocking`); they are
  not duplicated here.
- The wakeup is a non-blocking pipe on every platform (Rust uses eventfd on Linux). Both are a
  readable descriptor that `wake` makes readable and `clear` drains, so `poll` behaves the same.
- Errors: a timed-out wait raises `timed_out_error()`; `is_timed_out` recognises it.
- Rust `io::Error` values become raised Mojo `Error`s carrying the errno text (`rune_unix.os_error`)."""

from std.ffi import external_call
from std.time import perf_counter_ns

from rune_time.clock import Instant
from rune_unix.err import EAGAIN, IS_MACOS, error_kind, errno, is_eintr, os_error
from rune_unix.fd import OwnedFd, pipe_cloexec_nonblock, read, set_cloexec, set_nonblocking, write
from rune_unix.poll import PollFd, poll
from rune_unix.socket import SOL_SOCKET

comptime MAX_MSG_FDS = 64
comptime POLLIN: Int16 = 0x1
comptime POLLOUT: Int16 = 0x4
comptime POLLERR: Int16 = 0x8
comptime POLLHUP: Int16 = 0x10

comptime AF_UNIX: Int32 = 1
comptime SOCK_STREAM: Int32 = 1
comptime SO_ERROR: Int32 = 0x1007 if IS_MACOS else 4
comptime EINPROGRESS: Int32 = 36 if IS_MACOS else 115
comptime SUN_PATH_OFFSET = 2
comptime SUN_PATH_LEN = 104 if IS_MACOS else 108

comptime TIMED_OUT_TAG = "D-Bus transport timed out"
comptime CANCELLED_TAG = "D-Bus call cancelled"


def timed_out_error() -> Error:
    return Error(TIMED_OUT_TAG)


def cancelled_error() -> Error:
    return Error(CANCELLED_TAG)


def is_timed_out(err: Error) -> Bool:
    return Bool(String(err).find(TIMED_OUT_TAG))


def is_cancelled(err: Error) -> Bool:
    return Bool(String(err).find(CANCELLED_TAG))


def geteuid() -> UInt32:
    """`geteuid(2)`: cannot fail."""
    return external_call["geteuid", UInt32]()


def now_nanos() -> Int:
    return Int(perf_counter_ns())


def remaining_poll_ms(deadline: Optional[Instant]) raises -> Int32:
    """Milliseconds until `deadline` for `poll(2)` (`-1` when there is no deadline). Raises the
    timed-out error once the deadline has passed (Rust `remaining_poll_ms`)."""
    if not deadline:
        return -1
    var cur = Instant.now()
    var dl = deadline.value()
    if cur.nanos >= dl.nanos:
        raise timed_out_error()
    var ms = (dl.nanos - cur.nanos) // 1_000_000
    if ms < 1:
        ms = 1
    if ms > 2147483647:
        ms = 2147483647
    return Int32(ms)


def _sockaddr_un(path: List[UInt8], abstract_name: Bool) -> List[UInt8]:
    """`sockaddr_un` bytes: family at offset 0 (plus sun_len on macOS), the path at offset 2.
    `abstract_name` puts a NUL byte before the name (Linux abstract namespace)."""
    var buf = List[UInt8](length=SUN_PATH_OFFSET + SUN_PATH_LEN, fill=0)
    buf[0] = 0
    buf[1] = 0
    comptime if IS_MACOS:
        buf[1] = UInt8(AF_UNIX)
    else:
        buf[0] = UInt8(AF_UNIX)
    var at = SUN_PATH_OFFSET
    for i in range(len(path)):
        buf[at + i] = path[i]
    return buf^


def _socket_stream() raises -> OwnedFd:
    var raw = external_call["socket", Int32, Int32, Int32, Int32](AF_UNIX, SOCK_STREAM, 0)
    if raw < 0:
        raise os_error("socket failed")
    var fd = OwnedFd(raw)
    set_cloexec(raw, True)
    set_nonblocking(raw, True)
    return fd^


def _connect_addr(fd: OwnedFd, addr: List[UInt8], addr_len: Int, deadline: Optional[Instant]) raises:
    """Non-blocking connect; waits for POLLOUT and checks SO_ERROR when the connect is in progress."""
    var in_progress = False
    while True:
        var rc = external_call["connect", Int32, Int32, Int, Int32](
            fd.raw(), Int(addr.unsafe_ptr()), Int32(addr_len)
        )
        if rc == 0:
            break
        if is_eintr():
            continue
        var e = errno()
        if e == EINPROGRESS or e == EAGAIN:
            in_progress = True
            break
        raise os_error("connect failed")
    if in_progress:
        while True:
            var ms = remaining_poll_ms(deadline)
            var fds = List[PollFd]()
            fds.append(PollFd(fd.raw(), POLLOUT))
            var ready: Int
            try:
                ready = poll(fds, ms)
            except:
                if is_eintr():
                    continue
                raise os_error("poll failed")
            if ready == 0:
                raise timed_out_error()
            break
        var so_err = List[Int32](length=1, fill=0)
        var opt_len = List[Int32](length=1, fill=4)
        var rc = external_call["getsockopt", Int32, Int32, Int32, Int32, Int, Int](
            fd.raw(), SOL_SOCKET, SO_ERROR, Int(so_err.unsafe_ptr()), Int(opt_len.unsafe_ptr())
        )
        if rc < 0:
            raise os_error("getsockopt failed")
        if so_err[0] != 0:
            raise Error("connect failed: errno " + String(Int(so_err[0])))


def connect_unix_path(path: String, deadline: Optional[Instant]) raises -> OwnedFd:
    """Non-blocking, close-on-exec `AF_UNIX` stream connected to filesystem `path`."""
    var b = List[UInt8]()
    for c in path.as_bytes():
        if c == 0:
            raise Error("invalid unix socket path: " + path)
        b.append(c)
    if len(b) == 0:
        raise Error("invalid unix socket path: " + path)
    if len(b) >= SUN_PATH_LEN:
        raise Error("unix socket path too long: " + path)
    var addr = _sockaddr_un(b, False)
    var fd = _socket_stream()
    try:
        _connect_addr(fd, addr, SUN_PATH_OFFSET + len(b) + 1, deadline)
    except e:
        fd.close()
        raise e^
    return fd^


def connect_unix_abstract(name: List[UInt8], deadline: Optional[Instant]) raises -> OwnedFd:
    """Non-blocking `AF_UNIX` stream connected to a Linux abstract socket `name`."""
    if len(name) + 1 > SUN_PATH_LEN:
        raise Error("Linux abstract unix socket name too long")
    var addr = _sockaddr_un(name, True)
    # Abstract names start with NUL: shift the name one byte right.
    for i in range(len(name)):
        addr[SUN_PATH_OFFSET + 1 + i] = name[i]
    addr[SUN_PATH_OFFSET] = 0
    var fd = _socket_stream()
    try:
        _connect_addr(fd, addr, SUN_PATH_OFFSET + 1 + len(name), deadline)
    except e:
        fd.close()
        raise e^
    return fd^


struct WakeupFd(Movable):
    """Non-blocking, close-on-exec wakeup: `wake` makes `read_fd` readable, `clear` drains it."""

    var read_fd: OwnedFd
    var write_fd: OwnedFd

    def __init__(out self) raises:
        var pair = pipe_cloexec_nonblock()
        self.read_fd = pair[0]
        self.write_fd = pair[1]

    def as_fd(self) -> Int32:
        return self.read_fd.raw()

    def wake(self):
        var one = List[UInt8](length=1, fill=1)
        try:
            _ = write(self.write_fd.raw(), one)
        except:
            pass

    def clear(self):
        var buf = List[UInt8](length=64, fill=0)
        while True:
            try:
                var n = read(self.read_fd.raw(), buf)
                if n > 0:
                    continue
                break
            except:
                if is_eintr():
                    continue
                break

    def close(self):
        self.read_fd.close()
        self.write_fd.close()


def is_would_block(e: Error) -> Bool:
    """True when the error is EAGAIN/EWOULDBLOCK from a non-blocking socket operation."""
    return error_kind(e) == "WouldBlock" or Bool(String(e).find("errno " + String(Int(EAGAIN)) + ")"))
