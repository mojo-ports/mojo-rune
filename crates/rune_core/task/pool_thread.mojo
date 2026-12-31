# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/task/pool.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Thread shell for the task pool (57.17b): worker threads over the policy state in `pool.mojo`.

Workers are plain pthreads started by `rune_thread.spawn_raw`. Jobs are `Int32` payloads (see
`pool.mojo`), run by one thin work function chosen at construction. Mojo 1.3 has no boxed
closures on the queue, so the caller supplies `def(Int32) thin -> None` instead of `Box<dyn FnOnce>`.

Limits relative to upstream: no idle-linger exit or tidy timer (those need the timer thread and
`task::idle`), no replacement-worker spawn on panic, and a worker that panics in the work
function aborts the process. Shutdown is explicit: call `close` on the owner's thread.
"""

from std.memory.alloc import unsafe_alloc
from rune_thread.sync import Condvar, Mutex
from rune_thread.thread import ThreadFn, addr_of, spawn_raw, join_raw
from rune_core.task.pool import State, KeepPolicy, remove_job

comptime WorkFn = def(Int32) thin -> None
comptime _WorkThunk = def(Int32) thin -> None


struct _Shared(Movable):
    """Heap record shared by the owner and every worker. Fields after `m` are guarded by `m`."""

    var m: Mutex
    var work_cv: Condvar  # workers wait here for jobs or shutdown
    var done_cv: Condvar  # `wait_idle` waits here for completions
    var state: State
    var work: Int  # address of a `WorkFn`
    var submitted: Int
    var completed: Int
    var shutdown: Bool

    def __init__(out self, work: Int):
        self.m = Mutex()
        self.work_cv = Condvar()
        self.done_cv = Condvar()
        self.state = State(KeepPolicy(True, 0))
        self.work = work
        self.submitted = 0
        self.completed = 0
        self.shutdown = False

    def __init__(out self, *, deinit move: Self):
        self.m = move.m^
        self.work_cv = move.work_cv^
        self.done_cv = move.done_cv^
        self.state = move.state^
        self.work = move.work
        self.submitted = move.submitted
        self.completed = move.completed
        self.shutdown = move.shutdown


def _worker(arg: Int) abi("C") -> Int:
    var sh = Pointer[_Shared, MutUntrackedOrigin](unsafe_from_address=arg)
    var cell = sh[].work
    var work = Pointer(to=cell).unsafe_bitcast[_WorkThunk]()[]
    sh[].m.lock()
    while True:
        if len(sh[].state.jobs) > 0:
            var id = sh[].state.jobs[0].id
            var payload = remove_job(sh[].state.jobs, id).value()
            sh[].m.unlock()
            work(payload)
            sh[].m.lock()
            sh[].completed += 1
            sh[].done_cv.notify_all()
        elif sh[].shutdown:
            sh[].m.unlock()
            return 0
        else:
            sh[].work_cv.wait(sh[].m)


struct ThreadPool(Movable):
    """Owner handle: `workers` threads running `work` over submitted `Int32` payloads."""

    var _shared: Pointer[_Shared, MutUntrackedOrigin]
    var _tids: List[Int]

    def __init__(out self, work: WorkFn, workers: Int) raises:
        var fnaddr = addr_of(work)
        self._shared = unsafe_alloc[_Shared](1)
        self._shared.unsafe_write(_Shared(fnaddr))
        self._tids = List[Int]()
        var entry: ThreadFn = _worker
        var arg = Int(self._shared)
        for _ in range(workers):
            self._tids.append(spawn_raw(addr_of(entry), arg, 0))

    def __init__(out self, *, deinit move: Self):
        self._shared = move._shared
        self._tids = move._tids^

    def submit(self, payload: Int32):
        self._shared[].m.lock()
        _ = self._shared[].state.enqueue(payload)
        self._shared[].submitted += 1
        self._shared[].m.unlock()
        self._shared[].work_cv.notify_one()

    def wait_idle(self):
        """Blocks until every job submitted so far has finished."""
        self._shared[].m.lock()
        while self._shared[].completed < self._shared[].submitted:
            self._shared[].done_cv.wait(self._shared[].m)
        self._shared[].m.unlock()

    def completed(self) -> Int:
        self._shared[].m.lock()
        var n = self._shared[].completed
        self._shared[].m.unlock()
        return n

    def close(deinit self):
        """Drains the queue, stops the workers and joins them, then frees the shared record."""
        self._shared[].m.lock()
        self._shared[].shutdown = True
        self._shared[].m.unlock()
        self._shared[].work_cv.notify_all()
        for tid in self._tids:
            _ = join_raw(tid)
        self._shared.unsafe_deinit_pointee()
        self._shared.unsafe_free()
