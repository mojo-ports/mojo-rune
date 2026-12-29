# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/flat_core/spring.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Flat-core spring golden driver (step 129.5, first half): prints the same text as src/main.rs; run.sh diffs them.

Floats are printed as their 32-bit IEEE pattern in 8 lowercase hex digits, so the diff is bit-exact.
"""
from std.memory import bitcast
from std.math import nan
from rune.flat_core.spring import Prop, SpringParams, SpringTable


def hex8(bits: UInt32) -> String:
    var digits = "0123456789abcdef"
    var s = String()
    for k in range(7, -1, -1):
        var nib = Int((bits >> UInt32(4 * k)) & UInt32(15))
        s += String(digits[byte=nib : nib + 1])
    return s


def fb(x: Float32) -> String:
    return hex8(bitcast[DType.uint32](x))


def ob(o: Optional[Float32]) -> String:
    if o:
        return fb(o.value())
    return "none"


def bit(b: Bool) -> String:
    return "1" if b else "0"


def run_regime(i: Int, bounce: Float32, prop: Prop, goal: Float32) raises:
    var sp = SpringParams(0.3, bounce)
    var st = SpringTable()
    for v in [Float32(0.0), goal]:
        st.begin_frame()
        st.set_target(7, prop, v, sp)
    var peak = Float32(0.0)
    var steps = 0
    while st.advance(1.0 / 60.0):
        peak = max(peak, st.get(7, prop).value())
        steps += 1
    print("regime", i, "steps", steps, "peak", fb(peak), "final", ob(st.get(7, prop)))


def run_traj(i: Int, bounce: Float32) raises:
    var sp = SpringParams(0.4, bounce)
    var st = SpringTable()
    for v in [Float32(0.0), Float32(80.0)]:
        st.begin_frame()
        st.set_target(3, Prop.Y, v, sp)
    for f in range(30):
        var moving = st.advance(1.0 / 30.0)
        print("traj", i, "frame", f, ob(st.get(3, Prop.Y)), bit(moving))


def run_overdamped(bounce: Float32) raises:
    var st = SpringTable()
    var sp = SpringParams(0.3, bounce)
    for v in [Float32(0.0), Float32(100.0)]:
        st.begin_frame()
        st.set_target(1, Prop.X, v, sp)
    print("overdamped", bounce, "advance", bit(st.advance(1.0)), ob(st.get(1, Prop.X)))


def run_bad(i: Int, b: SpringParams) raises:
    var st = SpringTable()
    st.begin_frame()
    st.set_target(1, Prop.X, 0.0, b)
    st.begin_frame()
    st.set_target(1, Prop.X, 50.0, b)
    print("bad", i, "get", ob(st.get(1, Prop.X)), "advance", bit(st.advance(0.01)))


def main() raises:
    var p = SpringParams(0.3, 0.15)
    var s = SpringTable()
    s.begin_frame()
    s.set_target(1, Prop.X, 42.0, p)
    s.gc()
    print("mount get", ob(s.get(1, Prop.X)))
    print("mount advance", bit(s.advance(1.0 / 60.0)))
    s.begin_frame()
    s.gc()
    print("unmount get", ob(s.get(1, Prop.X)))

    run_regime(0, 0.0, Prop.X, 100.0)
    run_regime(1, 0.35, Prop.X, 100.0)
    run_regime(2, -0.5, Prop.X, 100.0)
    run_regime(3, 0.0, Prop.FILL_A, 1.0)

    run_traj(0, 0.0)
    run_traj(1, 0.2)
    run_traj(2, -0.5)

    var r = SpringTable()
    for v in [Float32(0.0), Float32(100.0)]:
        r.begin_frame()
        r.set_target(9, Prop.X, v, p)
    print("retarget advance", bit(r.advance(0.05)))
    print("retarget before", ob(r.get(9, Prop.X)))
    r.begin_frame()
    r.set_target(9, Prop.X, 20.0, p)
    print("retarget after", ob(r.get(9, Prop.X)))
    var settled_now = r.advance(5.0)
    print("retarget settle", bit(settled_now), ob(r.get(9, Prop.X)))

    var fast = SpringTable()
    var fp = SpringParams(1e-6, 0.0)
    for v in [Float32(0.0), Float32(100.0)]:
        fast.begin_frame()
        fast.set_target(1, Prop.X, v, fp)
    var fa = fast.advance(1e-7)
    print("fast advance", bit(fa), ob(fast.get(1, Prop.X)))
    var fb2 = fast.advance(1.0 / 60.0)
    print("fast settle", bit(fb2), ob(fast.get(1, Prop.X)))

    run_overdamped(-0.999)
    run_overdamped(-0.9999)

    run_bad(0, SpringParams(1e-7, 0.0))
    run_bad(1, SpringParams(1e4, 0.0))
    run_bad(2, SpringParams(0.3, -1.0))
    run_bad(3, SpringParams(0.3, 1.0))

    var nf = SpringTable()
    nf.begin_frame()
    nf.set_target(1, Prop.W, nan[DType.float32](), p)
    print("nonfinite get", ob(nf.get(1, Prop.W)))
