# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-perf-monitor/src/process/native.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as golden_rust.rs (diff them; expect no output).

Mirrors the Rust `Inner` calls: `subscribe`/`release` (Rust `unsubscribe`), `request` (Rust
`step_request`; a Spawn effect is shown as the generation), `complete_read`, and the state fields.
Wake maps to `none`, as the Rust cfg(test) hook returns None for it.
"""
from std.collections import Optional
from rune_perf_monitor.process.mod import ProcessSampler, MemorySample, ProcessUsage
from rune_perf_monitor.process.native import WorkerState, WORKER_STOPPED, WORKER_IDLE, WORKER_REQUESTED, WORKER_READING, EFFECT_SPAWN
from rune_time.clock import Instant


def wname(w: WorkerState) -> String:
    if w.tag == WORKER_STOPPED:
        return "Stopped"
    if w.tag == WORKER_IDLE:
        return "Idle"
    if w.tag == WORKER_REQUESTED:
        return "Requested"
    return "Reading(queued=" + ("true" if w.queued else "false") + ")"


def lname(l: Optional[MemorySample]) -> String:
    if not l:
        return "none"
    var s = l.value().copy()
    var heap = String("none")
    if s.heap_live_bytes:
        heap = String(s.heap_live_bytes.value())
    return "at=" + String(s.at.nanos) + " heap=" + heap


def snap(label: String, s: ProcessSampler):
    print(label + ".subscribers=" + String(s.subscribers))
    print(label + ".generation=" + String(s.generation))
    print(label + ".worker=" + wname(s.worker))
    print(label + ".latest=" + lname(s.latest()))


def step(label: String, mut s: ProcessSampler):
    var e = s.request()
    var out = String("none")
    if e.tag == EFFECT_SPAWN:
        out = "Spawn(" + String(e.worker_gen) + ")"
    print(label + "=" + out)


def sample(nanos: Int, heap: Optional[Int64]) -> MemorySample:
    return MemorySample(Instant(nanos), ProcessUsage(), heap)


def main():
    var s = ProcessSampler()
    var s7 = sample(7, Optional[Int64](1024))
    var s9 = sample(9, None)
    var s11 = sample(11, Optional[Int64](-5))

    snap("fresh", s)
    step("step_no_subs", s)

    var lease = s.subscribe()
    snap("subscribed", s)
    step("step_spawn", s)
    step("step_again", s)
    snap("requested", s)

    print("complete_1=" + ("true" if s.complete_read(0, s7) else "false"))
    snap("completed_idle", s)

    step("step_wake", s)
    s.worker = WorkerState(WORKER_READING, False)
    step("step_queue", s)
    snap("reading_queued", s)
    print("complete_2=" + ("true" if s.complete_read(0, s9) else "false"))
    snap("completed_queued", s)

    s.release(lease)
    snap("unsubscribed", s)
    print("complete_stopped=" + ("true" if s.complete_read(0, s11) else "false"))
    snap("stopped", s)
    step("step_stopped_no_subs", s)

    _ = s.subscribe()
    step("step_respawn", s)
    s.worker = WorkerState(WORKER_READING, False)
    print("complete_stale=" + ("true" if s.complete_read(0, s11) else "false"))
    snap("stale", s)
