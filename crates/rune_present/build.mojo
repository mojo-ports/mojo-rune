# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/build.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pipeline-build, layer-target, acquire and present-worker timing records, plus the bounded
off-thread event queues and the observer registry that gates them.

Deviations (single-threaded redesign, no Mutex/atomics/statics/Arc):
- Rust's process-wide statics (OBSERVERS, the two BackgroundQueues, OBSERVER_REGISTER_GEN) live in one explicit
  `ObserverRegistry` value. Gates are `Int` handles into its `GateRegistry` (stage.mojo).
- `BackgroundQueue.count` is `len(items)`; `invalidation_gen` stays a counter bumped by clear/purge.
- `WeakGate` is a gate handle checked with `GateRegistry.is_alive`; `upgrade` returns the observer entry
  when its gate is still alive.
- Lock-retry loops in push/take_for are not needed: nothing can change between the snapshot and the
  lock. The `try_push_locked` retry path is kept and tested directly.
- Callbacks: `drain_*_for` return the drained events in FIFO order instead of invoking `f`; events pushed
  by the caller after a drain are seen by the next drain (the reentrancy test is sequentialised).
- Durations and Instants are `Int` ns. `Option<(u32,u32)>` sizes are `width`/`height` fields.
- Background clear: when the last enabled gate turns off (`GateRegistry.background_clears` moves), both
  queues are cleared, as `clear_background_*` does in Rust.
- `ios` is left out on purpose (pacing/ios.rs and ios_tests.rs are not ported): Mojo targets Linux and macOS
  only. wasm32 paths are not ported for the same reason.
"""
from rune_present.stage import GateRegistry


comptime MAX_PENDING_BACKGROUND_BUILDS: Int = 256


@fieldwise_init
struct ObserverSession(Copyable, ImplicitlyCopyable, Equatable):
    """Rust `ObserverSession { observer_id, epoch }`."""
    var observer_id: Int
    var epoch: Int

    def __eq__(self, o: ObserverSession) -> Bool:
        return self.observer_id == o.observer_id and self.epoch == o.epoch


@fieldwise_init
struct PipelineBuildEvent(Copyable, ImplicitlyCopyable, Equatable):
    var key: String
    var completed_at: Int
    var duration: Int
    var warm_thread: Bool
    var precompiled: Bool
    var seq: Optional[Int]

    def __eq__(self, o: PipelineBuildEvent) -> Bool:
        return (
            self.key == o.key and self.completed_at == o.completed_at and self.duration == o.duration
            and self.warm_thread == o.warm_thread and self.precompiled == o.precompiled
            and self.seq == o.seq
        )


@fieldwise_init
struct LayerTargetAllocEvent(Copyable, ImplicitlyCopyable):
    var width: Int
    var height: Int
    var format: String
    var bytes: Int
    var reused_pool: Bool
    var seq: Optional[Int]


@fieldwise_init
struct ObservationSpan(Copyable, ImplicitlyCopyable, Equatable):
    var completed_at: Int
    var duration: Int

    def __eq__(self, o: ObservationSpan) -> Bool:
        return self.completed_at == o.completed_at and self.duration == o.duration


@fieldwise_init
struct FrameAcquireTiming(Copyable, ImplicitlyCopyable):
    var seq: Int
    var waited_on_seq: Optional[Int]
    var prev_worker_wait: Optional[ObservationSpan]
    var image_wait: Optional[ObservationSpan]


@fieldwise_init
struct PresentWorkerTiming(Copyable, ImplicitlyCopyable, Equatable):
    var seq: Int
    var submit: Optional[ObservationSpan]
    var present: Optional[ObservationSpan]

    def __eq__(self, o: PresentWorkerTiming) -> Bool:
        return self.seq == o.seq and self.submit == o.submit and self.present == o.present


@fieldwise_init
struct QueuedEvent[T: ImplicitlyCopyable & Deinitable](Copyable, ImplicitlyCopyable):
    var session: ObserverSession
    var reg_id: Int
    var event: Self.T


@fieldwise_init
struct ObserverEntry(Copyable, ImplicitlyCopyable):
    """Rust `(observer_id, reg_id, WeakGate)`; `gate` is a `GateRegistry` handle."""
    var observer_id: Int
    var reg_id: Int
    var gate: Int


@fieldwise_init
struct ObserverState(Copyable, ImplicitlyCopyable):
    var observer_id: Int
    var reg_id: Int
    var epoch: Int
    var enabled: Bool


enum SessionVerdict(Copyable, ImplicitlyCopyable, Equatable):
    case Active
    case Stale
    case NewerThanSnapshot


def classify_session(states: List[ObserverState], session: ObserverSession, reg_id: Int) -> SessionVerdict:
    var found = False
    var st = ObserverState(0, 0, 0, False)
    for s in states:
        if s.observer_id == session.observer_id:
            st = s
            found = True
            break
    if not found:
        return SessionVerdict.Stale
    # Superseded registration for the same observer_id.
    if reg_id != st.reg_id:
        return SessionVerdict.Stale
    if session.epoch > st.epoch:
        return SessionVerdict.NewerThanSnapshot
    if st.enabled and session.epoch == st.epoch:
        return SessionVerdict.Active
    return SessionVerdict.Stale


struct ObserverSnapshot(Copyable):
    var none_enabled: Bool
    var states: List[ObserverState]
    var register_gen: Int

    def __init__(out self, none_enabled: Bool, var states: List[ObserverState], register_gen: Int):
        self.none_enabled = none_enabled
        self.states = states^
        self.register_gen = register_gen


struct BackgroundQueue[T: ImplicitlyCopyable & Deinitable](Copyable):
    """Bounded FIFO of session-tagged events (Rust `BackgroundQueue<T>`)."""
    var items: List[QueuedEvent[Self.T]]
    var invalidation_gen: Int

    def __init__(out self):
        self.items = List[QueuedEvent[Self.T]]()
        self.invalidation_gen = 0

    def count(self) -> Int:
        return len(self.items)

    def has_queued(self) -> Bool:
        return len(self.items) > 0

    def purge_observer(mut self, observer_id: Int, min_keep_reg_id: Optional[Int]):
        """Removes entries for `observer_id` older than `min_keep_reg_id` (all of them when None)."""
        if len(self.items) > 0:
            var kept = List[QueuedEvent[Self.T]]()
            for e in self.items:
                var keep = e.session.observer_id != observer_id
                if min_keep_reg_id:
                    keep = keep or e.reg_id >= min_keep_reg_id.value()
                if keep:
                    kept.append(e)
            self.items = kept^
        self.invalidation_gen += 1

    def push_locked(mut self, entry: QueuedEvent[Self.T]):
        if len(self.items) >= MAX_PENDING_BACKGROUND_BUILDS:
            _ = self.items.pop(0)
        self.items.append(entry)

    def try_push_locked(
        mut self, expected_inv_gen: Int, gate_ok: Bool, entry: QueuedEvent[Self.T]
    ) -> Optional[Self.T]:
        """Pushes unless the gate is no longer enabled at the entry's epoch (dropped) or an invalidation
        raced in (returns the event for retry)."""
        if not gate_ok:
            return Optional[Self.T]()
        if self.invalidation_gen != expected_inv_gen:
            return Optional[Self.T](entry.event)
        self.push_locked(entry)
        return Optional[Self.T]()

    def partition_locked(mut self, states: List[ObserverState], session: ObserverSession) -> List[Self.T]:
        """Drains `session`'s events (only from its current registration) and keeps other active ones."""
        var target_reg = Optional[Int]()
        for s in states:
            if s.observer_id == session.observer_id and s.enabled and s.epoch == session.epoch:
                target_reg = Optional[Int](s.reg_id)
                break
        var out = List[Self.T]()
        var n = len(self.items)
        var kept = List[QueuedEvent[Self.T]]()
        for _ in range(n):
            var entry = self.items.pop(0)
            if entry.session == session:
                if target_reg and target_reg.value() == entry.reg_id:
                    out.append(entry.event)
            elif classify_session(states, entry.session, entry.reg_id) == SessionVerdict.Active:
                kept.append(entry)
        self.items = kept^
        return out^

    def clear(mut self):
        self.items = List[QueuedEvent[Self.T]]()
        self.invalidation_gen += 1


struct ObserverRegistry(Copyable):
    """Explicit replacement for Rust's process-wide observer and background-queue statics."""
    var gates: GateRegistry
    var observers: List[ObserverEntry]
    var register_gen: Int
    var builds: BackgroundQueue[PipelineBuildEvent]
    var workers: BackgroundQueue[PresentWorkerTiming]

    def __init__(out self):
        self.gates = GateRegistry()
        self.observers = List[ObserverEntry]()
        self.register_gen = 0
        self.builds = BackgroundQueue[PipelineBuildEvent]()
        self.workers = BackgroundQueue[PresentWorkerTiming]()

    # ----- gates -----

    def new_gate(mut self, enabled: Bool) -> Int:
        return self.gates.new_gate(enabled)

    def set_gate_enabled(mut self, gate: Int, enabled: Bool):
        var before = self.gates.background_clears
        self.gates.set_enabled(gate, enabled)
        self._after_gate_change(before)

    def release_gate(mut self, gate: Int):
        var before = self.gates.background_clears
        self.gates.release(gate)
        self._after_gate_change(before)

    def _after_gate_change(mut self, before: Int):
        if self.gates.background_clears != before:
            self.clear_background_pipeline_builds()
            self.clear_background_present_workers()

    def any_gate_enabled(self) -> Bool:
        return self.gates.any_gate_enabled()

    # ----- registration -----

    def register_observer(mut self, observer_id: Int, gate: Int):
        var had_existing = False
        var kept = List[ObserverEntry]()
        for e in self.observers:
            if e.observer_id == observer_id:
                had_existing = True
            elif self.gates.is_alive(e.gate):
                kept.append(e)
        self.observers = kept^
        var reg_id = self.register_gen + 1
        self.observers.append(ObserverEntry(observer_id, reg_id, gate))
        self.register_gen = reg_id
        if had_existing:
            self.builds.purge_observer(observer_id, Optional[Int](reg_id))
            self.workers.purge_observer(observer_id, Optional[Int](reg_id))

    def unregister_observer(mut self, observer_id: Int):
        var kept = List[ObserverEntry]()
        for e in self.observers:
            if e.observer_id != observer_id and self.gates.is_alive(e.gate):
                kept.append(e)
        self.observers = kept^
        self.builds.purge_observer(observer_id, Optional[Int]())
        self.workers.purge_observer(observer_id, Optional[Int]())

    def upgrade_observer_gate(mut self, observer_id: Int) -> Optional[ObserverEntry]:
        """The first registration for `observer_id` whose gate is alive; prunes dead registrations."""
        var found = Optional[ObserverEntry]()
        var kept = List[ObserverEntry]()
        for e in self.observers:
            if e.observer_id == observer_id and not found:
                if self.gates.is_alive(e.gate):
                    found = Optional[ObserverEntry](e)
                    kept.append(e)
            elif self.gates.is_alive(e.gate):
                kept.append(e)
        self.observers = kept^
        return found

    def snapshot_observer_states(mut self) -> ObserverSnapshot:
        if not self.gates.any_gate_enabled():
            return ObserverSnapshot(True, List[ObserverState](), self.register_gen)
        var reg_gen = self.register_gen
        var kept = List[ObserverEntry]()
        var states = List[ObserverState]()
        for e in self.observers:
            if self.gates.is_alive(e.gate):
                kept.append(e)
                var st = self.gates.state(e.gate)
                states.append(ObserverState(e.observer_id, e.reg_id, st[1], st[0]))
        self.observers = kept^
        return ObserverSnapshot(False, states^, reg_gen)

    # ----- session queries -----

    def active_observer_session(mut self, preferred_observer_id: Optional[Int]) -> Optional[ObserverSession]:
        """Strict match on `preferred_observer_id`; untagged (None or 0) or ambiguous lookups yield None."""
        if not preferred_observer_id:
            return Optional[ObserverSession]()
        var id = preferred_observer_id.value()
        if id == 0:
            return Optional[ObserverSession]()
        if not self.gates.any_gate_enabled():
            return Optional[ObserverSession]()
        var up = self.upgrade_observer_gate(id)
        if not up:
            return Optional[ObserverSession]()
        var st = self.gates.state(up.value().gate)
        if st[0]:
            return Optional[ObserverSession](ObserverSession(id, st[1]))
        return Optional[ObserverSession]()

    def is_observer_session_active(mut self, session: ObserverSession) -> Bool:
        if not self.gates.any_gate_enabled():
            return False
        var up = self.upgrade_observer_gate(session.observer_id)
        if not up:
            return False
        var st = self.gates.state(up.value().gate)
        return st[0] and st[1] == session.epoch

    # ----- push / take -----

    def push_builds(mut self, session: ObserverSession, event: PipelineBuildEvent):
        if not self.gates.any_gate_enabled():
            return
        var up = self.upgrade_observer_gate(session.observer_id)
        if not up:
            return
        var reg_id = up.value().reg_id
        var st = self.gates.state(up.value().gate)
        if not (st[0] and st[1] == session.epoch):
            return
        _ = self.builds.try_push_locked(
            self.builds.invalidation_gen, True,
            QueuedEvent[PipelineBuildEvent](session, reg_id, event),
        )

    def push_workers(mut self, session: ObserverSession, event: PresentWorkerTiming):
        if not self.gates.any_gate_enabled():
            return
        var up = self.upgrade_observer_gate(session.observer_id)
        if not up:
            return
        var reg_id = up.value().reg_id
        var st = self.gates.state(up.value().gate)
        if not (st[0] and st[1] == session.epoch):
            return
        _ = self.workers.try_push_locked(
            self.workers.invalidation_gen, True,
            QueuedEvent[PresentWorkerTiming](session, reg_id, event),
        )

    def take_builds(mut self, session: ObserverSession) -> List[PipelineBuildEvent]:
        var snap = self.snapshot_observer_states()
        if not self.builds.has_queued():
            return List[PipelineBuildEvent]()
        if snap.none_enabled:
            self.builds.items = List[QueuedEvent[PipelineBuildEvent]]()
            self.builds.invalidation_gen += 1
            return List[PipelineBuildEvent]()
        return self.builds.partition_locked(snap.states, session)

    def take_workers(mut self, session: ObserverSession) -> List[PresentWorkerTiming]:
        var snap = self.snapshot_observer_states()
        if not self.workers.has_queued():
            return List[PresentWorkerTiming]()
        if snap.none_enabled:
            self.workers.items = List[QueuedEvent[PresentWorkerTiming]]()
            self.workers.invalidation_gen += 1
            return List[PresentWorkerTiming]()
        return self.workers.partition_locked(snap.states, session)

    # ----- public-style API (mirrors the Rust free functions) -----

    def has_pending_background_pipeline_builds(self) -> Bool:
        return self.builds.has_queued()

    def has_pending_background_present_workers(self) -> Bool:
        return self.workers.has_queued()

    def has_pending_background_events(self) -> Bool:
        return self.builds.has_queued() or self.workers.has_queued()

    def push_background_pipeline_build(mut self, session: ObserverSession, event: PipelineBuildEvent):
        self.push_builds(session, event)

    def push_background_present_worker(mut self, session: ObserverSession, event: PresentWorkerTiming):
        self.push_workers(session, event)

    def drain_background_pipeline_builds_for(mut self, session: ObserverSession) -> List[PipelineBuildEvent]:
        if not self.builds.has_queued():
            return List[PipelineBuildEvent]()
        return self.take_builds(session)

    def drain_background_present_workers_for(mut self, session: ObserverSession) -> List[PresentWorkerTiming]:
        if not self.workers.has_queued():
            return List[PresentWorkerTiming]()
        return self.take_workers(session)

    def clear_background_pipeline_builds(mut self):
        self.builds.clear()

    def clear_background_present_workers(mut self):
        self.workers.clear()
