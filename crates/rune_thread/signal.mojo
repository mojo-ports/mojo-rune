# Port runtime crate (no upstream file). A counting wake-up signal between threads.
# Imports only std and this package.
#
# Stand-in for the Rust test idiom `let (tx, rx) = mpsc::sync_channel::<()>(1)` with
# `tx.send(())` and `rx.recv_timeout(d).expect(..)`: a channel that carries no payload and is
# only used to order two threads. Each `send` adds one message; each successful `recv*` takes one.
# Unlike a bounded sync_channel, `send` never blocks (tests send at most once per message).
# Carry the payload, when there is one, in state guarded by a `Mutex` next to the Signal.
#
# Like the other primitives here, the Mutex, Condvar and count live in libc memory, so a Signal
# can be moved while no other thread uses it, and must not be dropped while one still can.

from std.ffi import external_call
from std.sys import CompilationTarget
from rune_thread.sync import Condvar, Mutex
from rune_thread.thread import read_int, write_int

comptime _CLOCK_MONOTONIC = 6 if CompilationTarget.is_macos() else 1


def monotonic_ns() -> Int:
    """CLOCK_MONOTONIC in nanoseconds (Rust `Instant::now()` for deadlines)."""
    var ts = Pointer[Int64, MutUntrackedOrigin](unsafe_from_address=external_call["calloc", Int](2, 8))
    _ = external_call["clock_gettime", Int32](Int32(_CLOCK_MONOTONIC), ts)
    var ns = Int(ts[unsafe_offset=0]) * 1_000_000_000 + Int(ts[unsafe_offset=1])
    external_call["free", NoneType](Int(ts))
    return ns


struct Signal(Defaultable, Movable):
    """A payload-free channel: `send` posts one message, `recv_timeout` waits for one."""

    var _m: Mutex
    var _cv: Condvar
    var _count: Int  # libc slot, guarded by _m

    def __init__(out self):
        self._m = Mutex()
        self._cv = Condvar()
        self._count = external_call["calloc", Int](1, 8)

    def __init__(out self, *, deinit move: Self):
        self._m = move._m^
        self._cv = move._cv^
        self._count = move._count

    def __deinit__(deinit self):
        external_call["free", NoneType](self._count)
        _ = self._cv^
        _ = self._m^

    def send(self):
        """Rust `tx.send(())`: post one message and wake a waiter."""
        self._m.lock()
        write_int(self._count, read_int(self._count) + 1)
        self._cv.notify_all()
        self._m.unlock()

    def try_recv(self) -> Bool:
        """Rust `rx.try_recv().is_ok()`: take a message if one is waiting."""
        self._m.lock()
        var n = read_int(self._count)
        if n > 0:
            write_int(self._count, n - 1)
        self._m.unlock()
        return n > 0

    def recv_timeout(self, ns: Int) -> Bool:
        """Rust `rx.recv_timeout(Duration::from_nanos(ns)).is_ok()`: wait up to `ns` for a message
        and take it. False on timeout."""
        var deadline = monotonic_ns() + ns
        self._m.lock()
        while read_int(self._count) == 0:
            var left = deadline - monotonic_ns()
            if left <= 0:
                self._m.unlock()
                return False
            _ = self._cv.wait_timeout(self._m, left)
        write_int(self._count, read_int(self._count) - 1)
        self._m.unlock()
        return True

    def recv(self):
        """Rust `rx.recv()`: wait for a message and take it."""
        self._m.lock()
        while read_int(self._count) == 0:
            self._cv.wait(self._m)
        write_int(self._count, read_int(self._count) - 1)
        self._m.unlock()
