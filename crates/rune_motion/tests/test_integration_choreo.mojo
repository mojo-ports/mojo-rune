# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/tests/integration/choreo.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Integration tests on Choreography, PhaseAnimator and stagger, ported from tests/integration/choreo.rs (11 upstream tests).

Ported as value-only checks: the upstream assertions on start times, switches, values, touches and
the completion event are kept. Rust closures passed to `step`, `phase` and `stagger` become `Ops`
values built before the call.
Not ported by name: `choreography_first_use_handles_completion_delay_impulse_and_frozen_clock` is
ported as `..._completion_and_delayed_cues_and_frozen_clock` without its velocity-impulse op
(no `Spring` velocity builder in the Mojo port; `Anim.with_velocity` exists but the
impulse assertions were not carried over). Its delay is `Anim.with_delay`.
Adaptation notes: `store.set_node_time_scale` is `set_node_time_scale`; `Scene.store` is read
through the public field; the `Rect::new` helper is `Rect(x, y, w, h)`.
"""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.choreo import *
from rune_motion.curve import Anim, Curve
from rune_motion.easing import Easing
from rune_motion.keyframes import Keyframes
from rune_motion.play_keyframes import play_keyframes
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.store import AnimationStore
from rune_motion.compact import shrink_to_live
from rune_motion.store import MotionEvent
from rune_motion.tokens import SETTLE, SNAP
from rune_motion.value import F32, Rect, Vec2


def one(node: NodeId, target: Float32, var anim: Anim) -> Ops:
    var ops = Ops()
    ops.animate(node, prop_OPACITY(), F32(target), anim^)
    return ops^


def one_scale(node: NodeId, target: Float32, var anim: Anim) -> Ops:
    var ops = Ops()
    ops.animate(node, prop_SCALE(), F32(target), anim^)
    return ops^


def one_offset(node: NodeId, target: Vec2, var anim: Anim) -> Ops:
    var ops = Ops()
    ops.animate(node, prop_OFFSET(), target, anim^)
    return ops^


def test_stagger_delays_ripple_from_the_origin() raises:
    var d = List[Float32]()
    for i in range(5):
        d.append(stagger(i, 5, 0.1, StaggerFrom.First()))
    assert_equal(d[0], 0.0)
    assert_equal(d[1], 0.1)
    assert_equal(d[4], 0.4)
    var l = List[Float32]()
    for i in range(5):
        l.append(stagger(i, 5, 0.1, StaggerFrom.Last()))
    assert_equal(l[0], 0.4)
    assert_equal(l[4], 0.0)
    var c = List[Float32]()
    for i in range(5):
        c.append(stagger(i, 5, 0.1, StaggerFrom.Center()))
    assert_true(abs(c[0] - 0.2) < 1e-6 and c[2] == 0.0 and abs(c[4] - 0.2) < 1e-6, "center")
    var eased = Stagger(0.1).with_ease(Easing.ease_in())
    # Eased stagger keeps the ends and bunches the start.
    assert_true(eased.delay(0, 5) == 0.0 and abs(eased.delay(4, 5) - 0.4) < 1e-5, "ends")
    assert_true(eased.delay(1, 5) < 0.1, "bunched start")


def test_sequence_starts_on_arrival_not_on_physical_rest() raises:
    var store = AnimationStore()
    var a = NodeId(1)
    var b = NodeId(2)
    var c = NodeId(3)
    _ = store.set(a, prop_OPACITY(), F32(0.0))
    _ = store.set(b, prop_OPACITY(), F32(0.0))
    _ = store.set(c, prop_OPACITY(), F32(0.0))
    var ch = Choreography()
    var s1 = ch.step(Cue.now(), one(a, 1.0, Anim.from_spring(SETTLE())))
    var s2 = ch.step(Cue.arrived(s1).after(0.05), one(b, 1.0, Anim.from_spring(SETTLE())))
    var s3 = ch.step(Cue.settled(s2).not_before(1.5), one(c, 1.0, Anim.from_spring(SNAP())))
    var t: Float64 = 0.0
    while t < 4.0:
        store.set_time(t)
        ch.tick(store)
        store.tick()
        t += 1.0 / 120.0
    # Step 2 is scheduled exactly at s1's logical arrival (its 0.3 s duration) + 0.05.
    var st2 = ch.start_time(s2)
    assert_true(Bool(st2) and abs(st2.value() - 0.35) < 1e-6, "step 2 start")
    # Step 3 waits for physical rest *and* the guard.
    var st3 = ch.start_time(s3)
    assert_true(Bool(st3) and st3.value() >= 1.5, "step 3 waits")
    assert_true(ch.is_done(store), "done")
    assert_equal(store.get(a, prop_OPACITY()).value().v, 1.0)
    assert_equal(store.get(b, prop_OPACITY()).value().v, 1.0)
    assert_equal(store.get(c, prop_OPACITY()).value().v, 1.0)


def test_choreography_stagger_cascades_items() raises:
    var store = AnimationStore()
    var ids = List[NodeId]()
    for i in range(4):
        ids.append(NodeId(UInt64(i)))
    for n in ids:
        _ = store.set(n, prop_OFFSET(), Vec2(0.0, 12.0))
    var ch = Choreography()
    var steps = ch.stagger(Cue.now(), Stagger(0.04), 4)
    for i in range(4):
        ch.ops_mut(steps[i]).animate(ids[i], prop_OFFSET(), Vec2(0.0, 0.0), Anim.from_spring(SETTLE()))
    store.set_time(0.0)
    ch.tick(store)
    for i in range(4):
        var st = ch.start_time(steps[i])
        assert_true(Bool(st) and abs(st.value() - 0.04 * Float64(i)) < 1e-6, "stagger start")
    store.tick_at(0.05)
    var y0 = store.get(ids[0], prop_OFFSET()).value().y
    var y1 = store.get(ids[1], prop_OFFSET()).value().y
    var y2 = store.get(ids[2], prop_OFFSET()).value().y
    var y3 = store.get(ids[3], prop_OFFSET()).value().y
    assert_true(y0 < y1 and y1 < y2 and y2 == 12.0 and y3 == 12.0, "cascade order")


def pulse_phases(mut store: AnimationStore, reduced: Bool) raises -> List[Int]:
    store.set_reduced_motion(reduced)
    var n = NodeId(1)
    var ph = PhaseAnimator().phase(one_scale(n, 1.0, Anim.from_spring(SETTLE()))).phase(
        one_scale(n, 1.04, Anim.from_spring(SETTLE()))
    ).advance_on(When.Arrived)
    var phases = List[Int]()
    var t: Float64 = 0.0
    while t < 2.0:
        store.set_time(t)
        ph.tick(store)
        store.tick()
        phases.append(ph.current())
        t += 1.0 / 120.0
    return phases^


def test_phase_animator_cycles_and_holds_under_reduced_motion() raises:
    var store = AnimationStore()
    var phases = pulse_phases(store, False)
    var switches = 0
    for i in range(1, len(phases)):
        if phases[i] != phases[i - 1]:
            switches += 1
    # 0.3 s per phase for 2 s is about 6 switches.
    assert_true(switches >= 5 and switches <= 7, "switches " + String(switches))
    var store2 = AnimationStore()
    var held = pulse_phases(store2, True)
    for p in held:
        assert_equal(p, 0)


def test_a_cue_on_a_frozen_step_waits_and_scaled_steps_keep_one_clock() raises:
    # A frozen first step: the second waits for its arrival instead of never running.
    var store = AnimationStore()
    var a = NodeId(1)
    var b = NodeId(2)
    _ = store.set(a, prop_OPACITY(), F32(0.0))
    _ = store.set(b, prop_OPACITY(), F32(0.0))
    store.set_node_time_scale(a, 0.0)
    var ch = Choreography()
    var s1 = ch.step(Cue.now(), one(a, 1.0, Anim.from_spring(SETTLE())))
    var s2 = ch.step(Cue.arrived(s1), one(b, 1.0, Anim.from_spring(SETTLE())))
    for i in range(481):
        store.set_time(Float64(i) / 120.0)
        if i == 120:
            store.set_node_time_scale(a, 1.0)
        ch.tick(store)
        store.tick()
        if i == 119:
            assert_true(not ch.start_time(s2), "waits while its cue is frozen")
    # Resumed at 1 s, `a` arrives 0.3 s later.
    var st = ch.start_time(s2)
    assert_true(Bool(st) and abs(st.value() - 1.3) < 1e-3, "resumed start")
    assert_equal(store.get(b, prop_OPACITY()).value().v, 1.0)

    # Both at half speed: `b` starts when `a` arrives, 0.6 s in, and runs on the same curve.
    var store2 = AnimationStore()
    _ = store2.set(a, prop_OPACITY(), F32(0.0))
    _ = store2.set(b, prop_OPACITY(), F32(0.0))
    store2.set_node_time_scale(a, 0.5)
    store2.set_node_time_scale(b, 0.5)
    var ch2 = Choreography()
    var r1 = ch2.step(Cue.now(), one(a, 1.0, Anim.from_spring(SETTLE())))
    _ = ch2.step(Cue.arrived(r1), one(b, 1.0, Anim.from_spring(SETTLE())))
    var a_at: Float32 = 0.0
    var b_at: Float32 = 0.0
    for i in range(121):
        store2.set_time(Float64(i) / 120.0)
        ch2.tick(store2)
        store2.tick()
        if i == 24:
            a_at = store2.get(a, prop_OPACITY()).value().v
        if i == 96:
            b_at = store2.get(b, prop_OPACITY()).value().v
    assert_true(a_at > 0.05 and abs(a_at - b_at) < 1e-3, "b matches a on the same curve")


def test_a_once_phase_animator_waits_for_rest_and_stops_on_its_last_phase() raises:
    var n = NodeId(1)
    var store = AnimationStore()
    var ph = PhaseAnimator().phase(one_scale(n, 1.0, Anim.from_spring(SETTLE()))).phase(
        one_scale(n, 1.04, Anim.from_spring(SETTLE()))
    ).phase(one_scale(n, 0.98, Anim.from_spring(SETTLE()))).advance_on(When.Settled).hold(0.1).once()
    var phases = List[Int]()
    var moving = List[Bool]()
    for i in range(601):
        store.set_time(Float64(i) / 120.0)
        ph.tick(store)
        store.tick()
        phases.append(ph.current())
        moving.append(store.is_animating(n, prop_SCALE()))
    var switches = List[Int]()
    for i in range(1, len(phases)):
        if phases[i] != phases[i - 1]:
            switches.append(i)
    assert_equal(len(switches), 1)
    var k = switches[0]
    assert_equal(phases[k], 2)
    # `When::Settled` plus the hold: the track was at rest for 0.1 s before the switch.
    var any_moving = False
    for i in range(k - 12):
        if moving[i]:
            any_moving = True
    var rest = True
    for i in range(k - 12, k):
        if moving[i]:
            rest = False
    assert_true(any_moving and rest, "rest before switch")
    assert_equal(store.get(n, prop_SCALE()).value().v, 0.98)
    assert_equal(store.active_len(), 0)


def test_a_phase_started_frozen_advances_after_resuming() raises:
    var store = AnimationStore()
    var n = NodeId(1)
    store.set_node_time_scale(n, 0.0)
    var ph = PhaseAnimator().phase(one_scale(n, 1.0, Anim.from_spring(SETTLE()))).phase(
        one_scale(n, 1.04, Anim.from_spring(SETTLE()))
    )
    var phases = List[Int]()
    for i in range(481):
        store.set_time(Float64(i) / 120.0)
        if i == 120:
            store.set_node_time_scale(n, 1.0)
        ph.tick(store)
        store.tick()
        phases.append(ph.current())
    var early = 0
    for i in range(2, 120):
        if phases[i] != phases[i - 1]:
            early += 1
    assert_equal(early, 0)
    var late = 0
    for i in range(121, len(phases)):
        if phases[i] != phases[i - 1]:
            late += 1
    # 0.3 s per phase for 3 s is about 10 switches.
    assert_true(late >= 8, "switches after resume " + String(late))


def test_choreography_first_use_syncs_scene_across_properties_and_follow_up_steps() raises:
    var node = NodeId(42)
    var scene = Scene()
    scene.insert(node, NodeSpec(Rect(0.0, 0.0, 20.0, 20.0)), Mount.Initial)
    _ = scene.frame_at(0.0)

    var sequence = Choreography()
    var ops = Ops()
    ops.animate(node, prop_SCALE(), F32(1.5), Anim.from_spring(Spring(0.2, 0.0)))
    ops.animate(node, prop_OPACITY(), F32(0.4), Anim.from_spring(Spring(0.2, 0.0)))
    ops.animate(node, prop_OFFSET(), Vec2(14.0, -6.0), Anim.from_curve(Curve.ease_in_out(0.2)))
    ops.animate(node, prop_ROTATION(), F32(0.75), Anim.from_curve(Curve.linear(0.15)))
    ops.animate(node, prop_BLUR(), F32(4.0), Anim.INSTANT())
    var s1 = sequence.step(Cue.now(), ops^)

    scene.set_time(0.1)
    sequence.tick(scene.store)
    assert_equal(scene.store.active_len(), 0)
    var out = scene.frame()
    var seen = False
    for p in out.changed:
        if p.node == node:
            seen = True
    assert_true(seen, "first-use choreography must report changed node")

    var first = scene.presented(node).value()
    assert_equal(first.transform.scale.x, 1.5)
    assert_equal(first.opacity, 0.4)
    assert_equal(first.blur, 4.0)

    # Follow-up step added after first-use animates smoothly from the presented pose.
    var ops2 = Ops()
    ops2.animate(node, prop_SCALE(), F32(2.0), Anim.from_spring(Spring(0.2, 0.0)))
    ops2.animate(node, prop_OFFSET(), Vec2(24.0, 10.0), Anim.from_curve(Curve.linear(0.2)))
    var s2 = sequence.step(Cue.arrived(s1).after(0.2), ops2^)
    scene.set_time(0.2)
    sequence.tick(scene.store)
    assert_true(Bool(sequence.start_time(s2)), "follow-up started")
    _ = scene.frame()

    scene.set_time(0.4)
    sequence.tick(scene.store)
    _ = scene.frame()
    var mid = scene.presented(node).value()
    assert_true(mid.transform.scale.x > 1.5 and mid.transform.scale.x < 2.0, "mid-spring scale")
    assert_true(mid.rect.x > 14.0 and mid.rect.x < 24.0, "mid-tween offset x")

    _ = scene.frame_at(2.0)
    assert_true(sequence.is_done(scene.store), "done")
    var done = scene.presented(node).value()
    assert_true(abs(done.transform.scale.x - 2.0) < 1e-3, "final scale")
    assert_true(abs(done.rect.x - 24.0) < 1e-3 and abs(done.rect.y - 10.0) < 1e-3, "final offset")


def test_choreography_first_use_handles_completion_and_delayed_cues_and_frozen_clock() raises:
    var token_node = NodeId(10)
    var delayed_node = NodeId(11)
    var op_delayed_node = NodeId(14)
    var impulse_node = NodeId(12)
    var frozen_node = NodeId(13)

    var scene = Scene()
    for id in [token_node, delayed_node, op_delayed_node, impulse_node, frozen_node]:
        scene.insert(id, NodeSpec(Rect(0.0, 0.0, 20.0, 20.0)), Mount.Initial)
    scene.set_time_scale(frozen_node, 0.0)
    _ = scene.frame_at(0.0)

    var ch = Choreography()
    var ops = Ops()
    ops.animate(token_node, prop_SCALE(), F32(1.5), Anim.from_spring(Spring(0.2, 0.0)).completion(77))
    ops.animate(impulse_node, prop_SCALE(), F32(1.5), Anim.from_spring(Spring(0.2, 0.0)))
    ops.animate(op_delayed_node, prop_SCALE(), F32(1.35), Anim.from_spring(Spring(0.2, 0.0)).with_delay(0.5))
    ops.animate(frozen_node, prop_SCALE(), F32(1.75), Anim.from_spring(Spring(0.2, 0.0)))
    _ = ch.step(Cue.now(), ops^)
    var dops = one_scale(delayed_node, 1.25, Anim.from_spring(Spring(0.2, 0.0)))
    var delayed_step = ch.step(Cue.at(0.5), dops^)

    scene.set_time(0.1)
    ch.tick(scene.store)
    var out = scene.frame()
    var completed = False
    for e in out.events:
        match e:
            case MotionEvent.Completed(tok, n, p, fin):
                if tok == 77 and n == token_node and p == prop_SCALE().id and fin:
                    completed = True
            case _:
                pass
    assert_true(completed, "first-use completion token fires immediately")
    assert_equal(scene.presented(token_node).value().transform.scale.x, 1.5)
    assert_equal(scene.presented(frozen_node).value().transform.scale.x, 1.75)

    # Delayed first-use cues scheduled for 0.6 s must NOT publish early at 0.1 s or 0.59 s.
    assert_true(not ch.start_time(delayed_step), "delayed step not started")
    assert_true(not scene.store.get(delayed_node, prop_SCALE()), "delayed untouched")
    assert_equal(scene.presented(delayed_node).value().transform.scale.x, 1.0)
    assert_true(not scene.store.get(op_delayed_node, prop_SCALE()), "op-delayed untouched")
    assert_equal(scene.presented(op_delayed_node).value().transform.scale.x, 1.0)
    assert_true(not ch.is_done(scene.store), "not done")

    scene.set_time(0.59)
    ch.tick(scene.store)
    _ = scene.frame()
    assert_true(not scene.store.get(delayed_node, prop_SCALE()), "still untouched at 0.59")
    assert_equal(scene.presented(op_delayed_node).value().transform.scale.x, 1.0)

    scene.set_time(0.6)
    ch.tick(scene.store)
    _ = scene.frame()
    assert_true(Bool(ch.start_time(delayed_step)), "delayed step started at 0.6")
    assert_equal(scene.store.get(delayed_node, prop_SCALE()).value().v, 1.25)
    assert_equal(scene.presented(delayed_node).value().transform.scale.x, 1.25)

    scene.set_time(2.0)
    ch.tick(scene.store)
    _ = scene.frame()
    assert_true(ch.is_done(scene.store), "all done")


def test_seeded_store_track_survives_idle_shrink_to_live_and_springs_mid_flight() raises:
    var node = NodeId(30)
    var scene = Scene()
    scene.insert(node, NodeSpec(Rect(0.0, 0.0, 40.0, 20.0)), Mount.Initial)
    _ = scene.store_mut().set(node, prop_SCALE(), F32(1.0))
    _ = scene.frame_at(0.0)

    # Idle compaction must not retire an explicitly seeded store track at base 1.0.
    shrink_to_live(scene)
    assert_equal(scene.store.get(node, prop_SCALE()).value().v, 1.0)

    var ch = Choreography()
    _ = ch.step(Cue.now(), one_scale(node, 1.5, Anim.from_spring(Spring(0.2, 0.0))))
    scene.set_time(0.1)
    ch.tick(scene.store_mut())
    _ = scene.frame()

    _ = scene.frame_at(0.15)
    var mid = scene.presented(node).value().transform.scale.x
    assert_true(mid > 1.05 and mid < 1.45, "seeded scale springs smoothly mid-flight")

    _ = scene.frame_at(2.0)
    assert_true(ch.is_done(scene.store), "done")
    assert_true(abs(scene.presented(node).value().transform.scale.x - 1.5) < 1e-3, "final scale")


def test_phase_animator_and_reduced_motion_keyframes_first_use_sync_scene() raises:
    var phased = NodeId(20)
    var keyframed = NodeId(21)
    var scene = Scene()
    scene.insert(phased, NodeSpec(Rect(0.0, 0.0, 20.0, 20.0)), Mount.Initial)
    scene.insert(keyframed, NodeSpec(Rect(0.0, 30.0, 20.0, 20.0)), Mount.Initial)
    _ = scene.frame_at(0.0)

    # Phase 0 sets OPACITY; phase 1 introduces SCALE for the first time.
    var p0 = Ops()
    p0.animate(phased, prop_OPACITY(), F32(1.0), Anim.from_spring(SETTLE()))
    var p1 = Ops()
    p1.animate(phased, prop_OPACITY(), F32(0.5), Anim.from_spring(SETTLE()))
    p1.animate(phased, prop_SCALE(), F32(1.4), Anim.from_spring(SETTLE()))
    var ph = PhaseAnimator().phase(p0^).phase(p1^).once()

    scene.set_time(0.1)
    ph.tick(scene.store_mut())
    _ = scene.frame()
    assert_equal(scene.presented(phased).value().transform.scale.x, 1.4)
    _ = scene.frame_at(2.0)
    assert_true(abs(scene.presented(phased).value().opacity - 0.5) < 1e-3, "opacity settles")
    assert_equal(scene.presented(phased).value().transform.scale.x, 1.4)

    # Reduced-motion keyframes whose first and final values match still sync a brand-new track.
    scene.set_reduced_motion(True)
    var pulse = Keyframes().linear(1.5, 0.1).linear(1.5, 0.1)
    assert_true(Bool(play_keyframes(scene.store_mut(), keyframed, prop_SCALE(), pulse)), "keyframes accepted")
    _ = scene.frame_at(2.1)
    assert_equal(scene.store.get(keyframed, prop_SCALE()).value().v, 1.5)
    assert_equal(scene.presented(keyframed).value().transform.scale.x, 1.5)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
