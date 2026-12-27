# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/choreo.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver mirror: prints bit patterns of the choreography scenarios for comparison with the Rust crate."""
from rune_motion.choreo import *
from rune_motion.curve import Anim, Curve
from rune_motion.easing import Easing
from rune_motion.props import *
from rune_motion.spring import Spring
from rune_motion.store import AnimationStore
from rune_motion.value import F32


def lin(d: Float32) -> Anim:
    return Anim.from_curve(Curve.linear(d))


def one(node: UInt64, target: Float32, var anim: Anim) -> Ops:
    var ops = Ops()
    ops.animate(NodeId(node), prop_OPACITY(), F32(target), anim^)
    return ops^


def dump(tag: String, k: Int, store: AnimationStore, nodes: List[UInt64], ch: Choreography, steps: List[StepId], cur: Int):
    var s = String(tag, " ", k)
    for i in range(len(nodes)):
        var g = store.get(NodeId(nodes[i]), prop_OPACITY())
        s += String(" ", g.value().v.to_bits[DType.uint32]() if g else UInt32(0xFFFFFFFF))
    for i in range(len(steps)):
        var t = ch.start_time(steps[i])
        if t:
            s += String(" ", t.value().to_bits[DType.uint64]())
        else:
            s += " -"
    s += String(" ", 1 if ch.is_done(store) else 0, " ", cur)
    print(s)


def main():
    var modes: List[Int] = [0, 1, 2]
    for mi in range(3):
        var mode = modes[mi]
        var reduced = mode == 2
        var scale = Float32(0.5) if mode == 1 else Float32(1.0)
        var store = AnimationStore()
        store.set_reduced_motion(reduced)
        for i in range(8):
            _ = store.set(NodeId(UInt64(i)), prop_OPACITY(), F32(0.0))
        if scale != 1.0:
            store.set_node_time_scale(NodeId(3), scale)
            store.set_node_time_scale(NodeId(9), scale)
        var ch = Choreography()
        var ripple = ch.stagger(Cue.at(0.05), Stagger(0.07).with_from(StaggerFrom.Center()).with_ease(Easing.ease_in_out()), 5)
        for i in range(5):
            ch.ops_mut(ripple[i]).animate(NodeId(UInt64(i)), prop_OPACITY(), F32(1.0), lin(0.2))
        var a = ch.step(Cue.arrived(ripple[4]).after(0.03), one(5, 1.0, Anim.from_spring(Spring.smooth())))
        var s = ch.step(Cue.settled(a), one(6, 1.0, lin(0.1)))
        var o = one(7, 0.5, lin(0.1))
        o.animate(NodeId(8), prop_OPACITY(), F32(0.7), lin(0.15).with_delay(0.1))
        var st = ch.step(Cue.started(s).not_before(0.9), o^)
        var d = ch.step(Cue.now(), one(9, 0.9, lin(0.1).with_delay(0.2)))
        var f = ch.step(Cue.arrived(d), one(10, 0.4, lin(0.1)))
        var steps = ripple.copy()
        steps.append(a)
        steps.append(s)
        steps.append(st)
        steps.append(d)
        steps.append(f)
        var nodes = List[UInt64]()
        for i in range(11):
            nodes.append(UInt64(i))
        for fr in range(240):
            store.set_time(Float64(fr) / 60.0)
            ch.tick(store)
            store.tick()
            dump(String("A", mode), fr, store, nodes, ch, steps, -1)
    for mode in range(2):
        var store = AnimationStore()
        store.set_reduced_motion(mode == 1)
        var ch = Choreography()
        var p1 = (
            PhaseAnimator()
            .hold(0.05)
            .phase(one(1, 0.0, lin(0.2)))
            .phase(one(1, 1.0, Anim.from_spring(Spring.smooth())))
            .phase(one(1, 0.5, lin(0.1)))
        )
        var p2 = (
            PhaseAnimator()
            .advance_on(When.Settled)
            .once()
            .phase(one(2, 0.0, lin(0.2)))
            .phase(one(2, 1.0, Anim.from_spring(Spring.smooth())))
            .phase(one(2, 0.3, lin(0.1)))
        )
        var nodes: List[UInt64] = [1, 2]
        for fr in range(300):
            store.set_time(Float64(fr) / 60.0)
            p1.tick(store)
            p2.tick(store)
            store.tick()
            dump(String("B", mode), fr, store, nodes, ch, List[StepId](), p1.current() * 10 + p2.current())
