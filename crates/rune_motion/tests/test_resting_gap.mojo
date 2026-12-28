# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/resting_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resting-tier gap ports: the resting_tests.rs tests that test_resting.mojo does not cover by name.
Ported: resting_presence_exit_match_geometry_and_direct_store_mutation_work_identically,
pending_store_mut_frame_is_overridden_by_land_frame_and_instant_set_frame,
pixel_scale_change_emits_changed_and_paint_changed_for_resting_nodes,
set_transition_preserves_prior_insertion_effect_on_resting_node,
unmount_resting_subtree_and_shrink_to_live_reclaim_storage_idempotently (value half: the bytes
comparison uses estimated_bytes; the Vec capacity assert `resting.nodes.capacity() == 0` is dropped).
Not ported: resting_epoch_wraparound (epoch storage), resting_bfs_scratch (scratch capacity),
resting_mixed_sparse_scratch (scratch capacity and trim), quarter_octave_resting_and_index_growth
(storage growth caps at 150k nodes); these have no counterpart in the logical tier (see scene.mojo header)."""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.compact import shrink_to_live, estimated_bytes
from rune_motion.curve import Anim
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.tokens import SMOOTH
from rune_motion.transition import Transition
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


def assert_presented_same(a: Presented, e: Presented) raises:
    assert_equal(sig(a), sig(e))


def assert_same(a: Scene, e: Scene, id: NodeId) raises:
    var ap = a.presented(id)
    var ep = e.presented(id)
    assert_true(Bool(ap) == Bool(ep))
    if ap:
        assert_presented_same(ap.value(), ep.value())


def is_exiting(p: Optional[Phase]) -> Bool:
    if not p:
        return False
    match p.value():
        case Phase.Exiting(_):
            return True
        case _:
            return False


def test_resting_presence_exit_match_geometry_and_direct_store_mutation_work_identically() raises:
    var lazy = Scene()
    var eager = Scene()
    var root = NodeId(1)
    var a = NodeId(2)
    var b_id = NodeId(3)
    var c = NodeId(4)
    var root_r = Rect(0.0, 0.0, 400.0, 300.0)
    var a_r = Rect(10.0, 10.0, 80.0, 30.0)
    var b_r = Rect(200.0, 100.0, 120.0, 44.0)
    var c_r = Rect(10.0, 60.0, 90.0, 24.0)

    var rs = lazy.insert_lazy_resting(
        root, Optional[NodeId](), Optional[UInt32](), root_r, 1.0, Corners.all(0.0), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )
    _ = lazy.insert_lazy_resting(
        a, Optional[NodeId](root), Optional[UInt32](rs), a_r, 1.0, Corners.all(4.0), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )
    _ = lazy.insert_lazy_resting(
        b_id, Optional[NodeId](root), Optional[UInt32](rs), b_r, 1.0, Corners.all(12.0), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )
    _ = lazy.insert_lazy_resting(
        c, Optional[NodeId](root), Optional[UInt32](rs), c_r, 1.0, Corners.all(0.0), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )

    eager.insert(root, NodeSpec(root_r), Mount.Initial)
    eager.insert(a, NodeSpec(a_r).with_parent(root).with_radius(Corners.all(4.0)), Mount.Initial)
    eager.insert(b_id, NodeSpec(b_r).with_parent(root).with_radius(Corners.all(12.0)), Mount.Initial)
    eager.insert(c, NodeSpec(c_r).with_parent(root), Mount.Initial)

    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)

    # 1. Matched geometry from resting `a` to resting `b`.
    lazy.match_geometry(a, b_id, LayoutAnim.from_spring(SMOOTH()))
    eager.match_geometry(a, b_id, LayoutAnim.from_spring(SMOOTH()))
    assert_true(not lazy.contains(a))
    assert_true(not eager.contains(a))

    # 2. Presence exit on resting `c`.
    lazy.remove(c)
    eager.remove(c)
    assert_true(is_exiting(lazy.phase(c)))

    # 3. Direct store_mut() mutation on a newly mounted resting sibling.
    var d = NodeId(5)
    var d_r = Rect(10.0, 120.0, 50.0, 20.0)
    _ = lazy.insert_lazy_resting(
        d, Optional[NodeId](root), Optional[UInt32](), d_r, 1.0, Corners.all(0.0), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )
    eager.insert(d, NodeSpec(d_r).with_parent(root), Mount.Initial)
    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)
    _ = lazy.store_mut().set(d, prop_OPACITY(), F32(1.0))
    _ = eager.store_mut().set(d, prop_OPACITY(), F32(1.0))
    _ = lazy.store_mut().animate(d, prop_OPACITY(), F32(0.2), Anim.from_spring(SMOOTH()))
    _ = eager.store_mut().animate(d, prop_OPACITY(), F32(0.2), Anim.from_spring(SMOOTH()))

    for step in range(2, 31):
        var t = Float64(step) / 60.0
        _ = lazy.frame_at(t)
        _ = eager.frame_at(t)
        for id in [root, b_id, d]:
            assert_presented_same(lazy.presented(id).value(), eager.presented(id).value())
        assert_true(Bool(lazy.phase(c)) == Bool(eager.phase(c)))
        assert_true(is_exiting(lazy.phase(c)) == is_exiting(eager.phase(c)))
        if lazy.presented(c) and eager.presented(c):
            assert_presented_same(lazy.presented(c).value(), eager.presented(c).value())

    _ = lazy.frame_at(5.0)
    _ = eager.frame_at(5.0)
    assert_true(not lazy.contains(c))
    assert_true(not eager.contains(c))


def test_pending_store_mut_frame_is_overridden_by_land_frame_and_instant_set_frame() raises:
    var lazy = Scene()
    var eager = Scene()
    var root = NodeId(1)
    var n1 = NodeId(2)
    var n2 = NodeId(3)
    var n3 = NodeId(4)
    var root_r = Rect(0.0, 0.0, 400.0, 300.0)
    var r_a = Rect(10.0, 10.0, 50.0, 20.0)
    var r_b = Rect(90.0, 90.0, 80.0, 40.0)
    var r_c = Rect(200.0, 40.0, 60.0, 24.0)

    var rs = lazy.insert_lazy_resting(
        root, Optional[NodeId](), Optional[UInt32](), root_r, 1.0, Corners.all(0.0), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )
    for id in [n1, n2, n3]:
        _ = lazy.insert_lazy_resting(
            id, Optional[NodeId](root), Optional[UInt32](rs), r_a, 1.0, Corners.all(0.0), Color.TRANSPARENT(),
            Optional[Transition](), False, 0.0,
        )
    eager.insert(root, NodeSpec(root_r), Mount.Initial)
    for id in [n1, n2, n3]:
        eager.insert(id, NodeSpec(r_a).with_parent(root), Mount.Initial)
    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)

    # 1. store_mut().set(n1, FRAME, B) then land_frame(n1, C): C wins.
    _ = lazy.store_mut().set(n1, prop_FRAME(), r_b)
    _ = eager.store_mut().set(n1, prop_FRAME(), r_b)
    lazy.land_frame(n1, r_c)
    eager.land_frame(n1, r_c)

    # 2. store_mut().set(n2, FRAME, B) then land_frame(n2, A): A wins.
    _ = lazy.store_mut().set(n2, prop_FRAME(), r_b)
    _ = eager.store_mut().set(n2, prop_FRAME(), r_b)
    lazy.land_frame(n2, r_a)
    eager.land_frame(n2, r_a)

    # 3. store_mut().set(n3, FRAME, B) then set_frame(n3, C, INSTANT): C wins.
    _ = lazy.store_mut().set(n3, prop_FRAME(), r_b)
    _ = eager.store_mut().set(n3, prop_FRAME(), r_b)
    lazy.set_frame(n3, r_c, LayoutAnim.INSTANT())
    eager.set_frame(n3, r_c, LayoutAnim.INSTANT())

    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)

    assert_true(lazy.presented(n1).value().rect == r_c)
    assert_true(lazy.presented(n2).value().rect == r_a)
    assert_true(lazy.presented(n3).value().rect == r_c)
    for id in [root, n1, n2, n3]:
        assert_presented_same(lazy.presented(id).value(), eager.presented(id).value())


def test_pixel_scale_change_emits_changed_and_paint_changed_for_resting_nodes() raises:
    var lazy = Scene()
    var eager = Scene()
    lazy.set_pixel_scale(1.5)
    eager.set_pixel_scale(1.5)

    var root = NodeId(1)
    var child = NodeId(2)
    var grand = NodeId(3)
    var root_r = Rect(0.3, 0.7, 300.3, 200.7)
    var child_r = Rect(10.33, 12.66, 120.1, 30.2)
    var grand_r = Rect(4.17, 5.29, 40.3, 14.7)

    var rs = lazy.insert_lazy_resting(
        root, Optional[NodeId](), Optional[UInt32](), root_r, 1.0, Corners.all(0.0), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )
    var cs = lazy.insert_lazy_resting(
        child, Optional[NodeId](root), Optional[UInt32](rs), child_r, 1.0, Corners.all(3.0), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )
    _ = lazy.insert_lazy_resting(
        grand, Optional[NodeId](child), Optional[UInt32](cs), grand_r, 0.9, Corners.all(0.0), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )

    eager.insert(root, NodeSpec(root_r), Mount.Initial)
    eager.insert(child, NodeSpec(child_r).with_parent(root).with_radius(Corners.all(3.0)), Mount.Initial)
    eager.insert(grand, NodeSpec(grand_r).with_parent(child).with_opacity(0.9), Mount.Initial)

    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)
    assert_equal(lazy.materialized_len(), 0)

    # A pixel-scale change must emit the same changed and paint_changed sets as the eager scene,
    # and must not promote resting nodes.
    lazy.set_pixel_scale(1.25)
    eager.set_pixel_scale(1.25)
    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)

    assert_equal(lazy.materialized_len(), 0)
    var lc = lazy.changed()
    var ec = eager.changed()
    assert_equal(len(lc), len(ec))
    for i in range(len(lc)):
        assert_presented_same(lc[i], ec[i])
    var lp = lazy.paint_changed()
    var ep = eager.paint_changed()
    assert_equal(len(lp), len(ep))
    for i in range(len(lp)):
        assert_equal(lp[i].v, ep[i].v)
    for id in [root, child, grand]:
        assert_presented_same(lazy.presented(id).value(), eager.presented(id).value())


def test_set_transition_preserves_prior_insertion_effect_on_resting_node() raises:
    var lazy = Scene()
    var eager = Scene()
    var a = NodeId(1)
    var b_id = NodeId(2)
    var rect = Rect(0.0, 0.0, 80.0, 30.0)
    var scale_tr = Transition.scale(0.9)
    var blur_tr = Transition.blur(8.0)
    var id_tr = Transition.identity()

    _ = lazy.insert_lazy_resting(
        a, Optional[NodeId](), Optional[UInt32](), rect, 1.0, Corners.all(0.0), Color.TRANSPARENT(),
        Optional[Transition](scale_tr), False, 0.0,
    )
    _ = lazy.insert_lazy_resting(
        b_id, Optional[NodeId](), Optional[UInt32](), rect, 1.0, Corners.all(0.0), Color.TRANSPARENT(),
        Optional[Transition](id_tr), False, 0.0,
    )
    eager.insert(a, NodeSpec(rect).with_transition(scale_tr), Mount.Initial)
    eager.insert(b_id, NodeSpec(rect).with_transition(id_tr), Mount.Initial)

    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)
    assert_equal(lazy.materialized_len(), 0)
    assert_true(lazy.presence_scales(a))
    assert_true(eager.presence_scales(a))
    assert_true(not lazy.presence_scales(b_id))

    # Replacing a scale transition with a blur keeps the prior insertion effect, as eager does.
    lazy.set_transition(a, blur_tr)
    eager.set_transition(a, blur_tr)
    assert_equal(lazy.presence_scales(a), eager.presence_scales(a))
    assert_true(lazy.presence_scales(a))

    # Replacing the transition of a LandedIdentity node keeps it without promoting.
    lazy.set_transition(b_id, scale_tr)
    eager.set_transition(b_id, scale_tr)
    assert_equal(lazy.presence_scales(b_id), eager.presence_scales(b_id))
    assert_true(not lazy.presence_scales(b_id))
    assert_equal(lazy.resting_len(), 1)


def test_unmount_resting_subtree_and_shrink_to_live_reclaim_storage_idempotently() raises:
    var scene = Scene()
    var root = NodeId(1)
    var rs = scene.insert_lazy_resting(
        root, Optional[NodeId](), Optional[UInt32](), Rect(0.0, 0.0, 400.0, 400.0), 1.0, Corners.all(0.0),
        Color.TRANSPARENT(), Optional[Transition](), False, 0.0,
    )
    for k in range(400):
        _ = scene.insert_lazy_resting(
            NodeId(UInt64(10 + k)), Optional[NodeId](root), Optional[UInt32](rs),
            Rect(0.0, Float32(k) * 10.0, 100.0, 10.0), 1.0, Corners.all(Float32(k % 7)), Color.TRANSPARENT(),
            Optional[Transition](), False, 0.0,
        )
    _ = scene.frame_at(0.0)
    var peak_bytes = estimated_bytes(scene)

    # Unmount 350 resting children directly, without promoting them.
    for k in range(350):
        scene.unmount(NodeId(UInt64(10 + k)))
    assert_equal(scene.materialized_len(), 0)
    assert_equal(scene.resting_len(), 51)
    var out = scene.frame_at(1.0 / 60.0)
    assert_equal(len(out.exited), 350)

    shrink_to_live(scene)
    var shrunk_bytes = estimated_bytes(scene)
    assert_true(shrunk_bytes < peak_bytes)
    shrink_to_live(scene)
    assert_equal(estimated_bytes(scene), shrunk_bytes)

    # Surviving children are still present, unchanged, after compaction.
    for k in range(350, 400):
        var p = scene.presented(NodeId(UInt64(10 + k)))
        assert_true(Bool(p))
        assert_equal(p.value().rect.y, Float32(k) * 10.0)

    # Unmounting the root unmounts the whole remaining resting subtree.
    scene.unmount(root)
    var out2 = scene.frame_at(2.0 / 60.0)
    assert_equal(len(out2.exited), 51)
    assert_true(scene.is_empty())
    assert_equal(scene.resting_len(), 0)
    shrink_to_live(scene)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
