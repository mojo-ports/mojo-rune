# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/tests/integration/scene.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Integration tests on Scene, ported from tests/integration/scene.rs (33 upstream tests).

Ported as value-only checks: the upstream assertions on rects, opacity, blur, scale, rotation,
phases, exits, travel paths and sampling error are kept. Upstream `Option` asserts are `.value()`
reads; Rust closures become top-level helper functions; `Rect::new` is `Rect(x, y, w, h)`.
Not ported by name: none. Every upstream test has a counterpart below.
Adaptation notes: `LayoutAnim::new(spring)` is `la(spring)`; the Rust `motion::X` tokens are the
`X()` functions of rune_motion.tokens; the trace test reads the in-memory buffer through
`MotionTrace.contents()` instead of a shared buffer handle.
"""
from std.testing import assert_true, assert_equal, TestSuite
from std.math import sqrt
from rune_motion.curve import Anim, Curve
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.scene_phase import *
from rune_motion.spring import Spring, SpringPair
from rune_motion.tokens import GLIDE, DRIFT, REFLOW, MORPH, SETTLE
from rune_motion.trace import MotionTrace, TraceHeader, flags, Intent
from rune_motion.transition import Transition, Edge
from rune_motion.value import Color, Corners, F32, Rect, Vec2


comptime HZ: Float64 = 120.0


def spec(x: Float32, y: Float32, w: Float32, h: Float32) -> NodeSpec:
    return NodeSpec(Rect(x, y, w, h))


def la(s: Spring) -> LayoutAnim:
    return LayoutAnim.new(Anim.from_spring(s))


def find(frames: List[Presented], id: NodeId) -> Optional[Presented]:
    for p in frames:
        if p.node == id:
            return Optional[Presented](p)
    return None


def has_id(ids: List[NodeId], id: NodeId) -> Bool:
    for x in ids:
        if x == id:
            return True
    return False


def zero4() -> SIMD[DType.float32, 4]:
    return SIMD[DType.float32, 4](0.0)


struct Run(Movable):
    """Every presented value of one node over a stepped run, and when its exit settled."""
    var seen_t: List[Float64]
    var seen: List[Presented]
    var exited_at: Optional[Float64]

    def __init__(out self):
        self.seen_t = List[Float64]()
        self.seen = List[Presented]()
        self.exited_at = None


def run(mut s: Scene, from_t: Float64, until: Float64, id: NodeId) -> Run:
    """Steps the scene at `HZ` until `until`, collecting every presented value of `id`."""
    var r = Run()
    var t = from_t
    while t <= until + 1e-9:
        var out = s.frame_at(t)
        var f = find(out.changed, id)
        if f:
            r.seen_t.append(t)
            r.seen.append(f.value())
        if has_id(out.exited, id) and not r.exited_at:
            r.exited_at = Optional[Float64](t)
        t += 1.0 / HZ
    return r^


def same_look(a: Presented, b: Presented) raises:
    assert_true(abs(a.opacity - b.opacity) < 2e-3, "opacity")
    assert_true(abs(a.blur - b.blur) < 2e-3, "blur")
    assert_true(abs(a.transform.scale.x - b.transform.scale.x) < 2e-3, "scale")
    assert_true(abs(a.rect.x - b.rect.x) < 2e-3 and abs(a.rect.y - b.rect.y) < 2e-3, "rect")


def max_path_deviation(pts: List[Vec2], start: Vec2, end: Vec2) -> Float32:
    var dx = end.x - start.x
    var dy = end.y - start.y
    var length = sqrt(dx * dx + dy * dy)
    var worst = Float32(0.0)
    for p in pts:
        var d = abs((p.x - start.x) * dy - (p.y - start.y) * dx) / length
        if d > worst:
            worst = d
    return worst


def angle_diff(a: Float32, b: Float32) -> Float32:
    var d = (b - a) % Float32(6.283185307179586)
    if d > Float32(3.141592653589793):
        d -= Float32(6.283185307179586)
    return abs(d)


def drawn_y(imm s: Scene, id: NodeId, scroll_y: Float32) -> Float32:
    var y = s.presented(id).value().rect.y
    var t = Float32(1.0)
    var tr = s.get(id, prop_TRAVEL())
    if tr:
        t = tr.value().y
    return y + scroll_y * t


def test_pixel_scale_resnaps_settled_nodes_without_retargeting() raises:
    var s = Scene()
    s.set_pixel_scale(1.0)
    s.insert(NodeId(1), spec(0.123, 0.137, 30.123, 20.137), Mount.Initial)
    _ = s.frame_at(0.0)
    var scales: List[Float32] = [2.0, 1.5, 1.0]
    for scale in scales:
        s.set_pixel_scale(scale)
        var out = s.frame_at(0.0)
        assert_equal(len(out.changed), 1)  # scale changes invalidate settled poses
        var fresh = Scene()
        fresh.set_pixel_scale(scale)
        fresh.insert(NodeId(1), spec(0.123, 0.137, 30.123, 20.137), Mount.Initial)
        _ = fresh.frame_at(0.0)
        assert_true(s.presented(NodeId(1)).value().rect == fresh.presented(NodeId(1)).value().rect)
        s.set_pixel_scale(scale)
        assert_equal(len(s.frame_at(0.0).changed), 0)  # an unchanged scale does no work


def test_instant_frame_lands_an_unchanged_target_mid_flight() raises:
    var s = Scene()
    var id = NodeId(1)
    s.insert(id, spec(0.0, 0.0, 100.0, 40.0), Mount.Initial)
    _ = s.frame_at(0.0)
    var target = Rect(30.0, 60.0, 200.0, 120.0)
    s.set_frame(id, target, la(Spring(0.32, 0.0)))
    assert_true(s.frame_at(0.05).animating)
    s.set_frame(id, target, LayoutAnim.INSTANT())
    assert_true(not s.frame_at(0.05).animating)
    assert_true(s.presented(id).value().rect == target)


def test_first_mount_does_not_animate() raises:
    var s = Scene()
    s.insert(NodeId(1), spec(0.0, 0.0, 100.0, 40.0).with_transition(Transition.blur_replace()), Mount.Initial)
    var out = s.frame_at(0.0)
    var p = find(out.changed, NodeId(1)).value()
    assert_true(p.opacity == 1.0 and p.blur == 0.0 and p.transform.scale.x == 1.0)
    assert_true(not out.animating)
    assert_true(p.phase == Phase.Present())


def test_blur_replace_enters_and_exits_and_never_unmounts_visible() raises:
    var s = Scene()
    var id = NodeId(2)
    s.insert(id, spec(0.0, 0.0, 200.0, 60.0).with_transition(Transition.blur_replace()), Mount.Animated)
    var enter = run(s, 0.0, 1.0, id)
    var first = enter.seen[0]
    assert_true(first.opacity < 1e-3 and abs(first.blur - 1.5) < 1e-3 and abs(first.transform.scale.x - 0.96) < 1e-4)
    var last = enter.seen[len(enter.seen) - 1]
    assert_true(last.opacity == 1.0 and last.blur == 0.0 and last.transform.scale.x == 1.0, "rests exactly, no filter")
    assert_true(s.phase(id).value() == Phase.Present())
    var enter_time = enter.seen_t[len(enter.seen_t) - 1]

    s.set_time(2.0)
    s.remove(id)
    var exit = run(s, 2.0, 3.0, id)
    var exited_at = exit.exited_at.value()
    # Drawn every frame until it's gone; the final presented frame is fully transparent.
    var final_frame = exit.seen[len(exit.seen) - 1]
    for k in range(len(exit.seen_t)):
        if exit.seen_t[k] <= exited_at:
            final_frame = exit.seen[k]
    assert_true(final_frame.opacity < 1.0 / 255.0, "unmounted at a visible opacity")
    for p in exit.seen:
        assert_true(p.blur <= 1.5 + 1e-3 and p.transform.scale.x >= 0.9)
        assert_true(not p.in_flow, "popLayout: exiting nodes leave flow")
    assert_true(not s.contains(id))
    # Exits run shorter than entrances.
    assert_true(exited_at - 2.0 < enter_time, "exit vs enter")


def check_exit_unmounts_when_unseen(transition: Transition) raises:
    var s = Scene()
    var id = NodeId(4)
    s.insert(id, spec(0.0, 0.0, 120.0, 40.0).with_transition(transition), Mount.Initial)
    _ = s.frame_at(0.0)
    s.remove(id)
    var exit = run(s, 0.0, 1.0, id)
    var exited_at = exit.exited_at.value()
    var unseen = -1.0
    for k in range(len(exit.seen)):
        if exit.seen[k].opacity < 1.0 / 255.0:
            unseen = exit.seen_t[k]
            break
    assert_true(unseen >= 0.0, "fades out")
    assert_true(exited_at == unseen, "unmounts the frame it can no longer be seen")


def test_an_exit_unmounts_once_it_fades_out_of_sight() raises:
    check_exit_unmounts_when_unseen(Transition.opacity())
    check_exit_unmounts_when_unseen(Transition.push(Edge.Bottom))
    check_exit_unmounts_when_unseen(Transition.scale(0.9))


def check_key_returns_mid_exit(transition: Transition) raises:
    var s = Scene()
    var id = NodeId(3)
    var sp = spec(0.0, 0.0, 120.0, 40.0).with_transition(transition)
    s.insert(id, sp, Mount.Initial)
    _ = s.frame_at(0.0)
    s.remove(id)
    var gone = run(s, 0.0, 0.1, id)
    assert_true(not gone.exited_at)
    var t = 0.1 + 1.0 / HZ
    var before = find(s.frame_at(t).changed, id).value()
    s.insert(id, sp, Mount.Animated)  # same key comes back
    var after = find(s.frame_at(t).changed, id).value()
    same_look(before, after)
    assert_true(after.phase == Phase.Entering())
    # ... and lands exactly at rest.
    var seen = run(s, t, t + 1.5, id)
    assert_true(not seen.exited_at)
    var rest = seen.seen[len(seen.seen) - 1]
    assert_true(rest.opacity == 1.0 and rest.blur == 0.0 and rest.transform.scale.x == 1.0)
    assert_true(rest.rect == Rect(0.0, 0.0, 120.0, 40.0))
    # The same, the other way round: removed mid-entrance.
    var s2 = Scene()
    s2.insert(NodeId(9), spec(0.0, 0.0, 10.0, 10.0), Mount.Initial)
    _ = s2.frame_at(0.0)
    s2.insert(id, sp, Mount.Animated)
    _ = run(s2, 0.0, 0.08, id)
    var t2 = 0.08 + 1.0 / HZ
    var before2 = find(s2.frame_at(t2).changed, id).value()
    s2.remove(id)
    var after2 = find(s2.frame_at(t2).changed, id).value()
    same_look(before2, after2)
    var rest2 = run(s2, t2, t2 + 1.0, id)
    assert_true(rest2.exited_at)
    assert_true(rest2.seen[len(rest2.seen) - 1].opacity < 1.0 / 255.0)


def test_a_key_that_returns_mid_exit_revives_without_a_jump() raises:
    check_key_returns_mid_exit(Transition.blur_replace())
    check_key_returns_mid_exit(Transition.push(Edge.Bottom))
    check_key_returns_mid_exit(Transition.scale(0.9))


def check_initial_mount_revive_lands_at_rest(transition: Transition) raises:
    var s = Scene()
    var id = NodeId(5)
    var sp = spec(0.0, 0.0, 120.0, 40.0).with_transition(transition)
    s.insert(id, sp, Mount.Initial)
    _ = s.frame_at(0.0)
    s.remove(id)
    # Deep in the exit tail.
    var seen = run(s, 0.0, 0.2, id)
    assert_true(not seen.exited_at and seen.seen[len(seen.seen) - 1].opacity < 0.2)
    var t = 0.2 + 1.0 / HZ
    var moved = Rect(10.0, 30.0, 140.0, 40.0)
    s.insert(id, spec(10.0, 30.0, 140.0, 40.0).with_transition(transition), Mount.Initial)
    var out = s.frame_at(t)
    assert_true(not out.animating, "nothing left to animate")
    var p = find(out.changed, id).value()
    assert_true(p.opacity == 1.0 and p.blur == 0.0 and p.transform.scale.x == 1.0)
    assert_true(p.phase == Phase.Present())
    assert_true(p.rect == moved, "at its final layout")
    # The stale exit never retires it.
    var later = run(s, t, t + 1.0, id)
    assert_true(not later.exited_at and s.contains(id))
    for q in later.seen:
        assert_true(q.opacity == 1.0 and q.rect == moved)


def test_a_key_that_returns_mid_exit_on_an_initial_mount_lands_at_rest() raises:
    check_initial_mount_revive_lands_at_rest(Transition.opacity())
    check_initial_mount_revive_lands_at_rest(Transition.blur_replace())
    check_initial_mount_revive_lands_at_rest(Transition.push(Edge.Bottom))


def check_initial_mount_revive_travel(screen: Bool) raises:
    var s = Scene()
    var id = NodeId(6)
    var target = Rect(60.0, 80.0, 120.0, 40.0)
    s.insert(id, spec(0.0, 0.0, 120.0, 40.0).with_transition(Transition.opacity()), Mount.Initial)
    _ = s.frame_at(0.0)
    var slow = la(Spring(1.0, 0.0))
    if screen:
        s.set_frame(id, target, la(Spring(1.0, 0.0)).screen())
    else:
        s.set_frame(id, target, slow)
    _ = s.frame_at(0.05)
    s.remove(id)
    var travel = run(s, 0.05, 0.15, id)
    assert_true(not travel.exited_at and travel.seen[len(travel.seen) - 1].rect != target, "still travelling")
    var t = 0.15 + 1.0 / HZ
    s.insert(id, NodeSpec(target).with_transition(Transition.opacity()), Mount.Initial)
    var out = s.frame_at(t)
    assert_true(not out.animating, "nothing left to animate")
    var p = find(out.changed, id).value()
    assert_true(p.opacity == 1.0 and p.rect == target and p.phase == Phase.Present())
    var later = run(s, t, t + 1.0, id)
    for q in later.seen:
        assert_true(q.opacity == 1.0 and q.rect == target)


def test_an_initial_mount_revive_lands_motion_toward_the_same_frame_and_screen_travel() raises:
    check_initial_mount_revive_travel(False)
    check_initial_mount_revive_travel(True)


def test_stationary_edges_never_move_and_width_leads() raises:
    var s = Scene()
    var id = NodeId(4)
    s.insert(id, spec(0.0, 0.0, 100.0, 50.0), Mount.Initial)
    _ = s.frame_at(0.0)
    s.set_frame(id, Rect(0.0, 20.0, 300.0, 30.0), la(REFLOW()).width_leads())
    var r = run(s, 0.0, 1.5, id)
    assert_true(len(r.seen) > 30)
    var x_ahead = 0
    for p in r.seen:
        assert_true(p.rect.x == 0.0, "left edge is stationary")
        assert_true(p.rect.y + p.rect.h == 50.0, "bottom edge is stationary")
        var xp = (p.rect.right() - 100.0) / 200.0
        var yp = p.rect.y / 20.0
        if xp > yp + 1e-3:
            x_ahead += 1
    assert_true(x_ahead > 10, "width leads")
    assert_true(r.seen[len(r.seen) - 1].rect == Rect(0.0, 20.0, 300.0, 30.0))


def test_screen_travel_takes_one_straight_path() raises:
    var s = Scene()
    var p = NodeId(10)
    var c = NodeId(11)
    s.insert(p, spec(0.0, 0.0, 400.0, 400.0), Mount.Initial)
    s.insert(c, spec(10.0, 10.0, 50.0, 50.0).with_parent(p), Mount.Initial)
    _ = s.frame_at(0.0)
    # One commit: the parent glides, the child moves inside it on a different spring.
    s.set_frame(p, Rect(200.0, 100.0, 400.0, 400.0), la(GLIDE()))
    s.set_frame(c, Rect(100.0, 200.0, 50.0, 50.0), LayoutAnim.new(Anim.from_spring(DRIFT())).screen())
    var seen = run(s, 0.0, 3.0, c)
    var pts = List[Vec2]()
    for q in seen.seen:
        pts.append(Vec2(q.rect.x, q.rect.y))
    var last = pts[len(pts) - 1]
    assert_true(last.x == 300.0 and last.y == 300.0)
    var dev = max_path_deviation(pts, Vec2(10.0, 10.0), Vec2(300.0, 300.0))
    assert_true(dev < 0.05, "screen travel deviates from a straight line")
    # Monotone: never reverses.
    for k in range(len(pts) - 1):
        assert_true(pts[k + 1].x >= pts[k].x - 1e-3 and pts[k + 1].y >= pts[k].y - 1e-3)
    # Once there, the child rides its parent again.
    s.set_frame(NodeId(10), Rect(0.0, 0.0, 400.0, 400.0), LayoutAnim.INSTANT())
    var out = s.frame_at(3.1)
    assert_true(find(out.changed, NodeId(11)).value().rect.origin() == Vec2(100.0, 200.0))

    # Parent-space travel with mixed springs dog-legs: the same path must bend.
    var s2 = Scene()
    s2.insert(p, spec(0.0, 0.0, 400.0, 400.0), Mount.Initial)
    s2.insert(c, spec(10.0, 10.0, 50.0, 50.0).with_parent(p), Mount.Initial)
    _ = s2.frame_at(0.0)
    s2.set_frame(p, Rect(200.0, 100.0, 400.0, 400.0), la(GLIDE()))
    s2.set_frame(c, Rect(100.0, 200.0, 50.0, 50.0), la(DRIFT()))
    var seen2 = run(s2, 0.0, 3.0, c)
    var pts2 = List[Vec2]()
    for q in seen2.seen:
        pts2.append(Vec2(q.rect.x, q.rect.y))
    var dev2 = max_path_deviation(pts2, Vec2(10.0, 10.0), Vec2(300.0, 300.0))
    assert_true(dev2 > 2.0, "parent-space travel with mixed springs dog-legs: the test bites")


def test_matched_geometry_morphs_one_surface() raises:
    var s = Scene()
    var chip = NodeId(20)
    var panel = NodeId(21)
    var red = Color.hex(0xFF3B30)
    var white = Color.WHITE()
    s.insert(chip, spec(10.0, 10.0, 80.0, 30.0).with_radius(Corners.all(15.0)).with_fill(red), Mount.Initial)
    var before = find(s.frame_at(0.0).changed, chip).value()
    s.set_time(1.0 / HZ)
    s.insert(panel, spec(0.0, 100.0, 300.0, 200.0).with_radius(Corners.all(12.0)).with_fill(white), Mount.Initial)
    s.match_geometry(chip, panel, la(MORPH()).width_leads())
    var out = s.frame_at(1.0 / HZ)
    assert_true(has_id(out.exited, chip))
    var first = find(out.changed, panel).value()
    assert_true(first.rect == before.rect, "starts exactly where the chip was seen")
    assert_true(first.radius == Corners.all(15.0))
    assert_true(abs(first.fill.r - red.r) < 2e-3 and first.opacity == 1.0)
    var seen = run(s, 2.0 / HZ, 2.0, panel)
    var last = seen.seen[len(seen.seen) - 1]
    assert_true(last.rect == Rect(0.0, 100.0, 300.0, 200.0))
    assert_true(last.radius == Corners.all(12.0))


def test_reduced_motion_swaps_travel_for_a_short_fade() raises:
    var s = Scene()
    s.set_reduced_motion(True)
    var id = NodeId(30)
    s.insert(NodeId(31), spec(0.0, 0.0, 10.0, 10.0), Mount.Initial)
    _ = s.frame_at(0.0)
    s.insert(
        id,
        spec(0.0, 0.0, 100.0, 40.0).with_transition(
            Transition.blur_replace().combined(Transition.push(Edge.Top))
        ),
        Mount.Animated,
    )
    var first = find(s.frame_at(0.0).changed, id).value()
    assert_true(first.blur == 0.0 and first.transform.scale.x == 1.0 and first.rect.y == 0.0, "no blur, scale or travel")
    assert_true(first.opacity < 1e-3)
    var mid = find(s.frame_at(0.09).changed, id).value()
    assert_true(mid.opacity > 0.3 and mid.opacity < 0.7, "mid fade")
    assert_true(find(s.frame_at(0.18).changed, id).value().opacity == 1.0)
    s.set_frame(id, Rect(50.0, 50.0, 100.0, 40.0), la(GLIDE()))
    assert_true(find(s.frame_at(0.2).changed, id).value().rect.origin() == Vec2(50.0, 50.0), "layout jumps")


def test_children_ride_their_parent_in_and_out() raises:
    var s = Scene()
    var p = NodeId(40)
    var c = NodeId(41)
    s.insert(NodeId(1), spec(0.0, 0.0, 1.0, 1.0), Mount.Initial)
    _ = s.frame_at(0.0)
    s.insert(p, spec(0.0, 0.0, 100.0, 100.0).with_transition(Transition.move_edge(Edge.Leading)), Mount.Animated)
    s.insert(c, spec(10.0, 10.0, 20.0, 20.0).with_parent(p), Mount.Animated)
    var out = s.frame_at(0.0)
    var pp = find(out.changed, p).value()
    var cp = find(out.changed, c).value()
    assert_true(cp.phase == Phase.Present(), "rides the entering parent instead of animating itself")
    assert_true(cp.rect.x == pp.rect.x + 10.0, "moves with the parent's presence offset")
    s.set_time(1.0)
    s.remove(p)
    var gone = run(s, 1.0, 2.0, p)
    assert_true(gone.exited_at)
    assert_true(not s.contains(c))


def test_a_child_mounted_after_its_parent_visibly_arrives_enters_on_its_own() raises:
    var s = Scene()
    var p = NodeId(42)
    var c = NodeId(43)
    s.insert(NodeId(1), spec(0.0, 0.0, 1.0, 1.0), Mount.Initial)
    _ = s.frame_at(0.0)
    s.insert(p, spec(0.0, 0.0, 100.0, 100.0), Mount.Animated)
    var t = 0.0
    while True:
        t += 1.0 / HZ
        var out = s.frame_at(t)
        var pp = find(out.changed, p)
        if pp and pp.value().opacity >= 1.0 - 1.0 / 255.0:
            break
        assert_true(t < 2.0, "the parent arrives")
    assert_true(s.phase(p).value() == Phase.Entering(), "its presence is still settling")
    s.set_time(t + 1.0 / HZ)
    s.insert(c, spec(10.0, 10.0, 20.0, 20.0).with_parent(p), Mount.Animated)
    var cp = find(s.frame().changed, c).value()
    assert_true(cp.phase == Phase.Entering(), "fades in instead of popping in on a finished entrance")
    assert_true(cp.opacity < 0.5)


def test_an_entrance_that_changes_nothing_lands_at_once() raises:
    var s = Scene()
    s.insert(NodeId(1), spec(0.0, 0.0, 1.0, 1.0), Mount.Initial)
    _ = s.frame_at(0.0)
    var id = NodeId(46)
    var sp = SpringPair(Spring(0.3, 0.0), Spring(0.3, 0.0))
    s.insert(id, spec(0.0, 0.0, 100.0, 40.0).with_transition(Transition.identity().with_springs(sp)), Mount.Animated)
    s.set_time(1.0 / HZ)
    var out = s.frame()
    assert_true(not out.animating, "no presence spring runs for an identity insertion")
    assert_true(s.phase(id).value() == Phase.Present())


def test_a_child_mounted_late_in_its_parents_entrance_enters_on_its_own() raises:
    var s = Scene()
    var p = NodeId(44)
    var c = NodeId(45)
    s.insert(NodeId(1), spec(0.0, 0.0, 1.0, 1.0), Mount.Initial)
    _ = s.frame_at(0.0)
    s.insert(p, spec(0.0, 0.0, 100.0, 100.0), Mount.Animated)
    var t = 0.0
    while True:
        t += 1.0 / HZ
        var out = s.frame_at(t)
        var pp = find(out.changed, p)
        if pp and pp.value().opacity >= 0.9:
            break
        assert_true(t < 2.0, "the parent arrives")
    s.set_time(t + 1.0 / HZ)
    s.insert(c, spec(10.0, 10.0, 20.0, 20.0).with_parent(p), Mount.Animated)
    var cp = find(s.frame().changed, c).value()
    assert_true(cp.phase == Phase.Entering(), "fades in instead of appearing at the parent's 90%")
    assert_true(cp.opacity < 0.5)


def test_flags_mark_intent_for_motion_lint() raises:
    var s = Scene()
    var id = NodeId(50)
    s.insert(id, spec(0.0, 0.0, 100.0, 40.0), Mount.Initial)
    _ = s.frame_at(0.0)
    s.set_frame(id, Rect(0.0, 80.0, 100.0, 40.0), LayoutAnim.new(Anim.from_spring(SETTLE())))
    var p = find(s.frame_at(0.05).changed, id).value()
    assert_true(p.flags & flags.ANIMATED != 0)
    assert_true((p.flags >> 8) & Intent.POSITION != 0)


def test_trace_writes_motion_lint_jsonl() raises:
    var s = Scene()
    var header = TraceHeader("test", 400.0, 300.0, 120.0, 2.0)
    s.set_trace(Optional[MotionTrace](MotionTrace.in_memory(header)))
    s.insert(NodeId(1), spec(0.0, 0.0, 10.0, 10.0), Mount.Initial)
    _ = s.frame_at(0.0)
    s.insert(NodeId(2), spec(0.0, 20.0, 100.0, 40.0).with_transition(Transition.blur_replace()), Mount.Animated)
    _ = run(s, 0.0, 0.6, NodeId(2))
    s.remove(NodeId(2))
    _ = run(s, 0.6, 1.4, NodeId(2))
    var tr = s.take_trace()
    var text = tr.value().contents()
    assert_true(text.startswith('{"type":"header","launch":"test"'))
    assert_true('"e":[[2,' in text, "elements")
    assert_true('"ai":[[2,' in text, "intents")
    assert_true('"g":[2]' in text, "gone after exit")


def scale_start(t: Transition) raises -> Float32:
    var s = Scene()
    s.insert(NodeId(9), spec(0.0, 0.0, 16.0, 16.0).with_transition(t), Mount.Animated)
    return find(s.frame_at(0.0).changed, NodeId(9)).value().transform.scale.x


def test_scale_stays_above_point_nine_unless_a_small_glyph_opts_in() raises:
    assert_true(abs(scale_start(Transition.scale(0.6)) - 0.9) < 1e-4, "the default rule")
    assert_true(abs(scale_start(Transition.scale(0.6).allow_small_scale()) - 0.6) < 1e-4)
    assert_true(abs(scale_start(Transition.scale(0.0).allow_small_scale()) - 0.5) < 1e-4, "never from 0")
    assert_true(
        abs(scale_start(Transition.scale(0.6).allow_small_scale().combined(Transition.opacity())) - 0.6) < 1e-4
    )

    # The removal leaves at the small scale too, still fading out.
    var s = Scene()
    var id = NodeId(10)
    s.insert(id, spec(0.0, 0.0, 16.0, 16.0).with_transition(Transition.scale(0.6).allow_small_scale()), Mount.Initial)
    _ = s.frame_at(0.0)
    s.remove(id)
    var exit = run(s, 0.0, 1.0, id)
    var exited_at = exit.exited_at.value()
    var last = exit.seen[len(exit.seen) - 1]
    for k in range(len(exit.seen_t)):
        if exit.seen_t[k] <= exited_at:
            last = exit.seen[k]
    assert_true(last.transform.scale.x < 0.65 and last.opacity < 1.0 / 255.0, "small exit")


def test_a_frozen_ancestor_holds_screen_travel_without_frames() raises:
    var s = Scene()
    var p = NodeId(10)
    var c = NodeId(11)
    s.insert(p, spec(0.0, 0.0, 400.0, 400.0), Mount.Initial)
    s.insert(c, spec(10.0, 10.0, 50.0, 50.0).with_parent(p), Mount.Initial)
    _ = s.frame_at(0.0)
    s.set_frame(p, Rect(200.0, 100.0, 400.0, 400.0), la(GLIDE()))
    s.set_frame(c, Rect(100.0, 200.0, 50.0, 50.0), LayoutAnim.new(Anim.from_spring(DRIFT())).screen())
    _ = s.frame_at(0.05)
    s.set_time_scale(p, 0.0)
    var t = 0.05
    while t < 3.0:
        t += 1.0 / HZ
        _ = s.frame_at(t)
    assert_true(not s.frame_at(t).animating, "the child arrived and its frozen parent asks for no frames")
    s.set_time_scale(p, 1.0)
    var seen = run(s, t, t + 3.0, c)
    assert_true(not s.frame_at(t + 3.1).animating)
    assert_true(seen.seen[len(seen.seen) - 1].rect.origin() == Vec2(300.0, 300.0))


def test_a_trailing_child_rests_where_its_parent_does() raises:
    var p = NodeId(1)
    var c = NodeId(2)
    var s = Scene()
    s.insert(p, spec(0.0, 0.0, 40.0, 20.0), Mount.Initial)
    s.insert(c, spec(30.0, 4.0, 6.0, 6.0).with_parent(p), Mount.Initial)
    s.set_ride_trailing(c, True)
    _ = s.frame_at(0.0)
    s.set_frame(p, Rect(0.0, 0.0, 70.0, 20.0), la(Spring(0.3, 0.0)))
    _ = s.frame_at(0.05)
    var shown = s.presented(c).value()
    assert_true(shown.rect.x > 30.0 and shown.rect.x < 60.0, "trailing child is mid-travel")
    assert_true(s.rest(c).value() == Rect(60.0, 4.0, 6.0, 6.0), "the child comes to rest against the parent's new edge")


def test_a_bottom_riding_child_stays_pinned_while_parent_grows_upward() raises:
    var root = NodeId(1)
    var panel = NodeId(2)
    var field = NodeId(3)
    var exiting = NodeId(4)
    var s = Scene()
    s.insert(root, spec(0.0, 0.0, 400.0, 90.0), Mount.Initial)
    s.insert(panel, spec(0.0, 0.0, 400.0, 90.0).with_parent(root), Mount.Initial)
    s.insert(field, spec(0.0, 40.0, 400.0, 50.0).with_parent(panel), Mount.Initial)
    s.insert(exiting, spec(0.0, 0.0, 400.0, 40.0).with_parent(panel), Mount.Initial)
    s.set_ride_vertical(panel, 1.0)
    s.set_ride_vertical(field, 1.0)
    s.set_ride_vertical(exiting, 1.0)
    _ = s.frame_at(0.0)

    # Grow root & panel upward by +160 while keeping bottom pinned at y=250 in scene space.
    s.translate_root_y(root, 160.0)
    s.set_frame(root, Rect(0.0, 0.0, 400.0, 250.0), la(Spring(0.3, 0.0)))
    s.set_frame(panel, Rect(0.0, 0.0, 400.0, 250.0), la(Spring(0.3, 0.0)))
    s.set_frame(field, Rect(0.0, 200.0, 400.0, 50.0), la(Spring(0.3, 0.0)))
    s.remove(exiting)

    assert_true(not s.store.is_animating(field, prop_FRAME()), "field kept its distance to the bottom")
    for step in range(30):
        var t = Float64(step) / HZ
        _ = s.frame_at(t)
        var root_r = s.presented(root).value().rect
        var field_r = s.presented(field).value().rect
        assert_true(abs(root_r.y + root_r.h - 250.0) < 1e-2, "root bottom drifted")
        assert_true(field_r == Rect(0.0, 200.0, 400.0, 50.0), "field slid")
        assert_true(not s.rest(field), "stationary bottom-riding child reports no rest delta")
        var ex = s.presented(exiting)
        if ex:
            assert_true(ex.value().rect == Rect(0.0, 160.0, 400.0, 40.0), "exiting row kept distance to field")


def test_a_static_node_keeps_no_tracks_and_an_unchanged_commit_leaves_it_clean() raises:
    var id = NodeId(1)
    var frame = Rect(0.0, 0.0, 100.0, 40.0)
    var s = Scene()
    s.insert(id, NodeSpec(frame).with_opacity(0.5).with_radius(Corners.all(4.0)), Mount.Initial)
    _ = s.frame_at(0.0)
    assert_equal(s.store.track_len(), 0)  # a node that never moves keeps no tracks, presence included
    for k in range(1, 3):
        s.set_frame(id, frame, la(Spring(0.3, 0.0)))
        s.animate(id, prop_OPACITY(), F32(0.5), Anim.from_spring(Spring(0.3, 0.0)))
        s.set(id, prop_RADIUS(), Corners.all(4.0))
        assert_equal(len(s.frame_at(Float64(k) / HZ).changed), 0)  # nothing changed, so nothing presents again
    assert_equal(s.store.track_len(), 0)


def test_a_settled_track_set_to_its_value_stays_clean() raises:
    var id = NodeId(1)
    var s = Scene()
    s.insert(id, spec(0.0, 0.0, 100.0, 40.0), Mount.Initial)
    _ = s.frame_at(0.0)
    s.animate(id, prop_OPACITY(), F32(0.2), Anim.from_spring(Spring(0.2, 0.0)))
    var half = s.frame_at(0.05)
    var o = find(half.changed, id).value().opacity
    assert_true(o < 1.0 and o > 0.2, "the first animation starts from the base value")
    var t = 0.05
    while s.frame_at(t).animating:
        t += 1.0 / HZ
    s.set(id, prop_OPACITY(), F32(0.2))
    s.animate(id, prop_OPACITY(), F32(0.2), Anim.from_spring(Spring(0.2, 0.0)))
    assert_equal(len(s.frame_at(t + 1.0 / HZ).changed), 0)


def test_a_node_without_a_presence_track_still_fades_out() raises:
    var id = NodeId(1)
    var s = Scene()
    s.insert(id, spec(0.0, 0.0, 100.0, 40.0), Mount.Initial)
    _ = s.frame_at(0.0)
    s.remove(id)
    var o = find(s.frame_at(0.05).changed, id).value().opacity
    assert_true(o > 0.0 and o < 1.0, "the exit plays")
    var t = 0.05
    var gone = False
    while t < 3.0 and not gone:
        t += 1.0 / HZ
        gone = has_id(s.frame_at(t).exited, id)
    assert_true(gone)


def test_exiting_tracks_nodes_leaving_across_exit_revive_unmount_and_slot_reuse() raises:
    var s = Scene()
    var p = NodeId(1)
    var c = NodeId(2)
    var other = NodeId(3)
    var reused = NodeId(4)
    s.insert(p, spec(0.0, 0.0, 100.0, 40.0), Mount.Initial)
    s.insert(c, spec(0.0, 0.0, 40.0, 20.0).with_parent(p), Mount.Initial)
    s.insert(other, spec(0.0, 50.0, 100.0, 40.0), Mount.Animated)
    _ = s.frame_at(0.0)
    assert_equal(len(s.exiting()), 0)  # present and entering nodes are not exiting

    # Removing adds the node once; duplicate remove does not duplicate it.
    s.remove(c)
    s.remove(c)
    assert_equal(len(s.exiting()), 1)
    assert_true(s.exiting()[0] == c)

    # Reviving mid-exit removes it immediately.
    _ = s.frame_at(0.05)
    s.insert(c, spec(0.0, 0.0, 40.0, 20.0).with_parent(p), Mount.Animated)
    assert_equal(len(s.exiting()), 0)  # revived node leaves exiting

    # Landing an exiting node via Mount.Initial removes it immediately.
    s.remove(c)
    assert_equal(len(s.exiting()), 1)
    s.insert(c, spec(0.0, 0.0, 40.0, 20.0).with_parent(p), Mount.Initial)
    assert_equal(len(s.exiting()), 0)  # landed node leaves exiting

    # Unmounting a parent drops both the parent and any exiting child from exiting.
    s.remove(c)
    s.remove(p)
    assert_equal(len(s.exiting()), 2)
    assert_true(has_id(s.exiting(), p) and has_id(s.exiting(), c))
    s.unmount(p)
    assert_equal(len(s.exiting()), 0)  # unmount clears parent and subtree from exiting

    # Reusing a freed slot does not resurrect stale exiting state.
    s.insert(reused, spec(0.0, 0.0, 60.0, 20.0), Mount.Initial)
    _ = s.frame_at(0.1)
    assert_equal(len(s.exiting()), 0)  # node mounted into freed slot is not exiting

    # An exit that plays out to completion clears itself when retired.
    s.remove(reused)
    assert_equal(len(s.exiting()), 1)
    var t = 0.1
    while t < 3.0 and s.contains(reused):
        t += 1.0 / HZ
        _ = s.frame_at(t)
    assert_true(not s.contains(reused))
    assert_equal(len(s.exiting()), 0)  # retired exit leaves exiting


def test_transition_motion_drives_enter_exit_revive_and_respects_reduced_motion() raises:
    var s = Scene()
    var id = NodeId(101)
    var tr = Transition.opacity()

    # Timed linear enter (0.4 s) and exit (0.2 s).
    s.set_transition_motion(id, Anim.from_curve(Curve.linear(0.4)), Anim.from_curve(Curve.linear(0.2)))
    s.insert(id, spec(0.0, 0.0, 80.0, 40.0).with_transition(tr), Mount.Animated)
    _ = s.frame_at(0.0)
    assert_true(s.presented(id).value().opacity < 0.01)

    _ = s.frame_at(0.2)
    var mid_enter = s.presented(id).value().opacity
    assert_true(abs(mid_enter - 0.5) < 0.05, "expected ~0.5 at 0.2s of 0.4s linear enter")

    _ = s.frame_at(0.41)
    assert_true(abs(s.presented(id).value().opacity - 1.0) < 1e-4, "settled at 1.0")
    assert_true(s.phase(id).value() == Phase.Present())

    # Exit runs on the 0.2 s linear curve.
    s.remove(id)
    _ = s.frame_at(0.51)
    var mid_exit = s.presented(id).value().opacity
    assert_true(abs(mid_exit - 0.5) < 0.08, "expected ~0.5 at 0.1s of 0.2s linear exit")

    # Reviving mid-exit uses the custom enter curve (0.4 s linear; settles at 0.51 + 0.4 = 0.91).
    s.insert(id, spec(0.0, 0.0, 80.0, 40.0).with_transition(tr), Mount.Animated)
    _ = s.frame_at(0.81)
    var mid_revive = s.presented(id).value().opacity
    assert_true(abs(mid_revive - 0.75) < 0.08, "revive interpolates on custom 0.4s enter curve")
    _ = s.frame_at(0.95)
    assert_true(s.phase(id).value() == Phase.Present())

    # Clearing reverts to Transition::springs on the next exit, and removing cleans up.
    s.clear_transition_motion(id)
    s.set_transition(id, Transition.opacity().with_springs(SpringPair(Spring(0.3, 0.0), Spring.NONE())))
    s.remove(id)
    _ = s.frame_at(1.01)
    assert_true(not s.contains(id), "cleared override falls back to Transition::springs (Spring::NONE exits at once)")

    # Anim::INSTANT stays instant even under Reduce Motion (not stretched into a fade).
    var instant_id = NodeId(102)
    s.set_reduced_motion(True)
    s.set_transition_motion(instant_id, Anim.INSTANT(), Anim.INSTANT())
    s.insert(instant_id, spec(0.0, 0.0, 80.0, 40.0).with_transition(tr), Mount.Animated)
    _ = s.frame_at(1.05)
    assert_true(abs(s.presented(instant_id).value().opacity - 1.0) < 1e-4)
    assert_true(s.phase(instant_id).value() == Phase.Present())
    s.remove(instant_id)
    _ = s.frame_at(1.06)
    assert_true(not s.contains(instant_id), "Anim::INSTANT exit unmounts at once under Reduce Motion")

    # A long timed curve reduces to REDUCED_FADE (~0.18 s) under Reduce Motion.
    var reduced_id = NodeId(103)
    s.set_transition_motion(reduced_id, Anim.from_curve(Curve.linear(2.0)), Anim.from_curve(Curve.linear(2.0)))
    s.insert(reduced_id, spec(0.0, 0.0, 80.0, 40.0).with_transition(tr), Mount.Animated)
    _ = s.frame_at(1.06)
    _ = s.frame_at(1.30)
    assert_true(s.phase(reduced_id).value() == Phase.Present(), "2.0s timed enter reduced to ~0.18s fade settles by 0.24s")


def test_reduced_motion_instant_match_geometry_and_zero_tween_transition_add_no_fade() raises:
    var s = Scene()
    s.set_reduced_motion(True)
    s.insert(NodeId(1), spec(0.0, 0.0, 10.0, 10.0), Mount.Initial)
    _ = s.frame_at(0.0)

    # Zero-duration timed transition must stay instant under Reduce Motion.
    var id = NodeId(200)
    s.set_transition_motion(id, Anim.from_curve(Curve.linear(0.0)), Anim.from_curve(Curve.linear(0.0)))
    s.insert(id, spec(0.0, 0.0, 80.0, 40.0).with_transition(Transition.opacity()), Mount.Animated)
    var out = s.frame_at(0.1)
    assert_true(not out.animating, "0 s enter tween must not animate under reduced motion")
    assert_true(s.phase(id).value() == Phase.Present())
    assert_true(s.presented(id).value().opacity == 1.0)
    s.remove(id)
    var out2 = s.frame_at(0.2)
    assert_true(not out2.animating, "0 s exit tween must not animate under reduced motion")
    assert_true(not s.contains(id))

    # match_geometry with an instant LayoutAnim must not gain a crossfade under Reduce Motion.
    var from_ = NodeId(201)
    var to = NodeId(202)
    s.insert(from_, spec(0.0, 0.0, 60.0, 30.0), Mount.Initial)
    _ = s.frame_at(0.3)
    s.insert(to, spec(120.0, 40.0, 100.0, 50.0), Mount.Initial)
    s.match_geometry(from_, to, LayoutAnim.INSTANT())
    var out3 = s.frame_at(0.3)
    assert_true(not out3.animating, "instant match_geometry must not add a crossfade under reduced motion")
    assert_true(not s.contains(from_), "source must unmount at once")
    assert_true(s.phase(to).value() == Phase.Present())
    assert_true(s.presented(to).value().opacity == 1.0)
    assert_true(s.presented(to).value().rect == Rect(120.0, 40.0, 100.0, 50.0))


def close_rect(a: Rect, b: Rect, tol: Float32) -> Bool:
    return abs(a.x - b.x) < tol and abs(a.y - b.y) < tol and abs(a.w - b.w) < tol and abs(a.h - b.h) < tol


def test_match_geometry_accounts_for_own_offset_on_source_target_and_rematch() raises:
    # 1. Source own offset + target own offset.
    var s = Scene()
    var a = NodeId(1)
    var b = NodeId(2)
    var c = NodeId(3)
    s.insert(a, spec(0.0, 0.0, 40.0, 40.0), Mount.Initial)
    s.set(a, prop_OFFSET(), Vec2(30.0, 20.0))
    _ = s.frame_at(0.0)
    assert_true(s.presented(a).value().rect == Rect(30.0, 20.0, 40.0, 40.0))

    s.insert(b, spec(200.0, 100.0, 40.0, 40.0), Mount.Initial)
    s.set(b, prop_OFFSET(), Vec2(-50.0, 40.0))
    s.match_geometry(a, b, la(REFLOW()).screen())
    _ = s.frame_at(0.001)
    var first = s.presented(b).value().rect
    assert_true(close_rect(first, Rect(30.0, 20.0, 40.0, 40.0), 1.0), "first")
    assert_true(s.sampling_error()[1] < 0.05, "sampling_error")

    # 2. Mid-flight re-match from b (which has own offset) to c (which also has own offset).
    var t = 0.001
    for _ in range(12):
        t += 1.0 / 120.0
        _ = s.frame_at(t)
        assert_true(s.sampling_error()[1] < 0.05, "mid-flight sampling_error")
    var mid = s.presented(b).value().rect
    s.insert(c, spec(100.0, 200.0, 40.0, 40.0), Mount.Initial)
    s.set(c, prop_OFFSET(), Vec2(15.0, -25.0))
    s.match_geometry_from_flight(b, c, zero4(), 1.0, la(REFLOW()).screen())
    t += 0.001
    _ = s.frame_at(t)
    var after = s.presented(c).value().rect
    assert_true(close_rect(after, mid, 2.0), "mid and after")

    # 3. Lands cleanly at target's layout + own offset (applied once), with path_lead approaching zero.
    for _ in range(240):
        t += 1.0 / 120.0
        _ = s.frame_at(t)
    assert_true(s.presented(c).value().rect == Rect(115.0, 175.0, 40.0, 40.0))
    assert_true(not s.path_lead(c), "path ended at rest")

    # 4. Target offset set after match_geometry (the live_offset latch order) still applies only at destination.
    var s2 = Scene()
    var from_ = NodeId(10)
    var to = NodeId(11)
    s2.insert(from_, spec(0.0, 0.0, 40.0, 40.0), Mount.Initial)
    _ = s2.frame_at(0.0)
    s2.insert(to, spec(200.0, 100.0, 40.0, 40.0), Mount.Initial)
    s2.match_geometry(from_, to, la(REFLOW()).screen())
    s2.set(to, prop_OFFSET(), Vec2(-50.0, 40.0))
    _ = s2.frame_at(0.001)
    var first2 = s2.presented(to).value().rect
    assert_true(close_rect(first2, Rect(0.0, 0.0, 40.0, 40.0), 1.0), "late target offset applied early")
    _ = s2.frame_at(2.0)
    assert_true(s2.presented(to).value().rect == Rect(150.0, 140.0, 40.0, 40.0))


def test_screen_travel_preserves_own_offset_on_entry_and_exit() raises:
    var s = Scene()
    var n = NodeId(1)
    s.insert(n, spec(0.0, 0.0, 40.0, 40.0), Mount.Initial)
    s.set(n, prop_OFFSET(), Vec2(30.0, 20.0))
    _ = s.frame_at(0.0)
    assert_true(s.presented(n).value().rect == Rect(30.0, 20.0, 40.0, 40.0))

    s.set_frame(n, Rect(200.0, 100.0, 40.0, 40.0), la(REFLOW()).screen())
    _ = s.frame_at(0.001)
    var r = s.presented(n).value().rect
    assert_true(abs(r.x - 30.0) < 1.0 and abs(r.y - 20.0) < 1.0, "entry dropped own offset")
    assert_true(s.sampling_error()[1] < 0.05)

    # Leave screen travel mid-flight back to parent space without jumping.
    _ = s.frame_at(0.1)
    var before = s.presented(n).value().rect
    s.set_frame(n, Rect(100.0, 50.0, 40.0, 40.0), la(REFLOW()))
    _ = s.frame_at(0.101)
    var after = s.presented(n).value().rect
    assert_true(abs(after.x - before.x) < 2.0 and abs(after.y - before.y) < 2.0, "exit jumped")
    _ = s.frame_at(3.0)
    assert_true(s.presented(n).value().rect == Rect(130.0, 70.0, 40.0, 40.0))


def test_match_geometry_blends_own_rotation_along_shortest_arc_and_rematches() raises:
    # 1. Both rotated (0.3 -> 0.9) and mid-flight re-match to 1.2.
    var s = Scene()
    var a = NodeId(1)
    var b = NodeId(2)
    var c = NodeId(3)
    s.insert(a, spec(0.0, 0.0, 40.0, 40.0), Mount.Initial)
    s.set(a, prop_ROTATION(), F32(0.3))
    _ = s.frame_at(0.0)
    assert_true(abs(s.presented(a).value().transform.rotate - 0.3) < 1e-5)

    s.insert(b, spec(200.0, 100.0, 40.0, 40.0), Mount.Initial)
    s.set(b, prop_ROTATION(), F32(0.9))
    s.match_geometry(a, b, la(REFLOW()).screen())
    _ = s.frame_at(0.001)
    assert_true(angle_diff(s.presented(b).value().transform.rotate, 0.3) < 0.02)

    var t = 0.001
    for _ in range(15):
        t += 1.0 / 120.0
        _ = s.frame_at(t)
    var mid_rot = s.presented(b).value().transform.rotate
    assert_true(mid_rot > 0.4 and mid_rot < 0.85, "mid_rot")

    s.insert(c, spec(100.0, 200.0, 40.0, 40.0), Mount.Initial)
    s.set(c, prop_ROTATION(), F32(1.2))
    s.match_geometry_from_flight(b, c, zero4(), 1.0, la(REFLOW()).screen())
    t += 0.001
    _ = s.frame_at(t)
    assert_true(angle_diff(s.presented(c).value().transform.rotate, mid_rot) < 0.03)
    _ = s.frame_at(t + 3.0)
    assert_true(abs(s.presented(c).value().transform.rotate - 1.2) < 1e-4)

    # 2. Shortest arc wrap-around across +/-PI (3.0 -> -3.0) never passes near 0.
    var s2 = Scene()
    var a2 = NodeId(10)
    var b2 = NodeId(11)
    s2.insert(a2, spec(0.0, 0.0, 40.0, 40.0), Mount.Initial)
    s2.set(a2, prop_ROTATION(), F32(3.0))
    _ = s2.frame_at(0.0)
    s2.insert(b2, spec(200.0, 100.0, 40.0, 40.0), Mount.Initial)
    s2.set(b2, prop_ROTATION(), F32(-3.0))
    s2.match_geometry(a2, b2, la(REFLOW()).screen())
    for k in range(1, 200):
        _ = s2.frame_at(Float64(k) / 120.0)
        var r = s2.presented(b2).value().transform.rotate
        assert_true(angle_diff(r, 3.141592653589793) < 0.35, "took long arc")

    # 3. Late target rotation (live_rotation latch order) and same-rect path_lead hold.
    var s3 = Scene()
    var a3 = NodeId(20)
    var b3 = NodeId(21)
    s3.insert(a3, spec(0.0, 0.0, 40.0, 40.0), Mount.Initial)
    _ = s3.frame_at(0.0)
    s3.insert(b3, spec(0.0, 0.0, 40.0, 40.0), Mount.Initial)
    s3.match_geometry(a3, b3, la(REFLOW()).screen())
    s3.set(b3, prop_ROTATION(), F32(0.8))
    _ = s3.frame_at(0.001)
    assert_true(s3.presented(b3).value().transform.rotate < 0.05, "late target rotation applied early")
    assert_true(not s3.path_lead(b3), "path_lead must hold while rotation still differs")
    _ = s3.frame_at(3.0)
    assert_true(abs(s3.presented(b3).value().transform.rotate - 0.8) < 1e-4)


def test_flight_rematched_between_ticks_in_scrolled_view_starts_at_drawn_rect() raises:
    var scroll_y = Float32(-1737.0)
    var s = Scene()
    var a = NodeId(1)
    var b = NodeId(2)
    var c = NodeId(3)
    s.insert(a, spec(0.0, 2000.0, 200.0, 32.0), Mount.Initial)
    _ = s.frame_at(0.0)

    s.insert(b, spec(0.0, 2033.0, 200.0, 32.0), Mount.Initial)
    s.match_geometry_offset(a, b, Vec2(0.0, scroll_y), la(Spring(0.095, 0.0)))
    var t1 = 1.0 / 60.0
    _ = s.frame_at(t1)
    var before = drawn_y(s, b, scroll_y)

    # Input arrives 12 ms after the last tick, before the next frame.
    s.set_time(t1 + 0.012)
    s.insert(c, spec(0.0, 2066.0, 200.0, 32.0), Mount.Initial)
    s.match_geometry_from_flight(b, c, SIMD[DType.float32, 4](0.0, scroll_y, 0.0, scroll_y), 1.0, la(Spring(0.095, 0.0)))
    _ = s.frame_at(t1 + 1.0 / 60.0)
    var after = drawn_y(s, c, scroll_y)
    assert_true(abs(after - before) < 33.0, "between-ticks rematch jumped")


def test_chained_between_ticks_rematches_in_scrolled_view_do_not_compound_drift() raises:
    var scroll_y = Float32(-1737.0)
    var row_h = Float32(33.0)
    var start_row = 55
    var s = Scene()
    var prev = NodeId(1)
    var first_y = Float32(start_row) * row_h
    s.insert(prev, spec(0.0, first_y, 200.0, row_h), Mount.Initial)
    _ = s.frame_at(0.0)

    var start_screen_y = first_y + scroll_y
    var t = 0.0
    var dt = 1.0 / 60.0
    var prev_drawn = start_screen_y
    for step in range(1, 16):
        var next = NodeId(UInt64(step + 1))
        var row_y = Float32(start_row + step) * row_h
        var target_screen_y = row_y + scroll_y
        s.insert(next, spec(0.0, row_y, 200.0, row_h), Mount.Initial)
        if step == 1:
            s.match_geometry_offset(prev, next, Vec2(0.0, scroll_y), la(Spring(0.095, 0.0)))
        else:
            s.set_time(t + 0.012)
            s.match_geometry_from_flight(prev, next, SIMD[DType.float32, 4](0.0, scroll_y, 0.0, scroll_y), 1.0, la(Spring(0.095, 0.0)))
        t += dt
        _ = s.frame_at(t)
        var cur_drawn = drawn_y(s, next, scroll_y)
        assert_true(
            cur_drawn >= start_screen_y - 4.0 and cur_drawn <= target_screen_y + 4.0,
            "drawn escaped the travel range",
        )
        assert_true(abs(cur_drawn - prev_drawn) < row_h * 2.0, "jumped")
        prev_drawn = cur_drawn
        prev = next

    _ = s.frame_at(t + 2.0)
    var final_target = Float32(start_row + 15) * row_h + scroll_y
    var landed = drawn_y(s, prev, scroll_y)
    assert_true(abs(landed - final_target) < 0.5, "landed on the final target")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
