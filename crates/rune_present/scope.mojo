# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/scope.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Per-window stage scope stack and observation delivery guards (explicit state; see scope_state.mojo).

Deviations:
- RAII guards become explicit calls: `scope_exit(t, guard)` (StageScopeGuard::drop), `stage_end(t, g)`
  (StageGuard::end/drop), `frame_scope_end(t, fs)` (FrameStageScope::end). Callers must call them in the
  Rust drop order: the stage guard ends before the scope guard.
- `HostObservability` is an index into `Timing.hosts` (-1 is Rust's `HostObservability(None)`).
- `WindowObservability` registrations are passed as arguments to `host_new`; the `on_stages_active`
  callback is not ported (it only carries a closure).
- The stage/obs/key/focus hooks are the host's logs (`stage_log`, `obs_log`, `key_log`, `focus_log`).
- `Instant` is the injected `Timing.now`.
- `ios` is left out on purpose (Mojo targets Linux and macOS only); no ios cfg branch is ported.
"""
from rune_present.build import ObserverSession
from rune_present.stage import FrameStage, StageBoundary, FrameStageEvent, WindowKeyEvent, WindowFocusEvent
from rune_present.encoded_types import FramePacingCode
from rune_present.encoded_reports import FrameReports, SavedAttempt
from rune_present.scope_state import (
    Timing, HostSlot, ActiveSink, ObservationSlot, FrameObservation, restore_sink,
)
from rune_present.build import PipelineBuildEvent, LayerTargetAllocEvent
from rune_present.encoded_types import FrameEncoded


@fieldwise_init
struct ScopeGuard(Copyable, ImplicitlyCopyable):
    """Rust `StageScopeGuard`. `has_inner` false is the no-op guard. `stage_slot`/`obs_slot` are the
    hosts whose hook this guard lent out (-1 when none). `prev` is the sink to restore."""
    var has_inner: Bool
    var stage_slot: Int
    var obs_slot: Int
    var return_stage_to_prev: Bool
    var return_obs_to_prev: Bool
    var prev: Optional[ActiveSink]

    @staticmethod
    def none() -> ScopeGuard:
        return ScopeGuard(False, -1, -1, False, False, Optional[ActiveSink]())


@fieldwise_init
struct StageGuard(Copyable, ImplicitlyCopyable):
    """Rust `StageGuard`: `has` is `Some(stage)`."""
    var has: Bool
    var stage: FrameStage


struct FrameStageScope(Copyable):
    """Rust `FrameStageScope`: the Redraw stage guard, the scope guard and the saved attempt."""
    var redraw: StageGuard
    var scope: ScopeGuard
    var saved_attempt: SavedAttempt

    def __init__(out self, redraw: StageGuard, scope: ScopeGuard, saved_attempt: SavedAttempt):
        self.redraw = redraw
        self.scope = scope
        self.saved_attempt = saved_attempt


# ----- host registration -----

def host_new(
    mut t: Timing,
    has_stage: Bool,
    stage_gate: Int,
    has_obs: Bool,
    obs_gate: Int,
    has_key: Bool,
    has_focus: Bool,
    window: Optional[String],
) -> Int:
    """Rust `HostObservability::new`. Returns the host index, or -1 when nothing is registered.
    `stage_gate` is -1 for "no gate" (always enabled); `obs_gate` is the observation gate handle."""
    var stages_active = has_stage or has_obs
    if not stages_active and not has_key and not has_focus:
        return -1
    var instance_id = t.next_instance
    t.next_instance += 1
    var h = len(t.hosts)
    var win = window.value() if window else String("")
    t.hosts.append(
        HostSlot(
            instance_id, True, Bool(window), win,
            has_stage, stage_gate, has_stage,
            has_obs, obs_gate, has_obs,
            has_key, has_focus,
            List[FrameStageEvent](), List[FrameObservation](),
            List[WindowKeyEvent](), List[WindowFocusEvent](),
        )
    )
    if has_obs:
        t.reg.register_observer(instance_id, obs_gate)
    return h


def host_drop(mut t: Timing, h: Int):
    """Rust `Drop for HostObservabilityInner`: unregisters an observation host."""
    if h < 0 or not t.hosts[h].alive:
        return
    t.hosts[h].alive = False
    if t.hosts[h].has_obs:
        t.reg.unregister_observer(t.hosts[h].instance_id)


def wants_stages(t: Timing, h: Int) -> Bool:
    return h >= 0 and (t.hosts[h].has_stage or t.hosts[h].has_obs)


def observer_id(t: Timing, h: Int) -> Optional[Int]:
    if h >= 0 and t.hosts[h].has_obs:
        return Optional[Int](t.hosts[h].instance_id)
    return Optional[Int]()


def observation_slot(t: Timing, h: Int) -> Optional[ObservationSlot]:
    if h >= 0 and t.hosts[h].has_obs:
        return Optional[ObservationSlot](ObservationSlot(t.hosts[h].instance_id, t.hosts[h].obs_gate, h))
    return Optional[ObservationSlot]()


def _want_stage(t: Timing, h: Int) -> Bool:
    if h < 0 or not t.hosts[h].has_stage:
        return False
    var g = t.hosts[h].stage_gate
    return g < 0 or t.reg.gates.enabled(g)


def _obs_epoch_of(t: Timing, h: Int) -> Optional[Int]:
    if h >= 0 and t.hosts[h].has_obs:
        var st = t.reg.gates.state(t.hosts[h].obs_gate)
        if st[0]:
            return Optional[Int](st[1])
    return Optional[Int]()


# ----- scope open / close -----

def enter_frame(mut t: Timing, h: Int, mut reports: FrameReports) -> FrameStageScope:
    """Rust `HostObservability::enter_frame`: samples the gates, latches demand into `reports`, opens the
    scope for `reports.next_seq()` and enters `FrameStage::Redraw`."""
    var want_stage = _want_stage(t, h)
    var has_state = h >= 0 and t.hosts[h].has_obs
    var enabled = False
    var epoch = 0
    if has_state:
        var st = t.reg.gates.state(t.hosts[h].obs_gate)
        enabled = st[0]
        epoch = st[1]
    var obs_epoch = Optional[Int](epoch) if enabled else Optional[Int]()
    var saved = reports.begin_attempt(has_state, enabled, epoch)
    var scope = scope_stages_with(t, h, reports.next_seq(), want_stage, obs_epoch)
    var redraw = stage_enter(t, FrameStage.Redraw)
    return FrameStageScope(redraw, scope, saved)


def frame_scope_end(mut t: Timing, mut fs: FrameStageScope):
    """Rust `FrameStageScope::end`: ends Redraw first, then drops the scope."""
    stage_end(t, fs.redraw)
    var s = fs.scope
    scope_exit(t, s)
    fs.scope = ScopeGuard.none()


def scope_stages(mut t: Timing, h: Int, seq: Optional[Int]) -> ScopeGuard:
    """Rust `HostObservability::scope_stages`."""
    var want_stage = _want_stage(t, h)
    return scope_stages_with(t, h, seq, want_stage, _obs_epoch_of(t, h))


def scope_stages_with(
    mut t: Timing, h: Int, seq: Optional[Int], want_stage: Bool, obs_epoch: Optional[Int]
) -> ScopeGuard:
    if not want_stage and not obs_epoch and not t.active:
        return ScopeGuard.none()
    return scope_stages_slow(t, h, seq, want_stage, obs_epoch)


def _take_slot(mut t: Timing, want: Bool, slot: Int) -> Tuple[Int, Int]:
    """Rust `take_slot`: returns (hook token, slot to return to). (-1, -1) when nothing was taken."""
    if want and slot >= 0 and t.hosts[slot].stage_present:
        t.hosts[slot].stage_present = False
        return (slot, slot)
    return (-1, -1)


def _take_obs_slot(mut t: Timing, want: Bool, slot: Int) -> Tuple[Int, Int]:
    if want and slot >= 0 and t.hosts[slot].obs_present:
        t.hosts[slot].obs_present = False
        return (slot, slot)
    return (-1, -1)


def _install_if_any(
    mut t: Timing, h: Int, stage_hook: Int, obs_hook: Int, obs_epoch: Optional[Int], seq: Optional[Int]
) -> Bool:
    var any = stage_hook >= 0 or obs_hook >= 0
    if h < 0 or not any:
        return False
    var has_obs = obs_hook >= 0
    var epoch_for_sink = obs_epoch if has_obs else Optional[Int]()
    t.sink = Optional[ActiveSink](
        ActiveSink(t.hosts[h].instance_id, epoch_for_sink, stage_hook, obs_hook, h, seq, False)
    )
    t.active = True
    t.obs_active = has_obs
    return True


def _notify_interrupted(mut t: Timing, var outer: ActiveSink) -> ActiveSink:
    """Delivers `Interrupted` once to an outer redraw (seq set) that is being masked."""
    var first = False
    if outer.seq:
        first = not outer.interrupted
        outer.interrupted = True
    if not first or outer.obs_hook < 0:
        return outer
    t.hosts[outer.obs_hook].obs_log.append(FrameObservation.Interrupted())
    return outer


def _lend(stage_slot: Int, obs_slot: Int, prev: Optional[ActiveSink]) -> ScopeGuard:
    return ScopeGuard(True, stage_slot, obs_slot, False, False, prev)


def scope_stages_slow(
    mut t: Timing, h: Int, seq: Optional[Int], want_stage: Bool, obs_epoch: Optional[Int]
) -> ScopeGuard:
    var want_obs = Bool(obs_epoch)
    var prev = t.sink
    t.sink = Optional[ActiveSink]()
    t.active = False
    t.obs_active = False
    var instance_id = 0
    if h >= 0:
        instance_id = t.hosts[h].instance_id
    var stage_ref = h if (h >= 0 and t.hosts[h].has_stage) else -1
    var obs_ref = h if (h >= 0 and t.hosts[h].has_obs) else -1
    if prev and prev.value().instance_id == instance_id:
        var outer = prev.value()
        if not outer.seq and seq:
            # borrow_or_lend for the stage hook
            var stage_tok: Int
            var stage_slot = -1
            var ret_stage = False
            if want_stage and outer.stage_hook >= 0:
                stage_tok = outer.stage_hook
                outer.stage_hook = -1
                ret_stage = True
            else:
                var ts = _take_slot(t, want_stage, stage_ref)
                stage_tok = ts[0]
                stage_slot = ts[1]
            # borrow_or_lend for the observation hook
            var obs_tok: Int
            var obs_slot = -1
            var ret_obs = False
            if want_obs and outer.obs_hook >= 0:
                obs_tok = outer.obs_hook
                outer.obs_hook = -1
                ret_obs = True
            else:
                var to = _take_obs_slot(t, want_obs, obs_ref)
                obs_tok = to[0]
                obs_slot = to[1]
            _ = _install_if_any(t, h, stage_tok, obs_tok, obs_epoch, seq)
            return ScopeGuard(True, stage_slot, obs_slot, ret_stage, ret_obs, Optional[ActiveSink](outer))
        var lent = _notify_interrupted(t, outer)
        return _lend(-1, -1, Optional[ActiveSink](lent))
    var prev2 = Optional[ActiveSink]()
    if prev:
        prev2 = Optional[ActiveSink](_notify_interrupted(t, prev.value()))
    var ts2 = _take_slot(t, want_stage, stage_ref)
    var to2 = _take_obs_slot(t, want_obs, obs_ref)
    var installed = _install_if_any(t, h, ts2[0], to2[0], obs_epoch, seq)
    if not installed and not prev2:
        return ScopeGuard.none()
    return _lend(ts2[1], to2[1], prev2)


def scope_exit(mut t: Timing, var g: ScopeGuard):
    """Rust `Drop for StageScopeGuard` (+ `RestoreScopeOnExit::drop`)."""
    if not g.has_inner:
        return
    var current = t.sink
    t.sink = Optional[ActiveSink]()
    t.active = False
    t.obs_active = False
    if current:
        var cur = current.value()
        # Drain background events into the still-open sink (Rust drains before restoring).
        if t.reg.has_pending_background_events() and cur.seq and cur.obs_epoch and cur.obs_hook >= 0:
            var session = ObserverSession(cur.instance_id, cur.obs_epoch.value())
            var builds = t.reg.drain_background_pipeline_builds_for(session)
            for ev in builds:
                t.hosts[cur.obs_hook].obs_log.append(FrameObservation.PipelineBuilt(ev))
            var workers = t.reg.drain_background_present_workers_for(session)
            for w in workers:
                t.hosts[cur.obs_hook].obs_log.append(FrameObservation.PresentWorker(w))
        # RestoreScopeOnExit::drop: return borrowed hooks.
        var prev_sink = g.prev
        if g.return_stage_to_prev and prev_sink:
            var p = prev_sink.value()
            p.stage_hook = cur.stage_hook
            prev_sink = Optional[ActiveSink](p)
            cur.stage_hook = -1
        elif g.stage_slot >= 0 and cur.stage_hook >= 0:
            t.hosts[g.stage_slot].stage_present = True
            cur.stage_hook = -1
        if g.return_obs_to_prev and prev_sink:
            var p2 = prev_sink.value()
            p2.obs_hook = cur.obs_hook
            prev_sink = Optional[ActiveSink](p2)
            cur.obs_hook = -1
        elif g.obs_slot >= 0 and cur.obs_hook >= 0:
            t.hosts[g.obs_slot].obs_present = True
            cur.obs_hook = -1
        g.prev = prev_sink
    var prev = g.prev
    t.sink = prev
    t.active = Bool(prev)
    t.obs_active = False
    if prev:
        t.obs_active = prev.value().obs_hook >= 0


def mask_outer_scope(mut t: Timing) -> ScopeGuard:
    """Rust `mask_outer_scope`: hides any active sink so inner runtimes never leak events into it."""
    if not t.active:
        return ScopeGuard.none()
    var outer = t.sink
    t.sink = Optional[ActiveSink]()
    t.active = False
    t.obs_active = False
    if outer:
        return _lend(-1, -1, Optional[ActiveSink](_notify_interrupted(t, outer.value())))
    return ScopeGuard.none()


# ----- queries -----

def active(t: Timing) -> Bool:
    return t.active


def obs_active(t: Timing) -> Bool:
    return t.obs_active


def current_observer_id(t: Timing) -> Optional[Int]:
    if not t.obs_active or not t.sink:
        return Optional[Int]()
    return Optional[Int](t.sink.value().instance_id)


def current_observer_session(t: Timing) -> Optional[ObserverSession]:
    if not t.obs_active or not t.sink:
        return Optional[ObserverSession]()
    var s = t.sink.value()
    if s.obs_epoch:
        return Optional[ObserverSession](ObserverSession(s.instance_id, s.obs_epoch.value()))
    return Optional[ObserverSession]()


# ----- emission -----

def _restore(mut t: Timing, var sink: ActiveSink):
    restore_sink(t, sink)


def _emit_slow(mut t: Timing, stage: FrameStage, boundary: StageBoundary):
    if not t.sink:
        return
    var sink = t.sink.value()
    t.sink = Optional[ActiveSink]()
    t.active = False
    t.obs_active = False
    var has_window = False
    var window = String("")
    if sink.window_host >= 0 and t.hosts[sink.window_host].has_window:
        has_window = True
        window = t.hosts[sink.window_host].window
    var event = FrameStageEvent(t.now, stage, boundary, window, has_window, sink.seq)
    if sink.stage_hook >= 0:
        t.hosts[sink.stage_hook].stage_log.append(event)
    if sink.obs_hook >= 0:
        t.hosts[sink.obs_hook].obs_log.append(FrameObservation.Stage(event))
    _restore(t, sink)


def emit(mut t: Timing, stage: FrameStage, boundary: StageBoundary):
    if t.active:
        _emit_slow(t, stage, boundary)


def stage_enter(mut t: Timing, stage: FrameStage) -> StageGuard:
    if t.active:
        _emit_slow(t, stage, StageBoundary.Begin)
        return StageGuard(True, stage)
    return StageGuard(False, stage)


def stage_end(mut t: Timing, mut g: StageGuard):
    if g.has:
        g.has = False
        _emit_slow(t, g.stage, StageBoundary.End)


def emit_pipeline_built(mut t: Timing, var event: PipelineBuildEvent):
    if not t.obs_active or not t.sink:
        return
    var sink = t.sink.value()
    t.sink = Optional[ActiveSink]()
    t.active = False
    t.obs_active = False
    if not event.seq and not event.warm_thread:
        event.seq = sink.seq
    if sink.obs_hook >= 0:
        t.hosts[sink.obs_hook].obs_log.append(FrameObservation.PipelineBuilt(event))
    _restore(t, sink)


def emit_layer_target_allocated(mut t: Timing, var event: LayerTargetAllocEvent):
    if not t.obs_active or not t.sink:
        return
    var sink = t.sink.value()
    t.sink = Optional[ActiveSink]()
    t.active = False
    t.obs_active = False
    if not event.seq:
        event.seq = sink.seq
    if sink.obs_hook >= 0:
        t.hosts[sink.obs_hook].obs_log.append(FrameObservation.LayerTargetAllocated(event))
    _restore(t, sink)


# ----- key / focus reports -----

def report_key(
    mut t: Timing, h: Int, pressed: Bool, repeat: Bool, has_focus: Bool, input_time: Optional[Int]
):
    if h >= 0 and t.hosts[h].has_key:
        var win = t.hosts[h].window
        t.hosts[h].key_log.append(
            WindowKeyEvent(t.now, input_time, win, t.hosts[h].has_window, pressed, repeat, has_focus)
        )


def report_focus(mut t: Timing, h: Int, focused: Bool):
    if h >= 0 and t.hosts[h].has_focus:
        var win = t.hosts[h].window
        t.hosts[h].focus_log.append(WindowFocusEvent(t.now, win, t.hosts[h].has_window, focused))
