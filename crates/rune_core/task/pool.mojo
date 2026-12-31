# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/task/pool.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Policy section of the task pool: keep and exit decisions, worker actions, and State bookkeeping.

The thread shell (spawn, condvar waits, the worker loop and running a TidyHook) is deferred to
57.17b. Time is unsigned nanoseconds from the caller's monotonic clock, so Optional[UInt64] stands
for Option<Instant> or Option<Duration>. A queued job carries an Int32 payload instead of a boxed
closure, since Mojo 1.3 has no trait objects and closures are not stored.
"""


comptime LINGER_NS: UInt64 = 10_000_000_000
comptime _MAX_U64: UInt64 = 0xFFFFFFFFFFFFFFFF
comptime WORKER_EXIT: Int = 0
comptime WORKER_TIDY: Int = 1
comptime WORKER_WAIT: Int = 2


def checked_add_ns(a: UInt64, b: UInt64) -> Optional[UInt64]:
    """Instant + Duration in nanoseconds; None on overflow (upstream `checked_add`)."""
    if b > _MAX_U64 - a:
        return None
    return Optional[UInt64](a + b)


def saturating_sub_ns(due: UInt64, now: UInt64) -> UInt64:
    """Upstream `saturating_duration_since`: due - now, or zero once due has passed."""
    if due > now:
        return due - now
    return 0


struct KeepPolicy(Copyable, ImplicitlyCopyable):
    """Idle-retention policy for the pool's baseline worker slots.

    explicit == False is the Default policy: kept workers hibernate after keep_idle_exit.
    explicit == True is a caller floor (App::task_pool_keep_threads): kept workers never expire.
    """

    var explicit: Bool
    var keep: Int

    def __init__(out self, explicit: Bool, keep: Int):
        self.explicit = explicit
        self.keep = keep

    def __eq__(self, other: Self) -> Bool:
        return self.explicit == other.explicit and self.keep == other.keep


struct WorkerAction(Copyable, ImplicitlyCopyable):
    """Pure decision for a worker thread with an empty queue (upstream `WorkerAction`)."""

    var kind: Int
    var has_wait: Bool
    var wait_ns: UInt64

    def __init__(out self, kind: Int, has_wait: Bool, wait_ns: UInt64):
        self.kind = kind
        self.has_wait = has_wait
        self.wait_ns = wait_ns


struct TidyHook(Copyable, ImplicitlyCopyable):
    """The production hook is the global `task::idle` hook, so only its presence is modelled."""

    def is_set(self, has_idle: Bool) -> Bool:
        return has_idle


def worker_exit_due(
    threads: Int,
    keep_policy: KeepPolicy,
    last_active: UInt64,
    linger_ns: UInt64,
    keep_idle_exit: Optional[UInt64],
) -> Optional[UInt64]:
    """Two-tier idle exit deadline: overflow workers retire after linger; Default kept workers
    hibernate after keep_idle_exit; Explicit kept workers never arm an exit deadline."""
    if threads > keep_policy.keep:
        return checked_add_ns(last_active, linger_ns)
    if keep_policy.explicit:
        return None
    if not keep_idle_exit:
        return None
    return checked_add_ns(last_active, keep_idle_exit.value())


def next_worker_action(
    exit_due: Optional[UInt64],
    tidy_due: Optional[UInt64],
    now: UInt64,
) -> WorkerAction:
    if exit_due:
        if now >= exit_due.value():
            return WorkerAction(WORKER_EXIT, False, 0)
    if tidy_due:
        if now >= tidy_due.value():
            return WorkerAction(WORKER_TIDY, False, 0)
    var has_wait = False
    var wait: UInt64 = 0
    if exit_due:
        has_wait = True
        wait = saturating_sub_ns(exit_due.value(), now)
    if tidy_due:
        var tidy_wait = saturating_sub_ns(tidy_due.value(), now)
        if has_wait:
            wait = min(wait, tidy_wait)
        else:
            wait = tidy_wait
            has_wait = True
    return WorkerAction(WORKER_WAIT, has_wait, wait)


struct QueuedJob(Copyable, Movable):
    var id: UInt64
    var payload: Int32

    def __init__(out self, id: UInt64, payload: Int32):
        self.id = id
        self.payload = payload


def remove_job(mut jobs: List[QueuedJob], id: UInt64) -> Optional[Int32]:
    """Removes the most recently queued entry with this id (upstream `rposition` + `remove`)."""
    var i = len(jobs) - 1
    while i >= 0:
        if jobs[i].id == id:
            var entry = jobs.pop(i)
            return Optional[Int32](entry.payload)
        i -= 1
    return None


struct State(Movable):
    """Pool bookkeeping guarded by upstream's `state` mutex. Counters are plain values here."""

    var jobs: List[QueuedJob]
    var next_job_id: UInt64
    var idle: Int
    var threads: Int
    var spawning: Int
    var spawn_waiters: Int
    var keep_policy: KeepPolicy

    def __init__(out self, keep_policy: KeepPolicy):
        self.jobs = List[QueuedJob]()
        self.next_job_id = 0
        self.idle = 0
        self.threads = 0
        self.spawning = 0
        self.spawn_waiters = 0
        self.keep_policy = keep_policy

    def enqueue(mut self, payload: Int32) -> UInt64:
        var id = self.next_job_id
        if self.next_job_id == _MAX_U64:
            self.next_job_id = 0
        else:
            self.next_job_id += 1
        self.jobs.append(QueuedJob(id, payload))
        return id

    def release_spawning(mut self) -> Bool:
        """Returns whether upstream would notify_all on the condvar."""
        if self.spawning > 0:
            self.spawning -= 1
        return self.threads == 0 and self.spawning == 0 and self.spawn_waiters > 0

    def set_keep(mut self, keep: Int) -> Bool:
        """Returns whether upstream would notify_all (an actual change with idle workers)."""
        var next = KeepPolicy(True, keep)
        if self.keep_policy == next:
            return False
        self.keep_policy = next
        return self.idle > 0

    def keep_count(self) -> Int:
        return self.keep_policy.keep
