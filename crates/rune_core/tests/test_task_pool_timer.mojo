# Timer-thread scenarios from upstream task/pool_timer_tests.rs (57.19), run on the rune_thread pool
# shell with an injectable timer spawn step (`TimerSpawnFn`, passed to `run_after_with`).
# Ported: cold run_after spawns with timer_m released and respawns after linger; a concurrent burst
# during Spawning waits unlocked and spawns once; a persistent spawn failure rejects every caller
# with no stranded timer; a transient failure wakes waiters and one of them spawns; the timer thread
# stays parked while Spawning even past linger (via a timer startup hook).
# Also covers the portable TimerState, generation, and sequence-ordering behavior.
# timer_guard_drop_respawns_unlocked_and_respects_allow_replace_and_id calls the ported
# `TimerGuard::drop_with` directly, as upstream does; a respawn step that must not run counts into
# `unexpected` (upstream panics in it). The delayed job's payload stands in for the sent 77u8.
# Skipped: spawn_failure Part A and B (they drop a boxed closure and observe the lock from its Drop,
# and the shell takes Int32 payloads); and the four unwind tests (cfg(panic = "unwind")).
# Every wait is bounded. Global state is reset on the main thread before any timer thread starts
# (rune_thread G1 rule).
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
    TimerRespawnFn,
    TimerSpawnFn,
    WorkFn,
    spawn_timer_replacement,
    spawn_timer_thread,
    spawn_timer_thread_with_startup,
    timer_id_at,
    timer_try_kind_at,
)
from rune_core.task.pool_timer import (
    TIMER_RUNNING,
    TIMER_SPAWNING,
    TIMER_STOPPED,
    TimerState,
    TimerThread,
    alloc_gen,
    pop_earliest,
    push_delayed,
)
from rune_core.task.mod import IDLE_NS, IDLE_MIN_GAP_NS


struct TProbe(Defaultable, Movable):
    """Shared scenario state. Every field is guarded by `m`."""

    var m: Mutex
    var cv: Condvar
    var attempts: Int  # timer spawn steps reached
    var unexpected: Int  # spawn steps reached by a caller that must not spawn
    var entered: Bool  # a gated spawn step has started
    var release: Bool  # opens every gated spawn step
    var unlocked_kind: Int  # timer kind seen by a spawn step while timer_m was free
    var last_id: UInt64  # reservation id seen by the most recent spawn step
    var fired: Int  # delayed jobs that ran
    var fired_mask: Int  # bit p is set when payload p ran
    var ok_mask: Int  # bit slot is set when that caller's run_after returned True
    var last_payload: Int  # payload of the most recent delayed job that ran
    var replace_flags: Int  # respawn steps that were passed allow_replace = True

    def __init__(out self):
        self.m = Mutex()
        self.cv = Condvar()
        self.attempts = 0
        self.unexpected = 0
        self.entered = False
        self.release = False
        self.unlocked_kind = -2
        self.last_id = 0
        self.fired = 0
        self.fired_mask = 0
        self.ok_mask = 0
        self.last_payload = -1
        self.replace_flags = 0

    def __init__(out self, *, deinit move: Self):
        self.m = move.m^
        self.cv = move.cv^
        self.attempts = move.attempts
        self.unexpected = move.unexpected
        self.entered = move.entered
        self.release = move.release
        self.unlocked_kind = move.unlocked_kind
        self.last_id = move.last_id
        self.fired = move.fired
        self.fired_mask = move.fired_mask
        self.ok_mask = move.ok_mask
        self.last_payload = move.last_payload
        self.replace_flags = move.replace_flags


comptime ProbeG = Global["rune_core.test.task_pool_timer.probe", TProbe]
comptime _TIMEOUT_MS = 5000


def _now() -> UInt64:
    return UInt64(perf_counter_ns())


def _ms(n: Int) -> UInt64:
    return UInt64(n) * 1_000_000


def _reset_probe():
    var g = ProbeG.get()
    g[].m.lock()
    g[].attempts = 0
    g[].unexpected = 0
    g[].entered = False
    g[].release = False
    g[].unlocked_kind = -2
    g[].last_id = 0
    g[].fired = 0
    g[].fired_mask = 0
    g[].ok_mask = 0
    g[].last_payload = -1
    g[].replace_flags = 0
    g[].m.unlock()


def timer_work(p: Int32):
    var g = ProbeG.get()
    g[].m.lock()
    if Int(p) < 63:
        g[].fired_mask = g[].fired_mask | (1 << Int(p))
    g[].last_payload = Int(p)
    g[].fired += 1
    g[].cv.notify_all()
    g[].m.unlock()


def _probe_read(which: Int) -> Int:
    var g = ProbeG.get()
    g[].m.lock()
    var v: Int
    if which == 0:
        v = g[].attempts
    elif which == 1:
        v = g[].unexpected
    elif which == 2:
        v = g[].fired
    elif which == 3:
        v = g[].ok_mask
    elif which == 4:
        v = g[].unlocked_kind
    elif which == 6:
        v = Int(g[].last_id)
    elif which == 7:
        v = g[].last_payload
    elif which == 8:
        v = g[].replace_flags
    else:
        v = 1 if g[].entered else 0
    g[].m.unlock()
    return v


def _wait_probe(which: Int, want: Int, timeout_ms: Int) -> Bool:
    var deadline = _now() + _ms(timeout_ms)
    while _probe_read(which) < want:
        if _now() >= deadline:
            return False
        sleep_ns(2_000_000)
    return True


def _wait_timer_stopped(pool: ThreadPool, timeout_ms: Int) -> Bool:
    var deadline = _now() + _ms(timeout_ms)
    while pool.timer_running():
        if _now() >= deadline:
            return False
        sleep_ns(2_000_000)
    return True


def _wait_threads(pool: ThreadPool, want: Int, timeout_ms: Int) -> Bool:
    var deadline = _now() + _ms(timeout_ms)
    while pool.threads() != want:
        if _now() >= deadline:
            return False
        sleep_ns(2_000_000)
    return True


def _open_release():
    var g = ProbeG.get()
    g[].m.lock()
    g[].release = True
    g[].cv.notify_all()
    g[].m.unlock()


def _park_until_release():
    """Marks the gated step as entered, then parks until the test opens the gate (bounded)."""
    var g = ProbeG.get()
    g[].m.lock()
    g[].entered = True
    g[].cv.notify_all()
    var deadline = _now() + _ms(_TIMEOUT_MS)
    while not g[].release and _now() < deadline:
        _ = g[].cv.wait_timeout(g[].m, 5_000_000)
    g[].m.unlock()


def _count_attempt():
    var g = ProbeG.get()
    g[].m.lock()
    g[].attempts += 1
    g[].m.unlock()


def observe_spawn(addr: Int, id: UInt64) -> Bool:
    """Records the timer state seen while the caller holds Spawning(id), then starts the thread."""
    var kind = timer_try_kind_at(addr)
    var g = ProbeG.get()
    g[].m.lock()
    g[].attempts += 1
    g[].unlocked_kind = kind
    g[].last_id = id
    g[].m.unlock()
    return spawn_timer_thread(addr, id)


def gate_spawn_ok(addr: Int, id: UInt64) -> Bool:
    """Parks as the reserving spawner, then starts a real timer thread."""
    _count_attempt()
    _park_until_release()
    return spawn_timer_thread(addr, id)


def gate_spawn_fail(addr: Int, id: UInt64) -> Bool:
    """Parks as the reserving spawner, then fails the spawn."""
    _count_attempt()
    _park_until_release()
    return False


def fail_spawn(addr: Int, id: UInt64) -> Bool:
    _count_attempt()
    return False


def startup_open():
    """Timer-thread startup hook: records that the parked worker has started."""
    var g = ProbeG.get()
    g[].m.lock()
    g[].entered = True
    g[].cv.notify_all()
    g[].m.unlock()


def gate_startup_ok(addr: Int, id: UInt64) -> Bool:
    """Starts a timer thread with a startup hook, waits for it to start, then lets it sit past linger
    while the reservation is still Spawning. Records the kind seen then, and commits the thread."""
    _count_attempt()
    if not spawn_timer_thread_with_startup(addr, id, startup_open):
        return False
    _ = _wait_probe(5, 1, _TIMEOUT_MS)
    sleep_ns(80_000_000)
    var kind = timer_try_kind_at(addr)
    var g = ProbeG.get()
    g[].m.lock()
    g[].unlocked_kind = kind
    g[].last_id = id
    g[].m.unlock()
    return True


def real_spawn(addr: Int, id: UInt64) -> Bool:
    _count_attempt()
    return spawn_timer_thread(addr, id)


def unexpected_spawn(addr: Int, id: UInt64) -> Bool:
    """A caller that finds Spawning must never reach its own spawn step."""
    var g = ProbeG.get()
    g[].m.lock()
    g[].unexpected += 1
    g[].m.unlock()
    return False


def _spawn_for(mode: Int) -> TimerSpawnFn:
    if mode == 0:
        return gate_spawn_ok
    if mode == 1:
        return gate_spawn_fail
    if mode == 2:
        return fail_spawn
    if mode == 3:
        return real_spawn
    return unexpected_spawn


def _timer_pool(linger_ms: Int) -> ThreadPool:
    var tidy: TidyFn = _noop_tidy
    var work: WorkFn = timer_work
    return ThreadPool(
        work,
        KeepPolicy(True, 0),
        _ms(linger_ms),
        False,
        UInt64(0),
        tidy,
        False,
        IDLE_NS,
        IDLE_MIN_GAP_NS,
    )


def _noop_tidy():
    pass


struct _Feed(Movable):
    """One caller thread's inputs: the pool value's address, its job, its spawn mode, its delay and
    its result slot. The thread frees the feed after reading it."""

    var pool: Int
    var payload: Int32
    var mode: Int
    var delay_ms: Int
    var slot: Int

    def __init__(out self, pool: Int, payload: Int32, mode: Int, delay_ms: Int, slot: Int):
        self.pool = pool
        self.payload = payload
        self.mode = mode
        self.delay_ms = delay_ms
        self.slot = slot

    def __init__(out self, *, deinit move: Self):
        self.pool = move.pool
        self.payload = move.payload
        self.mode = move.mode
        self.delay_ms = move.delay_ms
        self.slot = move.slot


def _caller(arg: Int) abi("C") -> Int:
    var feed = Pointer[_Feed, MutUntrackedOrigin](unsafe_from_address=arg)
    var pool = Pointer[ThreadPool, MutUntrackedOrigin](unsafe_from_address=feed[].pool)
    var payload = feed[].payload
    var delay = _ms(feed[].delay_ms)
    var spawn = _spawn_for(feed[].mode)
    var slot = feed[].slot
    feed.unsafe_deinit_pointee()
    feed.unsafe_free()
    var ok = pool[].run_after_with(delay, payload, spawn)
    if ok:
        var g = ProbeG.get()
        g[].m.lock()
        g[].ok_mask = g[].ok_mask | (1 << slot)
        g[].m.unlock()
    return 0


def _start_caller(pool_addr: Int, payload: Int32, mode: Int, delay_ms: Int, slot: Int) raises -> Int:
    var feed = unsafe_alloc[_Feed](1)
    feed.unsafe_write(_Feed(pool_addr, payload, mode, delay_ms, slot))
    var entry: ThreadFn = _caller
    return spawn_raw(addr_of(entry), Int(feed), 0)


def test_cold_run_after_spawns_unlocked_and_respawns_after_linger() raises:
    _reset_probe()
    var pool = _timer_pool(50)
    for round in range(2):
        var observed_id = UInt64(round)
        assert_true(pool.run_after_with(_ms(20), Int32(round), observe_spawn))
        assert_true(_probe_read(4) == TIMER_SPAWNING, "spawn step should run with timer_m free")
        assert_equal(pool.timer_id(), observed_id)
        assert_true(pool.timer_running())
        assert_true(_wait_probe(2, round + 1, _TIMEOUT_MS))
        assert_true(_wait_timer_stopped(pool, _TIMEOUT_MS), "timer should retire after linger")
        assert_true(_wait_threads(pool, 0, _TIMEOUT_MS))
    assert_equal(_probe_read(0), 2)
    assert_equal(_probe_read(2), 2)
    pool^.close()


def test_concurrent_burst_during_spawning_waits_unlocked_and_spawns_once() raises:
    _reset_probe()
    comptime BURST = 16
    var pool = _timer_pool(120)
    var pool_addr = Int(Pointer(to=pool))

    var first = _start_caller(pool_addr, 0, 0, 100, 0)
    assert_true(_wait_probe(5, 1, _TIMEOUT_MS), "first spawn should enter")

    var tids = List[Int]()
    for i in range(BURST):
        var delay = (i % 5 + 1) * 10
        tids.append(_start_caller(pool_addr, Int32(i + 1), 4, delay, i + 1))
    sleep_ns(50_000_000)

    assert_equal(pool.timer_try_kind(), TIMER_SPAWNING)
    assert_equal(pool.pending_timers(), 0)
    assert_equal(_probe_read(0), 1)
    assert_equal(_probe_read(1), 0)

    _open_release()
    _ = join_raw(first)
    for tid in tids:
        _ = join_raw(tid)

    assert_equal(_probe_read(0), 1)
    assert_equal(_probe_read(1), 0, "a burst caller reached its own spawn step")
    assert_equal(_probe_read(3), (1 << (BURST + 1)) - 1, "every caller must be accepted")
    assert_true(_wait_probe(2, BURST + 1, _TIMEOUT_MS), "expected all delayed jobs to fire")
    assert_true(_wait_timer_stopped(pool, _TIMEOUT_MS))
    assert_true(_wait_threads(pool, 0, _TIMEOUT_MS))
    pool^.close()


def test_persistent_spawn_failure_rejects_every_caller_and_strands_none() raises:
    _reset_probe()
    comptime WAITERS = 8
    var pool = _timer_pool(120)
    var pool_addr = Int(Pointer(to=pool))

    var first = _start_caller(pool_addr, 0, 1, 50, 0)
    assert_true(_wait_probe(5, 1, _TIMEOUT_MS), "persistent spawn should enter")

    var tids = List[Int]()
    for i in range(WAITERS):
        tids.append(_start_caller(pool_addr, Int32(i + 1), 2, 50, i + 1))
    sleep_ns(30_000_000)
    assert_equal(pool.pending_timers(), 0)

    _open_release()
    _ = join_raw(first)
    for tid in tids:
        _ = join_raw(tid)

    assert_equal(_probe_read(3), 0, "no caller may be accepted after a persistent failure")
    assert_equal(_probe_read(0), WAITERS + 1, "every caller retries its own spawn")
    assert_equal(pool.pending_timers(), 0)
    assert_equal(pool.timer_try_kind(), TIMER_STOPPED)
    pool^.close()


def test_transient_spawn_failure_wakes_waiters_and_one_recovers() raises:
    _reset_probe()
    comptime WAITERS = 8
    var pool = _timer_pool(120)
    var pool_addr = Int(Pointer(to=pool))

    var first = _start_caller(pool_addr, 0, 1, 80, 0)
    assert_true(_wait_probe(5, 1, _TIMEOUT_MS), "transient spawn should enter")

    var tids = List[Int]()
    for i in range(WAITERS):
        tids.append(_start_caller(pool_addr, Int32(i + 1), 3, 80, i + 1))
    sleep_ns(30_000_000)

    _open_release()
    _ = join_raw(first)
    for tid in tids:
        _ = join_raw(tid)

    assert_equal(_probe_read(0), 2, "one waiter should spawn after the transient failure")
    assert_equal(_probe_read(3), ((1 << WAITERS) - 1) << 1, "waiters recover; first caller fails")
    assert_true(_wait_probe(2, WAITERS, _TIMEOUT_MS), "every recovered job should fire")
    assert_true(_wait_timer_stopped(pool, _TIMEOUT_MS))
    assert_true(_wait_threads(pool, 0, _TIMEOUT_MS))
    pool^.close()


def test_timer_worker_stays_parked_while_spawning_even_past_linger() raises:
    _reset_probe()
    var pool = _timer_pool(15)
    assert_true(pool.run_after_with(_ms(50), Int32(7), gate_startup_ok))
    assert_true(_probe_read(5) == 1, "timer startup hook should run")
    assert_equal(_probe_read(4), TIMER_SPAWNING, "timer must stay parked while Spawning")
    assert_true(_wait_probe(2, 1, _TIMEOUT_MS), "parked timer should fire the job after Running")
    assert_true(_wait_timer_stopped(pool, _TIMEOUT_MS), "timer should retire after linger")
    assert_true(_wait_threads(pool, 0, _TIMEOUT_MS))
    pool^.close()


def test_timer_state_starts_empty_and_stopped() raises:
    var t = TimerState()
    assert_equal(t.next_seq, UInt64(0))
    assert_equal(t.next_gen, UInt64(0))
    assert_equal(len(t.pending), 0)
    assert_equal(t.thread.kind, TIMER_STOPPED)
    assert_equal(t.thread.id, UInt64(0))


def test_timer_thread_identity_uses_generation_except_when_stopped() raises:
    var stopped_a = TimerThread(TIMER_STOPPED, 3)
    var stopped_b = TimerThread(TIMER_STOPPED, 9)
    assert_true(stopped_a == stopped_b)

    var running_a = TimerThread(TIMER_RUNNING, 3)
    var running_b = TimerThread(TIMER_RUNNING, 9)
    assert_true(not (running_a == running_b))
    assert_true(not (running_a == stopped_a))


def test_timer_generation_wraps_without_skipping_u64_max() raises:
    var t = TimerState()
    assert_equal(alloc_gen(t), UInt64(0))
    assert_equal(alloc_gen(t), UInt64(1))

    t.next_gen = 0xFFFFFFFFFFFFFFFF
    assert_equal(alloc_gen(t), UInt64(0xFFFFFFFFFFFFFFFF))
    assert_equal(t.next_gen, UInt64(0))
    assert_equal(alloc_gen(t), UInt64(0))


def test_delayed_sequence_wraps_and_pop_uses_due_then_sequence() raises:
    var t = TimerState()
    t.next_seq = 0xFFFFFFFFFFFFFFFF
    push_delayed(t, UInt64(100), Int32(10))
    push_delayed(t, UInt64(100), Int32(20))
    push_delayed(t, UInt64(90), Int32(30))

    var first = pop_earliest(t)
    assert_true(Bool(first))
    assert_equal(first.value().payload, Int32(30))
    var second = pop_earliest(t)
    assert_true(Bool(second))
    assert_equal(second.value().seq, UInt64(0))
    assert_equal(second.value().payload, Int32(20))
    var third = pop_earliest(t)
    assert_true(Bool(third))
    assert_equal(third.value().seq, UInt64(0xFFFFFFFFFFFFFFFF))
    assert_equal(third.value().payload, Int32(10))
    assert_true(not pop_earliest(t))


def respawn_fail_observed(addr: Int, id: UInt64, allow_replace: Bool) -> Bool:
    """Records the state seen with timer_m free (`try_lock` succeeding), then fails the respawn."""
    var kind = timer_try_kind_at(addr)
    var same_id = timer_id_at(addr) == id
    var g = ProbeG.get()
    g[].m.lock()
    g[].attempts += 1
    g[].unlocked_kind = kind
    g[].last_id = id
    if not same_id:
        g[].unexpected += 1
    if allow_replace:
        g[].replace_flags += 1
    g[].m.unlock()
    return False


def respawn_forbidden(addr: Int, id: UInt64, allow_replace: Bool) -> Bool:
    """A respawn step that must never run (upstream: `panic!` in the closure)."""
    _ = addr
    _ = id
    _ = allow_replace
    var g = ProbeG.get()
    g[].m.lock()
    g[].unexpected += 1
    g[].m.unlock()
    return False


def test_timer_guard_drop_respawns_unlocked_and_respects_allow_replace_and_id() raises:
    _reset_probe()
    var pool = _timer_pool(50)
    pool.set_timer_next_gen(1)
    pool.set_timer_thread(TIMER_RUNNING, 0)
    pool.push_timer(_ms(20), Int32(77))

    # Matching id with allow_replace: the spawn runs unlocked with Spawning(next_id) and
    # allow_replace False; failure rolls back to Stopped.
    var respawn_fail: TimerRespawnFn = respawn_fail_observed
    pool.timer_guard_drop_with(0, True, True, respawn_fail)
    assert_equal(_probe_read(0), 1)
    var next_id = _probe_read(6)
    assert_true(next_id != 0)
    assert_equal(_probe_read(8), 0, "the replacement must get allow_replace = False")
    assert_equal(_probe_read(4), TIMER_SPAWNING, "respawn must release timer_m before spawning")
    assert_equal(pool.timer_id(), UInt64(0))  # Stopped carries no id
    assert_equal(pool.timer_kind(), TIMER_STOPPED)

    # A succeeding respawn drains the pending job and retires cleanly.
    pool.set_timer_thread(TIMER_RUNNING, 2)
    pool.set_timer_next_gen(3)
    var respawn_ok: TimerRespawnFn = spawn_timer_replacement
    pool.timer_guard_drop_with(2, True, True, respawn_ok)
    assert_true(_wait_probe(2, 1, _TIMEOUT_MS), "the respawned timer should fire the pending job")
    assert_equal(_probe_read(7), 77)
    assert_true(_wait_timer_stopped(pool, _TIMEOUT_MS))
    assert_true(_wait_threads(pool, 0, _TIMEOUT_MS))

    # A stale id never mutates Running(cur) or Spawning(cur).
    var forbidden: TimerRespawnFn = respawn_forbidden
    pool.set_timer_thread(TIMER_RUNNING, 9)
    pool.push_timer(_ms(10_000), Int32(1))
    pool.timer_guard_drop_with(1, True, True, forbidden)
    assert_equal(pool.timer_kind(), TIMER_RUNNING)
    assert_equal(pool.timer_id(), UInt64(9))

    pool.set_timer_thread(TIMER_SPAWNING, 9)
    pool.timer_guard_drop_with(1, True, True, forbidden)
    assert_equal(pool.timer_kind(), TIMER_SPAWNING)
    assert_equal(pool.timer_id(), UInt64(9))

    # allow_replace False, an empty pending heap, and a Disarmed guard never respawn.
    pool.set_timer_thread(TIMER_RUNNING, 9)
    pool.timer_guard_drop_with(9, True, False, forbidden)
    assert_equal(pool.timer_kind(), TIMER_STOPPED)
    pool.clear_timers()

    pool.set_timer_thread(TIMER_RUNNING, 10)
    pool.timer_guard_drop_with(10, True, True, forbidden)
    assert_equal(pool.timer_kind(), TIMER_STOPPED)

    pool.set_timer_thread(TIMER_RUNNING, 11)
    pool.timer_guard_drop_with(11, False, True, forbidden)
    assert_equal(pool.timer_kind(), TIMER_RUNNING)
    assert_equal(pool.timer_id(), UInt64(11))
    pool.set_timer_thread(TIMER_STOPPED, 0)
    assert_equal(_probe_read(1), 0, "a guard that must not respawn reached its spawn step")
    pool^.close()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
