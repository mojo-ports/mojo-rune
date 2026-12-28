# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/tests/integration/cascade.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Integration tests on the parent-to-child cascade, ported from tests/integration/cascade.rs (5 upstream tests).

Which parent changes present the subtree again: what moves or redraws the children does, a fill
or a corner radius (drawn by the parent alone) does not.
Ported as value-only checks: every upstream assertion is kept. Rust closures in the table of
starts become a dispatch function on a case number (`start_subtree_case`, `start_fill_case`).
Not ported by name: none. Every upstream test has a counterpart below.
Adaptation notes: `Scene::new()` is `Scene()`; `Rect::new` is `Rect(x, y, w, h)`; the Rust
`Option` `let ... else` forms are `Optional` reads with `.value()`.
"""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.curve import Anim
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.trace import Intent, flags
from rune_motion.value import Color, Corners, F32, Rect, Sides, Vec2


comptime HZ: Float64 = 120.0
comptime PARENT = NodeId(1)
comptime CHILD = NodeId(2)
comptime GRANDCHILD = NodeId(3)


def tree() raises -> Scene:
    """A parent, a child and a grandchild, mounted and at rest."""
    var s = Scene()
    s.insert(PARENT, NodeSpec(Rect(10.0, 20.0, 200.0, 100.0)), Mount.Initial)
    s.insert(CHILD, NodeSpec(Rect(5.0, 6.0, 50.0, 40.0)).with_parent(PARENT), Mount.Initial)
    s.insert(GRANDCHILD, NodeSpec(Rect(1.0, 2.0, 10.0, 10.0)).with_parent(CHILD), Mount.Initial)
    _ = s.frame_at(0.0)
    assert_true(len(s.frame_at(1.0 / HZ).changed) == 0, "at rest")
    return s^


def walk(mut s: Scene, until: Float64) -> List[List[Presented]]:
    """Steps to `until`, returning each frame's changed nodes."""
    var frames = List[List[Presented]]()
    var t = 2.0 / HZ
    while t <= until + 1e-9:
        var fo = s.frame_at(t)
        frames.append(fo.changed.copy())
        t += 1.0 / HZ
    return frames^


def find(fo: List[Presented], id: NodeId) -> Optional[Presented]:
    for p in fo:
        if p.node == id:
            return Optional[Presented](p)
    return None


def assert_cascades(frames: List[List[Presented]], bits: UInt32, what: String) raises:
    """Every frame that presents the parent presents its subtree too, marked as riding an animated
    ancestor, with the parent's own intent in the child's ancestor bits."""
    var seen = 0
    for k in range(len(frames)):
        var pres = find(frames[k], PARENT)
        if not pres:
            assert_true(not find(frames[k], CHILD), what + ": presents the child alone")
            continue
        var parent = pres.value()
        seen += 1
        for id in [CHILD, GRANDCHILD]:
            var p = find(frames[k], id)
            assert_true(Bool(p), what + ": frame presents the parent but not the child")
            assert_true((p.value().flags & flags.ANCESTOR_ANIMATED) != 0, what + ": ancestor animated")
        var child = find(frames[k], CHILD).value()
        var own = (parent.flags >> 8) & 0xFF
        if own != 0:
            assert_equal((child.flags >> 16) & own, own, what + ": child carries the parent's intent")
            assert_true((own & bits) != 0, what + ": parent intent")
    assert_true(seen > 3, what + ": the parent animated for several frames")


def start_subtree_case(mut s: Scene, k: Int, spring: Spring) raises:
    var a = Anim.from_spring(spring)
    if k == 0:
        s.animate(PARENT, prop_OFFSET(), Vec2(40.0, -12.0), a)
    elif k == 1:
        s.animate(PARENT, prop_OPACITY(), F32(0.25), a)
    elif k == 2:
        s.animate(PARENT, prop_SCALE(), F32(0.5), a)
    elif k == 3:
        s.animate(PARENT, prop_ROTATION(), F32(0.7), a)
    elif k == 4:
        s.animate(PARENT, prop_BLUR(), F32(8.0), a)
    elif k == 5:
        s.animate(PARENT, prop_MASK(), Sides(SIMD[DType.float32, 4](4.0, 0.0, 4.0, 0.0)), a)
    else:
        s.set_frame(PARENT, Rect(60.0, 80.0, 240.0, 120.0), LayoutAnim.from_spring(spring))


def subtree_case_name(k: Int) -> String:
    if k == 0:
        return "offset"
    elif k == 1:
        return "opacity"
    elif k == 2:
        return "scale"
    elif k == 3:
        return "rotation"
    elif k == 4:
        return "blur"
    elif k == 5:
        return "mask"
    return "frame"


def subtree_case_bits(k: Int) -> UInt32:
    if k == 0 or k == 3:
        return Intent.POSITION
    elif k == 1:
        return Intent.OPACITY
    elif k == 2:
        return Intent.SIZE
    elif k == 4:
        return Intent.TRANSITION
    elif k == 5:
        return Intent.REVEAL
    return Intent.POSITION | Intent.SIZE


def test_subtree_props_present_the_children_with_the_parent() raises:
    var spring = Spring(0.3, 0.0)
    for k in range(7):
        var s = tree()
        start_subtree_case(s, k, spring)
        var frames = walk(s, 1.5)
        assert_cascades(frames, subtree_case_bits(k), subtree_case_name(k))


def test_a_moving_parent_carries_its_children() raises:
    var s = tree()
    var before = s.presented(CHILD).value().rect
    s.animate(PARENT, prop_OFFSET(), Vec2(40.0, -12.0), Anim.from_spring(Spring(0.3, 0.0)))
    var frames = walk(s, 2.0)
    var moved = False
    for fo in frames:
        var parent = find(fo, PARENT)
        var child = find(fo, CHILD)
        if not parent or not child:
            continue
        var pr = parent.value().rect
        var cr = child.value().rect
        assert_true(abs(cr.x - pr.x - 5.0) <= 0.5, "child x rides the parent")
        assert_true(abs(cr.y - pr.y - 6.0) <= 0.5, "child y rides the parent")
        if cr.x != before.x:
            moved = True
    assert_true(moved, "the child moved")
    var after = s.presented(CHILD).value().rect
    assert_equal(after.x, before.x + 40.0)
    assert_equal(after.y, before.y - 12.0)


def start_fill_case(mut s: Scene, k: Int, spring: Spring) raises:
    var a = Anim.from_spring(spring)
    if k == 0:
        s.animate(PARENT, prop_FILL(), Color.rgba(0.2, 0.4, 0.9, 1.0), a)
    elif k == 1:
        s.animate(PARENT, prop_RADIUS(), Corners.all(12.0), a)
    else:
        s.animate(PARENT, prop_FILL(), Color.rgba(0.9, 0.1, 0.1, 1.0), a)
        s.animate(PARENT, prop_RADIUS(), Corners(SIMD[DType.float32, 4](6.0, 6.0, 0.0, 0.0)), a)


def fill_case_name(k: Int) -> String:
    if k == 0:
        return "fill"
    elif k == 1:
        return "radius"
    return "both"


def test_a_parent_fill_or_radius_presents_the_parent_alone() raises:
    for k in range(3):
        var what = fill_case_name(k)
        var s = tree()
        var child = s.presented(CHILD).value()
        var grandchild = s.presented(GRANDCHILD).value()
        var parent = s.presented(PARENT).value()
        start_fill_case(s, k, Spring(0.3, 0.0))
        var frames = walk(s, 2.0)
        var presented = 0
        for fo in frames:
            if find(fo, PARENT):
                presented += 1
        assert_true(presented > 3, what + ": the parent animates")
        for f in range(len(frames)):
            assert_true(not find(frames[f], CHILD) and not find(frames[f], GRANDCHILD), what + ": presents the subtree")
            var p = find(frames[f], PARENT)
            if p:
                var pv = p.value()
                assert_true(pv.rect == parent.rect, what + ": parent rect")
                assert_equal(pv.opacity, parent.opacity)
                assert_equal(pv.blur, parent.blur)
                assert_true(pv.anchor == parent.anchor, what + ": parent anchor")
        assert_true(s.presented(CHILD).value().rect == child.rect, what + ": the child is as it was")
        assert_true(s.presented(GRANDCHILD).value().rect == grandchild.rect, what + ": grandchild as it was")
        assert_true(not s.rest(CHILD), what + ": nothing moves the child")
        var settle = s.frame_at(3.0)
        assert_true(not settle.animating, what + ": it settles")


def test_a_fill_beside_a_move_still_presents_the_subtree() raises:
    var spring = Spring(0.3, 0.0)
    var s = tree()
    s.animate(PARENT, prop_FILL(), Color.rgba(0.2, 0.4, 0.9, 1.0), Anim.from_spring(spring))
    _ = s.frame_at(2.0 / HZ)
    s.animate(PARENT, prop_OFFSET(), Vec2(0.0, 30.0), Anim.from_spring(spring))
    var frames = walk(s, 1.5)
    assert_cascades(frames, Intent.POSITION, "fill and offset")
    # A frame set while the fill runs moves the subtree in the frame it's set.
    var s2 = tree()
    s2.animate(PARENT, prop_FILL(), Color.rgba(0.2, 0.4, 0.9, 1.0), Anim.from_spring(spring))
    _ = s2.frame_at(2.0 / HZ)
    s2.set_frame(PARENT, Rect(30.0, 20.0, 200.0, 100.0), LayoutAnim.INSTANT())
    var fo = s2.frame_at(3.0 / HZ)
    var child = find(fo.changed, CHILD)
    assert_true(Bool(child), "the child moves with its parent's frame")
    assert_equal(child.value().rect.x, 35.0)
    assert_true(Bool(find(fo.changed, GRANDCHILD)), "grandchild presented")


def test_a_child_fill_presents_the_child_alone() raises:
    var s = tree()
    s.animate(CHILD, prop_FILL(), Color.rgba(0.2, 0.4, 0.9, 1.0), Anim.from_spring(Spring(0.3, 0.0)))
    var frames = walk(s, 1.5)
    var n = 0
    for fo in frames:
        if find(fo, CHILD):
            n += 1
    assert_true(n > 3, "the child animates")
    for fo in frames:
        assert_true(not find(fo, PARENT) and not find(fo, GRANDCHILD), "only the child is presented")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
