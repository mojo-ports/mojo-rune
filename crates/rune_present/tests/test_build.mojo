# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-present/src/timing/build_tests.rs and build_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Not ported (reason per test):
# - concurrent_push_drain_and_teardown_no_deadlock_or_leak, the thread-spawning parts of
#   present_worker_events_isolate_sessions... and enabled_gate_delivers... (warm build pushed from std::thread): no threads
#   here; the same pushes are made on the one thread (the sequential model).
# - fifo_sizes... `SmallBuf::spilled()` assertions and the `capacity()` assertions (generation_bumps...,
#   snapshot_observer_states... spill): SmallBuf/allocation capacity is not modelled.
# - reentrant_drain...: a Rust callback can push and drain from inside the drain; the Mojo drain returns a List,
#   so the same checks run as drain / push / drain in sequence.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_present.build import *
from rune_present.encoded_reports import FrameReports, PresentMeta
from rune_present.scope import *
from rune_present.scope_state import Timing, FrameObservation, ObservationSlot
from rune_present.stage import FrameStage
from rune_present.encoded_types import FramePacingCode


def pipe_keys(log: List[FrameObservation]) -> List[String]:
    var out = List[String]()
    for ev in log:
        match ev:
            case FrameObservation.PipelineBuilt(p):
                out.append(p.key)
            case _:
                pass
    return out^


def pipe_events(log: List[FrameObservation]) -> List[PipelineBuildEvent]:
    var out = List[PipelineBuildEvent]()
    for ev in log:
        match ev:
            case FrameObservation.PipelineBuilt(p):
                out.append(p)
            case _:
                pass
    return out^


def layer_events(log: List[FrameObservation]) -> List[LayerTargetAllocEvent]:
    var out = List[LayerTargetAllocEvent]()
    for ev in log:
        match ev:
            case FrameObservation.LayerTargetAllocated(l):
                out.append(l)
            case _:
                pass
    return out^


def worker_events(log: List[FrameObservation]) -> List[PresentWorkerTiming]:
    var out = List[PresentWorkerTiming]()
    for ev in log:
        match ev:
            case FrameObservation.PresentWorker(w):
                out.append(w)
            case _:
                pass
    return out^


def acquire_events(log: List[FrameObservation]) -> List[FrameAcquireTiming]:
    var out = List[FrameAcquireTiming]()
    for ev in log:
        match ev:
            case FrameObservation.Acquire(a):
                out.append(a)
            case _:
                pass
    return out^


def build_ev(key: String, seq: Optional[Int], warm: Bool) -> PipelineBuildEvent:
    return PipelineBuildEvent(key, 0, 10_000, warm, not warm, seq)


def make_host(mut t: Timing, gate: Int, window: String) -> Int:
    return host_new(t, False, -1, True, gate, False, False, Optional[String](window))


def test_disabled_gate_skips_ui_pipeline_and_layer_events() raises:
    var t = Timing()
    var gate = t.reg.new_gate(False)
    var h = make_host(t, gate, "main")
    var reports = FrameReports.with_observability(t, False, wants_stages(t, h), observation_slot(t, h), Optional[String]("main"))
    var fs = enter_frame(t, h, reports)
    assert_false(obs_active(t), "disabled FrameGate must keep obs_active false")
    emit_pipeline_built(t, build_ev("uber", Optional[Int](), False))
    emit_layer_target_allocated(t, LayerTargetAllocEvent(256, 128, "Bgra8UnormSrgb", 256 * 128 * 4, False, Optional[Int]()))
    frame_scope_end(t, fs)
    reports.end_attempt(fs.saved_attempt)
    assert_equal(len(t.hosts[h].obs_log), 0, "disabled gate must emit zero build events")


def test_enabled_gate_delivers_ui_events_with_seq_and_drains_warm_thread_builds() raises:
    var t = Timing()
    var gate = t.reg.new_gate(True)
    var h = make_host(t, gate, "main")
    var reports = FrameReports.with_observability(t, False, wants_stages(t, h), observation_slot(t, h), Optional[String]("main"))
    assert_false(Bool(t.reg.active_observer_session(Optional[Int]())), "untagged build must never attach to sole observer")
    assert_false(Bool(t.reg.active_observer_session(Optional[Int](0))), "zero observer id must never match")
    var session = t.reg.active_observer_session(observer_id(t, h)).value()
    t.now = 777
    # The warm-thread build (pushed from another thread in Rust) is queued for this session.
    t.reg.push_background_pipeline_build(session, build_ev("layer gaussian", Optional[Int](), True))
    assert_true(t.reg.has_pending_background_pipeline_builds())

    var fs = enter_frame(t, h, reports)
    assert_true(obs_active(t))
    emit_pipeline_built(t, build_ev("uber", Optional[Int](), False))
    emit_layer_target_allocated(t, LayerTargetAllocEvent(512, 256, "Bgra8UnormSrgb", 512 * 256 * 4, False, Optional[Int]()))
    emit_layer_target_allocated(t, LayerTargetAllocEvent(512, 256, "Bgra8UnormSrgb", 512 * 256 * 4, True, Optional[Int]()))
    frame_scope_end(t, fs)
    reports.end_attempt(fs.saved_attempt)

    assert_false(t.reg.has_pending_background_pipeline_builds())
    var pipes = pipe_events(t.hosts[h].obs_log)
    assert_equal(len(pipes), 2)
    assert_equal(pipes[0].key, "uber")
    assert_false(pipes[0].warm_thread)
    assert_true(pipes[0].precompiled)
    assert_equal(pipes[0].seq.value(), 0)
    assert_equal(pipes[1].key, "layer gaussian")
    assert_true(pipes[1].warm_thread)
    assert_false(Bool(pipes[1].seq))

    var layers = layer_events(t.hosts[h].obs_log)
    assert_equal(len(layers), 2)
    assert_equal(layers[0].width, 512)
    assert_equal(layers[0].height, 256)
    assert_equal(layers[0].format, "Bgra8UnormSrgb")
    assert_equal(layers[0].bytes, 512 * 256 * 4)
    assert_false(layers[0].reused_pool)
    assert_equal(layers[0].seq.value(), 0)
    assert_true(layers[1].reused_pool)
    assert_equal(layers[1].seq.value(), 0)

    # Disabling the last gate clears any unconsumed warm builds and drops any gate.
    t.reg.push_background_pipeline_build(session, build_ev("stale", Optional[Int](), True))
    t.reg.set_gate_enabled(gate, False)
    host_drop(t, h)
    assert_false(t.reg.any_gate_enabled())
    assert_false(t.reg.has_pending_background_pipeline_builds())


def test_cross_window_warm_builds_drain_only_into_originating_observer_and_ignore_non_frame_scopes() raises:
    var t = Timing()
    var gate_a = t.reg.new_gate(True)
    var gate_b = t.reg.new_gate(True)
    var ha = make_host(t, gate_a, "win-a")
    var hb = make_host(t, gate_b, "win-b")
    var reports_a = FrameReports.with_observability(t, False, wants_stages(t, ha), observation_slot(t, ha), Optional[String]("win-a"))
    var reports_b = FrameReports.with_observability(t, False, wants_stages(t, hb), observation_slot(t, hb), Optional[String]("win-b"))

    # Ambiguous None lookup with 2 active observers refuses to guess.
    assert_false(Bool(t.reg.active_observer_session(Optional[Int]())))
    var session_a = t.reg.active_observer_session(observer_id(t, ha)).value()
    var session_b = t.reg.active_observer_session(observer_id(t, hb)).value()
    assert_true(session_a.observer_id != session_b.observer_id)

    t.reg.push_background_pipeline_build(session_a, build_ev("win_a_blur", Optional[Int](), True))

    # Out-of-frame scope on window A must NOT drain background builds.
    var g = scope_stages(t, ha, Optional[Int]())
    scope_exit(t, g)
    assert_equal(len(pipe_keys(t.hosts[ha].obs_log)), 0, "non-frame scope must not drain warm builds")
    assert_true(t.reg.has_pending_background_pipeline_builds())

    # Frame on window B must NOT steal window A's warm build.
    var fsb = enter_frame(t, hb, reports_b)
    frame_scope_end(t, fsb)
    reports_b.end_attempt(fsb.saved_attempt)
    assert_equal(len(pipe_keys(t.hosts[hb].obs_log)), 0, "window B must not steal window A's warm build")
    assert_true(t.reg.has_pending_background_pipeline_builds())

    # Frame on window A drains strictly its own warm build.
    var fsa = enter_frame(t, ha, reports_a)
    frame_scope_end(t, fsa)
    reports_a.end_attempt(fsa.saved_attempt)
    assert_equal(pipe_keys(t.hosts[ha].obs_log), ["win_a_blur"])
    assert_false(t.reg.has_pending_background_pipeline_builds())


def test_disable_and_reenable_drops_stale_warm_builds_without_leaking_into_new_epoch() raises:
    var t = Timing()
    # Keep an unrelated window enabled so the active count never drops to 0.
    var _other = t.reg.new_gate(True)
    var gate = t.reg.new_gate(True)
    var h = make_host(t, gate, "main")
    var reports = FrameReports.with_observability(t, False, wants_stages(t, h), observation_slot(t, h), Optional[String]("main"))

    var old_session = t.reg.active_observer_session(observer_id(t, h)).value()
    assert_true(t.reg.is_observer_session_active(old_session))

    t.reg.push_background_pipeline_build(old_session, build_ev("queued_before_disable", Optional[Int](), True))

    t.reg.set_gate_enabled(gate, False)
    assert_false(t.reg.is_observer_session_active(old_session))
    t.reg.set_gate_enabled(gate, True)
    var new_session = t.reg.active_observer_session(observer_id(t, h)).value()
    assert_true(new_session.epoch != old_session.epoch)
    assert_false(t.reg.is_observer_session_active(old_session), "old epoch must stay inactive after re-enable")

    # A build started before disabling finishes after re-enable: dropped on push.
    t.reg.push_background_pipeline_build(old_session, build_ev("finished_after_reenable", Optional[Int](), True))
    # A fresh build under the new epoch succeeds.
    t.reg.push_background_pipeline_build(new_session, build_ev("fresh_new_epoch", Optional[Int](), True))

    var fs = enter_frame(t, h, reports)
    frame_scope_end(t, fs)
    reports.end_attempt(fs.saved_attempt)
    assert_equal(pipe_keys(t.hosts[h].obs_log), ["fresh_new_epoch"])
    assert_false(t.reg.has_pending_background_pipeline_builds())


def test_present_worker_events_isolate_sessions_prune_stale_epochs_and_deliver_acquire() raises:
    var t = Timing()
    t.now = 5_000
    var gate_a = t.reg.new_gate(True)
    var gate_b = t.reg.new_gate(True)
    var ha = make_host(t, gate_a, "page-a")
    var hb = make_host(t, gate_b, "page-b")
    var reports_a = FrameReports.with_observability(t, False, True, observation_slot(t, ha), Optional[String]("page-a"))
    var reports_b = FrameReports.with_observability(t, False, True, observation_slot(t, hb), Optional[String]("page-b"))

    var span = ObservationSpan(t.now, 2_000_000)
    var fs = enter_frame(t, ha, reports_a)
    var pair = reports_a.obs_session(t).value()
    assert_equal(pair.seq, 0)
    var session_a = pair.session
    reports_a.deliver_frame_acquire(t, FrameAcquireTiming(pair.seq, Optional[Int](), Optional[ObservationSpan](), Optional[ObservationSpan](span)))
    frame_scope_end(t, fs)
    reports_a.end_attempt(fs.saved_attempt)
    var acq = acquire_events(t.hosts[ha].obs_log)
    assert_equal(len(acq), 1)
    assert_equal(acq[0].seq, 0)
    assert_true(acq[0].image_wait.value() == span)

    # Queue page A's worker completion; page B's frame must NOT steal it.
    var ev_a = PresentWorkerTiming(0, Optional[ObservationSpan](span), Optional[ObservationSpan](span))
    t.reg.push_background_present_worker(session_a, ev_a)
    assert_true(t.reg.has_pending_background_present_workers())
    var fsb = enter_frame(t, hb, reports_b)
    frame_scope_end(t, fsb)
    reports_b.end_attempt(fsb.saved_attempt)
    assert_equal(len(worker_events(t.hosts[hb].obs_log)), 0)
    assert_true(t.reg.has_pending_background_present_workers())

    # Page A drains its own completion on its next frame.
    var fsa = enter_frame(t, ha, reports_a)
    frame_scope_end(t, fsa)
    reports_a.end_attempt(fsa.saved_attempt)
    var seen = worker_events(t.hosts[ha].obs_log)
    assert_equal(len(seen), 1)
    assert_true(seen[0] == ev_a)
    assert_false(t.reg.has_pending_background_present_workers())

    # Toggling page A's gate off and back on invalidates stale epoch completions.
    var stale_ev = PresentWorkerTiming(7, Optional[ObservationSpan](span), Optional[ObservationSpan]())
    t.reg.push_background_present_worker(session_a, stale_ev)
    t.reg.set_gate_enabled(gate_a, False)
    t.reg.set_gate_enabled(gate_a, True)
    t.reg.push_background_present_worker(session_a, stale_ev)
    var fsa2 = enter_frame(t, ha, reports_a)
    frame_scope_end(t, fsa2)
    reports_a.end_attempt(fsa2.saved_attempt)
    assert_equal(len(worker_events(t.hosts[ha].obs_log)), 1)
    assert_false(t.reg.has_pending_background_present_workers())

    # Dropping an observer unregisters it and prunes queued PresentWorkerTiming entries.
    var fsb2 = enter_frame(t, hb, reports_b)
    var session_b = reports_b.obs_session(t).value().session
    frame_scope_end(t, fsb2)
    reports_b.end_attempt(fsb2.saved_attempt)
    t.reg.push_background_present_worker(session_b, stale_ev)
    assert_true(t.reg.has_pending_background_present_workers())
    host_drop(t, hb)
    host_drop(t, ha)
    t.reg.set_gate_enabled(gate_a, False)
    t.reg.set_gate_enabled(gate_b, False)
    assert_false(t.reg.has_pending_background_present_workers())


# ----- build_fast_tests.rs -----


@fieldwise_init
struct RefEntry(Copyable, ImplicitlyCopyable):
    var reg: Bool
    var rid: Int
    var ep: Int
    var en: Bool


struct XorShift64(Copyable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next_usize(mut self, bound: Int) -> Int:
        var x = self.s
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.s = x
        return Int(x % UInt64(bound))


def build_states_of(entries: List[RefEntry]) -> List[ObserverState]:
    var states = List[ObserverState]()
    for idx in range(len(entries)):
        var e = entries[idx]
        if e.reg:
            states.append(ObserverState(10 + idx, e.rid, e.ep, e.en))
    return states^


def ref_active(entries: List[RefEntry], observer_id: Int, epoch: Int, reg_id: Int) -> Bool:
    for idx in range(len(entries)):
        var e = entries[idx]
        if e.reg and e.en and e.rid == reg_id and 10 + idx == observer_id and e.ep == epoch:
            return True
    return False


def ref_partition(mut ref_vec: List[QueuedEvent[Int]], entries: List[RefEntry], target: ObserverSession) -> List[Int]:
    var kept = List[QueuedEvent[Int]]()
    var out = List[Int]()
    for entry in ref_vec:
        if entry.session == target:
            if ref_active(entries, entry.session.observer_id, entry.session.epoch, entry.reg_id):
                out.append(entry.event)
        elif ref_active(entries, entry.session.observer_id, entry.session.epoch, entry.reg_id):
            kept.append(entry)
    ref_vec = kept^
    return out^


def ev_list(q: BackgroundQueue[Int]) -> List[Int]:
    var out = List[Int]()
    for e in q.items:
        out.append(e.event)
    return out^


def same_ints(a: List[Int], b: List[Int]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def test_fifo_sizes_eviction_boundaries() raises:
    var target = ObserverSession(42, 1)
    var states = List[ObserverState]()
    states.append(ObserverState(42, 1, 1, True))
    var counts = List[Int]()
    counts.append(0)
    counts.append(1)
    counts.append(7)
    counts.append(8)
    counts.append(9)
    counts.append(64)
    counts.append(200)
    counts.append(255)
    counts.append(256)
    counts.append(257)
    counts.append(320)
    var cap = MAX_PENDING_BACKGROUND_BUILDS
    for n in counts:
        var q = BackgroundQueue[Int]()
        for i in range(n):
            q.push_locked(QueuedEvent[Int](target, 1, i))
        var expected_len = min(n, cap)
        assert_equal(q.count(), expected_len)
        var drained = q.partition_locked(states, target)
        assert_equal(len(drained), expected_len)
        assert_equal(q.count(), 0)
        var start = max(0, n - cap)
        for k in range(len(drained)):
            assert_equal(drained[k], start + k)


def test_vecdeque_wraparound_and_random_oracle_parity() raises:
    var entries = List[RefEntry]()
    for _ in range(4):
        entries.append(RefEntry(True, 1, 1, True))
    var q = BackgroundQueue[Int]()
    var ref_vec = List[QueuedEvent[Int]]()
    var next_val = 0
    var next_reg = 2
    var s0 = ObserverSession(10, 1)
    var s1 = ObserverSession(11, 1)
    # Force head wraparound and eviction across the ring boundary before fuzzing.
    for rnd in range(4):
        for i in range(180):
            var sess = s0 if (i + rnd) % 3 == 0 else s1
            var entry = QueuedEvent[Int](sess, 1, next_val)
            q.push_locked(entry)
            if len(ref_vec) >= MAX_PENDING_BACKGROUND_BUILDS:
                _ = ref_vec.pop(0)
            ref_vec.append(entry)
            next_val += 1
        var drained = q.partition_locked(build_states_of(entries), s0)
        var ref_out = ref_partition(ref_vec, entries, s0)
        assert_true(same_ints(drained, ref_out))
        assert_equal(q.count(), len(ref_vec))

    var rng = XorShift64(0x9E37_79B9_7F4A_7C15)
    for _ in range(2000):
        var op = rng.next_usize(10)
        var slot = rng.next_usize(4)
        var obs_id = 10 + slot
        var e = entries[slot]
        if op <= 5:
            var push_ep = e.ep
            if e.reg and e.ep > 0 and rng.next_usize(5) == 0:
                push_ep = e.ep - 1
            var entry = QueuedEvent[Int](ObserverSession(obs_id, push_ep), e.rid, next_val)
            q.push_locked(entry)
            if len(ref_vec) >= MAX_PENDING_BACKGROUND_BUILDS:
                _ = ref_vec.pop(0)
            ref_vec.append(entry)
            next_val += 1
        elif op == 6 and e.reg and rng.next_usize(4) == 0:
            entries[slot] = RefEntry(True, next_reg, 0, True)
            next_reg += 1
        elif op == 6:
            entries[slot] = RefEntry(True, e.rid, e.ep + 1, (not e.reg) or (not e.en))
        elif op <= 8:
            var target_ep = e.ep
            if e.reg and e.ep > 0 and rng.next_usize(4) == 0:
                target_ep = e.ep - 1
            var target = ObserverSession(obs_id, target_ep)
            var drained = q.partition_locked(build_states_of(entries), target)
            var ref_out = ref_partition(ref_vec, entries, target)
            assert_true(same_ints(drained, ref_out), "step")
        elif e.reg:
            entries[slot] = RefEntry(False, e.rid, e.ep, False)
            q.purge_observer(obs_id, Optional[Int]())
            var kept = List[QueuedEvent[Int]]()
            for r in ref_vec:
                if r.session.observer_id != obs_id:
                    kept.append(r)
            ref_vec = kept^
        else:
            q.clear()
            ref_vec = List[QueuedEvent[Int]]()
        assert_equal(q.count(), len(ref_vec), "count")
        var ql = ev_list(q)
        var rl = List[Int]()
        for r in ref_vec:
            rl.append(r.event)
        assert_true(same_ints(ql, rl), "queue")


def test_classify_session_handles_active_stale_superseded_and_newer_epochs() raises:
    var states = List[ObserverState]()
    states.append(ObserverState(1, 2, 5, True))
    states.append(ObserverState(2, 3, 3, False))
    var a = SessionVerdict.Active
    var st = SessionVerdict.Stale
    var nw = SessionVerdict.NewerThanSnapshot
    # (observer_id, epoch, reg_id, expected)
    assert_true(classify_session(states, ObserverSession(1, 5), 2) == a)
    assert_true(classify_session(states, ObserverSession(1, 4), 2) == st)
    assert_true(classify_session(states, ObserverSession(1, 6), 2) == nw)
    assert_true(classify_session(states, ObserverSession(1, 5), 1) == st)
    assert_true(classify_session(states, ObserverSession(1, 9), 1) == st)
    assert_true(classify_session(states, ObserverSession(2, 3), 3) == st)
    assert_true(classify_session(states, ObserverSession(2, 2), 3) == st)
    assert_true(classify_session(states, ObserverSession(2, 4), 3) == nw)
    assert_true(classify_session(states, ObserverSession(99, 0), 1) == st)


def test_generation_bumps_and_none_enabled_prune() raises:
    var reg = ObserverRegistry()
    var queue = BackgroundQueue[Int]()
    var g0 = queue.invalidation_gen
    queue.clear()
    assert_equal(queue.invalidation_gen, g0 + 1)
    queue.purge_observer(1, Optional[Int]())
    assert_equal(queue.invalidation_gen, g0 + 2)

    var id = 1 << 40
    var gate = reg.new_gate(False)
    var r0 = reg.register_gen
    reg.register_observer(id, gate)
    assert_true(reg.register_gen > r0)
    assert_true(Bool(reg.upgrade_observer_gate(id)), "live disabled gate upgrades")
    reg.release_gate(gate)
    assert_false(Bool(reg.upgrade_observer_gate(id)), "released gate does not upgrade")
    reg.unregister_observer(id)

    # No gate enabled: the snapshot is NoneEnabled and a take clears the queue and bumps the generation.
    var target = ObserverSession(id + 1, 0)
    reg.builds.push_locked(QueuedEvent[PipelineBuildEvent](target, 1, build_ev("x", Optional[Int](), False)))
    var g_before = reg.builds.invalidation_gen
    var drained = reg.take_builds(target)
    assert_equal(len(drained), 0)
    assert_false(reg.builds.has_queued())
    assert_equal(reg.builds.invalidation_gen, g_before + 1)


def test_stale_push_after_disable_or_reenable_does_not_evict_valid_events() raises:
    var reg = ObserverRegistry()
    var id_a = (1 << 40) + 10_001
    var id_b = (1 << 40) + 10_002
    var gate_a = reg.new_gate(True)
    var gate_b = reg.new_gate(True)
    reg.register_observer(id_a, gate_a)
    reg.register_observer(id_b, gate_b)
    var session_a = reg.active_observer_session(Optional[Int](id_a)).value()
    var session_b = reg.active_observer_session(Optional[Int](id_b)).value()
    var queue = BackgroundQueue[Int]()
    var inv_gen = queue.invalidation_gen
    var ua = reg.upgrade_observer_gate(id_a).value()
    var ub = reg.upgrade_observer_gate(id_b).value()

    # Disable A while B remains enabled so neither queue clears and invalidation_gen stays flat.
    reg.set_gate_enabled(gate_a, False)
    assert_equal(queue.invalidation_gen, inv_gen)
    for seq in range(MAX_PENDING_BACKGROUND_BUILDS):
        queue.push_locked(QueuedEvent[Int](session_b, ub.reg_id, seq))
    var st_a = reg.gates.state(gate_a)
    var r1 = queue.try_push_locked(inv_gen, st_a[0] and st_a[1] == session_a.epoch, QueuedEvent[Int](session_a, ua.reg_id, 9999))
    assert_false(Bool(r1), "disabled gate must drop stale push without eviction")
    reg.set_gate_enabled(gate_a, True)
    st_a = reg.gates.state(gate_a)
    var r2 = queue.try_push_locked(inv_gen, st_a[0] and st_a[1] == session_a.epoch, QueuedEvent[Int](session_a, ua.reg_id, 9998))
    assert_false(Bool(r2), "re-enabled gate with older epoch must drop stale push")
    queue.purge_observer((1 << 40) + 99_999, Optional[Int]())
    var r3 = queue.try_push_locked(inv_gen, True, QueuedEvent[Int](session_b, ub.reg_id, 8888))
    assert_true(Bool(r3), "stale invalidation_gen must retry without evicting")
    assert_equal(r3.value(), 8888)
    var states = reg.snapshot_observer_states().states.copy()
    var got = queue.partition_locked(states, session_b)
    assert_equal(len(got), MAX_PENDING_BACKGROUND_BUILDS)
    for k in range(len(got)):
        assert_equal(got[k], k)
    assert_false(queue.has_queued())


def test_same_id_replacement_purges_old_epoch_without_infinite_retry() raises:
    var reg = ObserverRegistry()
    var id = (1 << 40) + 15_001
    var gate_old = reg.new_gate(True)
    for _ in range(3):
        reg.set_gate_enabled(gate_old, False)
        reg.set_gate_enabled(gate_old, True)
    reg.register_observer(id, gate_old)
    var old_session = reg.active_observer_session(Optional[Int](id)).value()
    assert_true(old_session.epoch >= 5, "expected high epoch before replace")

    var local_q = BackgroundQueue[Int]()
    local_q.push_locked(QueuedEvent[Int](old_session, reg.upgrade_observer_gate(id).value().reg_id, 42))
    reg.push_background_pipeline_build(old_session, build_ev("old_ep", Optional[Int](1), False))

    # Replace with a fresh gate starting at epoch 0.
    var gate_new = reg.new_gate(True)
    reg.register_observer(id, gate_new)
    var new_session = reg.active_observer_session(Optional[Int](id)).value()
    assert_equal(new_session.epoch, 0)

    var seen = reg.drain_background_pipeline_builds_for(new_session)
    var seen_old = reg.drain_background_pipeline_builds_for(old_session)
    assert_equal(len(seen) + len(seen_old), 0)
    var states = reg.snapshot_observer_states().states.copy()
    assert_equal(len(local_q.partition_locked(states, new_session)), 0)
    assert_false(local_q.has_queued())

    # Replacing epoch 0 with a second epoch-0 gate also suppresses stale registration delivery.
    local_q.push_locked(QueuedEvent[Int](new_session, reg.upgrade_observer_gate(id).value().reg_id, 77))
    var gate_third = reg.new_gate(True)
    reg.register_observer(id, gate_third)
    var third_session = reg.active_observer_session(Optional[Int](id)).value()
    assert_equal(third_session.epoch, 0)
    local_q.push_locked(QueuedEvent[Int](third_session, reg.upgrade_observer_gate(id).value().reg_id, 88))
    var states2 = reg.snapshot_observer_states().states.copy()
    var got = local_q.partition_locked(states2, third_session)
    assert_equal(len(got), 1)
    assert_equal(got[0], 88)
    assert_false(local_q.has_queued())
    reg.unregister_observer(id)


def test_delayed_purge_preserves_newer_registration_events() raises:
    var q = BackgroundQueue[Int]()
    var id = (1 << 40) + 16_001
    var other = (1 << 40) + 16_002
    q.push_locked(QueuedEvent[Int](ObserverSession(id, 0), 1, 10))
    q.push_locked(QueuedEvent[Int](ObserverSession(id, 0), 2, 20))
    q.push_locked(QueuedEvent[Int](ObserverSession(id, 0), 3, 30))
    q.push_locked(QueuedEvent[Int](ObserverSession(other, 0), 1, 99))
    q.purge_observer(id, Optional[Int](2))
    assert_equal(q.count(), 3)
    assert_true(same_ints(ev_list(q), [20, 30, 99]))
    q.purge_observer(id, Optional[Int]())
    assert_equal(q.count(), 1)
    assert_true(same_ints(ev_list(q), [99]))


def test_snapshot_observer_states_lists_every_registration_with_its_gate_state() raises:
    var reg = ObserverRegistry()
    var base = (1 << 40) + 20_000
    var total = 16
    var ids = List[Int]()
    var expected = List[Bool]()
    for i in range(total):
        var id = base + i
        var enabled = i == 0 or i % 2 == 1
        var gate = reg.new_gate(enabled)
        reg.register_observer(id, gate)
        ids.append(id)
        expected.append(enabled)
    var snap = reg.snapshot_observer_states()
    assert_false(snap.none_enabled)
    assert_equal(len(snap.states), total)
    for i in range(total):
        var found = False
        for s in snap.states:
            if s.observer_id == ids[i]:
                found = True
                assert_true(s.reg_id > 0)
                assert_equal(s.enabled, expected[i])
        assert_true(found)
    for i in range(total):
        reg.unregister_observer(ids[i])


def test_reentrant_drain_allows_push_nested_drain_and_observer_mutations() raises:
    var reg = ObserverRegistry()
    var id_a = (1 << 40) + 30_001
    var id_b = (1 << 40) + 30_002
    var gate_a = reg.new_gate(True)
    reg.register_observer(id_a, gate_a)
    var session_a = reg.active_observer_session(Optional[Int](id_a)).value()
    var queue = BackgroundQueue[Int]()
    var reg_a = reg.upgrade_observer_gate(id_a).value().reg_id
    queue.push_locked(QueuedEvent[Int](session_a, reg_a, 1))
    queue.push_locked(QueuedEvent[Int](session_a, reg_a, 2))
    # The outer drain.
    var outer = queue.partition_locked(reg.snapshot_observer_states().states, session_a)
    assert_true(same_ints(outer, [1, 2]))
    # A push from inside the drain is seen by the nested (next) drain.
    queue.push_locked(QueuedEvent[Int](session_a, reg_a, 99))
    var gate_b = reg.new_gate(True)
    reg.register_observer(id_b, gate_b)
    var session_b = reg.active_observer_session(Optional[Int](id_b)).value()
    queue.push_locked(QueuedEvent[Int](session_b, reg.upgrade_observer_gate(id_b).value().reg_id, 555))
    reg.unregister_observer(id_b)
    queue.purge_observer(id_b, Optional[Int]())
    var nested = queue.partition_locked(reg.snapshot_observer_states().states, session_a)
    assert_true(same_ints(nested, [99]))
    assert_false(queue.has_queued())

    reg.push_background_pipeline_build(session_a, build_ev("pub_outer", Optional[Int](3), True))
    var pub_seen = pipe_keys_of(reg.drain_background_pipeline_builds_for(session_a))
    assert_equal(pub_seen, ["pub_outer"])
    reg.push_background_pipeline_build(session_a, build_ev("pub_inner", Optional[Int](4), True))
    reg.push_background_present_worker(session_a, PresentWorkerTiming(7, Optional[ObservationSpan](), Optional[ObservationSpan]()))
    var w = reg.drain_background_present_workers_for(session_a)
    assert_equal(len(w), 1)
    assert_equal(w[0].seq, 7)
    var pub_seen2 = pipe_keys_of(reg.drain_background_pipeline_builds_for(session_a))
    assert_equal(pub_seen2, ["pub_inner"])
    reg.unregister_observer(id_a)


def pipe_keys_of(evs: List[PipelineBuildEvent]) -> List[String]:
    var out = List[String]()
    for e in evs:
        out.append(e.key)
    return out^


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
