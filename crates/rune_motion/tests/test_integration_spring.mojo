# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/tests/integration/spring.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Integration tests on springs, ported from tests/integration/spring.rs (24 upstream tests).

Ported as value-only checks (13 of 24 upstream tests by name before the fallible forms; the fallible
forms are now ported by name too, see the list below): the closed form against an RK4 integration
in every regime, the SwiftUI parameter mapping, the kit tokens, settle bounds, critically damped
monotonicity, the Animated retarget and its golden table, the NONE spring as an instant curve,
the valid-input and invalid-input spring checks, extreme short and overdamped springs.
Fallible constructors (spring.mojo `try_*`, returning Optional[Spring]): the two upstream tests
`fallible_constructors_match_valid_inputs_and_const_eval` and `fallible_constructors_reject_invalid_and_extreme_inputs`
are ported on the same input lists; the `const` evaluation half (CONST_* items) is not ported, since
Mojo has no const-eval of these forms here, so the same values are checked at runtime.
The 11 `should_panic` tests are ported as `try_*` returns None on the same bad inputs:
new_panics_on_invalid_duration, new_panics_on_invalid_bounce, from_motion_panics_on_invalid_duration,
from_motion_panics_on_invalid_bounce, from_response_panics_on_invalid_response,
from_response_panics_on_invalid_damping_fraction, from_omega_zeta_panics_on_infinite_zeta,
from_omega_zeta_panics_on_period_overflow, from_stiffness_damping_panics_on_infinite_stiffness,
from_stiffness_damping_panics_on_tiny_stiffness_period_overflow,
from_stiffness_damping_panics_on_negative_stiffness_and_mass. The aborting constructors are not
tested for their abort (no unwinding in Mojo). The `Spring::BOUNCY` and `Spring::SNAPPY` zeta constants are
not in the Mojo port, so those two asserts are dropped.
Adaptation notes: `motion::X` tokens are the `X()` functions of rune_motion.tokens; `Animated<f32>`
is `Animated[F32]`; `Animated<Vec2>` is `Animated[Vec2]`; the Rust golden tables are read from the
upstream file and pinned here with the same tolerance.
"""
from std.testing import assert_true, assert_equal, TestSuite
from std.math import round, sqrt, nan, inf
from std.memory import bitcast
from rune_motion.animated import Animated
from rune_motion.curve import Anim, Curve, Decay, Velocity
from rune_motion.easing import Easing
from rune_motion.spring import Spring, SpringPair
from rune_motion.tokens import SETTLE, SNAP, GLIDE, pair_INSTANT, pair_SNAP, pair_SETTLE, pair_REFLOW, pair_GLIDE, pair_MORPH, pair_POP, pair_DRIFT
from rune_motion.value import F32, Vec2


def is_instant(c: Curve) -> Bool:
    match c:
        case Curve.Instant():
            return True
        case _:
            return False


def integrate(s: Spring, x0: Float64, v0: Float64, target: Float64, t_end: Float64) -> Tuple[Float64, Float64]:
    """RK4 on x'' = -k(x - T) - c x' in f64 with a tiny step: the reference the closed form must match."""
    var k = Float64(s.stiffness())
    var c = Float64(s.damping())
    var dt: Float64 = 1e-5
    var x = x0
    var v = v0
    var steps = Int(round(t_end / dt))
    for _ in range(steps):
        var a1 = v
        var b1 = -k * (x - target) - c * v
        var x2 = x + 0.5 * dt * a1
        var v2 = v + 0.5 * dt * b1
        var a2 = v2
        var b2 = -k * (x2 - target) - c * v2
        var x3 = x + 0.5 * dt * a2
        var v3 = v + 0.5 * dt * b2
        var a3 = v3
        var b3 = -k * (x3 - target) - c * v3
        var x4 = x + dt * a3
        var v4 = v + dt * b3
        var a4 = v4
        var b4 = -k * (x4 - target) - c * v4
        x += dt / 6.0 * (a1 + 2.0 * a2 + 2.0 * a3 + a4)
        v += dt / 6.0 * (b1 + 2.0 * b2 + 2.0 * b3 + b4)
    return (x, v)


def test_closed_form_matches_ode_integration_in_every_regime() raises:
    var springs = List[Spring]()
    springs.append(Spring(0.3, 0.0))
    springs.append(Spring(0.5, 0.3))
    springs.append(Spring(0.4, 0.7))
    springs.append(Spring(0.35, -0.5))
    springs.append(Spring(0.6, 0.0005))
    springs.append(Spring(0.25, -0.0005))
    var starts_x: List[Float32] = [0.0, 0.0, 0.7]
    var starts_v: List[Float32] = [0.0, 25.0, -8.0]
    var times: List[Float32] = [0.01, 0.05, 0.13, 0.3, 0.71]
    for s in springs:
        for k in range(3):
            var x0 = starts_x[k]
            var v0 = starts_v[k]
            for t in times:
                var r = s.sample(x0, v0, 1.0, t)
                var ref_r = integrate(s, Float64(x0), Float64(v0), 1.0, Float64(t))
                # Position within 1e-4 per unit of travel; velocity scaled by omega.
                assert_true(abs(Float64(r[0]) - ref_r[0]) < 1e-4, "closed form position matches the ODE")
                var vtol = 1e-4 * Float64(s.omega()) + 1e-4 * Float64(abs(v0))
                assert_true(abs(Float64(r[1]) - ref_r[1]) < vtol, "closed form velocity matches the ODE")


def test_swiftui_parameter_mapping() raises:
    # Spring(duration: 0.5, bounce: 0): stiffness (2 pi / 0.5)^2 ~ 157.914, damping 4 pi ~ 25.133.
    var s = Spring(0.5, 0.0)
    assert_true(abs(s.stiffness() - 157.91367) < 1e-2, "stiffness")
    assert_true(abs(s.damping() - 25.13274) < 1e-3, "damping")
    assert_equal(Spring(0.4, -0.5).zeta(), 2.0)
    # Round trips.
    var back = Spring.from_stiffness_damping(s.stiffness(), s.damping(), 1.0)
    assert_true(abs(back.duration - 0.5) < 1e-5 and abs(back.bounce) < 1e-5, "round trip")
    var r = Spring.from_response(0.55, 0.825)
    assert_true(abs(r.duration - 0.55) < 1e-6 and abs(r.zeta() - 0.825) < 1e-6, "response round trip")
    var over = Spring.from_omega_zeta(10.0, 2.0)
    assert_true(abs(over.bounce + 0.5) < 1e-6 and abs(over.zeta() - 2.0) < 1e-5, "overdamped mapping")
    # Mass: k/m and c/(2 sqrt(km)).
    var m = Spring.from_stiffness_damping(400.0, 20.0, 2.0)
    assert_true(abs(m.omega() - sqrt(Float32(200.0))) < 1e-4, "mass omega")
    # Motion's visualDuration is ours / 1.2.
    assert_true(abs(Spring.from_motion(0.45, 0.0).duration - 0.54) < 1e-6, "visual duration")
    assert_true(abs(GLIDE().motion_visual_duration() - 0.32 / 1.2) < 1e-6, "glide visual duration")


def test_kit_tokens_match_kit_motion_json() raises:
    # name, enter duration, enter bounce, exit duration, exit bounce
    var names = List[String]()
    names.append("instant")
    names.append("snap")
    names.append("settle")
    names.append("reflow")
    names.append("glide")
    names.append("morph")
    names.append("pop")
    names.append("drift")
    var ed: List[Float32] = [0.1, 0.25, 0.3, 0.4, 0.32, 0.3, 0.25, 0.85]
    var eb: List[Float32] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.16, 0.15, 0.0]
    var xd: List[Float32] = [0.1, 0.2, 0.24, 0.32, 0.26, 0.27, 0.2, 0.6]
    var xb: List[Float32] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.08, 0.05, 0.0]
    var pairs = List[SpringPair]()
    pairs.append(pair_INSTANT())
    pairs.append(pair_SNAP())
    pairs.append(pair_SETTLE())
    pairs.append(pair_REFLOW())
    pairs.append(pair_GLIDE())
    pairs.append(pair_MORPH())
    pairs.append(pair_POP())
    pairs.append(pair_DRIFT())
    for i in range(len(names)):
        var pair = pairs[i]
        assert_true(pair.enter.duration == ed[i] and pair.enter.bounce == eb[i], names[i] + " enter")
        assert_true(pair.exit.duration == xd[i] and pair.exit.bounce == xb[i], names[i] + " exit")
        if names[i] != "instant":
            # Exits run 10-25 % shorter (instant is already at the floor).
            var ratio = xd[i] / ed[i]
            assert_true(ratio >= 0.7 and ratio <= 0.9, names[i] + " exit ratio")


def test_settle_time_bounds_the_whole_tail() raises:
    var springs = List[Spring]()
    springs.append(Spring(0.3, 0.0))
    springs.append(Spring(0.5, 0.3))
    springs.append(Spring(0.4, -0.4))
    springs.append(Spring(0.3, 0.9))
    for s in springs:
        var ts = s.settling_duration(1e-3)
        assert_true(ts > 0.0 and ts < 20.0, "settling duration in range")
        for i in range(2000):
            var t = ts + Float32(i) * 0.005
            var r = s.sample(0.0, 0.0, 1.0, t)
            assert_true(abs(r[0] - 1.0) <= 1.01e-3, "position inside the tail bound")
            assert_true(abs(r[1]) <= 1.01e-2, "velocity inside the tail bound")
    # Critically damped at duration d settles in about d (SwiftUI's perceptual duration).
    var t = Spring(0.5, 0.0).settling_duration(1e-3)
    assert_true(t > 0.4 and t < 1.0, "critically damped settles in about its duration")


def test_critically_damped_from_rest_never_overshoots() raises:
    var s = SETTLE()
    var prev: Float32 = 0.0
    for i in range(1, 400):
        var x = s.sample(0.0, 0.0, 1.0, Float32(i) / 400.0)[0]
        assert_true(x >= prev and x <= 1.0, "monotonic, no overshoot")
        prev = x


def test_animated_value_retargets_keeping_velocity() raises:
    var a = Animated[F32](F32(0.0))
    a.animate_to(F32(100.0), Anim.from_spring(GLIDE()), 0.0)
    var x1 = a.sample(0.1).v
    var v1 = a.velocity(0.1).v
    a.animate_to(F32(-50.0), Anim.from_spring(GLIDE()), 0.1)
    assert_true(abs(a.sample(0.1).v - x1) < 1e-4, "retarget keeps the position")
    assert_true(abs(a.velocity(0.1).v - v1) < 1e-2, "retarget keeps the velocity")
    a.retarget(F32(-50.0), 0.2)  # unchanged: no-op
    assert_true(a.is_settled(5.0), "settled")
    assert_true(abs(a.sample(5.0).v + 50.0) < 1e-3, "settles at the target")
    # Decay coasts to x + v/k.
    var d = Animated[F32](F32(0.0))
    d.release(F32(1000.0), F32(0.0), Curve.Decay(Decay.IOS_NORMAL()), 0.0)
    assert_true(abs(d.target().v - 1000.0 / Decay.IOS_NORMAL().rate) < 1e-2, "decay target")
    assert_true(abs(d.sample(30.0).v - d.target().v) < 1e-2, "decay settles at its target")


def golden_curve(n: Int) -> Curve:
    if n == 0:
        return Curve.Spring(GLIDE())
    if n == 1:
        return Curve.Spring(Spring(0.5, 0.3))
    if n == 2:
        return Curve.tween(0.3, Easing.ease_out())
    if n == 3:
        return Curve.Decay(Decay.IOS_NORMAL())
    return Curve.Instant()


def test_animated_retarget_golden() raises:
    # Per curve, per anchor, [x.x, x.y, v.x, v.y]: 5 curves x 6 anchors x 4 fields.
    var samples: List[Float32] = [30.078003, 7.5296297, -800.0, 400.0, 15.205883, 12.992083, -426.75085, 80.23154, 3.2957265, 11.149232, -112.73632, -93.2812, -0.20551914, 1.577376, 1.509766, -24.364733, -0.0026638499, 0.009844182, 0.045319706, -0.1750176, 0.0, 0.0, 0.0, 0.0, 56.422695, -0.41329098, -800.0, 400.0, 38.957146, 7.563013, -600.40234, 244.27997, 17.499737, 14.067252, -277.22702, 37.680252, 11.163436, 5.5244317, 65.7598, -71.8772, 20.527206, -0.43597618, -1.4065659, 3.7947469, 19.988346, 0.0052623716, 0.1345897, -0.10417824, 48.35736, 7.3219295, -800.0, 400.0, 30.425076, 14.737576, -593.33307, 237.03568, 11.4471245, 21.428228, -188.11761, 41.604954, 29.531113, 6.3093452, 231.20714, -141.46454, 40.0, 0.0, 0.0, -0.0, 40.0, 0.0, 0.0, -0.0, 111.8616, -21.43715, -800.0, 400.0, 92.35385, -11.683273, -760.94543, 380.47272, 56.148865, 6.41922, -688.46295, 344.23148, -33.05693, 51.022118, -509.8728, 254.9364, -148.05019, 108.518745, -279.6561, 139.82805, -230.99655, 149.99193, -113.5973, 56.79865, 80.0, 0.0, 0.0, 0.0, 80.0, 0.0, 0.0, 0.0, 80.0, 0.0, 0.0, 0.0, 80.0, 0.0, 0.0, 0.0, 80.0, 0.0, 0.0, 0.0, 80.0, 0.0, 0.0, 0.0]
    var anchors: List[Int] = [0, 1, 3, 9, 21, 39]
    # Per curve, the target: [x, y].
    var targets: List[Float32] = [0.0, 0.0, 20.0, 0.0, 40.0, 0.0, -287.7384, 178.36285, 80.0, 0.0]
    for n in range(5):
        var a = Animated[Vec2](Vec2(0.0, 10.0))
        a.animate_to(Vec2(100.0, -40.0), Anim.from_spring(SNAP()), 0.0)
        a.animate_to(Vec2(-30.0, 60.0), Anim.from_curve(golden_curve(n)), 0.07)
        a.animate_to(Vec2(5.0, 5.0), Anim.from_curve(golden_curve(n)).with_velocity(Velocity.Uniform(250.0)), 0.13)
        a.release(Vec2(-800.0, 400.0), Vec2(20.0 * Float32(n), 0.0), golden_curve(n), 0.2)
        for i in range(6):
            var k = anchors[i]
            var t = 0.2 + Float64(k) * 0.025
            var x = a.sample(t)
            var v = a.velocity(t)
            var got = List[Float32]()
            got.append(x.x)
            got.append(x.y)
            got.append(v.x)
            got.append(v.y)
            for j in range(4):
                var w = samples[n * 24 + i * 4 + j]
                assert_true(abs(got[j] - w) <= 2e-6 + 1e-6 * abs(w), "golden sample")
        var tg = a.target()
        assert_true(abs(tg.x - targets[n * 2]) <= 2e-6 + 1e-6 * abs(targets[n * 2]), "golden target x")
        assert_true(abs(tg.y - targets[n * 2 + 1]) <= 2e-6 + 1e-6 * abs(targets[n * 2 + 1]), "golden target y")


def test_the_none_spring_is_an_instant_curve_everywhere_a_spring_converts() raises:
    assert_true(is_instant(Curve.from_spring(Spring.NONE())), "Curve from NONE is instant")
    assert_true(is_instant(Anim.from_spring(Spring.NONE()).curve), "Anim from NONE is instant")
    assert_true(is_instant(Anim.from_spring_pair(SpringPair.NONE()).curve), "Anim from NONE pair is instant")
    # Any other spring, however short, is still a spring.
    var short = Curve.from_spring(Spring(0.001, 0.0))
    assert_true(not is_instant(short), "a short spring is still a spring")


def test_valid_inputs_are_accepted() raises:
    var ds: List[Float32] = [1e-6, 1e-5, 0.3, 0.5, 0.4, 0.5, 9999.9, 0.5]
    var bs: List[Float32] = [0.0, 0.0, 0.0, 0.3, -0.5, -0.0, 0.9999, -0.9999]
    for k in range(len(ds)):
        assert_true(Spring.valid(ds[k], bs[k]), "valid spring accepted")
        var s = Spring(ds[k], bs[k])
        assert_true(s.omega() > 0.0 and s.zeta() > 0.0 and s.stiffness() > 0.0 and s.damping() > 0.0, "invariants hold")


def test_invalid_inputs_are_rejected() raises:
    var ds: List[Float32] = [0.0, -0.0, -0.5, 1e-7, 1e-18, 1e4, 1e5, 0.5, 0.5, 0.5, 0.5]
    var bs: List[Float32] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, -1.0, 1.0, -1.5, 1.5]
    for k in range(len(ds)):
        assert_true(not Spring.valid(ds[k], bs[k]), "invalid spring rejected")
    assert_true(not Spring.valid(0.5, nan[DType.float32]()), "NaN bounce rejected")
    assert_true(not Spring.valid(inf[DType.float32](), 0.0), "infinite duration rejected")


def test_extreme_short_duration_sampling_never_produces_nan() raises:
    # Minimum valid duration (`Spring.NONE` = 1e-6 s) samples finitely and settles at target.
    var min_spring = Spring(1e-6, 0.0)
    var ts: List[Float32] = [0.0, 1.0 / 60.0, 0.5]
    for t in ts:
        var r = min_spring.sample(0.0, 0.0, 10.0, t)
        assert_true(r[0] == r[0] and r[1] == r[1], "finite sample")
    var end = min_spring.sample(0.0, 0.0, 10.0, 1.0 / 60.0)
    assert_true(end[0] == 10.0 and end[1] == 0.0, "settles at target with zero velocity")
    var settle = min_spring.settling_duration(1e-3)
    assert_true(settle >= 0.0 and settle < 1e-3, "settles immediately")


def test_extreme_overdamped_spring_converges_monotonically_without_stalling() raises:
    var s = Spring(0.5, -0.9999)
    var times: List[Float32] = [0.0, 1.0 / 60.0, 0.1, 1.0, 10.0, 100.0, 1000.0, 10000.0]
    var prev_x: Float32 = -1.0
    for t in times:
        var r = s.sample(0.0, 0.0, 1.0, t)
        assert_true(r[0] >= 0.0 and r[0] <= 1.0, "position stays in [0, 1]")
        assert_true(r[1] >= 0.0, "velocity is not negative")
        assert_true(r[0] > prev_x, "the spring keeps moving")
        prev_x = r[0]
    assert_true(prev_x > 0.99, "converges toward the target")
    var settle = s.settling_duration(1e-3)
    assert_true(settle > 0.0, "a positive settling time")


def test_css_linear_export() raises:
    var baked = SETTLE().css_linear()
    var css = baked[0]
    var ms = baked[1]
    assert_true(css.startswith("linear(0,") and css.endswith(",1)"))
    assert_true(ms > 200 and ms < 1000)


def is_some(o: Optional[Spring]) -> Bool:
    if o:
        return True
    return False


def invariants_hold(s: Spring) -> Bool:
    """Rust `assert_spring_invariants`: every derived value is finite and positive."""
    var big = inf[DType.float32]()
    return (
        s.duration > 0.0 and s.duration < 1e4 and s.bounce > -1.0 and s.bounce < 1.0
        and s.omega() > 0.0 and s.omega() < big and s.zeta() > 0.0 and s.zeta() < big
        and s.stiffness() > 0.0 and s.stiffness() < big and s.damping() > 0.0 and s.damping() < big
    )


def test_fallible_constructors_match_valid_inputs() raises:
    var ds: List[Float32] = [1e-6, 1e-5, 0.3, 0.5, 0.4, 0.5, 9999.9, 0.5]
    var bs: List[Float32] = [0.0, 0.0, 0.0, 0.3, -0.5, -0.0, 0.9999, -0.9999]
    for k in range(len(ds)):
        var o = Spring.try_new(ds[k], bs[k])
        assert_true(is_some(o), "try_new accepts a valid spring")
        assert_true(o.value() == Spring(ds[k], bs[k]), "try_new matches new")
        assert_true(invariants_hold(o.value()), "try_new invariants")

    var vds: List[Float32] = [0.45, 0.3, 1.0]
    var vbs: List[Float32] = [0.0, 0.25, -0.4]
    for k in range(len(vds)):
        var o = Spring.try_from_motion(vds[k], vbs[k])
        assert_true(is_some(o), "try_from_motion accepts a valid spring")
        assert_true(o.value() == Spring.from_motion(vds[k], vbs[k]), "try_from_motion matches from_motion")
        assert_true(invariants_hold(o.value()), "try_from_motion invariants")

    var rs: List[Float32] = [1e-6, 0.55, 0.15, 1.0, 0.5, 0.5]
    var rds: List[Float32] = [1.0, 0.825, 0.86, 2.0, 1e-6, 1e6]
    for k in range(len(rs)):
        var o = Spring.try_from_response(rs[k], rds[k])
        assert_true(is_some(o), "try_from_response accepts a valid spring")
        assert_true(o.value() == Spring.from_response(rs[k], rds[k]), "try_from_response matches from_response")
        assert_true(invariants_hold(o.value()), "try_from_response invariants")

    var ws: List[Float32] = [10.0, 10.0, 34.0, 10.0, 10.0]
    var zs: List[Float32] = [1.0, 2.0, 0.86, 1e-6, 1e6]
    for k in range(len(ws)):
        var o = Spring.try_from_omega_zeta(ws[k], zs[k])
        assert_true(is_some(o), "try_from_omega_zeta accepts a valid spring")
        assert_true(o.value() == Spring.from_omega_zeta(ws[k], zs[k]), "try_from_omega_zeta matches from_omega_zeta")
        assert_true(invariants_hold(o.value()), "try_from_omega_zeta invariants")

    var sub = bitcast[DType.float32](UInt32(1))
    var ks: List[Float32] = [157.91367, 400.0, 1e30, sub]
    var cs: List[Float32] = [25.13274, 20.0, 2e30, sub]
    var ms: List[Float32] = [1.0, 2.0, 1e30, sub]
    for k in range(len(ks)):
        var o = Spring.try_from_stiffness_damping(ks[k], cs[k], ms[k])
        assert_true(is_some(o), "try_from_stiffness_damping accepts a valid spring")
        assert_true(
            o.value() == Spring.from_stiffness_damping(ks[k], cs[k], ms[k]),
            "try_from_stiffness_damping matches from_stiffness_damping",
        )
        assert_true(invariants_hold(o.value()), "try_from_stiffness_damping invariants")


def test_fallible_constructors_reject_invalid_and_extreme_inputs() raises:
    var sub = bitcast[DType.float32](UInt32(1))
    var big = Float32(3.4028234663852886e38)
    var tiny = Float32(1.1754943508222875e-38)
    var nan32 = nan[DType.float32]()
    var inf32 = inf[DType.float32]()

    var ds: List[Float32] = [0.0, -0.0, -0.5, 1e-7, 1e-18, 1e-20, tiny, sub, 1e4, 1e5, inf32, -inf32, nan32, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5]
    var bs: List[Float32] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, -1.0, 1.0, -1.5, 1.5, inf32, -inf32, nan32]
    for k in range(len(ds)):
        assert_true(not is_some(Spring.try_new(ds[k], bs[k])), "try_new rejects invalid input")

    var vds: List[Float32] = [0.0, -0.0, -0.5, 1e-7, 1e-18, Float32(10000.0) / Float32(1.2), 1e4, big, inf32, -inf32, nan32, tiny, sub, 0.5, 0.5, 0.5, 0.5, 0.5]
    var vbs: List[Float32] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, -1.0, 1.0, nan32, inf32, -inf32]
    for k in range(len(vds)):
        assert_true(not is_some(Spring.try_from_motion(vds[k], vbs[k])), "try_from_motion rejects invalid input")

    var rs: List[Float32] = [0.0, -0.0, -1.0, 1e-7, 1e-18, 1e4, inf32, -inf32, nan32, tiny, sub, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5]
    var rds: List[Float32] = [1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 0.0, -0.0, -0.5, inf32, -inf32, nan32]
    for k in range(len(rs)):
        assert_true(not is_some(Spring.try_from_response(rs[k], rds[k])), "try_from_response rejects invalid input")

    var tau_over = Float32(6.2831855) / Float32(10000.0)
    var ws: List[Float32] = [0.0, -0.0, -10.0, 1e-4, tau_over, tiny, sub, 1e7, 1e20, big, inf32, -inf32, nan32, 10.0, 10.0, 10.0, 10.0, 10.0, 10.0]
    var wzs: List[Float32] = [1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 0.0, -0.0, -1.0, inf32, -inf32, nan32]
    for k in range(len(ws)):
        assert_true(not is_some(Spring.try_from_omega_zeta(ws[k], wzs[k])), "try_from_omega_zeta rejects invalid input")

    var kk: List[Float32] = [inf32, 1e-7, 1e15, -100.0, 0.0, -0.0, -100.0, 100.0, 100.0, 100.0, 100.0, 100.0, 100.0, nan32, 100.0, 100.0, -inf32, 100.0, 100.0, 100.0, 100.0, sub, big, 1e30, 1.0]
    var kc: List[Float32] = [10.0, 1.0, 1.0, 10.0, 10.0, 10.0, 10.0, 0.0, -0.0, -10.0, 10.0, 10.0, 10.0, 10.0, nan32, 10.0, 10.0, inf32, -inf32, 10.0, 10.0, 1.0, 1.0, sub, big]
    var km: List[Float32] = [1.0, 1.0, 1.0, -1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 0.0, -0.0, -1.0, 1.0, 1.0, nan32, 1.0, 1.0, 1.0, inf32, -inf32, 1.0, sub, 1e30, sub]
    for k in range(len(kk)):
        assert_true(
            not is_some(Spring.try_from_stiffness_damping(kk[k], kc[k], km[k])),
            "try_from_stiffness_damping rejects invalid input",
        )


# The 11 upstream `should_panic` tests: each aborting constructor's bad input must now give None from
# the fallible form, and the Mojo test cannot observe an abort (no unwinding).
def test_new_panics_on_invalid_duration() raises:
    assert_true(not is_some(Spring.try_new(0.0, 0.0)), "duration 0 is rejected")


def test_new_panics_on_invalid_bounce() raises:
    assert_true(not is_some(Spring.try_new(0.5, 1.0)), "bounce 1 is rejected")


def test_from_motion_panics_on_invalid_duration() raises:
    assert_true(not is_some(Spring.try_from_motion(0.0, 0.0)), "visual duration 0 is rejected")


def test_from_motion_panics_on_invalid_bounce() raises:
    assert_true(not is_some(Spring.try_from_motion(0.5, 1.0)), "bounce 1 is rejected")


def test_from_response_panics_on_invalid_response() raises:
    assert_true(not is_some(Spring.try_from_response(0.0, 1.0)), "response 0 is rejected")


def test_from_response_panics_on_invalid_damping_fraction() raises:
    assert_true(not is_some(Spring.try_from_response(0.5, 0.0)), "damping fraction 0 is rejected")


def test_from_omega_zeta_panics_on_infinite_zeta() raises:
    assert_true(not is_some(Spring.try_from_omega_zeta(10.0, inf[DType.float32]())), "infinite zeta is rejected")


def test_from_omega_zeta_panics_on_period_overflow() raises:
    assert_true(not is_some(Spring.try_from_omega_zeta(1e-4, 1.0)), "period overflow is rejected")


def test_from_stiffness_damping_panics_on_infinite_stiffness() raises:
    assert_true(
        not is_some(Spring.try_from_stiffness_damping(inf[DType.float32](), 10.0, 1.0)),
        "infinite stiffness is rejected",
    )


def test_from_stiffness_damping_panics_on_tiny_stiffness_period_overflow() raises:
    assert_true(not is_some(Spring.try_from_stiffness_damping(1e-7, 1.0, 1.0)), "tiny stiffness is rejected")


def test_from_stiffness_damping_panics_on_negative_stiffness_and_mass() raises:
    assert_true(
        not is_some(Spring.try_from_stiffness_damping(-100.0, 10.0, -1.0)),
        "negative stiffness and mass are rejected",
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
