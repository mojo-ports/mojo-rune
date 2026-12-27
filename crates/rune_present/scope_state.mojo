# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/scope.rs (state) and
# crates/rune-present/src/timing/scope/slot.rs (ObservationSlot)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Explicit state for the per-window stage scope and observation delivery.

Replaces Rust's thread-locals (ACTIVE, OBS_ACTIVE, SINK), the process-wide NEXT_INSTANCE_ID and the
`Rc<RefCell<Option<hook>>>` slots with one `Timing` value passed to every call. Deviations:
- A hook is a token: `HostSlot.stage_present` / `obs_present` say whether the window's hook is in its
  slot, and a sink holds the host index it took it from (`ActiveSink.stage_hook` / `obs_hook`, -1 none).
  Rust moves the closure into the sink and back; here "calling the hook" appends to the host's log:
  `HostSlot.stage_log` (on_frame_stage) and `HostSlot.obs_log` (on_frame_observation).
- `Box<ActiveSink>` prev chain: `ScopeGuard.prev` holds it directly (no recursion).
- The clock is injected: `Timing.now` (Rust reads `rune_core::time::now()`).
- Drop-based guards are explicit: `scope_exit`, `stage_end`, `frame_scope_end` (scope.mojo).
- `FrameObservation` is a union over the payload types.
"""
from rune_present.build import (
    ObserverRegistry, ObserverSession, PipelineBuildEvent, LayerTargetAllocEvent,
    FrameAcquireTiming, PresentWorkerTiming,
)
from rune_present.stage import FrameStageEvent, WindowKeyEvent, WindowFocusEvent
from rune_present.encoded_types import FrameEncoded, FramePacingCode, CompletedPresentTime
from rune_present.fast_paths import FrameFastPaths
from rune_present.gpu import CompletedGpuTime, GpuMeta
from rune_present.touch import TouchEncodedTiming, TouchPresentTiming


union FrameObservation(Copyable):
    case Stage(FrameStageEvent)
    case FastPaths(FrameFastPaths)
    case Encoded(FrameEncoded)
    case GpuTime(CompletedGpuTime)
    case GpuMeta(GpuMeta)
    case PresentedTime(CompletedPresentTime)
    case GateSkip(FramePacingCode)
    case PipelineBuilt(PipelineBuildEvent)
    case LayerTargetAllocated(LayerTargetAllocEvent)
    case Acquire(FrameAcquireTiming)
    case PresentWorker(PresentWorkerTiming)
    case TouchEncoded(TouchEncodedTiming)
    case TouchPresented(TouchPresentTiming)
    case Interrupted()


@fieldwise_init
struct ObservationSlot(Copyable, ImplicitlyCopyable):
    """Rust `ObservationSlot`: `instance_id`, the gate handle, and the host index that owns the hook."""
    var instance_id: Int
    var gate: Int
    var host: Int


@fieldwise_init
struct HostSlot(Copyable):
    """One window's observability registration (Rust `HostObservabilityInner` plus its slots)."""
    var instance_id: Int
    var alive: Bool
    var has_window: Bool
    var window: String
    var has_stage: Bool
    var stage_gate: Int
    var stage_present: Bool
    var has_obs: Bool
    var obs_gate: Int
    var obs_present: Bool
    var has_key: Bool
    var has_focus: Bool
    var stage_log: List[FrameStageEvent]
    var obs_log: List[FrameObservation]
    var key_log: List[WindowKeyEvent]
    var focus_log: List[WindowFocusEvent]


@fieldwise_init
struct ActiveSink(Copyable, ImplicitlyCopyable):
    """Rust `ActiveSink` (the thread-local SINK). Hooks are host indices, -1 when none."""
    var instance_id: Int
    var obs_epoch: Optional[Int]
    var stage_hook: Int
    var obs_hook: Int
    var window_host: Int
    var seq: Optional[Int]
    var interrupted: Bool


struct Timing(Copyable):
    """The explicit stand-in for Rust's thread-locals plus the process-wide observer state."""
    var reg: ObserverRegistry
    var hosts: List[HostSlot]
    var next_instance: Int
    var active: Bool
    var obs_active: Bool
    var sink: Optional[ActiveSink]
    var now: Int

    def __init__(out self):
        self.reg = ObserverRegistry()
        self.hosts = List[HostSlot]()
        self.next_instance = 1
        self.active = False
        self.obs_active = False
        self.sink = Optional[ActiveSink]()
        self.now = 0


def restore_sink(mut t: Timing, var sink: ActiveSink):
    """Rust `RestoreSink::drop`: put `sink` back as the active sink."""
    var has_obs = sink.obs_hook >= 0
    t.sink = Optional[ActiveSink](sink)
    t.active = True
    t.obs_active = has_obs


def slot_deliver_with(mut t: Timing, slot: ObservationSlot, event: FrameObservation, allow_active_frame: Bool):
    """Rust `ObservationSlot::deliver_with`: the host's hook when present, else the active sink of
    the same window (only when it is not a plain seq-less scope, unless `allow_active_frame`)."""
    if t.hosts[slot.host].obs_present:
        t.hosts[slot.host].obs_log.append(event.copy())
        return
    if t.sink:
        var s = t.sink.value()
        if s.instance_id == slot.instance_id and (allow_active_frame or not s.seq) and s.obs_hook >= 0:
            t.sink = Optional[ActiveSink]()
            t.active = False
            t.obs_active = False
            t.hosts[s.obs_hook].obs_log.append(event.copy())
            restore_sink(t, s)


def slot_deliver_fast_paths(mut t: Timing, slot: ObservationSlot, snapshot: FrameFastPaths):
    slot_deliver_with(t, slot, FrameObservation.FastPaths(snapshot), False)


def slot_deliver_encoded(mut t: Timing, slot: ObservationSlot, frame: FrameEncoded):
    slot_deliver_with(t, slot, FrameObservation.Encoded(frame.copy()), False)


def slot_deliver_gpu_time(mut t: Timing, slot: ObservationSlot, completed: CompletedGpuTime):
    slot_deliver_with(t, slot, FrameObservation.GpuTime(completed), True)


def slot_deliver_gpu_meta(mut t: Timing, slot: ObservationSlot, meta: GpuMeta):
    slot_deliver_with(t, slot, FrameObservation.GpuMeta(meta), True)


def slot_deliver_presented_time(mut t: Timing, slot: ObservationSlot, completed: CompletedPresentTime):
    slot_deliver_with(t, slot, FrameObservation.PresentedTime(completed), True)


def slot_deliver_presented_time_for_epoch(
    mut t: Timing, slot: ObservationSlot, expected_epoch: Int, completed: CompletedPresentTime
):
    var st = t.reg.gates.state(slot.gate)
    if st[0] and st[1] == expected_epoch:
        slot_deliver_with(t, slot, FrameObservation.PresentedTime(completed), True)


def slot_deliver_gate_skip(mut t: Timing, slot: ObservationSlot, code: FramePacingCode):
    slot_deliver_with(t, slot, FrameObservation.GateSkip(code), True)


def slot_deliver_pipeline_built(mut t: Timing, slot: ObservationSlot, event: PipelineBuildEvent):
    slot_deliver_with(t, slot, FrameObservation.PipelineBuilt(event), True)


def slot_deliver_layer_target_allocated(mut t: Timing, slot: ObservationSlot, event: LayerTargetAllocEvent):
    slot_deliver_with(t, slot, FrameObservation.LayerTargetAllocated(event), True)


def slot_deliver_frame_acquire(mut t: Timing, slot: ObservationSlot, timing: FrameAcquireTiming):
    slot_deliver_with(t, slot, FrameObservation.Acquire(timing), True)


def slot_deliver_present_worker(mut t: Timing, slot: ObservationSlot, timing: PresentWorkerTiming):
    slot_deliver_with(t, slot, FrameObservation.PresentWorker(timing), True)


def slot_deliver_touch_encoded(mut t: Timing, slot: ObservationSlot, timing: TouchEncodedTiming):
    slot_deliver_with(t, slot, FrameObservation.TouchEncoded(timing), False)


def slot_deliver_touch_presented_for_epoch(
    mut t: Timing, slot: ObservationSlot, expected_epoch: Int, timing: TouchPresentTiming
):
    var st = t.reg.gates.state(slot.gate)
    if st[0] and st[1] == expected_epoch:
        slot_deliver_with(t, slot, FrameObservation.TouchPresented(timing), True)


def slot_drain_background_pipeline_builds(mut t: Timing, slot: ObservationSlot):
    """Delivers queued warm-thread builds for this observer's active (observer_id, epoch) session."""
    var st = t.reg.gates.state(slot.gate)
    if not st[0] or not t.reg.has_pending_background_pipeline_builds():
        return
    var session = ObserverSession(slot.instance_id, st[1])
    var evs = t.reg.drain_background_pipeline_builds_for(session)
    for ev in evs:
        slot_deliver_pipeline_built(t, slot, ev)
