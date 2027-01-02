# Thread-based scenarios from upstream task/pool_spawn_tests.rs (57.18), ported on the rune_thread
# pool shell. A spawn step is a `SpawnFn` over the pool's shared-record address, so a scenario gates
# or fails a spawn by passing its own step to `try_submit`.
# Ported: concurrent cold spawns overlap outside the state mutex; a first worker runs while a second
# spawn is in flight; failed cold spawns return each job and strand none; a failed spawn succeeds
# when a sibling starts; a failed spawn with a live worker keeps the job queued; a dependent job
# completes after a prior in-flight spawn fails; an idle worker suppresses a spawn while an
# unproven cold spawn does not; and the concurrent multi-thread cold burst.
# Also ported: detached_replacement_spawn_runs_unlocked_and_rolls_back (its catch_unwind block is
# left out).
# Skipped (need unwinding or catch_unwind): panicking_spawn_rolls_back_reservation_and_drops_job_
# outside_mutex, startup_panic_in_sole_
# worker_spawns_replacement_for_accepted_job, startup_panic_in_replacement_worker_does_not_loop_
# and_wakes_waiter.
# Every wait is bounded by a timeout. Global state is touched on the main thread before any worker
# starts (rune_thread G1 rule).
from std.memory.alloc import unsafe_alloc
from std.testing import TestSuite, assert_equal, assert_true
from std.time import perf_counter_ns
from rune_thread.global_state import Global
from rune_thread.key import sleep_ns
from rune_thread.sync import Condvar, Mutex
from rune_thread.thread import ThreadFn, addr_of, spawn_raw, join_raw
from rune_core.task.pool import KeepPolicy
from rune_core.task.pool_thread import (
    ThreadPool,
    TidyFn,
    WorkFn,
    spawn_worker_thread,
    state_unlocked_at,
    try_submit_at,
)
from rune_core.task.mod import IDLE_NS, IDLE_MIN_GAP_NS


struct Sum(Defaultable, Movable):
    var m: Mutex  # guards the fields below
    var total: Int
    var count: Int

    def __init__(out self):
        self.m = Mutex()
        self.total = 0
        self.count = 0

    def __init__(out self, *, deinit move: Self):
        self.m = move.m^
        self.total = move.total
        self.count = move.count


comptime SumG = Global["rune_core.test.task_pool_spawn.sum", Sum]


def add_payload(p: Int32):
    var s = SumG.get()
    s[].m.lock()
    s[].total += Int(p)
    s[].count += 1
    s[].m.unlock()


struct Gate(Defaultable, Movable):
    """Shared scenario state. Every field is guarded by `m`."""

    var m: Mutex
    var cv: Condvar
    var arrived: Int  # spawn steps that have started
    var release_spawn: Bool  # opens every gated spawn step
    var ran_mask: Int  # bit p is set when a job with payload p ran
    var rejected_mask: Int  # bit p is set when try_submit rejected payload p
    var busy_started: Bool
    var busy_release: Bool
    var spawned_extra: Bool  # a spawn step was reached by a submit that must not need one
    var handle_addr: Int  # shared-record address recorded by a spawn step that defers its thread
    var detached_unlocked: Bool  # the state mutex was free inside the detached spawn step

    def __init__(out self):
        self.m = Mutex()
        self.cv = Condvar()
        self.arrived = 0
        self.release_spawn = False
        self.ran_mask = 0
        self.rejected_mask = 0
        self.busy_started = False
        self.busy_release = False
        self.spawned_extra = False
        self.handle_addr = 0
        self.detached_unlocked = False

    def __init__(out self, *, deinit move: Self):
        self.m = move.m^
        self.cv = move.cv^
        self.arrived = move.arrived
        self.release_spawn = move.release_spawn
        self.ran_mask = move.ran_mask
        self.rejected_mask = move.rejected_mask
        self.busy_started = move.busy_started
        self.busy_release = move.busy_release
        self.spawned_extra = move.spawned_extra
        self.handle_addr = move.handle_addr
        self.detached_unlocked = move.detached_unlocked


comptime GateG = Global["rune_core.test.task_pool_spawn.gate", Gate]
comptime JOB_A: Int32 = 3  # submits JOB_B from inside its own job, then waits for it
comptime JOB_B: Int32 = 4
comptime JOB_BUSY: Int32 = 10  # blocks until the test releases it
comptime _TIMEOUT_MS = 5000


def _now() -> UInt64:
    return UInt64(perf_counter_ns())


def _ms(n: Int) -> UInt64:
    return UInt64(n) * 1_000_000


def _noop_tidy():
    pass


def gate_work(p: Int32):
    var g = GateG.get()
    if p == JOB_BUSY:
        g[].m.lock()
        g[].busy_started = True
        g[].cv.notify_all()
        var deadline = _now() + _ms(_TIMEOUT_MS)
        while not g[].busy_release and _now() < deadline:
            _ = g[].cv.wait_timeout(g[].m, 5_000_000)
        g[].m.unlock()
        return
    if p == JOB_A:
        # Only the dependent-job scenario submits from inside a job; its pool address is in `handle_addr`
        # because `spawn_b_record` stores the shared-record address it is given.
        # A rejected B shows up as B never running, which the test's wait_ran reports.
        _ = try_submit_at(_read_handle(), JOB_B, spawn_b_record)
        var deadline = _now() + _ms(_TIMEOUT_MS)
        while probe_ran(JOB_B) == 0 and _now() < deadline:
            sleep_ns(2_000_000)
    g[].m.lock()
    g[].ran_mask = g[].ran_mask | (1 << Int(p))
    g[].cv.notify_all()
    g[].m.unlock()


def _read_handle() -> Int:
    var g = GateG.get()
    g[].m.lock()
    var h = g[].handle_addr
    g[].m.unlock()
    return h


def probe_ran(p: Int32) -> Int:
    var g = GateG.get()
    g[].m.lock()
    var bit = (g[].ran_mask >> Int(p)) & 1
    g[].m.unlock()
    return bit


def wait_ran(p: Int32, timeout_ms: Int) -> Bool:
    var deadline = _now() + _ms(timeout_ms)
    while probe_ran(p) == 0:
        if _now() >= deadline:
            return False
        sleep_ns(2_000_000)
    return True


def wait_arrived(n: Int, timeout_ms: Int) -> Bool:
    var g = GateG.get()
    var deadline = _now() + _ms(timeout_ms)
    while True:
        g[].m.lock()
        var a = g[].arrived
        g[].m.unlock()
        if a >= n:
            return True
        if _now() >= deadline:
            return False
        sleep_ns(2_000_000)


def wait_counts(pool: ThreadPool, threads: Int, spawning: Int, jobs: Int, waiters: Int, timeout_ms: Int) -> Bool:
    var deadline = _now() + _ms(timeout_ms)
    while True:
        var c = pool.counts()
        if c[0] == threads and c[1] == spawning and c[2] == jobs and c[3] == waiters:
            return True
        if _now() >= deadline:
            return False
        sleep_ns(2_000_000)


def wait_completed(pool: ThreadPool, n: Int, timeout_ms: Int) -> Bool:
    var deadline = _now() + _ms(timeout_ms)
    while pool.completed() < n:
        if _now() >= deadline:
            return False
        sleep_ns(2_000_000)
    return True


def _arrive(g: Pointer[Gate, MutUntrackedOrigin]):
    g[].m.lock()
    g[].arrived += 1
    g[].cv.notify_all()
    g[].m.unlock()


def _park_until_released(g: Pointer[Gate, MutUntrackedOrigin]):
    g[].m.lock()
    var deadline = _now() + _ms(_TIMEOUT_MS)
    while not g[].release_spawn and _now() < deadline:
        _ = g[].cv.wait_timeout(g[].m, 5_000_000)
    g[].m.unlock()


def gated_spawn(addr: Int) -> Bool:
    """Arrives, parks until the test opens the gate, then starts a real worker."""
    var g = GateG.get()
    _arrive(g)
    _park_until_released(g)
    return spawn_worker_thread(addr)


def gate_fail(addr: Int) -> Bool:
    """Arrives, parks until the test opens the gate, then fails the spawn."""
    var g = GateG.get()
    _arrive(g)
    _park_until_released(g)
    return False


def fail_now(addr: Int) -> Bool:
    """Arrives and fails the spawn at once."""
    _arrive(GateG.get())
    return False


def detached_fail_spawn(addr: Int) -> Bool:
    """Records whether the state mutex is free while a detached spawn runs, then fails it."""
    var unlocked = state_unlocked_at(addr)
    var g = GateG.get()
    g[].m.lock()
    g[].detached_unlocked = unlocked
    g[].m.unlock()
    return False


def record_only(addr: Int) -> Bool:
    """Accepts the spawn but starts no thread; the test starts the worker later."""
    var g = GateG.get()
    g[].m.lock()
    g[].handle_addr = addr
    g[].m.unlock()
    return True


def spawn_b_record(addr: Int) -> Bool:
    """Records the deferred dependent job's pool address and flags that its spawn was reached."""
    var g = GateG.get()
    g[].m.lock()
    g[].handle_addr = addr
    g[].spawned_extra = True
    g[].m.unlock()
    return True


def flag_spawn(addr: Int) -> Bool:
    var g = GateG.get()
    g[].m.lock()
    g[].spawned_extra = True
    g[].m.unlock()
    return spawn_worker_thread(addr)


def _reset_gate():
    var g = GateG.get()
    g[].m.lock()
    g[].arrived = 0
    g[].release_spawn = False
    g[].ran_mask = 0
    g[].rejected_mask = 0
    g[].busy_started = False
    g[].busy_release = False
    g[].spawned_extra = False
    g[].handle_addr = 0
    g[].m.unlock()


def _open_spawn_gate():
    var g = GateG.get()
    g[].m.lock()
    g[].release_spawn = True
    g[].cv.notify_all()
    g[].m.unlock()


def _open_busy_gate():
    var g = GateG.get()
    g[].m.lock()
    g[].busy_release = True
    g[].cv.notify_all()
    g[].m.unlock()


def _wait_busy_started(timeout_ms: Int) -> Bool:
    var g = GateG.get()
    var deadline = _now() + _ms(timeout_ms)
    while True:
        g[].m.lock()
        var s = g[].busy_started
        g[].m.unlock()
        if s:
            return True
        if _now() >= deadline:
            return False
        sleep_ns(2_000_000)


def _wait_spawned_extra(timeout_ms: Int) -> Bool:
    var g = GateG.get()
    var deadline = _now() + _ms(timeout_ms)
    while True:
        g[].m.lock()
        var s = g[].spawned_extra
        g[].m.unlock()
        if s:
            return True
        if _now() >= deadline:
            return False
        sleep_ns(2_000_000)


def _gate_rejected() -> Int:
    var g = GateG.get()
    g[].m.lock()
    var r = g[].rejected_mask
    g[].m.unlock()
    return r


def _gate_spawned_extra() -> Bool:
    var g = GateG.get()
    g[].m.lock()
    var s = g[].spawned_extra
    g[].m.unlock()
    return s


def _gate_handle() -> Int:
    return _read_handle()


def _gate_ran_mask() -> Int:
    var g = GateG.get()
    g[].m.lock()
    var r = g[].ran_mask
    g[].m.unlock()
    return r


def _gate_pool(work: WorkFn, keep: Int, linger_ms: Int) raises -> ThreadPool:
    var noop: TidyFn = _noop_tidy
    return ThreadPool(
        work,
        KeepPolicy(True, keep),
        _ms(linger_ms),
        False,
        UInt64(0),
        noop,
        False,
        IDLE_NS,
        IDLE_MIN_GAP_NS,
    )


struct _Feed(Movable):
    """One cold-spawn submitter's inputs: the pool's shared-record address, its payload, and which
    spawn step to use (0 gated_spawn, 1 gate_fail, 2 fail_now). A rejected payload is recorded."""

    var pool: Int
    var payload: Int32
    var mode: Int

    def __init__(out self, pool: Int, payload: Int32, mode: Int):
        self.pool = pool
        self.payload = payload
        self.mode = mode

    def __init__(out self, *, deinit move: Self):
        self.pool = move.pool
        self.payload = move.payload
        self.mode = move.mode


def _one_submit(arg: Int) abi("C") -> Int:
    var feed = Pointer[_Feed, MutUntrackedOrigin](unsafe_from_address=arg)
    var pool = feed[].pool
    var payload = feed[].payload
    var mode = feed[].mode
    feed.unsafe_deinit_pointee()
    feed.unsafe_free()
    var rej: Optional[Int32]
    if mode == 0:
        rej = try_submit_at(pool, payload, gated_spawn)
    elif mode == 1:
        rej = try_submit_at(pool, payload, gate_fail)
    else:
        rej = try_submit_at(pool, payload, fail_now)
    if rej:
        var g = GateG.get()
        g[].m.lock()
        g[].rejected_mask = g[].rejected_mask | (1 << Int(payload))
        g[].m.unlock()
    return 0


def _start_submitter(pool: Int, payload: Int32, mode: Int) raises -> Int:
    """Starts a submitter thread. The heap feed is freed by the thread after it reads its inputs."""
    var feed = unsafe_alloc[_Feed](1)
    feed.unsafe_write(_Feed(pool, payload, mode))
    var entry: ThreadFn = _one_submit
    return spawn_raw(addr_of(entry), Int(feed), 0)


struct _BurstFeed(Movable):
    var pool: Int  # address of the ThreadPool value
    var base: Int32
    var count: Int

    def __init__(out self, pool: Int, base: Int32, count: Int):
        self.pool = pool
        self.base = base
        self.count = count

    def __init__(out self, *, deinit move: Self):
        self.pool = move.pool
        self.base = move.base
        self.count = move.count


def _burst_submitter(arg: Int) abi("C") -> Int:
    var feed = Pointer[_BurstFeed, MutUntrackedOrigin](unsafe_from_address=arg)
    var pool = Pointer[ThreadPool, MutUntrackedOrigin](unsafe_from_address=feed[].pool)
    for j in range(feed[].count):
        pool[].submit(feed[].base + Int32(j))
    return 0


def test_concurrent_submitters_run_every_job_once_and_drain() raises:
    _ = SumG.get()
    comptime SUBMITTERS = 6
    comptime PER_THREAD = 12
    comptime JOBS = SUBMITTERS * PER_THREAD

    var work: WorkFn = add_payload
    var pool = ThreadPool(work, 2)
    var pool_addr = Int(Pointer(to=pool))

    var feed_cell = unsafe_alloc[_BurstFeed](SUBMITTERS)
    for t in range(SUBMITTERS):
        feed_cell.unsafe_offset(t).unsafe_write(_BurstFeed(pool_addr, Int32(t * PER_THREAD), PER_THREAD))

    var entry: ThreadFn = _burst_submitter
    var tids = List[Int]()
    for t in range(SUBMITTERS):
        tids.append(spawn_raw(addr_of(entry), Int(feed_cell.unsafe_offset(t)), 0))
    for tid in tids:
        _ = join_raw(tid)

    assert_true(wait_completed(pool, JOBS, _TIMEOUT_MS))
    var s = SumG.get()
    s[].m.lock()
    assert_equal(s[].count, JOBS)
    assert_equal(s[].total, JOBS * (JOBS - 1) // 2)
    s[].m.unlock()

    pool^.close()
    feed_cell.unsafe_free()


def test_concurrent_cold_spawns_overlap_without_holding_pool_mutex() raises:
    _reset_gate()
    var pool = _gate_pool(gate_work, 0, 20)
    var addr = pool.address()
    var tid_a = _start_submitter(addr, 1, 0)
    var tid_b = _start_submitter(addr, 2, 0)
    var tid_c = _start_submitter(addr, 5, 0)

    # All three spawns are in flight at once, each parked outside the state mutex.
    assert_true(wait_arrived(3, _TIMEOUT_MS), "three cold spawns should overlap")
    assert_true(pool.state_unlocked(), "pool state must stay unlocked while spawns are in flight")
    assert_true(wait_counts(pool, 0, 3, 3, 0, _TIMEOUT_MS))
    _open_spawn_gate()
    _ = join_raw(tid_a)
    _ = join_raw(tid_b)
    _ = join_raw(tid_c)

    assert_true(wait_ran(1, _TIMEOUT_MS) and wait_ran(2, _TIMEOUT_MS) and wait_ran(5, _TIMEOUT_MS))
    assert_true(wait_counts(pool, 0, 0, 0, 0, _TIMEOUT_MS))
    pool^.close()


def test_first_worker_runs_while_second_spawn_is_in_flight() raises:
    _reset_gate()
    var pool = _gate_pool(gate_work, 0, 20)
    var addr = pool.address()

    # The first spawn accepts the job and records its worker handle without starting a thread.
    assert_true(not pool.try_submit(1, record_only))
    assert_equal(_gate_handle(), addr)

    # The second cold submit parks inside its spawn step.
    var tid = _start_submitter(addr, 2, 0)
    assert_true(wait_arrived(1, _TIMEOUT_MS), "second spawn entered")

    # Start the first worker while the second caller is still in its spawn step.
    assert_true(spawn_worker_thread(_gate_handle()))
    assert_true(wait_ran(1, _TIMEOUT_MS), "first worker must run while second spawn is in flight")

    _open_spawn_gate()
    _ = join_raw(tid)
    assert_true(wait_ran(2, _TIMEOUT_MS))
    assert_true(wait_counts(pool, 0, 0, 0, 0, _TIMEOUT_MS))
    pool^.close()


def test_concurrent_cold_spawn_failures_return_each_callers_own_job_and_strand_none() raises:
    _reset_gate()
    var pool = _gate_pool(gate_work, 0, 20)
    var addr = pool.address()  # gate_fail: parks, then fails  # fail_now: fails at once
    var tid_a = _start_submitter(addr, 1, 1)
    var tid_b = _start_submitter(addr, 2, 2)

    assert_true(wait_arrived(2, _TIMEOUT_MS), "both failing spawns entered")
    # The failed sibling waits for the in-flight spawn rather than rejecting at once.
    assert_true(wait_counts(pool, 0, 1, 2, 1, _TIMEOUT_MS), "expected failed sibling to wait")
    _open_spawn_gate()
    _ = join_raw(tid_a)
    _ = join_raw(tid_b)

    # Each caller gets its own job back, and nothing ran.
    assert_equal(_gate_rejected(), 0b110)
    assert_equal(_gate_ran_mask(), 0)
    assert_true(wait_counts(pool, 0, 0, 0, 0, _TIMEOUT_MS))

    pool.submit(7)
    assert_true(wait_ran(7, _TIMEOUT_MS))
    assert_true(wait_counts(pool, 0, 0, 0, 0, _TIMEOUT_MS))
    pool^.close()


def test_failed_cold_spawn_succeeds_when_sibling_in_flight_spawn_starts() raises:
    _reset_gate()
    var pool = _gate_pool(gate_work, 0, 20)
    var addr = pool.address()  # gated_spawn: parks, then starts a worker  # fail_now
    var tid_a = _start_submitter(addr, 1, 0)
    var tid_b = _start_submitter(addr, 2, 2)

    assert_true(wait_arrived(2, _TIMEOUT_MS), "both sibling spawns entered")
    assert_true(wait_counts(pool, 0, 1, 2, 1, _TIMEOUT_MS))
    _open_spawn_gate()
    _ = join_raw(tid_a)
    _ = join_raw(tid_b)

    # Job B stays queued and runs once the sibling worker starts.
    assert_equal(_gate_rejected(), 0)
    assert_true(wait_ran(1, _TIMEOUT_MS) and wait_ran(2, _TIMEOUT_MS))
    assert_true(wait_counts(pool, 0, 0, 0, 0, _TIMEOUT_MS))
    pool^.close()


def test_failed_spawn_with_live_worker_keeps_job_queued_without_blocking() raises:
    _reset_gate()
    var pool = _gate_pool(gate_work, 0, 20)
    pool.submit(JOB_BUSY)
    assert_true(_wait_busy_started(_TIMEOUT_MS), "busy worker started")

    # The busy worker is alive, so the failed spawn keeps the job queued without blocking.
    assert_true(not pool.try_submit(2, fail_now))
    _open_busy_gate()
    assert_true(wait_ran(2, _TIMEOUT_MS))
    assert_true(wait_counts(pool, 0, 0, 0, 0, _TIMEOUT_MS))
    pool^.close()


def test_detached_replacement_spawn_runs_unlocked_and_rolls_back() raises:
    _reset_gate()
    var pool = _gate_pool(gate_work, 0, 20)
    pool.reserve_spawn()
    assert_true(not pool.spawn_reserved_detached(detached_fail_spawn))
    var g = GateG.get()
    g[].m.lock()
    var unlocked = g[].detached_unlocked
    g[].m.unlock()
    assert_true(unlocked, "state mutex is free while the detached spawn runs")
    assert_true(wait_counts(pool, 0, 0, 0, 0, _TIMEOUT_MS), "failed detached spawn released its slot")

    pool.reserve_spawn()
    assert_true(pool.spawn_reserved_detached(spawn_worker_thread))
    assert_true(wait_counts(pool, 0, 0, 0, 0, _TIMEOUT_MS), "started detached worker exits after linger")
    pool^.close()


def test_dependent_job_spawns_and_completes_when_prior_in_flight_spawn_fails() raises:
    _reset_gate()
    var pool = _gate_pool(gate_work, 0, 20)
    var addr = pool.address()
    # Job A reads the pool address from the gate, so the gate holds the shared-record address first.
    var g = GateG.get()
    g[].m.lock()
    g[].handle_addr = addr
    g[].m.unlock()

    # w0 occupies the only worker so job A's spawn stays in flight.
    pool.submit(JOB_BUSY)
    assert_true(_wait_busy_started(_TIMEOUT_MS))  # gate_fail for A's spawn
    var tid_a = _start_submitter(addr, JOB_A, 1)
    assert_true(wait_arrived(1, _TIMEOUT_MS), "job-a spawn entered")

    # Release w0 so it steals job A while A's spawn is in flight. A submits B; B's spawn is recorded
    # (not started), so the test controls when B's worker starts. `spawned_extra` marks that B's
    # spawn was reached, which must happen even though A's own spawn is unconfirmed.
    _open_busy_gate()
    assert_true(_wait_spawned_extra(_TIMEOUT_MS), "dependent job-b must not skip spawning")

    # Fail A's spawn; w0 is alive, so A's submit is accepted.
    _open_spawn_gate()
    _ = join_raw(tid_a)
    assert_equal(_gate_rejected(), 0)

    # The B worker starts now, runs B, and lets A finish.
    assert_true(spawn_worker_thread(_gate_handle_b()))
    assert_true(wait_ran(JOB_B, _TIMEOUT_MS), "job-b worker runs the dependent job")
    assert_true(wait_ran(JOB_A, _TIMEOUT_MS), "job-a completes after job-b")
    assert_true(wait_counts(pool, 0, 0, 0, 0, _TIMEOUT_MS))
    pool^.close()


def _gate_handle_b() -> Int:
    # `spawn_b_record` stores the shared-record address that its spawn step received.
    return _read_handle()


def test_idle_worker_suppresses_spawn_while_cold_unproven_spawn_does_not() raises:
    _reset_gate()
    # Part A: an already-idle worker suppresses spawning a redundant thread.
    var pool = _gate_pool(gate_work, 1, 20)
    pool.submit(8)
    assert_true(wait_ran(8, _TIMEOUT_MS))
    assert_true(wait_counts(pool, 1, 0, 0, 0, _TIMEOUT_MS))
    var idle_deadline = _now() + _ms(_TIMEOUT_MS)
    while pool.idle() != 1 and _now() < idle_deadline:
        sleep_ns(2_000_000)
    assert_equal(pool.idle(), 1)

    assert_true(not pool.try_submit(9, flag_spawn))
    assert_true(wait_ran(9, _TIMEOUT_MS))
    assert_true(not _gate_spawned_extra(), "idle worker must suppress the spawn")
    pool.set_keep(0)
    assert_true(wait_counts(pool, 0, 0, 0, 0, _TIMEOUT_MS))
    pool^.close()

    # Part B: with threads == 0, an unconfirmed in-flight spawn must not suppress a new spawn.
    _reset_gate()
    var cold = _gate_pool(gate_work, 0, 15)
    var cold_addr = cold.address()  # the stolen job's spawn parks, then fails
    var tid_a = _start_submitter(cold_addr, 5, 1)
    assert_true(wait_arrived(1, _TIMEOUT_MS), "stolen spawn entered")

    # The helper's spawn starts one worker, which runs the queued stolen job, then the helper.
    cold.submit(6)
    assert_true(wait_ran(6, _TIMEOUT_MS))
    assert_true(wait_ran(5, _TIMEOUT_MS), "stolen job ran on another worker")
    assert_true(wait_counts(cold, 0, 1, 0, 0, _TIMEOUT_MS))

    # The unproven spawn does not suppress a new spawn for a job that has no worker.
    assert_true(not cold.try_submit(7, flag_spawn))
    assert_true(_gate_spawned_extra(), "must-spawn job must start a worker")
    assert_true(wait_ran(7, _TIMEOUT_MS))

    _open_spawn_gate()
    _ = join_raw(tid_a)
    assert_true(wait_counts(cold, 0, 0, 0, 0, _TIMEOUT_MS))
    cold^.close()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
