# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/tests/integration/transition_opacity_motion.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Integration tests on the split opacity motion (`set_transition_opacity_motion`), ported from
tests/integration/transition_opacity_motion.rs (12 upstream tests).

Opacity and blur can run on their own curve, separate from the spatial track: the entrance or exit
waits for the slower of the two, a fast opacity retires an exit once invisible, and effects that
do not move (reveal, draw, opacity window, fade last) stay on the spatial curve or their own.
Ported as value-only checks: every upstream assertion on presented values, phases, exits and
the reduced-motion caps is kept.
Not ported by name: none. Every upstream test has a counterpart below.
Adaptation notes: `Anim::INSTANT` is `Anim.INSTANT()`; `Curve::linear(d)` is `Anim.from_curve(
Curve.linear(d))`; `out.exited == &[id]` is `exited_is(out.exited, id)`; `Option` asserts are
`.value()` reads; `shrink_to_live` is the compact module function applied to the scene.
"""
from std.testing import assert_true, assert_equal, TestSuite
from std.math import sqrt
from rune_motion.compact import shrink_to_live
from rune_motion.curve import Anim, Curve
from rune_motion.easing import Easing
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring, SpringPair
from rune_motion.tokens import SMOOTH
from rune_motion.transition import Transition, Edge, Effect
from rune_motion.value import Rect


def spec(x: Float32, y: Float32, w: Float32, h: Float32, t: Transition) -> NodeSpec:
    return NodeSpec(Rect(x, y, w, h)).with_transition(t)


def near(actual: Float32, expected: Float32, tol: Float32, label: String) raises:
    assert_true(abs(actual - expected) <= tol, label + ": actual=" + String(actual) + ", expected=" + String(expected))


def lin(d: Float32) -> Anim:
    return Anim.from_curve(Curve.linear(d))


def ease_out(d: Float32) -> Anim:
    return Anim.from_curve(Curve.tween(d, Easing.ease_out()))


def ease_in(d: Float32) -> Anim:
    return Anim.from_curve(Curve.tween(d, Easing.ease_in()))


def exited_is(exited: List[NodeId], id: NodeId) -> Bool:
    return len(exited) == 1 and exited[0] == id


def exited_none(exited: List[NodeId]) -> Bool:
    return len(exited) == 0


def phase_is_exiting(p: Phase) -> Bool:
    return not (p == Phase.Entering() or p == Phase.Present())


def test_transition_struct_literal_remains_unchanged() raises:
    var springs = SpringPair(SMOOTH(), SMOOTH())
    var t = Transition(Effect.with_opacity(0.0), Effect.with_opacity(0.0), True, springs)
    assert_true(t.pop_layout, "pop_layout")


def test_default_without_opacity_motion_creates_no_extra_track_and_matches_spatial() raises:
    var s = Scene()
    var id = NodeId(1)
    s.set_transition_motion(id, lin(0.4), lin(0.2))
    s.insert(id, spec(0.0, 0.0, 100.0, 60.0, Transition.scale(0.9)), Mount.Animated)
    _ = s.frame_at(0.0)
    assert_true(not s.store.has(id, prop_PRESENCE_OPACITY()), "no extra presence opacity track")

    _ = s.frame_at(0.2)
    var p = s.presented(id).value()
    near(p.opacity, 0.5, 1e-4, "opacity follows spatial linear")
    near(p.transform.scale.x, 0.95, 1e-4, "scale follows spatial linear")
    assert_true(p.phase == Phase.Entering(), "entering")

    _ = s.frame_at(0.45)
    assert_true(s.phase(id).value() == Phase.Present(), "present")
    assert_true(not s.store.has(id, prop_PRESENCE_OPACITY()), "still no extra track")


def test_enter_opacity_and_blur_follow_fast_ease_while_spatial_spring_overshoots() raises:
    var spatial = Spring.from_omega_zeta(sqrt(Float32(380.0)), 0.8)
    var tr = Transition.blur_replace().with_springs(SpringPair(spatial, spatial))
    var s = Scene()
    var id = NodeId(10)
    s.set_transition_opacity_motion(id, ease_out(0.10), ease_in(0.08))
    s.insert(id, spec(0.0, 0.0, 120.0, 80.0, tr), Mount.Animated)
    _ = s.frame_at(0.0)

    # At 50 ms: opacity and blur follow 100 ms EASE_OUT, well ahead of the spring.
    _ = s.frame_at(0.05)
    var mid = s.presented(id).value()
    var e_mid = Easing.ease_out().eval(0.5)
    near(mid.opacity, e_mid, 1e-3, "50 ms opacity follows EASE_OUT")
    near(mid.blur, 1.5 * (1.0 - e_mid), 2e-3, "50 ms blur follows EASE_OUT")
    assert_true(mid.transform.scale.x < 0.975, "50 ms scale still follows the spatial spring")
    assert_true(mid.phase == Phase.Entering(), "entering at 50 ms")

    # At 100 ms: opacity and blur are done, while scale is still springing, so still Entering.
    _ = s.frame_at(0.101)
    var fx_done = s.presented(id).value()
    near(fx_done.opacity, 1.0, 1e-4, "opacity finished at 100 ms")
    near(fx_done.blur, 0.0, 1e-4, "blur finished at 100 ms")
    assert_true(fx_done.transform.scale.x < 0.995, "scale still entering at 100 ms")
    assert_true(fx_done.phase == Phase.Entering(), "remains entering until the spatial track settles")

    # The underdamped spatial spring overshoots past 1.0 while opacity and blur stay clean.
    var saw_scale_overshoot = False
    for step in range(11, 41):
        var t = Float64(step) * 0.01
        _ = s.frame_at(t)
        var p = s.presented(id).value()
        if p.transform.scale.x > 1.0002:
            saw_scale_overshoot = True
        near(p.opacity, 1.0, 1e-6, "opacity must never overshoot")
        near(p.blur, 0.0, 1e-6, "blur must never overshoot")
    assert_true(saw_scale_overshoot, "spatial spring overshoots past 1.0")

    # Once the spatial spring settles too, the phase is Present.
    _ = s.frame_at(2.0)
    assert_true(s.phase(id).value() == Phase.Present(), "present once the spatial track settles")


def test_enter_waits_for_slow_opacity_after_fast_spatial_settles() raises:
    var s = Scene()
    var id = NodeId(11)
    s.set_transition_motion(id, lin(0.08), lin(0.08))
    s.set_transition_opacity_motion(id, lin(0.32), lin(0.32))
    s.insert(
        id,
        spec(0.0, 0.0, 100.0, 50.0, Transition.offset(40.0, 0.0).combined(Transition.opacity())),
        Mount.Animated,
    )
    _ = s.frame_at(0.0)

    # At 160 ms: the spatial offset has settled at x = 0, opacity is at 0.5, so still Entering.
    _ = s.frame_at(0.16)
    var p = s.presented(id).value()
    near(p.rect.x, 0.0, 1e-3, "spatial offset settled")
    near(p.opacity, 0.5, 1e-3, "opacity halfway through 320 ms linear")
    assert_true(p.phase == Phase.Entering(), "phase waits for the slower opacity track")

    _ = s.frame_at(0.33)
    var done = s.presented(id).value()
    near(done.opacity, 1.0, 1e-4, "opacity settled")
    assert_true(done.phase == Phase.Present(), "present")


def test_exit_waits_when_spatial_settles_before_opacity() raises:
    var s = Scene()
    var id = NodeId(12)
    s.set_transition_motion(id, Anim.INSTANT(), lin(0.08))
    s.set_transition_opacity_motion(id, Anim.INSTANT(), lin(0.32))
    s.insert(
        id,
        spec(0.0, 0.0, 100.0, 50.0, Transition.scale(0.9).combined(Transition.offset(20.0, 0.0))),
        Mount.Initial,
    )
    _ = s.frame_at(0.0)

    s.remove(id)
    _ = s.frame_at(0.0)

    # The spatial track settles at 80 ms, but opacity is still fading, so it must not retire.
    var out = s.frame_at(0.085)
    assert_true(exited_none(out.exited), "must not retire when only the spatial track settled")
    var p = s.presented(id).value()
    assert_true(phase_is_exiting(p.phase), "exiting")
    near(p.transform.scale.x, 0.9, 1e-3, "spatial scale at removal target")
    near(p.rect.x, 20.0, 0.1, "spatial offset at removal target")
    near(p.opacity, 1.0 - 0.085 / 0.32, 2e-3, "opacity still fading")

    # Still exiting at the midpoint, 160 ms.
    out = s.frame_at(0.16)
    assert_true(exited_none(out.exited), "still exiting at 160 ms")
    near(s.presented(id).value().opacity, 0.5, 1e-3, "opacity at 50%")

    # Retires once opacity completes.
    out = s.frame_at(0.325)
    assert_true(exited_is(out.exited, id), "retires once opacity completes")
    assert_true(not s.contains(id), "gone")


def test_exit_instant_spatial_with_delayed_opacity_waits_for_both() raises:
    var s = Scene()
    var id = NodeId(13)
    s.set_transition_motion(id, Anim.INSTANT(), Anim.INSTANT())
    s.set_transition_opacity_motion(id, Anim.INSTANT(), lin(0.20).with_delay(0.10))
    s.insert(id, spec(0.0, 0.0, 80.0, 40.0, Transition.scale(0.9)), Mount.Initial)
    _ = s.frame_at(0.0)

    s.remove(id)
    var out0 = s.frame_at(0.0)
    assert_true(exited_none(out0.exited), "delayed opacity keeps the exit alive after an instant spatial")
    var p0 = s.presented(id).value()
    near(p0.transform.scale.x, 0.9, 1e-4, "spatial jumped to 0.9")
    near(p0.opacity, 1.0, 1e-4, "opacity holding during the delay")

    var out_mid = s.frame_at(0.20)
    assert_true(exited_none(out_mid.exited), "not retired at 0.20 s")
    near(s.presented(id).value().opacity, 0.5, 2e-3, "opacity fading halfway after the delay")

    var out_end = s.frame_at(0.31)
    assert_true(exited_is(out_end.exited, id), "retires at the end")


def test_exit_fast_opacity_retires_once_invisible_without_waiting_for_invisible_spatial_tail() raises:
    var s = Scene()
    var id = NodeId(14)
    s.set_transition_motion(id, Anim.INSTANT(), lin(0.50))
    s.set_transition_opacity_motion(id, Anim.INSTANT(), lin(0.10))
    s.insert(id, spec(0.0, 0.0, 100.0, 50.0, Transition.scale(0.9)), Mount.Initial)
    _ = s.frame_at(0.0)

    s.remove(id)
    _ = s.frame_at(0.0)

    # At 50 ms: opacity is 0.50 (100 ms fade), scale is 0.99 (500 ms linear = 10% through).
    var out = s.frame_at(0.05)
    assert_true(exited_none(out.exited), "not retired at 50 ms")
    var p = s.presented(id).value()
    near(p.opacity, 0.5, 1e-3, "opacity at 50% of 100 ms")
    near(p.transform.scale.x, 0.99, 1e-3, "scale at 10% of 500 ms")

    # At 101 ms the opacity is below 1/255, so the invisible exit retires cleanly.
    out = s.frame_at(0.101)
    assert_true(exited_is(out.exited, id), "invisible exit retires")


def test_spatial_reveal_and_draw_stay_on_spatial_curve() raises:
    var s = Scene()
    var rev = NodeId(20)
    var drw = NodeId(21)
    s.set_transition_motion(rev, lin(0.40), lin(0.40))
    s.set_transition_opacity_motion(rev, lin(0.10), lin(0.10))
    s.insert(
        rev,
        spec(0.0, 0.0, 100.0, 40.0, Transition.reveal(Edge.Leading).combined(Transition.opacity())),
        Mount.Animated,
    )
    s.set_transition_motion(drw, lin(0.40), lin(0.40))
    s.set_transition_opacity_motion(drw, lin(0.10), lin(0.10))
    s.insert(
        drw,
        spec(0.0, 50.0, 100.0, 40.0, Transition.draw().combined(Transition.opacity())),
        Mount.Animated,
    )
    _ = s.frame_at(0.0)
    _ = s.frame_at(0.10)

    var pr = s.presented(rev).value()
    near(pr.opacity, 1.0, 1e-4, "reveal opacity finished at 100 ms")
    near(pr.mask.inset.v[2], 75.0, 0.5, "reveal mask inset still at 25% progress (75% hidden)")

    var pd = s.presented(drw).value()
    near(pd.opacity, 1.0, 1e-4, "draw opacity finished at 100 ms")
    near(pd.draw, 0.25, 1e-3, "draw progress stays on the 400 ms spatial curve")


def test_opacity_window_and_fade_last_sample_effects_track() raises:
    var s = Scene()
    var id = NodeId(30)
    # Spatial takes 0.40 s, effects take 0.20 s with roll's insertion opacity window (0.45, 1.0).
    s.set_transition_motion(id, lin(0.40), lin(0.40))
    s.set_transition_opacity_motion(id, lin(0.20), lin(0.20))
    s.insert(id, spec(0.0, 0.0, 100.0, 40.0, Transition.roll(Edge.Top)), Mount.Animated)
    _ = s.frame_at(0.0)

    # At t = 0.08 the effect progress is 0.40, below the 0.45 window start: opacity still 0, spatial at 20%.
    _ = s.frame_at(0.08)
    var p1 = s.presented(id).value()
    near(p1.opacity, 0.0, 1e-5, "still below roll opacity window start")
    near(p1.rect.y, -32.0, 0.2, "spatial offset at 20%")

    # At t = 0.145 the effect progress is 0.725, the midpoint of 0.45..1.0, so smoothstep gives 0.5.
    _ = s.frame_at(0.145)
    var p2 = s.presented(id).value()
    near(p2.opacity, 0.5, 2e-3, "roll opacity window sampled from the effects track")

    # fade_last on exit: fast spatial (0.10 s), slow effects (0.40 s) with fade_last(0.10).
    var pane = NodeId(31)
    s.set_transition_motion(pane, Anim.INSTANT(), lin(0.10))
    s.set_transition_opacity_motion(pane, Anim.INSTANT(), lin(0.40))
    s.insert(
        pane,
        spec(0.0, 0.0, 200.0, 100.0, Transition.move_edge(Edge.Leading).fade_last(0.10)),
        Mount.Initial,
    )
    _ = s.frame_at(0.5)
    s.remove(pane)
    _ = s.frame_at(0.5)

    # At +0.20 s the spatial track is finished (-200) and effect progress 0.50 is above 0.10: still opaque.
    var out = s.frame_at(0.70)
    assert_true(exited_none(out.exited), "not retired at 0.70")
    var pp = s.presented(pane).value()
    near(pp.rect.x, -200.0, 0.5, "pane finished sliding")
    near(pp.opacity, 1.0, 1e-5, "fade_last stays opaque while effect progress is above 0.10")

    # At +0.38 s the effect progress is 0.05, the midpoint of 0.0..0.10, so smoothstep gives 0.5.
    out = s.frame_at(0.88)
    assert_true(exited_none(out.exited), "still fading at 0.88")
    near(s.presented(pane).value().opacity, 0.5, 2e-3, "fade_last fading inside the final sliver of the effects track")

    out = s.frame_at(0.905)
    assert_true(exited_is(out.exited, pane), "pane retires")


def test_clear_transition_opacity_motion_and_insert_delayed_and_compact() raises:
    var s = Scene()
    var id = NodeId(40)
    s.set_transition_motion(id, lin(0.20), lin(0.20))
    s.set_transition_opacity_motion(id, lin(0.10), lin(0.50))
    s.insert_delayed(id, spec(0.0, 0.0, 60.0, 40.0, Transition.scale(0.9)), Mount.Animated, 0.10)
    _ = s.frame_at(0.0)

    # During the insert_delayed hold (t = 0.05), both tracks wait at the absent pose.
    _ = s.frame_at(0.05)
    var held = s.presented(id).value()
    near(held.opacity, 0.0, 1e-5, "opacity held during the enter delay")
    near(held.transform.scale.x, 0.9, 1e-5, "scale held during the enter delay")

    # At t = 0.15 (50 ms past the delay): opacity 0.5, scale 0.925.
    _ = s.frame_at(0.15)
    var active = s.presented(id).value()
    near(active.opacity, 0.5, 2e-3, "opacity 50% after the delay")
    near(active.transform.scale.x, 0.925, 2e-3, "scale 25% after the delay")

    # Settle, compact, clear the override, and check the exit falls back to the 200 ms spatial curve.
    _ = s.frame_at(0.50)
    assert_true(s.phase(id).value() == Phase.Present(), "present")
    shrink_to_live(s)
    s.clear_transition_opacity_motion(id)
    s.remove(id)
    _ = s.frame_at(0.50)
    _ = s.frame_at(0.60)
    near(s.presented(id).value().opacity, 0.5, 2e-3, "cleared override falls back to the 200 ms spatial exit")
    var out = s.frame_at(0.71)
    assert_true(exited_is(out.exited, id), "exits on the spatial curve")


def test_reduced_motion_suppresses_spatial_and_caps_opacity_curve() raises:
    var s = Scene()
    s.set_reduced_motion(True)
    var long_id = NodeId(50)
    var short_id = NodeId(51)

    s.set_transition_opacity_motion(long_id, lin(0.80), lin(0.80))
    s.insert(long_id, spec(0.0, 0.0, 80.0, 40.0, Transition.blur_replace()), Mount.Animated)

    s.set_transition_opacity_motion(short_id, lin(0.10), lin(0.10))
    s.insert(short_id, spec(100.0, 0.0, 80.0, 40.0, Transition.scale(0.9)), Mount.Animated)

    _ = s.frame_at(0.0)
    _ = s.frame_at(0.05)
    var ps = s.presented(short_id).value()
    near(ps.opacity, Easing.ease_in_out().eval(0.5), 2e-3, "short reduced fade keeps 0.10 s duration")
    near(ps.transform.scale.x, 1.0, 1e-6, "scale suppressed under Reduce Motion")

    var pl = s.presented(long_id).value()
    near(pl.blur, 0.0, 1e-6, "blur suppressed under Reduce Motion")
    near(pl.transform.scale.x, 1.0, 1e-6, "scale suppressed under Reduce Motion for the long fade")

    # At 0.185 s the long 0.80 s enter, capped to REDUCED_FADE (0.18 s), has reached full opacity.
    _ = s.frame_at(0.185)
    near(s.presented(long_id).value().opacity, 1.0, 1e-4, "long enter capped at 0.18 s")
    assert_true(s.phase(long_id).value() == Phase.Present(), "long enter is present")

    # The exit of short_id finishes at 0.10 s under Reduce Motion.
    s.remove(short_id)
    _ = s.frame_at(0.185)
    var out = s.frame_at(0.29)
    assert_true(exited_is(out.exited, short_id), "short exit finishes")

    # The exit of long_id is capped to REDUCED_FADE (0.18 s).
    s.remove(long_id)
    _ = s.frame_at(0.29)
    out = s.frame_at(0.48)
    assert_true(exited_is(out.exited, long_id), "long exit capped to 0.18 s")


def test_mid_entrance_exit_and_mid_exit_revive_on_scene_are_continuous() raises:
    var s = Scene()
    var id = NodeId(60)
    s.set_transition_motion(id, lin(0.40), lin(0.40))
    s.set_transition_opacity_motion(id, lin(0.10), lin(0.20))
    s.insert(id, spec(0.0, 0.0, 100.0, 50.0, Transition.blur_replace()), Mount.Animated)
    _ = s.frame_at(0.0)

    # At t = 0.06: the spatial progress is 0.15 and the effect progress 0.60.
    _ = s.frame_at(0.06)
    var before_exit = s.presented(id).value()
    s.remove(id)
    _ = s.frame_at(0.06)
    var at_exit = s.presented(id).value()
    near(at_exit.opacity, before_exit.opacity, 1e-3, "exit opacity continuous")
    near(at_exit.blur, before_exit.blur, 1e-3, "exit blur continuous")
    near(at_exit.transform.scale.x, before_exit.transform.scale.x, 1e-3, "exit scale continuous")

    # Step partially into the exit, then revive.
    _ = s.frame_at(0.11)
    var before_revive = s.presented(id).value()
    assert_true(phase_is_exiting(before_revive.phase), "exiting before the revive")
    s.insert(id, spec(0.0, 0.0, 100.0, 50.0, Transition.blur_replace()), Mount.Animated)
    _ = s.frame_at(0.11)
    var at_revive = s.presented(id).value()
    assert_true(at_revive.phase == Phase.Entering(), "entering after the revive")
    near(at_revive.opacity, before_revive.opacity, 1e-3, "revive opacity continuous")
    near(at_revive.blur, before_revive.blur, 1e-3, "revive blur continuous")
    near(at_revive.transform.scale.x, before_revive.transform.scale.x, 1e-3, "revive scale continuous")

    _ = s.frame_at(1.0)
    var landed = s.presented(id).value()
    assert_true(landed.phase == Phase.Present(), "landed present")
    near(landed.opacity, 1.0, 1e-5, "landed opacity")
    near(landed.blur, 0.0, 1e-5, "landed blur")
    near(landed.transform.scale.x, 1.0, 1e-5, "landed scale")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
