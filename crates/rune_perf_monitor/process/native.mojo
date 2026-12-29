# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/process/native.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Native sampler state machine (single-threaded): worker lifecycle and request effects.

The Rust worker thread (`rune-perf-memory`), its Condvar and `WorkerExitGuard` are not ported:
Mojo 1.3 has no threads (thread rule). `step_request` and the `WorkerState` / `RequestEffect`
types are ported exactly; `process/mod.mojo` drives them from `ProcessSampler`.
This module needs no `MemorySample`, so it does not import `process/mod.mojo` (no cycle).
"""



struct WorkerState(Copyable, ImplicitlyCopyable, Equatable):
    """Explicit worker lifecycle: Stopped, Idle, Requested, Reading(queued)."""

    var tag: Int  # 0 Stopped, 1 Idle, 2 Requested, 3 Reading
    var queued: Bool

    def __init__(out self):
        self.tag = 0
        self.queued = False

    def __init__(out self, tag: Int, queued: Bool):
        self.tag = tag
        self.queued = queued

    def __eq__(self, other: WorkerState) -> Bool:
        return self.tag == other.tag and self.queued == other.queued


comptime WORKER_STOPPED: Int = 0
comptime WORKER_IDLE: Int = 1
comptime WORKER_REQUESTED: Int = 2
comptime WORKER_READING: Int = 3


struct RequestEffect(Copyable, ImplicitlyCopyable, Equatable):
    """`RequestEffect`: NoOp, Wake, or Spawn(worker_gen)."""

    var tag: Int  # 0 NoOp, 1 Wake, 2 Spawn
    var worker_gen: UInt64

    def __init__(out self, tag: Int, worker_gen: UInt64):
        self.tag = tag
        self.worker_gen = worker_gen

    def __eq__(self, other: RequestEffect) -> Bool:
        return self.tag == other.tag and self.worker_gen == other.worker_gen


comptime EFFECT_NOOP: Int = 0
comptime EFFECT_WAKE: Int = 1
comptime EFFECT_SPAWN: Int = 2


def step_request(
    mut worker: WorkerState, mut worker_gen: UInt64, subscribers: Int
) -> RequestEffect:
    """`step_request` from native.rs."""
    if subscribers == 0:
        return RequestEffect(EFFECT_NOOP, 0)
    if worker.tag == WORKER_STOPPED:
        worker_gen = worker_gen + 1  # wrapping in Rust; cannot overflow UInt64 in practice
        worker = WorkerState(WORKER_REQUESTED, False)
        return RequestEffect(EFFECT_SPAWN, worker_gen)
    if worker.tag == WORKER_IDLE:
        worker = WorkerState(WORKER_REQUESTED, False)
        return RequestEffect(EFFECT_WAKE, 0)
    if worker.tag == WORKER_REQUESTED:
        return RequestEffect(EFFECT_NOOP, 0)
    worker.queued = True
    return RequestEffect(EFFECT_NOOP, 0)
