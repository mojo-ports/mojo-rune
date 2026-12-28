# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unix/src/fd.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unix file descriptor creation, duplication, flags, sizing, and seeking.

Deviations from Rust:
- Rust `OwnedFd` / `BorrowedFd` become `OwnedFd` (a Copyable fd number with an explicit `close()`;
  no drop-time close, see the struct comment) and a plain `Int32` for borrowed use.
- `read` / `write` take `List[UInt8]` (the Rust slice) and return the byte count.
- `SeekFrom` is a struct with a kind code (0 start, 1 current, 2 end).
- Rust `set_nosigpipe` is not ported separately: the Apple socket path sets SO_NOSIGPIPE in socket.mojo.
- Rust `cv_neg` / `cv_eintr` are `cv_neg` and explicit EINTR loops (err.mojo)."""

from std.ffi import external_call
from std.sys import CompilationTarget
from rune_unix.err import IS_MACOS, c_fcntl, cv_neg, errno, is_eintr, os_error, io_error

comptime HAS_PIPE2 = CompilationTarget.is_linux()
comptime O_NONBLOCK: Int32 = 0x4 if IS_MACOS else 0x800
comptime O_CLOEXEC: Int32 = 0x100_0000 if IS_MACOS else 0x80000
comptime F_GETFD: Int32 = 1
comptime F_SETFD: Int32 = 2
comptime F_GETFL: Int32 = 3
comptime F_SETFL: Int32 = 4
comptime F_DUPFD_CLOEXEC: Int32 = 67 if IS_MACOS else 1030
comptime FD_CLOEXEC: Int32 = 1
comptime SEEK_SET: Int32 = 0
comptime SEEK_CUR: Int32 = 1
comptime SEEK_END: Int32 = 2
comptime OFF_T_MAX: UInt64 = 0x7FFF_FFFF_FFFF_FFFF


struct OwnedFd(Copyable, ImplicitlyCopyable):
    """A file descriptor number owned by the caller. No drop-time close: Mojo 1.3 runs destructors
    on moved-from temporaries, which would close live descriptors. Callers call `close()`."""

    var fd: Int32

    def __init__(out self, fd: Int32):
        self.fd = fd

    def raw(self) -> Int32:
        return self.fd

    def close(self):
        if self.fd >= 0:
            _ = external_call["close", Int32](self.fd)


struct SeekFrom(Copyable, ImplicitlyCopyable):
    var kind: Int32
    var offset: Int64

    def __init__(out self, kind: Int32, offset: Int64):
        self.kind = kind
        self.offset = offset

    @staticmethod
    def start(n: UInt64) -> SeekFrom:
        return SeekFrom(0, Int64(n))

    @staticmethod
    def current(n: Int64) -> SeekFrom:
        return SeekFrom(1, n)

    @staticmethod
    def end(n: Int64) -> SeekFrom:
        return SeekFrom(2, n)


def _pipe_raw() raises -> Tuple[Int32, Int32]:
    var fds = List[Int32]()
    fds.append(-1)
    fds.append(-1)
    var r = external_call["pipe", Int32](Int(fds.unsafe_ptr()))
    if r < 0:
        raise os_error("pipe failed")
    return (fds[0], fds[1])


def _pipe2_raw(flags: Int32) raises -> Tuple[Int32, Int32]:
    var fds = List[Int32]()
    fds.append(-1)
    fds.append(-1)
    var r = external_call["pipe2", Int32](Int(fds.unsafe_ptr()), flags)
    if r < 0:
        raise os_error("pipe2 failed")
    return (fds[0], fds[1])


def pipe_cloexec() raises -> Tuple[OwnedFd, OwnedFd]:
    """Close-on-exec pipe: (read end, write end). pipe2 on Linux, pipe + FD_CLOEXEC on macOS."""
    comptime if HAS_PIPE2:
        var p = _pipe2_raw(O_CLOEXEC)
        return (OwnedFd(p[0]), OwnedFd(p[1]))
    else:
        var p = _pipe_raw()
        var r = OwnedFd(p[0])
        var w = OwnedFd(p[1])
        set_cloexec(r.raw(), True)
        set_cloexec(w.raw(), True)
        return (r, w)


def pipe_cloexec_nonblock() raises -> Tuple[OwnedFd, OwnedFd]:
    comptime if HAS_PIPE2:
        var p = _pipe2_raw(O_CLOEXEC | O_NONBLOCK)
        return (OwnedFd(p[0]), OwnedFd(p[1]))
    else:
        var p = pipe_cloexec()
        set_nonblocking(p[0].raw(), True)
        set_nonblocking(p[1].raw(), True)
        return p


def dup_cloexec_above(fd: Int32, min_fd: Int32) raises -> OwnedFd:
    var d = c_fcntl(fd, F_DUPFD_CLOEXEC, min_fd)
    if d < 0:
        raise os_error("fcntl(F_DUPFD_CLOEXEC) failed")
    return OwnedFd(d)


def dup_cloexec(fd: Int32) raises -> OwnedFd:
    return dup_cloexec_above(fd, 0)


def set_cloexec(fd: Int32, cloexec: Bool) raises:
    var flags = c_fcntl(fd, F_GETFD, 0)
    if flags < 0:
        raise os_error("fcntl(F_GETFD) failed")
    var updated = (flags | FD_CLOEXEC) if cloexec else (flags & ~FD_CLOEXEC)
    if updated != flags:
        if c_fcntl(fd, F_SETFD, updated) < 0:
            raise os_error("fcntl(F_SETFD) failed")


def is_cloexec(fd: Int32) raises -> Bool:
    var flags = c_fcntl(fd, F_GETFD, 0)
    if flags < 0:
        raise os_error("fcntl(F_GETFD) failed")
    return (flags & FD_CLOEXEC) != 0


def set_nonblocking(fd: Int32, nonblocking: Bool) raises:
    var flags = c_fcntl(fd, F_GETFL, 0)
    if flags < 0:
        raise os_error("fcntl(F_GETFL) failed")
    var updated = (flags | O_NONBLOCK) if nonblocking else (flags & ~O_NONBLOCK)
    if updated != flags:
        if c_fcntl(fd, F_SETFL, updated) < 0:
            raise os_error("fcntl(F_SETFL) failed")


def is_nonblocking(fd: Int32) raises -> Bool:
    var flags = c_fcntl(fd, F_GETFL, 0)
    if flags < 0:
        raise os_error("fcntl(F_GETFL) failed")
    return (flags & O_NONBLOCK) != 0


def ftruncate(fd: Int32, length: UInt64) raises:
    """Resizes the file to `length` bytes, retrying on EINTR."""
    if length > OFF_T_MAX:
        raise io_error("InvalidInput", "ftruncate length exceeds off_t::MAX")
    while True:
        var r = external_call["ftruncate", Int32](fd, Int64(length))
        if r >= 0:
            return
        if not is_eintr():
            raise os_error("ftruncate failed")


def lseek(fd: Int32, pos: SeekFrom) raises -> UInt64:
    """Repositions the offset and returns the new absolute offset."""
    if pos.kind == 0 and pos.offset < 0:
        raise io_error("InvalidInput", "seek offset exceeds off_t::MAX")
    var whence: Int32 = SEEK_SET
    if pos.kind == 1:
        whence = SEEK_CUR
    elif pos.kind == 2:
        whence = SEEK_END
    var r = external_call["lseek", Int64](fd, pos.offset, whence)
    if r < 0:
        raise os_error("lseek failed")
    return UInt64(r)


def read(fd: Int32, mut buf: List[UInt8]) raises -> Int:
    """One read of up to len(buf) bytes into `buf` (via readv with one iovec, since the stdlib
    already declares `read`); returns the count, 0 at EOF."""
    var iov = List[Int]()
    iov.append(Int(buf.unsafe_ptr()))
    iov.append(len(buf))
    var n = external_call["readv", Int, Int32, Int, Int32](fd, Int(iov.unsafe_ptr()), Int32(1))
    # Keep `buf` and `iov` alive across the call: raw addresses do not keep Mojo values alive.
    _ = len(buf) + len(iov)
    if n < 0:
        raise os_error("read failed")
    return n


def write(fd: Int32, buf: List[UInt8]) raises -> Int:
    """One write of `buf` (via writev with one iovec); returns the count written."""
    var iov = List[Int]()
    iov.append(Int(buf.unsafe_ptr()))
    iov.append(len(buf))
    var n = external_call["writev", Int, Int32, Int, Int32](fd, Int(iov.unsafe_ptr()), Int32(1))
    _ = len(buf) + len(iov)
    if n < 0:
        raise os_error("write failed")
    return n
