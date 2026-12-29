# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/process.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Demand-driven process memory sampling: sample record, lease counting and the request state machine.

Deviations (Mojo 1.3, single-threaded):
- Rust `Instant` is `rune_time.clock.Instant` (Int nanoseconds); `Option` is `Optional`.
- `procwatch::Usage` is not ported (procwatch has only the alloc module in the Mojo tree), so
  `ProcessUsage` mirrors its fields as `Optional` values; `MemorySample.read()` fills them with
  None (the OS memory calls are deferred). `heap_live_bytes` comes from `procwatch.alloc.live_bytes`.
- Thread rule: the Rust `ProcessSampler` runs a native worker thread (`rune-perf-memory`) that
  performs `MemorySample.read()` off the UI thread. Mojo has no threads, so the worker, its
  Condvar wakeups and `WorkerExitGuard` are not ported. `request()` still runs the Rust
  `step_request` state machine and returns the `RequestEffect`; a `Spawn` effect is recorded in
  `ProcessSampler.spawn_pending` for a future threaded runtime (DEFERRED: threads).
- Drop-based leases: Mojo has no shared Arc, so `SamplingLease` is a plain token and the Rust
  `Drop` is the explicit `ProcessSampler.release(lease)` call (DEFERRED: destructor sharing).
- The wasm32 `web` stub is not ported (native Darwin only); its behaviour is `latest() == None`
  and `request()` a no-op, which the native path already yields when no lease is active.
"""
from std.collections import Optional
from procwatch.alloc import live_bytes
from rune_time.clock import Instant
from rune_perf_monitor.process.native import (
    WorkerState,
    RequestEffect,
    step_request,
    WORKER_STOPPED,
    WORKER_IDLE,
    WORKER_REQUESTED,
    WORKER_READING,
    EFFECT_NOOP,
    EFFECT_WAKE,
    EFFECT_SPAWN,
)

comptime EXPORT_MEMORY_CAPACITY: Int = 240


@fieldwise_init
struct ProcessUsage(Copyable, ImplicitlyCopyable):
    """Mirror of `procwatch::Usage` (fields only; the reader is deferred)."""

    var footprint: Optional[UInt64]
    var footprint_peak: Optional[UInt64]
    var resident: Optional[UInt64]
    var resident_peak: Optional[UInt64]
    var private_commit: Optional[UInt64]
    var anonymous_resident: Optional[UInt64]
    var fds: Optional[UInt32]
    var cpu_time_ns: Optional[Int]

    def __init__(out self):
        self.footprint = None
        self.footprint_peak = None
        self.resident = None
        self.resident_peak = None
        self.private_commit = None
        self.anonymous_resident = None
        self.fds = None
        self.cpu_time_ns = None


struct MemorySample(Copyable, ImplicitlyCopyable):
    """One point-in-time process memory reading stamped at acquisition time."""

    var at: Instant
    var usage: ProcessUsage
    var heap_live_bytes: Optional[Int64]

    def __init__(out self, at: Instant, usage: ProcessUsage, heap_live_bytes: Optional[Int64]):
        self.at = at
        self.usage = usage
        self.heap_live_bytes = heap_live_bytes

    @staticmethod
    def read() -> MemorySample:
        """`MemorySample::read`. DEFERRED: `procwatch::memory_usage` (OS counters) is not ported,
        so `usage` is all None; the live heap counter is read as upstream does."""
        return MemorySample(Instant.now(), ProcessUsage(), live_bytes())


@fieldwise_init
struct RestReclaim(Copyable, ImplicitlyCopyable):
    """Signed before/after resident byte delta recorded around a bracketed rest reclaim.

    `delta_bytes` is `before_rss - after_rss` (positive: RSS dropped). Rust `i128` is `Int128`.
    """

    var at: Instant
    var delta_bytes: Int128


struct ProcessSampler(Copyable, ImplicitlyCopyable):
    """Shared, demand-driven process memory sampler (single-threaded state of `native::Inner`)."""

    var subscribers: Int
    var generation: UInt64
    var worker_gen: UInt64
    var worker: WorkerState
    var latest_sample: Optional[MemorySample]
    var spawn_pending: Optional[UInt64]

    def __init__(out self):
        self.subscribers = 0
        self.generation = 0
        self.worker_gen = 0
        self.worker = WorkerState()
        self.latest_sample = None
        self.spawn_pending = None

    def subscribe(mut self) -> SamplingLease:
        self.subscribers += 1
        return SamplingLease()

    def release(mut self, lease: SamplingLease):
        """Rust `Drop for SamplingLease` -> `unsubscribe`."""
        self.subscribers = max(self.subscribers - 1, 0)
        if self.subscribers == 0:
            self.generation = self.generation + 1
            self.latest_sample = None
            if self.worker.tag == WORKER_REQUESTED:
                self.worker = WorkerState(WORKER_IDLE, False)

    def active_leases(self) -> Int:
        return self.subscribers

    def latest(self) -> Optional[MemorySample]:
        return self.latest_sample

    def request(mut self) -> RequestEffect:
        """`SamplingLease::request` core. A Spawn effect is recorded in `spawn_pending` (the
        thread that would run the read is DEFERRED)."""
        var effect = step_request(self.worker, self.worker_gen, self.subscribers)
        if effect.tag == EFFECT_SPAWN:
            self.spawn_pending = Optional[UInt64](effect.worker_gen)
        return effect

    def complete_read(mut self, read_gen: UInt64, sample: MemorySample) -> Bool:
        """Commit a finished read if its generation is still current. Returns whether the worker
        should keep looping (mirrors `complete_read`)."""
        if self.subscribers > 0 and self.generation == read_gen:
            self.latest_sample = Optional[MemorySample](sample)
        if self.subscribers == 0:
            self.worker = WorkerState(WORKER_STOPPED, False)
            return False
        if self.worker.tag == WORKER_READING and self.worker.queued:
            self.worker = WorkerState(WORKER_REQUESTED, False)
        else:
            self.worker = WorkerState(WORKER_IDLE, False)
        return True


struct SamplingLease(Copyable, ImplicitlyCopyable):
    """Subscription token returned by `ProcessSampler.subscribe` (see `release`)."""

    def __init__(out self):
        pass
