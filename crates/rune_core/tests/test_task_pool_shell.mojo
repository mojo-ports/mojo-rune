# Shell scenarios from upstream task/pool_tests.rs (57.18), run on the rune_thread pool shell.
# Ported: zero-keep drain, overflow and kept-worker tidy, scale-down, linger from last task, tidy
# before min gap, the single lazy timer thread (wake-early and overflow), and Default-policy
# hibernation with explicit set_keep, spurious wakes and the dispatch race.
# Skipped: worker_guard_decrements_threads_when_tidy_panics (needs unwinding) and
# spawn_accepts_non_static_str_and_long_names (the shell takes Int32 payloads, not task names).
# The pure state-machine cases are in test_task_pool.mojo. Each wait is bounded by a timeout, and
# probe state is reset before every scenario (the rune_thread G1 rule: globals first, then threads).
from std.testing import TestSuite, assert_equal, assert_true
from rune_thread.global_state import Global
from rune_thread.key import sleep_ns
from rune_thread.sync import Condvar, Mutex
from std.time import perf_counter_ns
from rune_core.task.pool import KeepPolicy
from rune_core.task.pool_thread import ThreadPool, TidyFn, WorkFn


struct Probe(Defaultable, Movable):
    var m: Mutex  # guards every field below
    var cv: Condvar
    var done: Int
    var tidies: Int
    var started: Int
    var released: Bool
    var order: List[Int32]

    def __init__(out self):
        self.m = Mutex()
        self.cv = Condvar()
        self.done = 0
        self.tidies = 0
        self.started = 0
        self.released = False
        self.order = List[Int32]()

    def __init__(out self, *, deinit move: Self):
        self.m = move.m^
        self.cv = move.cv^
        self.done = move.done
        self.tidies = move.tidies
        self.started = move.started
        self.released = move.released
        self.order = move.order^


comptime ProbeG = Global["rune_core.test.task_pool_shell.probe", Probe]
comptime HOLD: Int32 = 1000  # payloads at or above HOLD block until the test releases them
comptime _DONE = 0
comptime _TIDIES = 1
comptime _STARTED = 2
comptime _ORDER = 3


def _now() -> UInt64:
    return UInt64(perf_counter_ns())


def _ms(n: Int) -> UInt64:
    return UInt64(n) * 1_000_000


def probe_work(p: Int32):
    var g = ProbeG.get()
    g[].m.lock()
    if p >= HOLD:
        g[].started += 1
        g[].cv.notify_all()
        var deadline = _now() + _ms(5000)
        while not g[].released and _now() < deadline:
            _ = g[].cv.wait_timeout(g[].m, 5_000_000)
    g[].order.append(p)
    g[].done += 1
    g[].cv.notify_all()
    g[].m.unlock()


def probe_tidy():
    var g = ProbeG.get()
    g[].m.lock()
    g[].tidies += 1
    g[].cv.notify_all()
    g[].m.unlock()


def reset_probe():
    var g = ProbeG.get()
    g[].m.lock()
    g[].done = 0
    g[].tidies = 0
    g[].started = 0
    g[].released = False
    g[].order = List[Int32]()
    g[].m.unlock()


def probe_read(which: Int) -> Int:
    var g = ProbeG.get()
    g[].m.lock()
    var v: Int
    if which == _DONE:
        v = g[].done
    elif which == _TIDIES:
        v = g[].tidies
    elif which == _STARTED:
        v = g[].started
    else:
        v = len(g[].order)
    g[].m.unlock()
    return v


def probe_order_at(i: Int) -> Int32:
    var g = ProbeG.get()
    g[].m.lock()
    var v = g[].order[i]
    g[].m.unlock()
    return v


def release_holds():
    var g = ProbeG.get()
    g[].m.lock()
    g[].released = True
    g[].cv.notify_all()
    g[].m.unlock()


def wait_probe(which: Int, want: Int, timeout_ms: Int) -> Bool:
    """Waits until the probe counter reaches `want` (at least). False on timeout."""
    var deadline = _now() + _ms(timeout_ms)
    while probe_read(which) < want:
        if _now() >= deadline:
            return False
        sleep_ns(2_000_000)
    return True


def wait_threads(pool: ThreadPool, want: Int, timeout_ms: Int) -> Bool:
    var deadline = _now() + _ms(timeout_ms)
    while pool.threads() != want:
        if _now() >= deadline:
            return False
        sleep_ns(2_000_000)
    return True


def explicit_pool(keep: Int, linger_ms: Int, tidy_idle_ms: Int, tidy_gap_ms: Int, has_tidy: Bool) -> ThreadPool:
    var tidy: TidyFn = probe_tidy
    var work: WorkFn = probe_work
    return ThreadPool(
        work,
        KeepPolicy(True, keep),
        _ms(linger_ms),
        False,
        UInt64(0),
        tidy,
        has_tidy,
        _ms(tidy_idle_ms),
        _ms(tidy_gap_ms),
    )


def default_pool(keep: Int, linger_ms: Int, keep_idle_ms: Int, tidy_idle_ms: Int, tidy_gap_ms: Int, has_tidy: Bool) -> ThreadPool:
    var tidy: TidyFn = probe_tidy
    var work: WorkFn = probe_work
    return ThreadPool(
        work,
        KeepPolicy(False, keep),
        _ms(linger_ms),
        True,
        _ms(keep_idle_ms),
        tidy,
        has_tidy,
        _ms(tidy_idle_ms),
        _ms(tidy_gap_ms),
    )


def test_zero_kept_workers_drains_and_accepts_more_work() raises:
    reset_probe()
    var pool = explicit_pool(0, 40, 10_000, 180_000, False)
    pool.submit(HOLD)
    pool.submit(HOLD + 1)
    assert_true(wait_probe(_STARTED, 2, 5000))
    assert_equal(pool.threads(), 2)
    release_holds()
    assert_true(wait_probe(_DONE, 2, 2000))
    assert_true(wait_threads(pool, 0, 2000), "expected zero-keep pool to drain all workers")

    pool.submit(42)
    assert_true(wait_probe(_DONE, 3, 2000))
    assert_equal(probe_order_at(2), 42)
    assert_true(wait_threads(pool, 0, 2000), "expected pool to drain again after follow-up job")
    pool^.close()


def test_retiring_worker_runs_tidy_with_one_kept_worker() raises:
    reset_probe()
    # tidy_idle is 10s (far beyond the 40ms linger), so tidy is not due by timer when retiring.
    var pool = explicit_pool(1, 40, 10_000, 180_000, True)
    pool.submit(HOLD)
    pool.submit(HOLD + 1)
    assert_true(wait_probe(_STARTED, 2, 5000))
    assert_equal(pool.threads(), 2)
    release_holds()

    # The overflow worker retires and runs its tidy even though tidy_idle is not due.
    assert_true(wait_probe(_TIDIES, 1, 2000), "retiring overflow worker should run tidy")
    assert_true(wait_threads(pool, 1, 2000))
    assert_equal(probe_read(_TIDIES), 1)

    # The one kept worker stays alive past another linger without retiring.
    sleep_ns(80_000_000)
    assert_equal(pool.threads(), 1)
    assert_equal(probe_read(_TIDIES), 1)

    # Lowering keep to 0 retires the remaining worker and runs its tidy on the way out.
    pool.set_keep(0)
    assert_true(wait_probe(_TIDIES, 2, 2000), "retiring kept worker should run tidy")
    assert_true(wait_threads(pool, 0, 2000))
    assert_equal(probe_read(_TIDIES), 2)
    pool^.close()


def test_retiring_worker_runs_tidy_with_zero_kept_workers() raises:
    reset_probe()
    # tidy_idle is 10s >> 40ms linger, so tidy runs solely because the worker retires after work.
    var pool = explicit_pool(0, 40, 10_000, 180_000, True)
    pool.submit(1)
    assert_true(wait_probe(_DONE, 1, 2000))
    assert_true(wait_probe(_TIDIES, 1, 2000), "retiring worker should run tidy")
    assert_true(wait_threads(pool, 0, 2000))
    assert_equal(probe_read(_TIDIES), 1)
    pool^.close()


def test_scale_up_under_load_and_scale_down_to_configured_floor() raises:
    reset_probe()
    var pool = explicit_pool(2, 40, 10_000, 180_000, False)
    for i in range(4):
        pool.submit(HOLD + Int32(i))
    assert_true(wait_probe(_STARTED, 4, 5000))
    assert_equal(pool.threads(), 4)
    release_holds()

    assert_true(wait_threads(pool, 2, 2000), "expected pool to scale down to floor 2")
    sleep_ns(80_000_000)
    assert_equal(pool.threads(), 2)

    pool.set_keep(0)
    assert_true(wait_threads(pool, 0, 2000))
    pool^.close()


def test_linger_counts_from_last_task_not_last_wake() raises:
    reset_probe()
    var pool = explicit_pool(0, 120, 10_000, 180_000, False)
    pool.submit(1)
    assert_true(wait_probe(_DONE, 1, 2000))

    # Wake the idle worker faster than linger, with raw wakes and keep toggles. If wakes restarted
    # the linger timer, the worker would never retire during this loop.
    var deadline = _now() + _ms(2000)
    var step = 0
    while pool.threads() > 0:
        assert_true(_now() < deadline, "worker never retired despite elapsed linger")
        if step % 2 == 0:
            pool.wake_all()
        else:
            pool.set_keep(1)
            pool.set_keep(0)
        step += 1
        sleep_ns(25_000_000)
    assert_equal(pool.threads(), 0)
    pool^.close()


def test_retiring_worker_skips_tidy_if_already_tidied_and_tidies_before_min_gap_after_new_work() raises:
    reset_probe()
    # Idle tidy after 20ms; min_gap 60s.
    var pool = explicit_pool(1, 60, 20, 60_000, True)

    # Part A: idle tidy fires while kept; lowering keep afterwards must not tidy a second time.
    pool.submit(1)
    assert_true(wait_probe(_DONE, 1, 2000))
    assert_true(wait_probe(_TIDIES, 1, 2000), "idle tidy should run while kept")
    assert_equal(probe_read(_TIDIES), 1)
    sleep_ns(80_000_000)
    pool.set_keep(0)
    assert_true(wait_threads(pool, 0, 2000))
    assert_equal(probe_read(_TIDIES), 1)

    # Part B: job 1 -> idle tidy -> job 2 (suppressed by min_gap) -> keep 0 must tidy on exit anyway.
    pool.set_keep(1)
    pool.submit(2)
    assert_true(wait_probe(_DONE, 2, 2000))
    assert_true(wait_probe(_TIDIES, 2, 2000), "idle tidy after job-b1")
    assert_equal(probe_read(_TIDIES), 2)

    pool.submit(3)
    assert_true(wait_probe(_DONE, 3, 2000))
    pool.set_keep(0)
    assert_true(wait_probe(_TIDIES, 3, 2000), "retiring worker must tidy despite min_gap")
    assert_true(wait_threads(pool, 0, 2000))
    assert_equal(probe_read(_TIDIES), 3)
    pool^.close()


def test_spawn_after_uses_single_lazy_timer_thread_without_parking_workers() raises:
    reset_probe()
    var pool = explicit_pool(0, 50, 10_000, 180_000, False)

    # Zero delay skips the timer thread entirely.
    assert_true(pool.run_after(UInt64(0), 1))
    assert_true(wait_probe(_DONE, 1, 2000))
    assert_true(not pool.timer_running())
    assert_true(wait_threads(pool, 0, 2000))

    # 16 pending delayed jobs: no worker thread may be started while they wait.
    for i in range(16):
        assert_true(pool.run_after(_ms(120), 100 + Int32(i)))
    assert_true(pool.timer_running())
    assert_equal(pool.pending_timers(), 16)
    assert_equal(pool.threads(), 0)

    assert_true(wait_probe(_DONE, 17, 3000), "expected all 16 delayed jobs to fire")
    assert_true(wait_threads(pool, 0, 2000))
    var deadline = _now() + _ms(2000)
    while pool.timer_running() and _now() < deadline:
        sleep_ns(2_000_000)
    assert_true(not pool.timer_running(), "expected the timer thread to retire after linger")
    pool^.close()


def test_spawn_after_wakes_early_when_sooner_timer_inserted() raises:
    reset_probe()
    var pool = explicit_pool(0, 40, 10_000, 180_000, False)
    var late: Int32 = 1
    var early: Int32 = 2

    assert_true(pool.run_after(_ms(600), late))
    # Give the timer thread a moment to wait on the 600ms entry.
    sleep_ns(20_000_000)
    var early_start = _now()
    assert_true(pool.run_after(_ms(30), early))

    assert_true(wait_probe(_ORDER, 1, 400), "early timer must wake timer thread before 600ms")
    var elapsed = _now() - early_start
    assert_equal(probe_order_at(0), early)
    assert_true(elapsed < _ms(350), "expected early timer to fire promptly")

    assert_true(wait_probe(_ORDER, 2, 2000), "late timer should still fire")
    assert_equal(probe_order_at(1), late)
    var deadline = _now() + _ms(2000)
    while pool.timer_running() and _now() < deadline:
        sleep_ns(2_000_000)
    assert_true(not pool.timer_running())
    assert_true(wait_threads(pool, 0, 2000))
    pool^.close()


def test_spawn_after_overflowing_delay_returns_invalid_input() raises:
    reset_probe()
    var pool = explicit_pool(0, 40, 10_000, 180_000, False)
    var max_delay: UInt64 = 0xFFFFFFFFFFFFFFFF
    # Duration::MAX overflows the monotonic clock, so the pool rejects it and starts nothing.
    assert_true(not pool.run_after(max_delay, 0))
    assert_true(not pool.timer_running())
    assert_equal(pool.pending_timers(), 0)
    assert_equal(pool.threads(), 0)
    pool^.close()


def test_default_policy_burst_reuse_deep_idle_hibernate_and_respawn() raises:
    reset_probe()
    # tidy_idle is 10s, so tidy fires only on worker exit.
    var pool = default_pool(2, 50, 500, 10_000, 180_000, True)
    for i in range(4):
        pool.submit(HOLD + Int32(i))
    assert_true(wait_probe(_STARTED, 4, 5000))
    assert_equal(pool.threads(), 4)
    release_holds()

    # After linger, the 2 overflow workers retire (running tidy); the 2 kept workers stay warm.
    assert_true(wait_threads(pool, 2, 5000), "expected overflow workers to retire down to 2")
    assert_true(wait_probe(_TIDIES, 2, 5000))
    sleep_ns(60_000_000)
    assert_equal(pool.threads(), 2)

    # Kept workers reuse an existing thread for a follow-up task.
    pool.submit(11)
    assert_true(wait_probe(_DONE, 5, 5000))
    assert_true(pool.threads() <= 2)

    # After keep_idle_exit with zero tasks, all kept workers hibernate, running their tidy first.
    assert_true(wait_threads(pool, 0, 5000), "expected kept workers to hibernate to 0")
    assert_true(wait_probe(_TIDIES, 4, 5000), "expected exit tidies from the hibernating workers")
    assert_equal(probe_read(_TIDIES), 4)

    # The next submit lazily respawns a worker, runs the job and hibernates back to 0.
    pool.submit(99)
    assert_true(wait_probe(_DONE, 6, 5000))
    assert_true(wait_threads(pool, 0, 5000), "expected respawned worker to hibernate back to 0")
    assert_true(wait_probe(_TIDIES, 5, 5000))
    assert_equal(probe_read(_TIDIES), 5)
    pool^.close()


def test_explicit_set_keep_disables_default_hibernation() raises:
    reset_probe()
    var pool = default_pool(2, 30, 120, 10_000, 180_000, False)
    # An explicit floor switches from Default to Explicit permanent retention.
    pool.set_keep(1)
    pool.submit(HOLD)
    pool.submit(HOLD + 1)
    assert_true(wait_probe(_STARTED, 2, 5000))
    assert_equal(pool.threads(), 2)
    release_holds()

    assert_true(wait_threads(pool, 1, 5000))
    # Stays at 1 well past keep_idle_exit (120ms) because the floor was set explicitly.
    sleep_ns(240_000_000)
    assert_equal(pool.threads(), 1)

    pool.set_keep(0)
    assert_true(wait_threads(pool, 0, 5000))
    pool^.close()


def test_explicit_set_keep_matching_default_count_disables_hibernation() raises:
    reset_probe()
    # Default count is 2; keep_idle_exit is 140ms.
    var pool = default_pool(2, 40, 140, 10_000, 180_000, False)
    pool.submit(HOLD)
    pool.submit(HOLD + 1)
    assert_true(wait_probe(_STARTED, 2, 5000))
    assert_equal(pool.threads(), 2)
    release_holds()
    assert_true(wait_probe(_DONE, 2, 5000))

    # Setting the same numeric count must still switch Default to Explicit and disarm hibernation.
    pool.set_keep(2)
    assert_equal(pool.keep(), 2)
    sleep_ns(260_000_000)
    assert_equal(pool.threads(), 2)

    pool.set_keep(0)
    assert_true(wait_threads(pool, 0, 5000))
    pool^.close()


def test_hibernation_ignores_spurious_wakes_and_never_strands_tasks() raises:
    reset_probe()
    # Part A: spurious wakes must not reset the deep-idle hibernation clock.
    var pool = default_pool(1, 30, 120, 10_000, 180_000, False)
    pool.submit(1)
    assert_true(wait_probe(_DONE, 1, 2000))
    var deadline = _now() + _ms(5000)
    while pool.threads() > 0:
        assert_true(_now() < deadline, "kept worker never hibernated; wakes reset keep_idle_exit")
        pool.wake_all()
        sleep_ns(25_000_000)
    assert_equal(pool.threads(), 0)
    pool^.close()

    # Part B: submitting right on top of the hibernation boundary must never strand a task.
    var race = default_pool(1, 10, 20, 10_000, 180_000, False)
    var base = probe_read(_DONE)
    var rounds = 25
    var per_round = 2
    for round in range(rounds):
        for j in range(per_round):
            race.submit(Int32(round * per_round + j + 2))
        sleep_ns((16 + round % 9) * 1_000_000)
    assert_true(wait_probe(_DONE, base + rounds * per_round, 5000), "stranded task detected")
    assert_true(wait_threads(race, 0, 5000), "expected race pool to hibernate cleanly to 0")
    race^.close()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
