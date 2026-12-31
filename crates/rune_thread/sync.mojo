# Port runtime crate (no upstream file). pthread Mutex, Condvar and Once.
# Imports only std and this package.
#
# Storage for each primitive is `calloc(1, 128)` plus `pthread_*_init`, so it never moves and is
# big enough on macOS and Linux. Destroy runs in `__del__`. Do not drop a primitive while another
# thread can still use it.

from std.ffi import external_call
from std.sys import CompilationTarget
from rune_thread.thread import read_int, write_int

comptime _ETIMEDOUT = 60 if CompilationTarget.is_macos() else 110
comptime _CLOCK_REALTIME = 0


struct Mutex(Movable):
    var _p: Int

    def __init__(out self):
        self._p = external_call["calloc", Int](1, 128)
        _ = external_call["pthread_mutex_init", Int32](self._p, 0)

    def __init__(out self, *, deinit move: Self):
        self._p = move._p

    def __deinit__(deinit self):
        _ = external_call["pthread_mutex_destroy", Int32](self._p)
        external_call["free", NoneType](self._p)

    def lock(self):
        _ = external_call["pthread_mutex_lock", Int32](self._p)

    def unlock(self):
        _ = external_call["pthread_mutex_unlock", Int32](self._p)

    def try_lock(self) -> Bool:
        return external_call["pthread_mutex_trylock", Int32](self._p) == 0

    def guard(self) -> MutexGuard:
        """Lock and return a guard that unlocks when it is dropped."""
        self.lock()
        return MutexGuard(self._p)


struct MutexGuard(Movable):
    var _p: Int

    def __init__(out self, p: Int):
        self._p = p

    def __init__(out self, *, deinit move: Self):
        self._p = move._p

    def __deinit__(deinit self):
        _ = external_call["pthread_mutex_unlock", Int32](self._p)


struct Condvar(Movable):
    var _p: Int

    def __init__(out self):
        self._p = external_call["calloc", Int](1, 128)
        _ = external_call["pthread_cond_init", Int32](self._p, 0)

    def __init__(out self, *, deinit move: Self):
        self._p = move._p

    def __deinit__(deinit self):
        _ = external_call["pthread_cond_destroy", Int32](self._p)
        external_call["free", NoneType](self._p)

    def wait(self, m: Mutex):
        """Block until notified (spurious wake-ups possible: loop on a predicate). `m` must be locked."""
        _ = external_call["pthread_cond_wait", Int32](self._p, m._p)

    def wait_timeout(self, m: Mutex, ns: Int) -> Bool:
        """Like `wait`, giving up after `ns` nanoseconds. Returns True if it timed out. `m` must be locked."""
        var ts = Pointer[Int64, MutUntrackedOrigin](unsafe_from_address=external_call["calloc", Int](2, 8))
        _ = external_call["clock_gettime", Int32](Int32(_CLOCK_REALTIME), ts)
        var total = Int(ts[unsafe_offset=1]) + (ns % 1_000_000_000)
        var secs = Int(ts[unsafe_offset=0]) + ns // 1_000_000_000
        if total >= 1_000_000_000:
            total -= 1_000_000_000
            secs += 1
        ts[unsafe_offset=0] = Int64(secs)
        ts[unsafe_offset=1] = Int64(total)
        var rc = Int(external_call["pthread_cond_timedwait", Int32](self._p, m._p, ts))
        external_call["free", NoneType](Int(ts))
        return rc == _ETIMEDOUT

    def notify_one(self):
        _ = external_call["pthread_cond_signal", Int32](self._p)

    def notify_all(self):
        _ = external_call["pthread_cond_broadcast", Int32](self._p)


struct Once(Movable):
    """Runs a closure at most once; later callers block until the first call finishes."""

    var _m: Mutex
    var _done: Int  # heap slot, guarded by _m

    def __init__(out self):
        self._m = Mutex()
        self._done = external_call["calloc", Int](1, 8)

    def __init__(out self, *, deinit move: Self):
        self._m = move._m^
        self._done = move._done

    def __deinit__(deinit self):
        external_call["free", NoneType](self._done)
        _ = self._m^

    def call_once[F: def() -> None](self, f: F):
        self._m.lock()
        if read_int(self._done) == 0:
            f()
            write_int(self._done, 1)
        self._m.unlock()

    def is_completed(self) -> Bool:
        self._m.lock()
        var d = read_int(self._done) != 0
        self._m.unlock()
        return d
