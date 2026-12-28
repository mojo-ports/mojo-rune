# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/resting/promote_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resting-tier promote tests (promote_tests.rs), ported against the public Scene API.

Deviations (each one is also marked `DEFERRED` where it applies):
- Upstream `promote_resting` takes a resting handle (`SlotRef::Resting`); here `promote_id` takes the
  node id (the logical tier has no `SlotRef`), and the chain is promoted the same way.
- Upstream `promote_and_present_resting_subtree` takes a `PrevActivePose` argument. The Mojo tier has no
  such entry point; `materialize_all_resting` promotes the remaining resting nodes, and the poses are
  checked against an eager scene.
- `promote_work` capacity, `estimated_bytes`, `shrink_to_live` and the inline/spilled chain cap are
  storage-only and have no counterpart (scene.mojo header), so those checks are deferred.
"""
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.transition import Transition
from rune_motion.value import Color, Corners, Rect


def _bits(x: Float32) -> UInt32:
    return x.to_bits[DType.uint32]()


def _rect_bits(r: Rect) -> SIMD[DType.uint32, 4]:
    return SIMD[DType.uint32, 4](_bits(r.x), _bits(r.y), _bits(r.w), _bits(r.h))


def _color_bits(c: Color) -> SIMD[DType.uint32, 4]:
    return SIMD[DType.uint32, 4](_bits(c.r), _bits(c.g), _bits(c.b), _bits(c.a))


def _assert_pose_eq(a: Presented, b: Presented, label: String) raises:
    assert_true(a.node == b.node, label + ": node")
    assert_true(a.parent == b.parent, label + ": parent")
    assert_true(_rect_bits(a.rect) == _rect_bits(b.rect), label + ": rect")
    assert_true(_bits(a.opacity) == _bits(b.opacity), label + ": opacity")
    assert_true(_bits(a.transform.translate.x) == _bits(b.transform.translate.x), label + ": tx")
    assert_true(_bits(a.transform.translate.y) == _bits(b.transform.translate.y), label + ": ty")
    assert_true(_bits(a.transform.scale.x) == _bits(b.transform.scale.x), label + ": sx")
    assert_true(_bits(a.transform.scale.y) == _bits(b.transform.scale.y), label + ": sy")
    assert_true(_bits(a.transform.rotate) == _bits(b.transform.rotate), label + ": rot")
    assert_true(_bits(a.anchor.x) == _bits(b.anchor.x), label + ": ax")
    assert_true(_bits(a.anchor.y) == _bits(b.anchor.y), label + ": ay")
    assert_true(_bits(a.blur) == _bits(b.blur), label + ": blur")
    for k in range(4):
        assert_true(_bits(a.radius.v[k]) == _bits(b.radius.v[k]), label + ": radius")
    assert_true(_color_bits(a.fill) == _color_bits(b.fill), label + ": fill")
    assert_true(a.phase == b.phase, label + ": phase")
    assert_true(a.in_flow == b.in_flow, label + ": in_flow")
    assert_true(_bits(a.draw) == _bits(b.draw), label + ": draw")


def _lazy(
    mut s: Scene, id: NodeId, parent: Optional[NodeId], pslot: Optional[UInt32], frame: Rect, radius: Corners
) -> UInt32:
    return s.insert_lazy_resting(
        id, parent, pslot, frame, 1.0, radius, Color.TRANSPARENT(), Optional[Transition](), False, 0.0
    )


def _eager(mut s: Scene, id: NodeId, parent: Optional[NodeId], frame: Rect, radius: Corners):
    var spec = NodeSpec(frame).with_radius(radius)
    if parent:
        spec = spec^.with_parent(parent.value())
    s.insert(id, spec, Mount.Initial)


def test_promote_resting_matches_eager_for_inline_and_spilled_chains() raises:
    # DEFERRED: the inline (16) vs spilled chain cap is storage-only; depths 1..24 are all exercised.
    var depths = List[Int]()
    depths.append(1)
    depths.append(6)
    depths.append(16)
    depths.append(17)
    depths.append(24)
    for depth in depths:
        var lazy = Scene()
        var eager = Scene()
        lazy.set_pixel_scale(1.5)
        eager.set_pixel_scale(1.5)
        var prev_slot = Optional[UInt32]()
        var chain = List[NodeId]()
        for k in range(1, depth + 1):
            var id = NodeId(UInt64(k))
            var parent = Optional[NodeId]()
            if k > 1:
                parent = Optional[NodeId](NodeId(UInt64(k - 1)))
            var rect = Rect(
                1.25 + Float32(k) * 0.5,
                2.5 + Float32(k) * 0.25,
                200.0 - Float32(k) * 2.0,
                40.0,
            )
            var slot = _lazy(lazy, id, parent, prev_slot, rect, Corners.all(0.0))
            _eager(eager, id, parent, rect, Corners.all(0.0))
            prev_slot = Optional[UInt32](slot)
            chain.append(id)

        # Unrelated resting root stays resting when promoting the deep chain.
        var sibling = NodeId(10000)
        var sib_rect = Rect(50.0, 50.0, 10.0, 10.0)
        _ = _lazy(lazy, sibling, Optional[NodeId](), Optional[UInt32](), sib_rect, Corners.all(0.0))
        _eager(eager, sibling, Optional[NodeId](), sib_rect, Corners.all(0.0))

        _ = lazy.frame_at(0.0)
        _ = eager.frame_at(0.0)
        assert_equal(lazy.resting_len(), depth + 1)
        assert_equal(lazy.materialized_len(), 0)

        var leaf = NodeId(UInt64(depth))
        var promoted = lazy.promote_id(leaf)
        assert_true(Bool(promoted), "leaf must be resting-tracked")
        assert_equal(lazy.resting_len(), 1)
        assert_equal(lazy.materialized_len(), depth)
        assert_true(lazy.is_resting(sibling))
        for id in chain:
            assert_false(lazy.is_resting(id), "depth=" + String(depth) + " must be active")
            assert_true(
                lazy.exact_x_f64(id).value().to_bits[DType.uint64]()
                == eager.exact_x_f64(id).value().to_bits[DType.uint64](),
                "exact_x_f64",
            )
            assert_true(
                lazy.exact_y_f64(id).value().to_bits[DType.uint64]()
                == eager.exact_y_f64(id).value().to_bits[DType.uint64](),
                "exact_y_f64",
            )
            _assert_pose_eq(lazy.presented(id).value(), eager.presented(id).value(), "depth=" + String(depth))


def test_promote_and_present_resting_subtree_preserves_bfs_order_and_poses_past_inline_cap() raises:
    var shapes = List[Int]()  # pairs of (children, per_child)
    shapes.append(3)
    shapes.append(1)
    shapes.append(4)
    shapes.append(3)
    shapes.append(6)
    shapes.append(3)
    shapes.append(8)
    shapes.append(3)
    for si in range(0, len(shapes), 2):
        var children = shapes[si]
        var per_child = shapes[si + 1]
        var lazy = Scene()
        var eager = Scene()
        lazy.set_pixel_scale(1.5)
        eager.set_pixel_scale(1.5)
        var root = NodeId(1)
        var root_rect = Rect(4.0, 8.0, 400.0, 300.0)
        var root_slot = _lazy(lazy, root, Optional[NodeId](), Optional[UInt32](), root_rect, Corners.all(0.0))
        _eager(eager, root, Optional[NodeId](), root_rect, Corners.all(0.0))
        var expected_children = List[NodeId]()
        var expected_grand = List[NodeId]()
        for c in range(children):
            var cid = NodeId(UInt64(100 + c))
            var crect = Rect(10.0 + Float32(c) * 5.0, 12.0 + Float32(c) * 3.0, 80.0, 40.0)
            var cslot = _lazy(lazy, cid, Optional[NodeId](root), Optional[UInt32](root_slot), crect, Corners.all(0.0))
            _eager(eager, cid, Optional[NodeId](root), crect, Corners.all(0.0))
            expected_children.append(cid)
            for g in range(per_child):
                var gid = NodeId(UInt64(10000 + c * per_child + g))
                var grect = Rect(2.0 + Float32(g) * 4.0, 3.0, 16.0, 12.0)
                _ = _lazy(lazy, gid, Optional[NodeId](cid), Optional[UInt32](cslot), grect, Corners.all(0.0))
                _eager(eager, gid, Optional[NodeId](cid), grect, Corners.all(0.0))
                expected_grand.append(gid)

        var expected_bfs = List[NodeId]()
        for id in expected_children:
            expected_bfs.append(id)
        for id in expected_grand:
            expected_bfs.append(id)
        _ = lazy.frame_at(0.0)
        _ = eager.frame_at(0.0)

        var promoted = lazy.promote_id(root)
        assert_true(Bool(promoted))
        assert_equal(lazy.resting_len(), len(expected_bfs))

        lazy.materialize_all_resting()
        assert_equal(lazy.resting_len(), 0)
        for id in expected_bfs:
            assert_false(lazy.is_resting(id))

        # `materialize_all_resting` is silent (no `changed` entries); the next present
        # emits the promoted subtree, and its poses equal eager.
        _ = lazy.frame_at(1.0 / 60.0)
        _ = eager.frame_at(1.0 / 60.0)
        for id in expected_bfs:
            _assert_pose_eq(
                lazy.presented(id).value(),
                eager.presented(id).value(),
                "subtree (" + String(children) + ", " + String(per_child) + ") node " + String(id.v),
            )
        # DEFERRED: BFS emit order of `promote_and_present_resting_subtree` (no Mojo entry point).
        # Calling again with no remaining resting children is a no-op.
        assert_equal(lazy.resting_len(), 0)


def test_promote_and_present_resting_subtree_reuses_work_queue_and_trims_on_shrink_to_live() raises:
    # DEFERRED: `promote_work` reuse / capacity, `estimated_bytes` and `shrink_to_live` checks
    # (storage-only, no counterpart). The promotion of both subtrees is kept.
    var scene = Scene()
    var slot_a = _mount_subtree(scene, 1)
    var slot_b = _mount_subtree(scene, 1000)
    _ = scene.frame_at(0.0)
    assert_equal(scene.resting_len(), 62)

    var active_a = scene.promote_id(NodeId(1))
    assert_true(Bool(active_a))
    scene.materialize_all_resting()
    assert_equal(scene.resting_len(), 0)
    _ = scene.frame_at(1.0 / 60.0)

    var active_b = scene.promote_id(NodeId(1000))
    assert_true(Bool(active_b))
    scene.materialize_all_resting()
    assert_equal(scene.resting_len(), 0)
    _ = scene.frame_at(2.0 / 60.0)
    assert_true(slot_a != slot_b)


def _mount_subtree(mut scene: Scene, base: UInt64) -> UInt32:
    var root = NodeId(base)
    var root_slot = _lazy(
        scene, root, Optional[NodeId](), Optional[UInt32](), Rect(0.0, 0.0, 300.0, 200.0), Corners.all(0.0)
    )
    for c in range(6):
        var cid = NodeId(base + 1 + UInt64(c))
        var cslot = _lazy(
            scene, cid, Optional[NodeId](root), Optional[UInt32](root_slot),
            Rect(4.0, Float32(c) * 20.0, 200.0, 18.0), Corners.all(0.0),
        )
        for g in range(4):
            var gid = NodeId(base + 100 + UInt64(c) * 4 + UInt64(g))
            _ = _lazy(
                scene, gid, Optional[NodeId](cid), Optional[UInt32](cslot),
                Rect(Float32(g) * 16.0, 2.0, 12.0, 12.0), Corners.all(0.0),
            )
    return root_slot


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
