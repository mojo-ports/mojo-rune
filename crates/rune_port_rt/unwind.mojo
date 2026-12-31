# Port runtime helper (no upstream file).
#
# Panic mapping (see the unwinding decision): a Rust panic that something catches becomes a Mojo
# `raise`; one that nothing catches becomes `abort`.
# - `caught`: port of a library `catch_unwind` boundary (try/except with a fallback value).
# - `expect_abort`: port of `#[should_panic]` for code that aborts. Runs the body in a fork()ed
#   child with stderr redirected into a pipe, and checks that the child died.
# Do not call `expect_abort` while other threads of the process hold locks (fork safety).
# Imports only std.

from std.memory.alloc import unsafe_alloc
from std.ffi import external_call
from std.sys import stderr


def caught[
    T: Movable & Deinitable, F: def() raises -> T
](what: String, var on_panic: T, f: F) -> T:
    """Run `f`. If it raises, print "<what> panicked" to stderr and return `on_panic`."""
    try:
        return f()
    except e:
        print(what, "panicked", file=stderr)
        return on_panic^


def _read_all(fd: Int32) -> String:
    var out = List[UInt8]()
    var buf = unsafe_alloc[UInt8](512)
    while True:
        var n = external_call["read", Int](fd, buf, 512)
        if n <= 0:
            break
        for i in range(n):
            out.append(buf[unsafe_offset=i])
    buf.unsafe_free()
    return String(unsafe_from_utf8=out)


def expect_abort[
    F: def() raises -> None
](name: String, f: F, stderr_contains: String = "") raises:
    """Run `f` in a forked child; raise unless the child died (signal or non-zero exit).

    The child's stdout and stderr are captured (Mojo's `abort` message goes to stdout); when `stderr_contains` is non-empty it must appear there.
    A 10 s alarm in the child turns a hang into a death by SIGALRM.
    """
    var fds = unsafe_alloc[Int32](2)
    if external_call["pipe", Int32](fds) != 0:
        raise Error(name + ": pipe failed")
    var pid = external_call["fork", Int32]()
    if pid < 0:
        raise Error(name + ": fork failed")
    if pid == 0:
        _ = external_call["close", Int32](fds[unsafe_offset=0])
        _ = external_call["dup2", Int32](fds[unsafe_offset=1], Int32(2))
        _ = external_call["dup2", Int32](fds[unsafe_offset=1], Int32(1))  # abort() prints to stdout
        _ = external_call["alarm", UInt32](UInt32(10))
        try:
            f()
        except e:
            print(String(e), file=stderr)
            external_call["_exit", NoneType](Int32(1))
        external_call["_exit", NoneType](Int32(0))
    _ = external_call["close", Int32](fds[unsafe_offset=1])
    var rfd = fds[unsafe_offset=0]
    fds.unsafe_free()
    var text = _read_all(rfd)
    _ = external_call["close", Int32](rfd)
    var status = Int32(0)
    _ = external_call["waitpid", Int32](pid, Pointer(to=status), Int32(0))
    var sig = status & 0x7F
    var signaled = sig != 0 and sig != 0x7F
    var code = (status >> 8) & 0xFF
    if not signaled and code == 0:
        raise Error(name + ": expected the child to abort, but it exited cleanly")
    if stderr_contains.byte_length() > 0 and stderr_contains not in text:
        raise Error(name + ": child output lacks '" + stderr_contains + "': " + text)
