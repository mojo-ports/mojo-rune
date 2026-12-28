# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/resting_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resting-tier test: two detached resting roots with children, instant and spring frame changes,
and a per-frame match against an eagerly mounted scene (resting_mixed_sparse_scratch_and_detached_roots_match_eager).
Dropped: the Rust-internal queue checks (bfs_queue, active_seeds, promoted_active, pending_roots are
empty) and the shrink_to_live capacity-zero asserts; the Mojo resting tier has no such scratch buffers."""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.curve import Anim
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.tokens import SMOOTH
from rune_motion.value import Color, Corners, F32, Rect


def b(x: Float32) -> UInt32:
    return x.to_bits[DType.uint32]()


def sig(p: Presented) -> String:
    var s = String(p.node.v, " ", b(p.rect.x), " ", b(p.rect.y), " ", b(p.rect.w), " ", b(p.rect.h), " ", b(p.opacity))
    s += String(" ", b(p.transform.translate.x), " ", b(p.transform.translate.y), " ", b(p.transform.scale.x), " ", b(p.transform.scale.y))
    s += String(" ", b(p.transform.rotate), " ", b(p.anchor.x), " ", b(p.anchor.y), " ", b(p.blur), " ", p.flags, " ", b(p.draw))
    s += String(" ", b(p.fill.r), " ", b(p.fill.g), " ", b(p.fill.b), " ", b(p.fill.a))
    for j in range(4):
        s += String(" ", b(p.radius.v[j]))
    if p.parent:
        s += String(" p", p.parent.value().v)
    return s


def assert_same(a: Scene, e: Scene, id: NodeId) raises:
    var ap = a.presented(id)
    var ep = e.presented(id)
    assert_true(Bool(ap) == Bool(ep))
    if ap:
        assert_equal(sig(ap.value()), sig(ep.value()))
    assert_true(a.exact_rect(id) == e.exact_rect(id))
    assert_true(a.world(id) == e.world(id))


def test_detached_roots_and_sparse_frames_match_eager() raises:
    var lz = Scene()
    var eg = Scene()
    var root_a = NodeId(1)
    var a1 = NodeId(2)
    var root_b = NodeId(3)
    var b1 = NodeId(4)
    var ra0 = Rect(0.0, 0.0, 200.0, 100.0)
    var a10 = Rect(10.0, 10.0, 60.0, 20.0)
    var rb0 = Rect(220.0, 0.0, 200.0, 100.0)
    var b10 = Rect(12.0, 12.0, 80.0, 24.0)

    var rsa = lz.insert_lazy_resting(
        root_a, Optional[NodeId](), Optional[UInt32](), ra0, 1.0, Corners(), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )
    _ = lz.insert_lazy_resting(
        a1, Optional[NodeId](root_a), Optional[UInt32](rsa), a10, 1.0, Corners(), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )
    var rsb = lz.insert_lazy_resting(
        root_b, Optional[NodeId](), Optional[UInt32](), rb0, 1.0, Corners(), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )
    _ = lz.insert_lazy_resting(
        b1, Optional[NodeId](root_b), Optional[UInt32](rsb), b10, 1.0, Corners(), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )

    eg.insert(root_a, NodeSpec(ra0), Mount.Initial)
    eg.insert(a1, NodeSpec(a10).with_parent(root_a), Mount.Initial)
    eg.insert(root_b, NodeSpec(rb0), Mount.Initial)
    eg.insert(b1, NodeSpec(b10).with_parent(root_b), Mount.Initial)

    _ = lz.frame_at(0.0)
    _ = eg.frame_at(0.0)

    # Update root_a and the detached child b1 on the same instant frame.
    var ra1 = Rect(0.0, 0.0, 240.0, 100.0)
    var b11 = Rect(16.0, 14.0, 90.0, 24.0)
    lz.set_frame(root_a, ra1, LayoutAnim.INSTANT())
    eg.set_frame(root_a, ra1, LayoutAnim.INSTANT())
    lz.set_frame(b1, b11, LayoutAnim.INSTANT())
    eg.set_frame(b1, b11, LayoutAnim.INSTANT())

    var lo = lz.frame_at(1.0 / 60.0)
    var eo = eg.frame_at(1.0 / 60.0)
    assert_equal(len(lo.changed), len(eo.changed))
    var lp = lz.paint_changed()
    var ep = eg.paint_changed()
    assert_equal(len(lp), len(ep))
    for i in range(len(lp)):
        assert_true(lp[i] == ep[i])
    for i in range(len(lo.changed)):
        assert_equal(sig(lo.changed[i]), sig(eo.changed[i]))

    # Animate both roots (opacity) so a cascade runs into a1 and b1 next frame.
    lz.animate(root_a, prop_OPACITY(), F32(0.95), Anim.from_spring(SMOOTH()))
    eg.animate(root_a, prop_OPACITY(), F32(0.95), Anim.from_spring(SMOOTH()))
    lz.animate(root_b, prop_OPACITY(), F32(0.9), Anim.from_spring(SMOOTH()))
    eg.animate(root_b, prop_OPACITY(), F32(0.9), Anim.from_spring(SMOOTH()))
    _ = lz.frame_at(2.0 / 60.0)
    _ = eg.frame_at(2.0 / 60.0)

    var ra2 = Rect(20.0, 0.0, 240.0, 100.0)
    var b12 = Rect(16.0, 20.0, 96.0, 24.0)
    lz.set_frame(root_a, ra2, LayoutAnim.from_spring(SMOOTH()))
    eg.set_frame(root_a, ra2, LayoutAnim.from_spring(SMOOTH()))
    lz.set_frame(b1, b12, LayoutAnim.INSTANT())
    eg.set_frame(b1, b12, LayoutAnim.INSTANT())

    lo = lz.frame_at(3.0 / 60.0)
    eo = eg.frame_at(3.0 / 60.0)
    assert_equal(len(lo.changed), len(eo.changed))
    lp = lz.paint_changed()
    ep = eg.paint_changed()
    assert_equal(len(lp), len(ep))
    for i in range(len(lp)):
        assert_true(lp[i] == ep[i])
    for i in range(len(lo.changed)):
        assert_equal(sig(lo.changed[i]), sig(eo.changed[i]))
    for id in [root_a, a1, root_b, b1]:
        assert_same(lz, eg, id)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
