# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/store.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden output for the animation store (mirror of the Rust scratch crate `golden_store`)."""
from std.memory import bitcast
from rune_motion.curve import Anim, Curve, Decay
from rune_motion.props import *
from rune_motion.store import *
from rune_motion.tokens import SETTLE, POP, GLIDE, SMOOTH, DRIFT, SNAP, MORPH
from rune_motion.value import F32, Vec2, Rect, Color, Animatable, Lanes


def bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def dump[T: Animatable](tag: String, tick: Int, s: AnimationStore, n: UInt64, p: Prop[T]):
    var v = s.get(NodeId(n), p)
    var w = s.velocity(NodeId(n), p)
    if v and w:
        var a = v.value().write_lanes()
        var b = w.value().write_lanes()
        var line = String("G ", tag, " ", tick, " ", n)
        for i in range(T.LANES):
            line += String(" ", bits(a[i]), " ", bits(b[i]))
        print(line)


def px() -> Prop[F32]:
    return Prop[F32].custom(91, PropClass.Spatial)


def pxy() -> Prop[Vec2]:
    return Prop[Vec2].custom(92, PropClass.Spatial)


def run(reduced: Bool):
    var s = AnimationStore()
    s.set_reduced_motion(reduced)
    var n1 = NodeId(1)
    var n2 = NodeId(2)
    var n3 = NodeId(3)
    var n4 = NodeId(4)
    var n5 = NodeId(5)
    var n6 = NodeId(6)
    var n8 = NodeId(8)
    _ = s.set(n1, px(), F32(0.0))
    _ = s.set(n2, pxy(), Vec2(0.0, 5.0))
    _ = s.set(n3, prop_OPACITY(), F32(0.0))
    _ = s.set(n4, prop_FILL(), Color.hex(0xFF3B30))
    _ = s.set(n5, prop_FRAME(), Rect(0.0, 0.0, 100.0, 50.0))
    _ = s.set(n6, px(), F32(10.0))
    _ = s.set(n8, px(), F32(0.0))
    s.set_node_time_scale(n8, 0.5)
    var dt = Float64(1.0) / Float64(60.0)
    var tick = 0
    var t = Float64(0.0)
    _ = s.animate(n1, px(), F32(100.0), Anim.from_spring(SETTLE()))
    _ = s.animate(n2, pxy(), Vec2(40.0, -20.0), Anim.from_spring(POP()).with_delay(0.1))
    _ = s.animate(n3, prop_OPACITY(), F32(1.0), Anim.from_curve(Curve.linear(0.4)).proportional())
    _ = s.animate(n4, prop_FILL(), Color.hex(0x007AFF), Anim.from_curve(Curve.ease_in_out(0.5)))
    _ = s.animate(n5, prop_FRAME(), Rect(20.0, 10.0, 200.0, 80.0), Anim.from_spring(GLIDE()))
    _ = s.animate(n8, px(), F32(100.0), Anim.from_curve(Curve.linear(1.0)))
    _ = s.release(n6, px(), F32(2000.0), release_decay_clamped(Decay.IOS_NORMAL(), F32(0.0), F32(100.0), SETTLE()))
    var r = String("R") if reduced else String("N")
    while tick < 200:
        tick += 1
        t += dt
        s.tick_at(t)
        if tick == 6:
            _ = s.animate(n1, px(), F32(-40.0), Anim.from_spring(POP()))
            _ = s.animate(n3, prop_OPACITY(), F32(0.2), Anim.from_curve(Curve.linear(0.4)).proportional())
        if tick == 18:
            _ = s.animate(n1, px(), F32(30.0), Anim.from_curve(Curve.linear(0.2)))
            _ = s.animate_with_velocity(n2, pxy(), Vec2(0.0, 0.0), Vec2(300.0, -100.0), Anim.from_spring(SMOOTH()))
        if tick == 21:
            _ = s.animate(n1, px(), F32(35.0), Anim.from_curve(Curve.linear(0.2)))
            s.retune(SMOOTH(), DRIFT())
        if tick == 40:
            _ = s.animate(n4, prop_FILL(), Color.rgba(0.1, 0.8, 0.3, 0.5), Anim.from_spring(SNAP()))
            _ = s.animate(n5, prop_FRAME(), Rect(0.0, 0.0, 100.0, 50.0), Anim.from_spring(MORPH()))
        if tick == 70:
            _ = s.animate(n1, px(), F32(0.0), Anim.from_curve(Curve.Decay(Decay.IOS_FAST())))
            s.set_node_time_scale(n8, 0.0)
        if tick == 90:
            s.set_node_time_scale(n8, 2.0)
        dump(r, tick, s, 1, px())
        dump(r, tick, s, 2, pxy())
        dump(r, tick, s, 3, prop_OPACITY())
        dump(r, tick, s, 4, prop_FILL())
        dump(r, tick, s, 5, prop_FRAME())
        dump(r, tick, s, 6, px())
        dump(r, tick, s, 8, px())
        for i in range(s.event_count()):
            match s.event(i):
                case MotionEvent.Settled(_, node, p):
                    print("E", r, tick, "S", node.v, p.v)
                case MotionEvent.Completed(token, node, p, fin):
                    print("E", r, tick, "C", token, node.v, p.v, "true" if fin else "false")


def main():
    run(False)
    run(True)
