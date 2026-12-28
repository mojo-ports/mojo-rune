# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/phase_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Phase tests (phase_tests.rs, 9 upstream tests): roll exit and revive keep opacity continuous, faded
retirement, the reduced-motion crossfade, exact lerp ends, the move-edge fade-last sliver (also through a
Scene), and split presence lanes. The NaN and infinity fade-last inputs are kept. Upstream's `FX_ID` is
`fx_id()`; `sample_fx` is `sample_fx_split` with p_fx = p, as in upstream phase.rs."""
from std.math import isfinite, isnan, nan, inf
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.curve import Anim, Curve
from rune_motion.easing import Easing
from rune_motion.props import NodeId
from rune_motion.scene import Scene
from rune_motion.scene_phase import *
from rune_motion.scene_types import Mount, NodeSpec
from rune_motion.transition import Edge, Transition
from rune_motion.value import Rect


def roll() -> Transition:
    var t = Transition.roll(Edge.Top)
    t.insertion = t.insertion.kit_rules(False)
    t.removal = t.removal.kit_rules(True)
    return t


def opacity(state: Presence, p: Float32) -> Float32:
    return lerp_fx(state.at0, state.at1, p)[0]


def retires(acts: List[Act]) -> Bool:
    for a in acts:
        match a:
            case Act.Retire():
                return True
            case _:
                pass
    return False


def test_roll_exit_mid_entrance_keeps_opacity_continuous() raises:
    var t = roll()
    var state = Presence.LANDED()
    var generation = UInt32(0)
    _ = step(
        state,
        generation,
        Event.Mount(MountEv(t.insertion, True, Anim.INSTANT(), Optional[Anim]())),
    )
    for p in [Float32(0.2), 0.5, 0.7, 0.95]:
        var s = state
        var before = opacity(s, p)
        _ = step(
            s,
            generation,
            Event.Exit(ExitEv(p, p, t.removal, Anim.INSTANT(), Optional[Anim]())),
        )
        assert_true(s.exiting())
        var after = opacity(s, p)
        assert_true(abs(after - before) < 1e-4, "p " + String(p) + ": " + String(before) + " -> " + String(after))


def test_roll_revive_mid_exit_keeps_opacity_continuous() raises:
    var t = roll()
    var state = Presence.LANDED()
    var generation = UInt32(0)
    _ = step(
        state,
        generation,
        Event.Mount(MountEv(t.insertion, False, Anim.INSTANT(), Optional[Anim]())),
    )
    _ = step(
        state,
        generation,
        Event.Exit(ExitEv(1.0, 1.0, t.removal, Anim.INSTANT(), Optional[Anim]())),
    )
    for p in [Float32(0.35), 0.6, 0.9]:
        var s = state
        var before = opacity(s, p)
        _ = step(
            s,
            generation,
            Event.Revive(ReviveEv(p, p, t.insertion, Anim.INSTANT(), Optional[Anim]())),
        )
        assert_true(s.entering())
        var after = opacity(s, p)
        assert_true(abs(after - before) < 1e-4, "p " + String(p) + ": " + String(before) + " -> " + String(after))


def test_faded_retires_a_roll_exit_once_its_window_has_closed() raises:
    var t = roll()
    var state = Presence.LANDED()
    var generation = UInt32(0)
    _ = step(
        state,
        generation,
        Event.Mount(MountEv(t.insertion, False, Anim.INSTANT(), Optional[Anim]())),
    )
    _ = step(
        state,
        generation,
        Event.Exit(ExitEv(1.0, 1.0, t.removal, Anim.INSTANT(), Optional[Anim]())),
    )
    assert_true(retires(step(state, generation, Event.Faded(0.29))))
    assert_true(not retires(step(state, generation, Event.Faded(0.6))))


def test_reduced_sample_keeps_a_stationary_crossfade_whole() raises:
    var t = roll()
    var ins = fx_of(t.insertion)
    var rem = fx_of(t.removal)
    for p in [Float32(0.0), 0.1, 0.3, 0.5, 0.8, 1.0]:
        var incoming = sample_fx_split(ins, fx_id(), p, p, True)
        var outgoing = sample_fx_split(rem, fx_id(), 1.0 - p, 1.0 - p, True)
        assert_true(abs(incoming[0] + outgoing[0] - 1.0) < 1e-6, "p " + String(p))
        for k in range(1, 11):
            assert_equal(incoming[k], fx_id()[k])


def test_lerp_fx_is_exact_at_both_ends() raises:
    var a = fx_id()
    a[0] = 0.0
    var ends = List[Tuple[Float32, Float32]]()
    ends.append(Tuple[Float32, Float32](0.45, 1.0))
    ends.append(Tuple[Float32, Float32](0.0, 0.3))
    ends.append(Tuple[Float32, Float32](1.0, 1.0))
    ends.append(Tuple[Float32, Float32](0.5, 0.5))
    for pair in ends:
        var lo = pair[0]
        var hi = pair[1]
        a[9] = lo
        a[10] = hi
        assert_equal(lerp_fx(a, fx_id(), 0.0)[0], 0.0)
        assert_equal(lerp_fx(a, fx_id(), 1.0)[0], 1.0)
    a[9] = 0.45
    a[10] = 1.0
    assert_equal(lerp_fx(a, fx_id(), 0.4)[0], 0.0)


def test_move_edge_fade_last_stays_opaque_across_travel_and_fades_at_end() raises:
    var t = Transition.move_edge(Edge.Leading).fade_last(0.01)
    var ins = t.insertion.kit_rules(False)
    var rem = t.removal.kit_rules(True)

    var state = Presence.LANDED()
    var generation = UInt32(0)
    _ = step(
        state,
        generation,
        Event.Mount(MountEv(ins, False, Anim.INSTANT(), Optional[Anim]())),
    )
    _ = step(
        state,
        generation,
        Event.Exit(ExitEv(1.0, 1.0, rem, Anim.INSTANT(), Optional[Anim]())),
    )

    for p in [Float32(1.0), 0.9, 0.5, 0.1, 0.02, 0.01]:
        assert_equal(opacity(state, p), 1.0)
        assert_true(not retires(step(state, generation, Event.Faded(p))))

    var prev = Float32(1.0)
    for p in [Float32(0.009), 0.007, 0.005, 0.003, 0.001, 0.0]:
        var op = opacity(state, p)
        assert_true(isfinite(op) and op >= 0.0 and op <= 1.0)
        assert_true(op < prev)
        prev = op
    assert_true(abs(opacity(state, 0.005) - 0.5) < 1e-6)
    assert_equal(opacity(state, 0.0), 0.0)
    assert_true(retires(step(state, generation, Event.Faded(0.0))))


def test_fade_last_edge_inputs_never_produce_nan_or_divide_by_zero() raises:
    var fractions = List[Float32]()
    fractions.append(0.0)
    fractions.append(-0.5)
    fractions.append(-10.0)
    fractions.append(1e-6)
    fractions.append(0.01)
    fractions.append(1.0)
    fractions.append(2.0)
    fractions.append(nan[DType.float32]())
    fractions.append(inf[DType.float32]())
    fractions.append(-inf[DType.float32]())
    for fraction in fractions:
        var rem = Transition.move_edge(Edge.Leading).fade_last(fraction).removal.kit_rules(True)
        var at0 = fx_of(rem)
        for p in [Float32(0.0), 0.0005, 0.001, 0.005, 0.01, 0.5, 1.0]:
            var op = lerp_fx(at0, fx_id(), p)[0]
            assert_true(isfinite(op) and op >= 0.0 and op <= 1.0, "fraction " + String(fraction) + ", p " + String(p))
        assert_equal(lerp_fx(at0, fx_id(), 0.0)[0], 0.0)
        assert_equal(lerp_fx(at0, fx_id(), 1.0)[0], 1.0)
        if fraction <= 0.0:
            assert_equal(lerp_fx(at0, fx_id(), 0.01)[0], 1.0)
            assert_equal(lerp_fx(at0, fx_id(), 0.5)[0], 1.0)


def test_scene_move_edge_fade_last_keeps_exit_opaque_until_leaving_footprint() raises:
    var scene = Scene()
    var pane = NodeId(1)
    var rect = Rect(0.0, 0.0, 200.0, 400.0)
    scene.set_transition_motion(
        pane,
        Anim.from_curve(Curve.tween(0.2, Easing.Linear())),
        Anim.from_curve(Curve.tween(0.2, Easing.Linear())),
    )
    scene.insert(
        pane,
        NodeSpec(rect).with_transition(Transition.move_edge(Edge.Leading).fade_last(0.01)),
        Mount.Initial,
    )
    _ = scene.frame_at(0.0)

    scene.remove(pane)
    for t in [Float64(0.05), 0.10, 0.15, 0.19]:
        var out = scene.frame_at(t)
        var found = False
        var op = Float32(0.0)
        var rx = Float32(0.0)
        for p in out.changed:
            if p.node == pane:
                found = True
                op = p.opacity
                rx = p.rect.x
        assert_true(found, "pane presented while sliding out at t " + String(t))
        assert_equal(op, 1.0)
        assert_true(rx < 0.0, "pane must be translating out through leading edge at t " + String(t))
        assert_equal(len(out.exited), 0)

    # Inside the final 1% of the 0.2s linear tween (0.198..0.200), opacity drops smoothly.
    var out = scene.frame_at(0.199)
    var found = False
    var op = Float32(0.0)
    for p in out.changed:
        if p.node == pane:
            found = True
            op = p.opacity
    assert_true(found, "pane still fading in final sliver")
    assert_true(op > 0.0 and op < 1.0, "expected partial fade in final sliver")

    out = scene.frame_at(0.201)
    assert_equal(len(out.exited), 1)
    assert_true(out.exited[0] == pane)


def test_split_presence_exit_and_revive_keep_spatial_and_effects_continuous() raises:
    var t = Transition.blur_replace()
    var ins = t.insertion.kit_rules(False)
    var rem = t.removal.kit_rules(True)
    var state = Presence.LANDED()
    var generation = UInt32(0)
    _ = step(
        state,
        generation,
        Event.Mount(MountEv(ins, True, Anim.INSTANT(), Optional[Anim](Anim.INSTANT()))),
    )
    var lanes = List[Int]()
    lanes.append(0)
    lanes.append(1)
    lanes.append(6)
    var splits = List[Tuple[Float32, Float32]]()
    splits.append(Tuple[Float32, Float32](0.25, 0.9))
    splits.append(Tuple[Float32, Float32](0.8, 0.3))
    splits.append(Tuple[Float32, Float32](0.5, 1.0))
    splits.append(Tuple[Float32, Float32](1.0, 0.4))
    for pp in splits:
        var p = pair_first(pp)
        var p_fx = pair_second(pp)
        var s = state
        var before = lerp_fx_split(s.at0, s.at1, p, p_fx)
        _ = step(
            s,
            generation,
            Event.Exit(ExitEv(p, p_fx, rem, Anim.INSTANT(), Optional[Anim](Anim.INSTANT()))),
        )
        assert_true(s.exiting())
        var after = lerp_fx_split(s.at0, s.at1, p, p_fx)
        for k in lanes:
            assert_true(abs(after[k] - before[k]) < 1e-4, "exit lane " + String(k))
        # Revive mid-exit at divergent progress values.
        var rp = Float32(0.7)
        var rp_fx = Float32(0.25)
        var before_rev = lerp_fx_split(s.at0, s.at1, rp, rp_fx)
        _ = step(
            s,
            generation,
            Event.Revive(ReviveEv(rp, rp_fx, ins, Anim.INSTANT(), Optional[Anim](Anim.INSTANT()))),
        )
        assert_true(s.entering())
        var after_rev = lerp_fx_split(s.at0, s.at1, rp, rp_fx)
        for k in lanes:
            assert_true(abs(after_rev[k] - before_rev[k]) < 1e-4, "revive lane " + String(k))


def pair_first(p: Tuple[Float32, Float32]) -> Float32:
    return p[0]


def pair_second(p: Tuple[Float32, Float32]) -> Float32:
    return p[1]


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
