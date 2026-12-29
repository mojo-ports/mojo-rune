# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/resting_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mixed sparse resting test (resting_tests.rs: resting_mixed_sparse_scratch_and_detached_roots_match_eager_and_trim_cleanly).
Two detached resting roots, each with a resting child: a lazily mounted scene must emit the same changed and
paint_changed lists as an eagerly mounted one across instant and animated frames. Value assertions are kept.
Not ported: the scratch-buffer checks (bfs_queue, active_seeds, promoted_active, pending_roots emptiness and
capacity), since the Mojo resting tier has no scratch vectors; these are internal and unobservable."""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.curve import Anim
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.tokens import SMOOTH
from rune_motion.transition import Transition
from rune_motion.value import Color, Corners, F32, Rect, Vec2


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


def lazy(mut s: Scene, id: UInt64, parent: Optional[UInt64], r: Rect):
    var p = Optional[NodeId]()
    if parent:
        p = Optional[NodeId](NodeId(parent.value()))
    _ = s.insert_lazy_resting(
        NodeId(id), p, Optional[UInt32](), r, 1.0, Corners.all(0.0), Color.TRANSPARENT(), Optional[Transition](), False, 0.0
    )


def eager(mut s: Scene, id: UInt64, parent: Optional[UInt64], r: Rect):
    var sp = NodeSpec(r)
    if parent:
        sp = sp^.with_parent(NodeId(parent.value()))
    s.insert(NodeId(id), sp, Mount.Initial)


def assert_changed_eq(lz: Scene, eg: Scene, tag: String) raises:
    var lc = lz.changed()
    var ec = eg.changed()
    assert_equal(len(lc), len(ec), tag + " changed len")
    var lp = lz.paint_changed()
    var ep = eg.paint_changed()
    assert_equal(len(lp), len(ep), tag + " paint_changed len")
    for i in range(len(lc)):
        assert_equal(sig(lc[i]), sig(ec[i]), tag + " changed sig")


def test_resting_mixed_sparse_matches_eager_across_detached_roots() raises:
    var lz = Scene()
    var eg = Scene()
    # Two detached resting roots so the sole-root short-circuit must NOT skip root_b's subtree.
    var root_a = NodeId(1)
    var root_b = NodeId(3)
    var b1 = NodeId(4)
    var ra0 = Rect(0.0, 0.0, 200.0, 100.0)
    var a10 = Rect(10.0, 10.0, 60.0, 20.0)
    var rb0 = Rect(220.0, 0.0, 200.0, 100.0)
    var b10 = Rect(12.0, 12.0, 80.0, 24.0)

    lazy(lz, 1, Optional[UInt64](), ra0)
    lazy(lz, 2, Optional[UInt64](1), a10)
    lazy(lz, 3, Optional[UInt64](), rb0)
    lazy(lz, 4, Optional[UInt64](3), b10)
    eager(eg, 1, Optional[UInt64](), ra0)
    eager(eg, 2, Optional[UInt64](1), a10)
    eager(eg, 3, Optional[UInt64](), rb0)
    eager(eg, 4, Optional[UInt64](3), b10)

    _ = lz.frame_at(0.0)
    _ = eg.frame_at(0.0)

    # Update root_a and detached child b1 on the same instant frame.
    var ra1 = Rect(0.0, 0.0, 240.0, 100.0)
    var b11 = Rect(16.0, 14.0, 90.0, 24.0)
    lz.set_frame(root_a, ra1, LayoutAnim.INSTANT())
    eg.set_frame(root_a, ra1, LayoutAnim.INSTANT())
    lz.set_frame(b1, b11, LayoutAnim.INSTANT())
    eg.set_frame(b1, b11, LayoutAnim.INSTANT())

    _ = lz.frame_at(1.0 / 60.0)
    _ = eg.frame_at(1.0 / 60.0)
    assert_changed_eq(lz, eg, "detached-roots")

    # Animate both roots so each owns resting children, then queue an instant frame on b1 under active root_b.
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

    _ = lz.frame_at(3.0 / 60.0)
    _ = eg.frame_at(3.0 / 60.0)
    assert_changed_eq(lz, eg, "mixed-sparse")

    for id in range(1, 5):
        assert_same(lz, eg, NodeId(UInt64(id)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
