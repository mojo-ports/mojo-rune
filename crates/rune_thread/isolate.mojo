# Port runtime crate (no upstream file). Panic isolation for tests: the Mojo stand-in for Rust
# `catch_unwind`, `#[should_panic]` and panic-payload checks. Imports only std.
#
# Mojo 1.3 has no unwinding: errors are alternate return values (`raises`), and `abort()` ends
# the process. Two mechanisms cover the two ways a Rust panic is ported:
#
# 1. Panic ported as `raise` (recoverable): `catch_raise[body](ctx)` runs `body` in process and
#    returns the error text, like `catch_unwind(..).is_err()` plus the payload. State the body
#    mutated before raising stays mutated, as after a Rust unwind.
# 2. Panic ported as `abort()` (or any crash: bounds trap, signal, `exit`): `run_isolated[body](ctx)`
#    forks, runs `body` in the child with stdout and stderr captured, and reports how the child ended. This is
#    the "fast" death-test style of googletest and what rusty-fork does for Rust tests. The child
#    gets a copy of the parent's memory, so the parent's state is never changed by the body.
#
# Limits (see unwinding-design in the port notes):
# - The child of fork() has only the calling thread. A body must not use locks or threads that
#   other threads of the parent held at fork time; tests call it from the main thread before
#   spawning workers, or the body spawns its own threads.
# - A body cannot return values to the parent except through its exit code and captured output.
# - Drop-order-during-unwind assertions (a guard's destructor running while a panic passes) have
#   no equivalent: abort runs no destructors, and `raise` runs them only as scopes exit normally.
# - POSIX only (macOS, Linux). Windows has no fork; a Windows port would re-exec the test binary.
#
# Bodies are comptime `def(Int) raises` functions with an Int context (usually an address), the
# same shape as the `rune_thread` thread trampolines, because Mojo 1.3 has no capturing closures
# to store.

from std.ffi import external_call

comptime IsolatedFn = def(Int) raises thin -> None

# Exit code used when a body raises in the child: Rust's test harness uses 101 for a panic.
comptime PANIC_EXIT: Int32 = 101


struct ChildOutcome(Copyable, Movable):
    """How an isolated body ended.

    `exit_code` is the child's exit status when it exited normally, else -1. `signal` is the
    terminating signal (SIGABRT 6, SIGTRAP 5, SIGILL 4, SIGSEGV 11, ...) when it was killed, else 0.
    `output` is everything the child wrote to fd 1 and fd 2, interleaved. Mojo's `abort("...")`
    writes its `ABORT: <file>:<line>:<col>: <message>` line to stdout, so both streams are captured."""

    var exit_code: Int32
    var signal: Int32
    var output: String

    def __init__(out self, exit_code: Int32, signal: Int32, var output: String):
        self.exit_code = exit_code
        self.signal = signal
        self.output = output^

    def completed(self) -> Bool:
        """The body returned normally (Rust: the closure did not panic)."""
        return self.exit_code == 0 and self.signal == 0

    def panicked(self) -> Bool:
        """The body raised, aborted, trapped or exited non-zero (Rust: `catch_unwind(..).is_err()`)."""
        return not self.completed()

    def message_contains(self, needle: String) -> Bool:
        """Rust `#[should_panic(expected = "...")]`: the panic text contains `needle`."""
        return needle in self.output


def _read_all(fd: Int32) -> String:
    var buf = List[UInt8]()
    var chunk = List[UInt8](length=4096, fill=0)
    while True:
        var n = external_call["read", Int, Int32, Int, Int](fd, Int(chunk.unsafe_ptr()), 4096)
        if n <= 0:
            break
        for i in range(n):
            buf.append(chunk[i])
    return String(unsafe_from_utf8=Span(buf))


def run_isolated[body: IsolatedFn](ctx: Int) raises -> ChildOutcome:
    """Runs `body(ctx)` in a forked child and reports how it ended. Raises if fork or pipe fails.

    In the child: stdout and stderr go to one pipe; a normal return exits 0; a raised error is
    printed as `panicked: <message>` and exits `PANIC_EXIT`; `abort()` ends it by signal."""
    var fds = List[Int32](length=2, fill=0)
    if external_call["pipe", Int32, Int](Int(fds.unsafe_ptr())) != 0:
        raise Error("run_isolated: pipe failed")
    # Flush libc buffers so the child does not print the parent's pending output a second time.
    _ = external_call["fflush", Int32, Int](0)
    var pid = external_call["fork", Int32]()
    if pid < 0:
        _ = external_call["close", Int32, Int32](fds[0])
        _ = external_call["close", Int32, Int32](fds[1])
        raise Error("run_isolated: fork failed")
    if pid == 0:
        _ = external_call["close", Int32, Int32](fds[0])
        _ = external_call["dup2", Int32, Int32, Int32](fds[1], 1)
        _ = external_call["dup2", Int32, Int32, Int32](fds[1], 2)
        _ = external_call["close", Int32, Int32](fds[1])
        var code: Int32 = 0
        try:
            body(ctx)
        except e:
            print("panicked: ", e, sep="")
            code = PANIC_EXIT
        _ = external_call["fflush", Int32, Int](0)
        external_call["_exit", NoneType, Int32](code)
        return ChildOutcome(code, 0, String())  # not reached
    _ = external_call["close", Int32, Int32](fds[1])
    var text = _read_all(fds[0])
    _ = external_call["close", Int32, Int32](fds[0])
    var st = List[Int32](length=1, fill=0)
    while external_call["waitpid", Int32, Int32, Int, Int32](pid, Int(st.unsafe_ptr()), 0) < 0:
        pass
    var low = st[0] & 0x7F
    if low == 0:
        return ChildOutcome((st[0] >> 8) & 0xFF, 0, text^)
    return ChildOutcome(-1, low, text^)


def catch_raise[body: IsolatedFn](ctx: Int) -> Optional[String]:
    """In-process `catch_unwind` for panics ported as `raise`: None when `body(ctx)` returned,
    else the error text (the Rust panic payload)."""
    try:
        body(ctx)
    except e:
        return String(e)
    return None
