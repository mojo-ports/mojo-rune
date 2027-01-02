# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/task/pool.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Thread shell for the task pool (57.17b, extended for 57.18/57.19): worker threads, idle
retirement and linger, hibernation, a tidy hook, spawn reservations, and one lazy timer thread.

Workers are plain pthreads started by `rune_thread.spawn_raw`. Jobs are `Int32` payloads run by one
thin work function chosen at construction, so Mojo 1.3 needs no boxed closures. The policy
decisions come from `pool.mojo` and `pool_timer.mojo`; this file owns the locks, condvars and
thread lifecycle.

Behaviour mirrors upstream `pool.rs`:
- A submit reserves a spawn slot only when idle workers do not cover the queue depth. The thread is
  started outside the state mutex through a `SpawnFn`; a failed spawn rolls back its reservation and
  returns the job unless a live worker took it. A failed cold spawn waits while an in-flight sibling
  spawn might still start a worker.
- Overflow workers (`threads > keep`) retire `linger` after their last job. Under the Default policy,
  kept workers hibernate `keep_idle_exit` after their last job. Under the Explicit policy they never
  expire. A worker runs the tidy hook on exit when it ran work since its last tidy.
- `run_after` queues a delayed job on the single timer thread, which starts lazily, dispatches due
  jobs through the pool, and exits `LINGER` after its last dispatch.

Limits relative to upstream: no catch_unwind (a panicking work function aborts the process), no
replacement worker on startup panic (upstream `TimerGuard::drop_with` is ported as
`timer_guard_drop_with`, but only a direct call runs it, since nothing unwinds), no thread
names, and no process-global pool. Shutdown is explicit: `close` drops pending delayed jobs,
drains the queue, and joins every thread.
"""

from std.memory.alloc import unsafe_alloc
from std.time import perf_counter_ns
from rune_thread.sync import Condvar, Mutex
from rune_thread.thread import ThreadFn, addr_of, spawn_raw, join_raw
from rune_core.task.mod import Tidy, IDLE_NS, IDLE_MIN_GAP_NS
from rune_core.task.pool import (
    KeepPolicy,
    LINGER_NS,
    QueuedJob,
    WORKER_EXIT,
    WORKER_TIDY,
    checked_add_ns,
    next_worker_action,
    remove_job,
    worker_exit_due,
)
from rune_core.task.pool_timer import (
    TIMER_DISPATCH,
    TIMER_RUNNING,
    TIMER_SPAWNING,
    TIMER_SPAWN_EXITED,
    TIMER_STOP,
    TIMER_STOPPED,
    TimerState,
    TimerThread,
    alloc_gen,
    next_timer_action,
    pop_earliest,
    push_delayed,
)

comptime WorkFn = def(Int32) thin -> None
comptime TidyFn = def() thin -> None
# Starts one worker for the pool whose `_Shared` record is at the given address. Returns False if the
# thread could not be created. Tests pass their own version to gate or fail a spawn.
comptime SpawnFn = def(Int) thin -> Bool
comptime _WorkThunk = def(Int32) thin -> None
comptime _TidyThunk = def() thin -> None
# Starts the lazy timer thread for the pool at `addr` under reservation `id`. Returns False if no
# thread was created. Tests pass their own version to gate or fail the timer spawn.
comptime TimerSpawnFn = def(Int, UInt64) thin -> Bool
# Runs on the timer thread before its loop starts (upstream `timer_worker_with_startup`). Tests use it
# to observe that the thread is parked while its reservation is still `Spawning`.
comptime TimerStartFn = def() thin -> None
comptime _TimerStartThunk = def() thin -> None
# Starts a replacement timer thread for the pool at `addr` under reservation `id`, with the
# replacement's `allow_replace` flag (upstream `spawn_timer_thread_with`). Used by
# `timer_guard_drop_with`; tests pass their own version to observe or fail the respawn.
comptime TimerRespawnFn = def(Int, UInt64, Bool) thin -> Bool


def _noop_tidy():
    pass


struct _Shared(Movable):
    """Heap record shared by the owner, every worker and the timer thread. Every field after the
    locks is guarded by `m`, except `timer` and `timer_last`, which are guarded by `timer_m`, and
    `tids`, which is guarded by `tids_m`."""

    var m: Mutex
    var work_cv: Condvar  # workers wait here for jobs, shutdown or retirement changes
    var done_cv: Condvar  # `wait_idle` waits here for completions
    var spawn_cv: Condvar  # failed cold spawns wait here for an in-flight sibling
    var timer_cv: Condvar  # the timer thread waits here for new or earlier delayed jobs
    var timer_m: Mutex
    var tids_m: Mutex
    var tids: List[Int]
    var jobs: List[QueuedJob]
    var next_job_id: UInt64
    var idle: Int
    var threads: Int
    var spawning: Int
    var spawn_waiters: Int
    var keep_policy: KeepPolicy
    var submitted: Int
    var completed: Int
    var shutdown: Bool
    var work: Int  # address of a `WorkFn`
    var tidy_fn: Int  # address of a `TidyFn`
    var has_tidy: Bool
    var linger_ns: UInt64
    var has_keep_idle: Bool
    var keep_idle_ns: UInt64
    var tidy_idle_ns: UInt64
    var tidy_min_gap_ns: UInt64
    var timer: TimerState
    var timer_last: UInt64
    var timer_shutdown: Bool

    def __init__(
        out self,
        work: Int,
        keep_policy: KeepPolicy,
        linger_ns: UInt64,
        has_keep_idle: Bool,
        keep_idle_ns: UInt64,
        tidy_fn: Int,
        has_tidy: Bool,
        tidy_idle_ns: UInt64,
        tidy_min_gap_ns: UInt64,
    ):
        self.m = Mutex()
        self.work_cv = Condvar()
        self.done_cv = Condvar()
        self.spawn_cv = Condvar()
        self.timer_cv = Condvar()
        self.timer_m = Mutex()
        self.tids_m = Mutex()
        self.tids = List[Int]()
        self.jobs = List[QueuedJob]()
        self.next_job_id = 0
        self.idle = 0
        self.threads = 0
        self.spawning = 0
        self.spawn_waiters = 0
        self.keep_policy = keep_policy
        self.submitted = 0
        self.completed = 0
        self.shutdown = False
        self.work = work
        self.tidy_fn = tidy_fn
        self.has_tidy = has_tidy
        self.linger_ns = linger_ns
        self.has_keep_idle = has_keep_idle
        self.keep_idle_ns = keep_idle_ns
        self.tidy_idle_ns = tidy_idle_ns
        self.tidy_min_gap_ns = tidy_min_gap_ns
        self.timer = TimerState()
        self.timer_last = 0
        self.timer_shutdown = False

    def __init__(out self, *, deinit move: Self):
        self.m = move.m^
        self.work_cv = move.work_cv^
        self.done_cv = move.done_cv^
        self.spawn_cv = move.spawn_cv^
        self.timer_cv = move.timer_cv^
        self.timer_m = move.timer_m^
        self.tids_m = move.tids_m^
        self.tids = move.tids^
        self.jobs = move.jobs^
        self.next_job_id = move.next_job_id
        self.idle = move.idle
        self.threads = move.threads
        self.spawning = move.spawning
        self.spawn_waiters = move.spawn_waiters
        self.keep_policy = move.keep_policy
        self.submitted = move.submitted
        self.completed = move.completed
        self.shutdown = move.shutdown
        self.work = move.work
        self.tidy_fn = move.tidy_fn
        self.has_tidy = move.has_tidy
        self.linger_ns = move.linger_ns
        self.has_keep_idle = move.has_keep_idle
        self.keep_idle_ns = move.keep_idle_ns
        self.tidy_idle_ns = move.tidy_idle_ns
        self.tidy_min_gap_ns = move.tidy_min_gap_ns
        self.timer = move.timer^
        self.timer_last = move.timer_last
        self.timer_shutdown = move.timer_shutdown


def _ptr(addr: Int) -> Pointer[_Shared, MutUntrackedOrigin]:
    return Pointer[_Shared, MutUntrackedOrigin](unsafe_from_address=addr)


def _now() -> UInt64:
    return UInt64(perf_counter_ns())


def _keep_idle(sh: Pointer[_Shared, MutUntrackedOrigin]) -> Optional[UInt64]:
    if sh[].has_keep_idle:
        return Optional[UInt64](sh[].keep_idle_ns)
    return None


def _record_tid(sh: Pointer[_Shared, MutUntrackedOrigin], tid: Int):
    sh[].tids_m.lock()
    sh[].tids.append(tid)
    sh[].tids_m.unlock()


def _release_spawning(sh: Pointer[_Shared, MutUntrackedOrigin]):
    """Caller holds `m`. Releases one reserved spawn slot and wakes failed cold spawns if needed."""
    if sh[].spawning > 0:
        sh[].spawning -= 1
    if sh[].threads == 0 and sh[].spawning == 0 and sh[].spawn_waiters > 0:
        sh[].spawn_cv.notify_all()


def _worker(arg: Int) abi("C") -> Int:
    var sh = _ptr(arg)
    var wcell = sh[].work
    var work = Pointer(to=wcell).unsafe_bitcast[_WorkThunk]()[]
    var tcell = sh[].tidy_fn
    var tidy_hook = Pointer(to=tcell).unsafe_bitcast[_TidyThunk]()[]
    sh[].m.lock()
    if sh[].spawning > 0:
        sh[].spawning -= 1
    sh[].threads += 1
    if sh[].spawn_waiters > 0:
        sh[].spawn_cv.notify_all()
    var tidy = Tidy()
    var last_active = _now()
    while True:
        if len(sh[].jobs) > 0:
            var entry = sh[].jobs.pop(0)
            sh[].m.unlock()
            work(entry.payload)
            sh[].m.lock()
            sh[].completed += 1
            sh[].done_cv.notify_all()
            var done_at = _now()
            last_active = done_at
            tidy.on_work_with(done_at, sh[].tidy_idle_ns, sh[].tidy_min_gap_ns)
            continue
        var now = _now()
        var has_tidy = sh[].has_tidy
        var exit_due = worker_exit_due(
            sh[].threads,
            sh[].keep_policy,
            last_active,
            sh[].linger_ns,
            _keep_idle(sh),
        )
        var tidy_due = tidy.due(has_tidy)
        var action = next_worker_action(exit_due, tidy_due, now)
        if sh[].shutdown or action.kind == WORKER_EXIT:
            # The queue is empty here, so no accepted job can be stranded.
            sh[].threads -= 1
            var run_tidy = tidy.take_on_exit(has_tidy)
            sh[].m.unlock()
            if run_tidy:
                tidy_hook()
            return 0
        if action.kind == WORKER_TIDY:
            if tidy.take_due(now, has_tidy):
                sh[].m.unlock()
                tidy_hook()
                sh[].m.lock()
            continue
        sh[].idle += 1
        if action.has_wait:
            _ = sh[].work_cv.wait_timeout(sh[].m, Int(action.wait_ns))
        else:
            sh[].work_cv.wait(sh[].m)
        sh[].idle -= 1


def spawn_worker_thread(addr: Int) -> Bool:
    """The production `SpawnFn`: starts one `_worker` pthread for the pool at `addr`."""
    var entry: ThreadFn = _worker
    try:
        var tid = spawn_raw(addr_of(entry), addr, 0)
        _record_tid(_ptr(addr), tid)
        return True
    except:
        return False


def _try_submit(addr: Int, payload: Int32, spawn: SpawnFn) -> Optional[Int32]:
    """Queues `payload`, reserving a spawn slot when idle workers do not cover the queue depth.
    Returns None when the job is accepted, or Some(payload) when a failed cold spawn rejected it."""
    var sh = _ptr(addr)
    sh[].m.lock()
    var job_id = sh[].next_job_id
    sh[].next_job_id += 1
    sh[].jobs.append(QueuedJob(job_id, payload))
    sh[].submitted += 1
    var notify = sh[].idle > 0
    # Never count unconfirmed spawning slots as capacity: a dependent job must still get a spawn.
    var need_spawn = sh[].idle < len(sh[].jobs)
    if need_spawn:
        sh[].spawning += 1
    sh[].m.unlock()
    if notify:
        sh[].work_cv.notify_one()
    if not need_spawn:
        return None
    if spawn(addr):
        return None
    sh[].m.lock()
    _release_spawning(sh)
    if sh[].threads == 0 and sh[].spawning > 0:
        sh[].spawn_waiters += 1
        while sh[].threads == 0 and sh[].spawning > 0:
            sh[].spawn_cv.wait(sh[].m)
        sh[].spawn_waiters -= 1
    if sh[].threads > 0:
        var notify_after = sh[].idle > 0 and len(sh[].jobs) > 0
        sh[].m.unlock()
        if notify_after:
            sh[].work_cv.notify_one()
        return None
    var rejected = remove_job(sh[].jobs, job_id)
    sh[].submitted -= 1
    sh[].m.unlock()
    return rejected


def try_submit_at(addr: Int, payload: Int32, spawn: SpawnFn) -> Optional[Int32]:
    """`ThreadPool.try_submit` for code that holds only the pool address, such as a running job."""
    return _try_submit(addr, payload, spawn)


def spawn_reserved_detached_with(addr: Int, spawn: SpawnFn) -> Bool:
    """Upstream `spawn_reserved_detached_with`: runs `spawn` for a spawn slot the caller already
    reserved (`spawning` already counts it). A failed spawn releases the reservation and wakes failed
    cold spawns if needed. A successful spawn keeps it: the started worker releases it on start."""
    if spawn(addr):
        return True
    var sh = _ptr(addr)
    sh[].m.lock()
    _release_spawning(sh)
    sh[].m.unlock()
    return False


def state_unlocked_at(addr: Int) -> Bool:
    """True when the state mutex is free, for a spawn step that holds only the pool address."""
    var sh = _ptr(addr)
    if sh[].m.try_lock():
        sh[].m.unlock()
        return True
    return False


def _min_due(t: TimerState) -> Optional[UInt64]:
    if len(t.pending) == 0:
        return None
    var best = t.pending[0].due
    for i in range(1, len(t.pending)):
        if t.pending[i].due < best:
            best = t.pending[i].due
    return Optional[UInt64](best)


def spawn_timer_thread(addr: Int, id: UInt64) -> Bool:
    """The production `TimerSpawnFn`: starts one `_timer_loop` pthread for the pool at `addr`."""
    _ = id
    var entry: ThreadFn = _timer_loop
    try:
        var tid = spawn_raw(addr_of(entry), addr, 0)
        _record_tid(_ptr(addr), tid)
        return True
    except:
        return False


struct _TimerStart(Movable):
    """Heap feed for one startup-hook timer thread: the pool address and the hook's code address.
    The timer thread frees it after reading it."""

    var addr: Int
    var startup: Int

    def __init__(out self, addr: Int, startup: Int):
        self.addr = addr
        self.startup = startup

    def __init__(out self, *, deinit move: Self):
        self.addr = move.addr
        self.startup = move.startup


def spawn_timer_thread_with_startup(addr: Int, id: UInt64, startup: TimerStartFn) -> Bool:
    """Starts the timer thread like `spawn_timer_thread`, running `startup` on it before the loop."""
    _ = id
    var entry: ThreadFn = _timer_loop_startup
    var feed = unsafe_alloc[_TimerStart](1)
    feed.unsafe_write(_TimerStart(addr, addr_of(startup)))
    try:
        var tid = spawn_raw(addr_of(entry), Int(feed), 0)
        _record_tid(_ptr(addr), tid)
        return True
    except:
        feed.unsafe_deinit_pointee()
        feed.unsafe_free()
        return False


def timer_try_kind_at(addr: Int) -> Int:
    """Timer kind at the pool address, or -1 while `timer_m` is held (for a running spawn step)."""
    var sh = _ptr(addr)
    if sh[].timer_m.try_lock():
        var kind = sh[].timer.thread.kind
        sh[].timer_m.unlock()
        return kind
    return -1


def timer_id_at(addr: Int) -> UInt64:
    var sh = _ptr(addr)
    sh[].timer_m.lock()
    var id = sh[].timer.thread.id
    sh[].timer_m.unlock()
    return id


def _run_after_at(
    addr: Int,
    payload: Int32,
    due: UInt64,
    now: UInt64,
    spawn: TimerSpawnFn,
) -> Bool:
    """Upstream `run_after_with`. While the timer is Spawning, callers wait on `timer_cv` without
    holding `timer_m`. A caller that finds Stopped reserves `Spawning(id)`, calls `spawn` with
    `timer_m` released, and on success commits `Running(id)` and queues its job. A failed spawn
    returns to Stopped and wakes waiters, so each one retries under its own reservation. A job is
    queued only after its worker is committed, so a failed spawn never strands a delayed job."""
    var sh = _ptr(addr)
    sh[].timer_m.lock()
    while True:
        var kind = sh[].timer.thread.kind
        if kind == TIMER_RUNNING:
            var mn = _min_due(sh[].timer)
            var notify = not mn or due < mn.value()
            push_delayed(sh[].timer, due, payload)
            sh[].timer_m.unlock()
            if notify:
                sh[].timer_cv.notify_one()
            return True
        if kind == TIMER_STOPPED:
            var id = alloc_gen(sh[].timer)
            sh[].timer.thread = TimerThread(TIMER_SPAWNING, id)
            sh[].timer_last = now
            sh[].timer_m.unlock()
            var ok = spawn(addr, id)
            sh[].timer_m.lock()
            if ok:
                sh[].timer.thread = TimerThread(TIMER_RUNNING, id)
                push_delayed(sh[].timer, due, payload)
                sh[].timer_m.unlock()
                sh[].timer_cv.notify_all()
                return True
            sh[].timer.thread = TimerThread(TIMER_STOPPED, 0)
            sh[].timer_m.unlock()
            sh[].timer_cv.notify_all()
            return False
        # Spawning: park until the reserving caller commits or releases the reservation.
        sh[].timer_cv.wait(sh[].timer_m)


def _release_timer_reservation(sh: Pointer[_Shared, MutUntrackedOrigin], id: UInt64):
    """Upstream `release_spawn_reservation`: `Spawning(id)` or `SpawnExited(id)` returns to Stopped
    and wakes waiters. Any newer reservation is left alone."""
    sh[].timer_m.lock()
    var t = sh[].timer.thread
    var release = (t.kind == TIMER_SPAWNING or t.kind == TIMER_SPAWN_EXITED) and t.id == id
    if release:
        sh[].timer.thread = TimerThread(TIMER_STOPPED, 0)
    sh[].timer_m.unlock()
    if release:
        sh[].timer_cv.notify_all()


def spawn_timer_replacement(addr: Int, id: UInt64, allow_replace: Bool) -> Bool:
    """The production `TimerRespawnFn` (upstream `spawn_timer_thread_with`). `allow_replace` is
    accepted for the signature: this port's timer loop has no unwind guard to arm with it."""
    _ = allow_replace
    return spawn_timer_thread(addr, id)


def timer_guard_drop_with(addr: Int, id: UInt64, armed: Bool, allow_replace: Bool, spawn: TimerRespawnFn):
    """Upstream `TimerGuard::drop_with` for the timer thread registered as `id`.

    Upstream runs it from the guard's Drop when `rune-timer` unwinds. This port does not unwind (a
    panic aborts), so the timer loop never arms a guard; the reconciliation itself is ported and is
    called directly. A disarmed guard does nothing. `Spawning(id)` becomes `SpawnExited(id)`.
    `Running(id)` becomes Stopped, unless `allow_replace` is set and delayed jobs remain: then it
    reserves `Spawning(next_id)`, calls `spawn` with `timer_m` released and `allow_replace` False,
    and commits `Running(next_id)` on success or releases the reservation on failure. A stale `id`
    never touches a newer state."""
    if not armed:
        return
    var sh = _ptr(addr)
    sh[].timer_m.lock()
    var t = sh[].timer.thread
    var replacement: Optional[UInt64] = None
    if t.kind == TIMER_SPAWNING and t.id == id:
        sh[].timer.thread = TimerThread(TIMER_SPAWN_EXITED, id)
    elif t.kind == TIMER_RUNNING and t.id == id:
        if allow_replace and len(sh[].timer.pending) > 0:
            var next_id = alloc_gen(sh[].timer)
            sh[].timer.thread = TimerThread(TIMER_SPAWNING, next_id)
            replacement = next_id
        else:
            sh[].timer.thread = TimerThread(TIMER_STOPPED, 0)
    sh[].timer_m.unlock()
    if not replacement:
        return
    var next_id = replacement.value()
    if not spawn(addr, next_id, False):
        _release_timer_reservation(sh, next_id)
        return
    sh[].timer_m.lock()
    var cur = sh[].timer.thread
    var notify = False
    if cur.kind == TIMER_SPAWNING and cur.id == next_id:
        sh[].timer.thread = TimerThread(TIMER_RUNNING, next_id)
        notify = True
    elif cur.kind == TIMER_SPAWN_EXITED and cur.id == next_id:
        sh[].timer.thread = TimerThread(TIMER_STOPPED, 0)
        notify = True
    sh[].timer_m.unlock()
    if notify:
        sh[].timer_cv.notify_all()


def _timer_loop(arg: Int) abi("C") -> Int:
    """The single lazy timer thread. Holds `timer_m` while dispatching, so `close` (which takes
    `timer_m` before joining) cannot race a dispatch that starts a worker. It first parks while the
    spawner still holds `Spawning`, so linger cannot retire it before `Running` is committed."""
    var sh = _ptr(arg)
    sh[].timer_m.lock()
    while sh[].timer.thread.kind == TIMER_SPAWNING:
        sh[].timer_cv.wait(sh[].timer_m)
    if sh[].timer.thread.kind != TIMER_RUNNING:
        # The reservation was released or exited (upstream: an orphaned startup returns at once).
        sh[].timer_m.unlock()
        return 0
    while True:
        if sh[].timer_shutdown:
            break
        var now = _now()
        var next_due = _min_due(sh[].timer)
        var linger: Optional[UInt64] = None
        if len(sh[].timer.pending) == 0:
            var lingered = checked_add_ns(sh[].timer_last, sh[].linger_ns)
            # An overflowed linger deadline leaves `linger` None, so the timer waits LINGER_NS.
            if lingered:
                linger = lingered
        var action = next_timer_action(next_due, now, linger)
        if action.kind == TIMER_DISPATCH:
            var job = pop_earliest(sh[].timer).value()
            sh[].timer_last = now
            _ = _try_submit(arg, job.payload, spawn_worker_thread)
            continue
        if action.kind == TIMER_STOP:
            break
        _ = sh[].timer_cv.wait_timeout(sh[].timer_m, Int(action.wait_ns))
    sh[].timer.thread = TimerThread(TIMER_STOPPED, 0)
    sh[].timer_m.unlock()
    return 0


def _timer_loop_startup(arg: Int) abi("C") -> Int:
    """Timer thread entry for `spawn_timer_thread_with_startup`: runs the hook, then `_timer_loop`."""
    var feed = Pointer[_TimerStart, MutUntrackedOrigin](unsafe_from_address=arg)
    var addr = feed[].addr
    var hcell = feed[].startup
    feed.unsafe_deinit_pointee()
    feed.unsafe_free()
    var startup = Pointer(to=hcell).unsafe_bitcast[_TimerStartThunk]()[]
    startup()
    return _timer_loop(addr)


struct ThreadPool(Movable):
    """Owner handle. Workers start lazily when a submit finds too few idle workers."""

    var _shared: Pointer[_Shared, MutUntrackedOrigin]

    def __init__(out self, work: WorkFn, workers: Int) raises:
        """Explicit floor of `workers` (upstream `KeepPolicy::Explicit`), linger `LINGER_NS`, no tidy."""
        var noop: TidyFn = _noop_tidy
        self._shared = unsafe_alloc[_Shared](1)
        self._shared.unsafe_write(
            _Shared(
                addr_of(work),
                KeepPolicy(True, workers),
                LINGER_NS,
                False,
                0,
                addr_of(noop),
                False,
                IDLE_NS,
                IDLE_MIN_GAP_NS,
            )
        )

    def __init__(
        out self,
        work: WorkFn,
        keep_policy: KeepPolicy,
        linger_ns: UInt64,
        has_keep_idle: Bool,
        keep_idle_ns: UInt64,
        tidy: TidyFn,
        has_tidy: Bool,
        tidy_idle_ns: UInt64,
        tidy_min_gap_ns: UInt64,
    ):
        self._shared = unsafe_alloc[_Shared](1)
        self._shared.unsafe_write(
            _Shared(
                addr_of(work),
                keep_policy,
                linger_ns,
                has_keep_idle,
                keep_idle_ns,
                addr_of(tidy),
                has_tidy,
                tidy_idle_ns,
                tidy_min_gap_ns,
            )
        )

    def __init__(out self, *, deinit move: Self):
        self._shared = move._shared

    def submit(self, payload: Int32):
        _ = _try_submit(Int(self._shared), payload, spawn_worker_thread)

    def try_submit(self, payload: Int32, spawn: SpawnFn) -> Optional[Int32]:
        """Submits with a caller-supplied spawn step. Some(payload) means the job was rejected."""
        return _try_submit(Int(self._shared), payload, spawn)

    def reserve_spawn(self):
        """Takes one spawn slot without starting a thread (upstream tests assign `spawning += 1`)."""
        self._shared[].m.lock()
        self._shared[].spawning += 1
        self._shared[].m.unlock()

    def spawn_reserved_detached(self, spawn: SpawnFn) -> Bool:
        """Runs `spawn` for a slot taken with `reserve_spawn`. False releases the slot."""
        return spawn_reserved_detached_with(Int(self._shared), spawn)

    def run_after(self, delay_ns: UInt64, payload: Int32) -> Bool:
        """Queues `payload` to run after `delay_ns`. False if the deadline overflows the clock or
        the timer thread could not start."""
        return self.run_after_with(delay_ns, payload, spawn_timer_thread)

    def run_after_with(self, delay_ns: UInt64, payload: Int32, spawn: TimerSpawnFn) -> Bool:
        """`run_after` with a caller-supplied timer spawn step (upstream `run_after_with`)."""
        if delay_ns == 0:
            self.submit(payload)
            return True
        var now = _now()
        var due = checked_add_ns(now, delay_ns)
        if not due:
            return False
        return _run_after_at(Int(self._shared), payload, due.value(), now, spawn)

    def timer_try_kind(self) -> Int:
        """The timer thread kind, or -1 while `timer_m` is held (upstream `try_lock` failing)."""
        return timer_try_kind_at(Int(self._shared))

    def timer_id(self) -> UInt64:
        return timer_id_at(Int(self._shared))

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

    def threads(self) -> Int:
        """Live workers plus reserved spawn slots (upstream `threads()`)."""
        self._shared[].m.lock()
        var n = self._shared[].threads + self._shared[].spawning
        self._shared[].m.unlock()
        return n

    def counts(self) -> Tuple[Int, Int, Int, Int]:
        """(threads, spawning, queued jobs, spawn waiters), as upstream's test `counts()`."""
        self._shared[].m.lock()
        var out = (
            self._shared[].threads,
            self._shared[].spawning,
            len(self._shared[].jobs),
            self._shared[].spawn_waiters,
        )
        self._shared[].m.unlock()
        return out

    def address(self) -> Int:
        """The shared record's address, for `try_submit_at` and the `SpawnFn` argument."""
        return Int(self._shared)

    def idle(self) -> Int:
        self._shared[].m.lock()
        var n = self._shared[].idle
        self._shared[].m.unlock()
        return n

    def keep(self) -> Int:
        self._shared[].m.lock()
        var k = self._shared[].keep_policy.keep
        self._shared[].m.unlock()
        return k

    def set_keep(self, keep: Int):
        """Switches to the Explicit policy with floor `keep`. An unchanged policy is a no-op."""
        self._shared[].m.lock()
        var next = KeepPolicy(True, keep)
        if self._shared[].keep_policy == next:
            self._shared[].m.unlock()
            return
        self._shared[].keep_policy = next
        var notify = self._shared[].idle > 0
        self._shared[].m.unlock()
        if notify:
            self._shared[].work_cv.notify_all()

    def wake_all(self):
        """Wakes every waiting worker without changing any state (upstream test helper)."""
        self._shared[].m.lock()
        self._shared[].work_cv.notify_all()
        self._shared[].m.unlock()

    def state_unlocked(self) -> Bool:
        """True when the state mutex is free (upstream `pool.state.try_lock().is_ok()`)."""
        if self._shared[].m.try_lock():
            self._shared[].m.unlock()
            return True
        return False

    def timer_running(self) -> Bool:
        self._shared[].timer_m.lock()
        var running = self._shared[].timer.thread.kind == TIMER_RUNNING
        self._shared[].timer_m.unlock()
        return running

    def pending_timers(self) -> Int:
        self._shared[].timer_m.lock()
        var n = len(self._shared[].timer.pending)
        self._shared[].timer_m.unlock()
        return n

    def timer_kind(self) -> Int:
        """The timer thread kind, waiting for `timer_m` (upstream `lock_timer().thread`)."""
        self._shared[].timer_m.lock()
        var kind = self._shared[].timer.thread.kind
        self._shared[].timer_m.unlock()
        return kind

    def set_timer_thread(self, kind: Int, id: UInt64):
        """Overwrites the timer thread state (upstream tests assign `lock_timer().thread`)."""
        self._shared[].timer_m.lock()
        self._shared[].timer.thread = TimerThread(kind, id)
        self._shared[].timer_m.unlock()

    def set_timer_next_gen(self, next_gen: UInt64):
        self._shared[].timer_m.lock()
        self._shared[].timer.next_gen = next_gen
        self._shared[].timer_m.unlock()

    def push_timer(self, delay_ns: UInt64, payload: Int32):
        """Queues a delayed job without starting a timer thread (upstream tests call `push_delayed`)."""
        var due = _now() + delay_ns
        self._shared[].timer_m.lock()
        push_delayed(self._shared[].timer, due, payload)
        self._shared[].timer_m.unlock()

    def clear_timers(self):
        self._shared[].timer_m.lock()
        self._shared[].timer.pending.clear()
        self._shared[].timer_m.unlock()

    def timer_guard_drop_with(self, id: UInt64, armed: Bool, allow_replace: Bool, spawn: TimerRespawnFn):
        """`timer_guard_drop_with` for this pool (upstream `TimerGuard { id, state }.drop_with`)."""
        timer_guard_drop_with(Int(self._shared), id, armed, allow_replace, spawn)

    def close(deinit self):
        """Drops pending delayed jobs, drains the queue, stops the workers and joins every thread,
        then frees the shared record."""
        var sh = self._shared
        sh[].timer_m.lock()
        sh[].timer_shutdown = True
        sh[].timer_m.unlock()
        sh[].timer_cv.notify_all()
        sh[].m.lock()
        sh[].shutdown = True
        sh[].m.unlock()
        sh[].work_cv.notify_all()
        while True:
            sh[].tids_m.lock()
            if len(sh[].tids) == 0:
                sh[].tids_m.unlock()
                break
            var tid = sh[].tids.pop()
            sh[].tids_m.unlock()
            _ = join_raw(tid)
        sh.unsafe_deinit_pointee()
        sh.unsafe_free()
