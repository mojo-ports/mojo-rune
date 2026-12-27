# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/{math,layer,curve,spring}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden output for math / Decay / Spring / Layer kinds; float bits compared against the Rust crate."""
from std.memory import bitcast
from rune_motion.easing import Easing, StepPosition
from rune_motion.spring import Spring
from rune_motion.curve import Curve, Decay, layer_start
from rune_motion.layer import Layer, Eps, Kind
from rune_motion.math import exp, sin_cos
from rune_motion.keyframes import Keyframes, sample_plan
from rune_motion.sequence import Beat, Sequence
from rune_motion.tokens import all_names, all_pairs, follow_lead, follow_trail


def b(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


def d(x: Float64) -> UInt64:
    return bitcast[DType.uint64](x)


def main():
    var x = Float32(-90.0)
    while x < 90.0:
        print("X", b(x), b(exp(x)))
        x += 0.37
    var xs = List[Float32]()
    x = -3000.0
    while x < 3000.0:
        xs.append(x)
        x += 7.31
    var big: List[Float32] = [1e5, -1e5, 2e5, 1e6, -1e7, 33554432.0, 1e9, 1e12, -1e13, 1e20, -1e20, 1e30, 3.4028235e38, -3.4028235e38]
    for i in range(len(big)):
        xs.append(big[i])
    for i in range(len(xs)):
        var sc = sin_cos(xs[i])
        print("C", b(xs[i]), b(sc[0]), b(sc[1]))
    var dk = Decay.IOS_NORMAL()
    print("D rate", b(Decay.per_ms(0.998).rate))
    print("D settle", d(dk.settling_duration(1000.0, 1.0, 120.0)))
    var dts: List[Float64] = [0.0, 0.1, 0.5, 1.7, 9.0]
    for i in range(len(dts)):
        var r = dk.sample_from(10.0, 500.0, dts[i])
        print("D samp", d(dts[i]), d(r[0]), d(r[1]))
    var durs: List[Float32] = [0.5, 0.3, 0.4, 0.25, 1.2, 0.85, 0.2, 0.5]
    var bns: List[Float32] = [0.3, 0.0, -0.5, 0.15, 0.0, -0.9, 0.9, 0.0001]
    var x0s: List[Float32] = [0.0, 2.0, -3.0]
    var v0s: List[Float32] = [0.0, 1.5, -40.0]
    var tgs: List[Float32] = [1.0, 5.0, 10.0]
    for i in range(len(durs)):
        var sp = Spring(durs[i], bns[i])
        for j in range(3):
            for k in range(25):
                var t = Float32(k) * 0.043
                var r = sp.sample(x0s[j], v0s[j], tgs[j], t)
                print("S", i, j, b(t), b(r[0]), b(r[1]))
            print("T", i, j, b(sp.settling_duration_from(x0s[j], v0s[j], tgs[j], 0.002)), b(sp.settling_duration(0.01)))
        print("P", i, b(sp.omega()), b(sp.zeta()), b(sp.stiffness()), b(sp.damping()))
    var ts: List[Float64] = [0.0, 0.03, 0.11, 0.2, 0.31, 0.45, 0.6, 0.9, 1.5]
    var names: List[String] = ["lin", "ease", "ov", "st"]
    var es = List[Easing]()
    es.append(Easing.Linear())
    es.append(Easing.ease())
    es.append(Easing.overshoot())
    es.append(Easing.Steps(4, StepPosition.End))
    for n in range(4):
        var l = Layer.tween(0.6, es[n], 0.0, -1.0, 0.0)
        for i in range(len(ts)):
            var s = l.sample(ts[i])
            if ts[i] >= l.end:
                print("W", names[n], d(ts[i]), b(Float32(1.0)), b(Float32(0.0)))
            else:
                print("W", names[n], d(ts[i]), b(Float32(1.0) + s[0]), b(s[1]))
    var eps = Eps(1e-4, 1e-3)
    var fl = layer_start(Curve.Decay(dk), 0.0, 0.0, 300.0, eps)
    var target = Float32(0.0) + Float32(300.0) / dk.k()
    for i in range(len(ts)):
        var s = fl.sample(ts[i])
        if ts[i] >= fl.end:
            print("F", d(ts[i]), b(target), b(Float32(0.0)))
        else:
            print("F", d(ts[i]), b(target + s[0]), b(s[1]))
    var kfs = List[Keyframes]()
    kfs.append(Keyframes().cubic(1.0, 0.4).cubic(0.3, 0.4).cubic(0.8, 0.4))
    kfs.append(
        Keyframes().with_delay(0.1).with_repeat(2).linear(0.5, 0.3).spring(1.0, Spring(0.3, 0.2))
        .move_to(0.2).eased(0.9, 0.25, Easing.ease()).cubic(0.1, 0.3).cubic(0.6, 0.3)
    )
    kfs.append(Keyframes().with_repeat(3).cubic(1.0, 0.2).cubic(0.0, 0.2))
    for ki in range(len(kfs)):
        var plan = kfs[ki].plan(0.0, 0.0)
        for k in range(61):
            var t = Float64(k) * 0.07
            var r = sample_plan(plan, 0.0, t, eps)
            print("H", ki, d(t), b(r[0]), b(r[1]))
    var beats = List[Beat]()
    beats.append(Beat(0.0).with_opacity(0.4).with_scale(0.85))
    beats.append(Beat(0.4))
    beats.append(Beat(0.8).with_opacity(0.4).with_scale(0.85).with_translate(10.0, -5.0).with_rotate(1.0).with_easing(Easing.Linear()))
    var hold = Sequence(beats.copy())
    var rep = Sequence(beats.copy()).repeating()
    for k in range(16):
        var t = Float64(k) * 0.13
        var q = hold.sample(t)
        print("Q hold", d(t), b(q.opacity), b(q.scale), b(q.translate[0]), b(q.translate[1]), b(q.rotate))
    for k in range(16):
        var t = Float64(k) * 0.13
        var q = rep.sample(t % rep.duration())
        print("Q rep", d(t), b(q.opacity), b(q.scale), b(q.translate[0]), b(q.translate[1]), b(q.rotate))
    var tn = all_names()
    var tp = all_pairs()
    for i in range(len(tn)):
        print("A", tn[i], b(tp[i].enter.omega()), b(tp[i].enter.zeta()), b(tp[i].exit.omega()), b(tp[i].exit.zeta()))
    print("A lead", b(follow_lead().omega()), b(follow_lead().zeta()))
    print("A trail", b(follow_trail().omega()), b(follow_trail().zeta()))
