# Ported from Rune (https://github.com/anomalyco/rune), crates/rune/src/flat_core/spring.rs (tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The 1 upstream test: mount_snap_regimes_retarget_and_gc, against rune.flat_core.spring."""
from std.math import abs, isfinite
from std.testing import assert_true, TestSuite
from rune.flat_core.spring import EPS_GEOM, EPS_RGBA, Prop, SpringParams, SpringTable


def near(a: Float32, b: Float32, tol: Float32) -> Bool:
    return abs(a - b) < tol


def run_regime(bounce: Float32, prop: Prop, goal: Float32) raises -> Float32:
    """Runs one regime to rest and returns the peak position."""
    var st = SpringTable()
    var sp = SpringParams(0.3, bounce)
    for v in [Float32(0.0), goal]:
        st.begin_frame()
        st.set_target(7, prop, v, sp)
    var peak = Float32(0.0)
    while st.advance(1.0 / 60.0):
        peak = max(peak, st.get(7, prop).value())
    return peak


def test_mount_snap_regimes_retarget_and_gc() raises:
    var p = SpringParams(0.3, 0.15)
    var s = SpringTable()

    # Snap on first mount, then dropped when not seen again.
    s.begin_frame()
    s.set_target(1, Prop.X, 42.0, p)
    s.gc()
    assert_true(near(s.get(1, Prop.X).value(), 42.0, 1e-6) and not s.advance(1.0 / 60.0))
    s.begin_frame()
    s.gc()
    assert_true(not s.get(1, Prop.X))

    # Regimes: critically damped, overdamped (overshoots), underdamped (undershoots), RGBA property.
    var goals: List[Float32] = [100.0, 100.0, 100.0, 1.0]
    var bounces: List[Float32] = [0.0, 0.35, -0.5, 0.0]
    var overs: List[Bool] = [False, True, False, False]
    for i in range(4):
        var prop = Prop.X if i < 3 else Prop.FILL_A
        var goal = goals[i]
        var eps = EPS_GEOM if i < 3 else EPS_RGBA
        var peak = run_regime(bounces[i], prop, goal)
        var st = SpringTable()
        var sp = SpringParams(0.3, bounces[i])
        for v in [Float32(0.0), goal]:
            st.begin_frame()
            st.set_target(7, prop, v, sp)
        while st.advance(1.0 / 60.0):
            pass
        assert_true(near(st.get(7, prop).value(), goal, 1e-6) and ((peak > goal + eps) == overs[i]))

    # Mid-flight retarget keeps exact position and velocity continuous.
    var m = SpringTable()
    for v in [Float32(0.0), Float32(100.0)]:
        m.begin_frame()
        m.set_target(9, Prop.X, v, p)
    assert_true(m.advance(0.05))
    var x0 = m.pos_at(0)
    var v0 = m.vel_at(0)
    m.begin_frame()
    m.set_target(9, Prop.X, 20.0, p)
    assert_true(near(m.pos_at(0), x0, 1e-6) and near(m.vel_at(0), v0, 1e-6))
    assert_true(not m.advance(5.0) and near(m.get(9, Prop.X).value(), 20.0, 1e-6))

    # Extreme valid parameters (duration = 1e-6, bounce = -0.9999) are not clipped.
    var fast = SpringTable()
    var fp = SpringParams(1e-6, 0.0)
    for v in [Float32(0.0), Float32(100.0)]:
        fast.begin_frame()
        fast.set_target(1, Prop.X, v, fp)
    assert_true(fast.advance(1e-7))
    var fx = fast.get(1, Prop.X).value()
    assert_true(fx > 10.0 and fx < 20.0)
    assert_true(not fast.advance(1.0 / 60.0) and near(fast.get(1, Prop.X).value(), 100.0, 1e-6))

    var x999 = Float32(0.0)
    var x9999 = Float32(0.0)
    for k in range(2):
        var b = Float32(-0.999) if k == 0 else Float32(-0.9999)
        var st = SpringTable()
        var sp = SpringParams(0.3, b)
        for v in [Float32(0.0), Float32(100.0)]:
            st.begin_frame()
            st.set_target(1, Prop.X, v, sp)
        assert_true(st.advance(1.0))
        if k == 0:
            x999 = st.get(1, Prop.X).value()
        else:
            x9999 = st.get(1, Prop.X).value()
    assert_true(isfinite(x9999) and x9999 > 0.05 and x9999 < x999 * 0.2)

    # Out-of-range duration or bounce snaps immediately.
    var bad: List[SpringParams] = [
        SpringParams(1e-7, 0.0),
        SpringParams(1e4, 0.0),
        SpringParams(0.3, -1.0),
        SpringParams(0.3, 1.0),
    ]
    for i in range(len(bad)):
        var st = SpringTable()
        st.begin_frame()
        st.set_target(1, Prop.X, 0.0, bad[i])
        st.begin_frame()
        st.set_target(1, Prop.X, 50.0, bad[i])
        assert_true(near(st.get(1, Prop.X).value(), 50.0, 1e-6) and not st.advance(0.01))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
