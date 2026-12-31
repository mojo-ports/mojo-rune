# Port runtime crate (no upstream file). Closure jobs on worker threads.
# Imports only std and this package.
#
# The job closure is boxed in libc memory (not the Mojo allocator) so that TSan sees no
# allocator block reuse across threads. The worker runs the closure inside try/except and
# stores the value or the error text in a libc record. The JOINER drops the closure and frees
# the box (captured Mojo-heap values are freed on the joining thread).
#
# Job bodies must not mutate an owned (`var x^`) heap capture such as a List: Mojo 1.3 at the
# default optimization level miscompiles that (the capture's old buffer is freed twice, even with
# no thread). Copy the capture into a local, or capture it by `mut`.
# Under `--sanitize thread` on macOS the Mojo allocator is not intercepted: Mojo-heap blocks that
# one thread frees and another reuses must be ordered by a lock the test holds (see test_thread).

from std.ffi import external_call
from std.sys import size_of
from rune_thread.thread import ThreadFn, addr_of, join_raw, read_int, spawn_raw, write_int

# Record slots (Int each, libc calloc).
comptime _RUN = 0
comptime _ENV = 1
comptime _DROP = 2
comptime _VALUE = 3
comptime _FAILED = 4
comptime _ERR_PTR = 5
comptime _ERR_LEN = 6
comptime _SLOTS = 7

comptime _Thunk = def(Int) thin -> None


def _slot(rec: Int, i: Int) -> Int:
    return rec + i * 8


def _run[F: def() raises -> Int](rec: Int):
    var f = Pointer[F, MutUntrackedOrigin](unsafe_from_address=read_int(_slot(rec, _ENV)))
    try:
        write_int(_slot(rec, _VALUE), f[]())
    except e:
        var text = String(e)
        var n = text.byte_length()
        var buf = external_call["malloc", Int](n + 1)
        var src = text.unsafe_ptr()
        var dst = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=buf)
        for i in range(n):
            dst[unsafe_offset=i] = src[unsafe_offset=i]
        write_int(_slot(rec, _FAILED), 1)
        write_int(_slot(rec, _ERR_PTR), buf)
        write_int(_slot(rec, _ERR_LEN), n)


def _drop[F: def() raises -> Int](rec: Int):
    var p = Pointer[F, MutUntrackedOrigin](unsafe_from_address=read_int(_slot(rec, _ENV)))
    p.unsafe_deinit_pointee()
    external_call["free", NoneType](Int(p))


def _call_thunk(address: Int, rec: Int):
    var cell = address
    Pointer(to=cell).unsafe_bitcast[_Thunk]()[](rec)


def _trampoline(arg: Int) abi("C") -> Int:
    _call_thunk(read_int(_slot(arg, _RUN)), arg)
    return 0


struct JoinResult(Movable):
    """The outcome of a job: `ok` with `value`, or not ok with the error text."""

    var ok: Bool
    var value: Int
    var error: String

    def __init__(out self, ok: Bool, value: Int, var error: String):
        self.ok = ok
        self.value = value
        self.error = error^

    def __init__(out self, *, deinit move: Self):
        self.ok = move.ok
        self.value = move.value
        self.error = move.error^


struct ThreadHandle(Movable):
    """A running thread. `join` consumes the handle; a handle dropped unjoined leaks the thread."""

    var _tid: Int
    var _rec: Int  # 0 for a raw thread

    def __init__(out self, tid: Int, rec: Int):
        self._tid = tid
        self._rec = rec

    def __init__(out self, *, deinit move: Self):
        self._tid = move._tid
        self._rec = move._rec

    def id(self) -> Int:
        return self._tid

    def join(deinit self) -> JoinResult:
        var raw = join_raw(self._tid)
        if self._rec == 0:
            return JoinResult(True, raw, String())
        var rec = self._rec
        var failed = read_int(_slot(rec, _FAILED)) != 0
        var value = read_int(_slot(rec, _VALUE))
        var err = String()
        if failed:
            var n = read_int(_slot(rec, _ERR_LEN))
            var p = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=read_int(_slot(rec, _ERR_PTR)))
            var bytes = List[UInt8](capacity=n)
            for i in range(n):
                bytes.append(p[unsafe_offset=i])
            err = String(unsafe_from_utf8=Span(bytes))
            external_call["free", NoneType](Int(p))
        _call_thunk(read_int(_slot(rec, _DROP)), rec)
        external_call["free", NoneType](rec)
        return JoinResult(not failed, value, err^)


def spawn_job[F: def() raises -> Int](var f: F) raises -> ThreadHandle:
    """Run `f` on a new thread. A raise inside the job is caught in the thread; `join()` reports it."""
    return spawn_with_stack[F](0, f^)


def spawn_with_stack[F: def() raises -> Int](stack_bytes: Int, var f: F) raises -> ThreadHandle:
    """Like `spawn_job` with a pthread stack of `stack_bytes` (0 keeps the system default)."""
    var env = external_call["malloc", Int](max(size_of[F](), 1))
    Pointer[F, MutUntrackedOrigin](unsafe_from_address=env).unsafe_write(f^)
    var rec = external_call["calloc", Int](_SLOTS, 8)
    var run: _Thunk = _run[F]
    var drop: _Thunk = _drop[F]
    write_int(_slot(rec, _RUN), addr_of(run))
    write_int(_slot(rec, _DROP), addr_of(drop))
    write_int(_slot(rec, _ENV), env)
    var entry: ThreadFn = _trampoline
    try:
        var tid = spawn_raw(addr_of(entry), rec, stack_bytes)
        return ThreadHandle(tid, rec)
    except e:
        _call_thunk(addr_of(drop), rec)
        external_call["free", NoneType](rec)
        raise e^
