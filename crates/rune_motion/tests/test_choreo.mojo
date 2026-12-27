# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/choreo.rs (and numerical_tests.rs)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, TestSuite
from std.math import inf, nan
from rune_motion.choreo import *
from rune_motion.curve import Anim, Curve
from rune_motion.easing import Easing
from rune_motion.props import *
from rune_motion.store import AnimationStore
from rune_motion.value import F32


def lin(d: Float32) -> Anim:
    return Anim.from_curve(Curve.linear(d))


def one(node: NodeId, target: Float32, var anim: Anim) -> Ops:
    var ops = Ops()
    ops.animate(node, prop_OPACITY(), F32(target), anim^)
    return ops^


def test_stagger_delays() raises:
    assert_equal(stagger(2, 5, 0.1, StaggerFrom.First()), 0.2)
    assert_equal(stagger(0, 5, 0.1, StaggerFrom.Last()), Float32(4.0) * 0.1)
    assert_equal(stagger(2, 5, 0.1, StaggerFrom.Center()), 0.0)
    assert_equal(stagger(0, 5, 0.1, StaggerFrom.Center()), Float32(2.0) * 0.1)
    assert_equal(stagger(0, 5, 0.1, StaggerFrom.Index(99)), Float32(4.0) * 0.1)
    var s = Stagger(0.1).with_start(0.5).with_ease(Easing.Linear())
    assert_equal(s.delay(3, 4), Float32(0.5) + Float32(3.0) * 0.1)
    assert_equal(Stagger(0.1).delay(0, 0), 0.0)


def test_non_finite_curve_durations_unblock_cue_arrived() raises:
    var bads: List[Float32] = [0.0, -0.0, -1.0, nan[DType.float32](), inf[DType.float32](), -inf[DType.float32]()]
    for k in range(len(bads)):
        var bad = bads[k]
        var store = AnimationStore()
        var a = NodeId(1)
        var b = NodeId(2)
        _ = store.set(a, prop_OPACITY(), F32(0.0))
        _ = store.set(b, prop_OPACITY(), F32(0.0))
        var ch = Choreography()
        var s1 = ch.step(Cue.now(), one(a, 1.0, lin(bad)))
        var s2 = ch.step(Cue.arrived(s1), one(b, 1.0, Anim.INSTANT()))
        store.set_time(0.0)
        ch.tick(store)
        store.tick()
        var st = ch.start_time(s2)
        assert_true(Bool(st) and st.value() == 0.0)
        assert_true(ch.is_done(store))
        assert_equal(store.get(a, prop_OPACITY()).value().v, 1.0)
        assert_equal(store.get(b, prop_OPACITY()).value().v, 1.0)


def test_choreo_and_phase_animator_sanitize_non_finite_delays_and_holds() raises:
    var bads: List[Float32] = [nan[DType.float32](), inf[DType.float32](), -inf[DType.float32]()]
    for k in range(3):
        var bad = bads[k]
        var store = AnimationStore()
        var a = NodeId(30)
        var ch = Choreography()
        var s1 = ch.step(Cue.at(bad).not_before(bad), one(a, 1.0, Anim.INSTANT()))
        store.set_time(0.5)
        ch.tick(store)
        store.tick()
        var st = ch.start_time(s1)
        assert_true(Bool(st) and st.value() == 0.5)
        assert_true(ch.is_done(store))
        assert_equal(store.get(a, prop_OPACITY()).value().v, 1.0)

    var store = AnimationStore()
    var a = NodeId(31)
    var b = NodeId(32)
    _ = store.set(a, prop_OPACITY(), F32(0.0))
    _ = store.set(b, prop_OPACITY(), F32(0.0))
    var ch = Choreography()
    var s1 = ch.step(Cue.now(), one(a, 1.0, lin(0.5)))
    var s2 = ch.step(Cue.arrived(s1).after(-0.25), one(b, 1.0, lin(0.25)))
    store.set_time(0.0)
    ch.tick(store)
    var st = ch.start_time(s2)
    assert_true(Bool(st) and st.value() == 0.25)

    var holds: List[Float32] = [nan[DType.float32](), inf[DType.float32](), -inf[DType.float32](), -2.0]
    for k in range(4):
        var rstore = AnimationStore()
        var n = NodeId(33)
        var rep = (
            PhaseAnimator()
            .hold(holds[k])
            .phase(one(n, 0.0, lin(0.25)))
            .phase(one(n, 1.0, lin(0.25)))
        )
        rstore.set_time(0.0)
        rep.tick(rstore)
        rstore.tick()
        assert_equal(rep.current(), 1)
        rstore.set_time(0.125)
        rep.tick(rstore)
        rstore.tick()
        assert_equal(rep.current(), 1)
        rstore.set_time(0.25)
        rep.tick(rstore)
        rstore.tick()
        assert_equal(rep.current(), 0)


def test_cue_settled_waits_and_stagger_steps_fire_in_order() raises:
    var store = AnimationStore()
    var ids = List[NodeId]()
    for i in range(4):
        ids.append(NodeId(UInt64(100 + i)))
        _ = store.set(ids[i], prop_OPACITY(), F32(0.0))
    var ch = Choreography()
    var steps = ch.stagger(Cue.now(), Stagger(0.1), 4)
    for i in range(4):
        ch.ops_mut(steps[i]).animate(ids[i], prop_OPACITY(), F32(1.0), lin(0.2))
    var fin = ch.step(Cue.settled(steps[3]), one(NodeId(200), 1.0, Anim.INSTANT()))
    var t = Float64(0.0)
    for _ in range(100):
        store.set_time(t)
        ch.tick(store)
        store.tick()
        t += 1.0 / 60.0
    assert_true(ch.is_done(store))
    var prev = -1.0
    for i in range(4):
        var s = ch.start_time(steps[i])
        assert_true(Bool(s))
        assert_true(s.value() > prev)
        prev = s.value()
    assert_true(ch.start_time(fin).value() >= ch.start_time(steps[3]).value() + 0.2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
