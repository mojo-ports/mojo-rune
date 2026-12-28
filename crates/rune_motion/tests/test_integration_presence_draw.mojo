# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/tests/integration/presence_draw.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Integration tests on the drawn-shape lane when a presence turns round, ported from
tests/integration/presence_draw.rs (3 upstream tests).

An entrance removed part way, or an exit brought back, keeps how much of the shape is drawn, then
lands exactly on the look it is heading for.
Ported as value-only checks: the draw and opacity continuity at the turn, the mid-flight presence
window, and the final rest look are all kept. The Rust `format!` labels become fixed labels.
Not ported by name: none. Every upstream test has a counterpart below.
Adaptation notes: `Rect::new` is `Rect(x, y, w, h)`; `Option` asserts are `.value()` reads;
`store().sample` is read through the public `store` field.
"""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.curve import Anim
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring, SpringPair
from rune_motion.transition import Transition, Edge
from rune_motion.value import Rect, Vec2


comptime HZ: Float64 = 120.0
comptime ID = NodeId(1)


def springs() -> SpringPair:
    return SpringPair(Spring(0.4, 0.0), Spring(0.4, 0.0))


def spec(transition: Transition) -> NodeSpec:
    return NodeSpec(Rect(0.0, 0.0, 120.0, 40.0)).with_transition(transition.with_springs(springs()))


def scene() raises -> Scene:
    """A scene whose first frame has passed, so the node under test animates in."""
    var s = Scene()
    s.insert(NodeId(9), NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)), Mount.Initial)
    _ = s.frame_at(0.0)
    return s^


def shown(mut s: Scene, t: Float64) raises -> Presented:
    var out = s.frame_at(t)
    for p in out.changed:
        if p.node == ID:
            return p
    raise Error("the node presents")


def run(mut s: Scene, from_t: Float64, until: Float64) -> Float64:
    """Frames from just after `from_t` through `until`, returning the last time framed."""
    var t = from_t
    while t + 1.0 / HZ <= until + 1e-9:
        t += 1.0 / HZ
        _ = s.frame_at(t)
    return t


def presence_now(s: Scene) -> Float32:
    var v = s.store.sample(ID, prop_PRESENCE())
    if v:
        return v.value().v
    return 1.0


def mid_flight(s: Scene, what: String) raises:
    var p = presence_now(s)
    assert_true(p > 0.1 and p < 0.9, what + ": presence is not mid-flight")


def same_draw(before: Presented, after: Presented, what: String) raises:
    assert_true(abs(before.draw - after.draw) < 1e-4, what + ": draw jumps")
    assert_true(abs(before.opacity - after.opacity) < 1e-4, what + ": opacity jumps")


def phase_is_exiting(p: Phase) -> Bool:
    return not (p == Phase.Entering() or p == Phase.Present())


def reverse(mut s: Scene, from_t: Float64, what: String) raises -> Float64:
    """Removed mid-entrance, it leaves from the drawing it had reached."""
    var t = run(s, from_t, from_t + 0.1)
    mid_flight(s, "entrance")
    var before = shown(s, t)
    s.remove(ID)
    var after = shown(s, t)
    same_draw(before, after, what + " removed mid-entrance")
    assert_true(phase_is_exiting(after.phase), "exiting after the removal")
    return t


def revive(mut s: Scene, transition: Transition, from_t: Float64, what: String) raises:
    """Brought back mid-exit, it carries on from the drawing it had reached and lands fully drawn."""
    var t = run(s, from_t, from_t + 0.1)
    mid_flight(s, "exit")
    var before = shown(s, t)
    s.insert(ID, spec(transition), Mount.Animated)
    var after = shown(s, t)
    same_draw(before, after, what + " revived mid-exit")
    assert_true(after.phase == Phase.Entering(), "entering after the revive")
    _ = run(s, t, t + 2.0)
    var rest = s.presented(ID).value()
    assert_true(rest.phase == Phase.Present(), "present at rest")
    assert_equal(rest.draw, 1.0)
    assert_equal(rest.opacity, 1.0)


def test_an_entrance_removed_mid_flight_keeps_its_drawing() raises:
    var cases = List[Transition]()
    cases.append(Transition.asymmetric(Transition.draw(), Transition.opacity()))
    cases.append(Transition.asymmetric(Transition.opacity(), Transition.draw()))
    # Already continuous before lane 8 was solved: the drawing enters and leaves the same way.
    cases.append(Transition.draw())
    cases.append(Transition.push(Edge.Bottom).combined(Transition.draw()))
    for k in range(len(cases)):
        var s = scene()
        s.insert(ID, spec(cases[k]), Mount.Animated)
        _ = reverse(s, 0.0, "case " + String(k))


def test_an_exit_from_an_entrance_that_never_played_revives_with_its_drawing() raises:
    var cases = List[Transition]()
    cases.append(Transition.draw())
    cases.append(Transition.asymmetric(Transition.draw(), Transition.opacity()))
    for k in range(len(cases)):
        var s = scene()
        # Removed while its entrance still waits, it leaves from its undrawn insertion look.
        s.insert_delayed(ID, spec(cases[k]), Mount.Animated, 0.5)
        _ = s.frame_at(0.0)
        s.remove(ID)
        revive(s, cases[k], 0.0, "case " + String(k))


def test_an_entrance_turned_round_twice_keeps_its_drawing() raises:
    var cases = List[Transition]()
    cases.append(Transition.asymmetric(Transition.draw(), Transition.opacity()))
    cases.append(Transition.asymmetric(Transition.opacity(), Transition.draw()))
    for k in range(len(cases)):
        var s = scene()
        s.insert(ID, spec(cases[k]), Mount.Animated)
        var t = reverse(s, 0.0, "case " + String(k))
        revive(s, cases[k], t, "case " + String(k))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
