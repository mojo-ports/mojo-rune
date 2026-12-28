# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-unix/src/err.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""errno conversion, `EINTR` helpers, and the C variadic-call shims used by the other files.

Deviations from Rust:
- Rust `io::Result<T>` becomes `raises`. The error text is `"<Kind>: <message> (errno N)"`, where
  `<Kind>` is the Rust `io::ErrorKind` name (InvalidInput, WouldBlock, Interrupted, NotFound,
  AlreadyExists, InvalidData, Other). Callers check the kind with `error_kind(e)`.
- Rust `cv_neg<T: IsNeg>` is `cv_neg(ret: Int) -> Int` (all syscall results are widened to Int).
- Rust `cv_eintr(closure)` becomes explicit retry loops; `is_eintr(errno)` is the test used.
- C variadic functions (`fcntl`, `open`, `shm_open`) are called with a fixed argument list. On
  macOS arm64 variadic integer arguments are read from the stack, so the argument is placed in the
  ninth (first stack) slot. The Linux x86_64/arm64 ABI reads variadic ints from registers, so the
  three-argument form is used there. This is selected at compile time (`comptime if`).
  The macOS form was checked on this machine (F_SETFD reads back FD_CLOEXEC); the Linux form was
  not run here."""

from std.ffi import external_call, get_errno
from std.sys import CompilationTarget

comptime IS_MACOS = CompilationTarget.is_macos()

comptime EPERM: Int32 = 1
comptime ENOENT: Int32 = 2
comptime EINTR: Int32 = 4
comptime EBADF: Int32 = 9
comptime EEXIST: Int32 = 17
comptime EINVAL: Int32 = 22
comptime EAGAIN: Int32 = 35 if IS_MACOS else 11
comptime EMSGSIZE: Int32 = 40 if IS_MACOS else 90
comptime EPIPE: Int32 = 32


def errno() -> Int32:
    """Current thread's errno value."""
    # std.ffi.get_errno reads the thread's errno on both platforms. A local external_call of
    # "__error" conflicts with the stdlib declaration when a module imports both.
    return Int32(get_errno().value)


def kind_of_errno(e: Int32) -> String:
    if e == EINTR:
        return "Interrupted"
    if e == EAGAIN:
        return "WouldBlock"
    if e == ENOENT:
        return "NotFound"
    if e == EEXIST:
        return "AlreadyExists"
    if e == EINVAL:
        return "InvalidInput"
    return "Other"


def os_error(context: String) -> Error:
    """The error for the current errno, with `context` as the message."""
    var e = errno()
    return Error(kind_of_errno(e) + ": " + context + " (errno " + String(Int(e)) + ")")


def io_error(kind: String, message: String) -> Error:
    return Error(kind + ": " + message)


def error_kind(err: Error) -> String:
    """The kind prefix written by `io_error` / `os_error` (text before the first colon)."""
    var s = String(err)
    var n = s.byte_length()
    for i in range(n):
        if s[byte=i] == ":":
            return String(s[byte=0:i])
    return s


def cv_neg(ret: Int) raises -> Int:
    """Returns `ret` when it is not negative; otherwise raises the current errno as an error."""
    if ret < 0:
        raise os_error("syscall failed")
    return ret


def is_eintr() -> Bool:
    return errno() == EINTR


# ---- variadic C calls with a fixed signature ----

def c_fcntl(fd: Int32, cmd: Int32, arg: Int32) -> Int32:
    comptime if IS_MACOS:
        return external_call[
            "fcntl", Int32, Int32, Int32, Int32, Int32, Int32, Int32, Int32, Int32, Int32
        ](fd, cmd, Int32(0), Int32(0), Int32(0), Int32(0), Int32(0), Int32(0), arg)
    else:
        return external_call["fcntl", Int32, Int32, Int32, Int32](fd, cmd, arg)


def c_open(path_addr: Int, flags: Int32, mode: Int32) -> Int32:
    comptime if IS_MACOS:
        return external_call[
            "open", Int32, Int, Int32, Int32, Int32, Int32, Int32, Int32, Int32, Int32
        ](path_addr, flags, Int32(0), Int32(0), Int32(0), Int32(0), Int32(0), Int32(0), mode)
    else:
        return external_call["open", Int32, Int, Int32, Int32](path_addr, flags, mode)


def c_shm_open(name_addr: Int, flags: Int32, mode: Int32) -> Int32:
    comptime if IS_MACOS:
        return external_call[
            "shm_open", Int32, Int, Int32, Int32, Int32, Int32, Int32, Int32, Int32, Int32
        ](name_addr, flags, Int32(0), Int32(0), Int32(0), Int32(0), Int32(0), Int32(0), mode)
    else:
        return external_call["shm_open", Int32, Int, Int32, Int32](name_addr, flags, mode)
