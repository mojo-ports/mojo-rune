# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/resting/present_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resting-tier present tests (present_tests.rs), ported against the public Scene API.

Deviations (each one is also marked `DEFERRED` where it applies):
- `changed_snapshot_limit` is not ported (scene.mojo header), so the capped `changed` snapshots,
  `changed_ids`, `changed_snapshots_truncated` and `set_changed_snapshot_limit` checks are deferred.
- Storage-only checks (`resting.bfs_queue` / `batch_queue` / `pending_frames` capacity, `slots_reordered`,
  `shrink_to_live`, `estimated_bytes`, `out` capacity) have no counterpart in the logical resting tier.
- The `Presented` bit comparison is the same field-by-field check as upstream `assert_presented_bits_eq`.
"""
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_motion.curve import Anim
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.tokens import SMOOTH
from rune_motion.trace import Intent, flags
from rune_motion.transition import Transition
from rune_motion.value import Color, Corners, F32, Rect, Vec2


def _bits(x: Float32) -> UInt32:
    return x.to_bits[DType.uint32]()


def _rect_bits(r: Rect) -> SIMD[DType.uint32, 4]:
    return SIMD[DType.uint32, 4](_bits(r.x), _bits(r.y), _bits(r.w), _bits(r.h))


def _color_bits(c: Color) -> SIMD[DType.uint32, 4]:
    return SIMD[DType.uint32, 4](_bits(c.r), _bits(c.g), _bits(c.b), _bits(c.a))


def _assert_pres_bits_eq(a: Presented, b: Presented, label: String) raises:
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
    assert_true(a.flags == b.flags, label + ": flags")
    assert_true(_bits(a.draw) == _bits(b.draw), label + ": draw")


def _ids_of(changed: List[Presented]) -> List[UInt64]:
    var out = List[UInt64]()
    for p in changed:
        out.append(p.node.v)
    return out^


def _nids(ids: List[NodeId]) -> List[UInt64]:
    var out = List[UInt64]()
    for id in ids:
        out.append(id.v)
    return out^


def _assert_u64s(actual: List[UInt64], expected: List[UInt64], label: String) raises:
    assert_equal(len(actual), len(expected), label + ": len")
    for k in range(len(expected)):
        assert_equal(actual[k], expected[k], label + ": at " + String(k))


def _contains(ids: List[UInt64], v: UInt64) -> Bool:
    for x in ids:
        if x == v:
            return True
    return False


def _assert_opt_rect_eq(a: Optional[Rect], b: Optional[Rect], label: String) raises:
    assert_equal(Bool(a), Bool(b), label + ": presence")
    if a and b:
        assert_true(_rect_bits(a.value()) == _rect_bits(b.value()), label)


def _assert_scene_pose_eq(lazy: Scene, eager: Scene, ids: List[NodeId], label: String) raises:
    for id in ids:
        _assert_pres_bits_eq(
            lazy.presented(id).value(), eager.presented(id).value(), label + ": node " + String(id.v)
        )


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


def test_newly_mounted_resting_subtree_under_pending_parent_skips_emit_and_matches_pose() raises:
    var lazy = Scene()
    var eager = Scene()
    lazy.set_pixel_scale(1.5)
    eager.set_pixel_scale(1.5)

    var root = NodeId(1)
    var existing = NodeId(2)
    var pre_branch = NodeId(3)
    var new_branch = NodeId(4)
    var root_r0 = Rect(0.0, 0.0, 400.0, 200.0)
    var existing_r = Rect(8.0, 12.0, 120.0, 24.0)
    var root_slot = _lazy(lazy, root, Optional[NodeId](), Optional[UInt32](), root_r0, Corners.all(0.0))
    _ = _lazy(lazy, existing, Optional[NodeId](root), Optional[UInt32](root_slot), existing_r, Corners.all(0.0))
    _eager(eager, root, Optional[NodeId](), root_r0, Corners.all(0.0))
    _eager(eager, existing, Optional[NodeId](root), existing_r, Corners.all(0.0))

    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)
    assert_equal(lazy.materialized_len(), 0)

    # Mount one resting child before `set_frame(root, ...)` and a 32-leaf subtree after it so
    # both call orders skip cascade emission while still receiving `REST_ANCESTOR_PRESENTED`.
    var pre_r = Rect(8.0, 44.0, 100.0, 20.0)
    _ = _lazy(lazy, pre_branch, Optional[NodeId](root), Optional[UInt32](root_slot), pre_r, Corners.all(0.0))
    _eager(eager, pre_branch, Optional[NodeId](root), pre_r, Corners.all(0.0))

    var root_r1 = Rect(24.0, 16.0, 400.0, 640.0)
    lazy.set_frame(root, root_r1, LayoutAnim.INSTANT())
    eager.set_frame(root, root_r1, LayoutAnim.INSTANT())

    var branch_r = Rect(10.0, 80.0, 360.0, 520.0)
    var branch_slot = _lazy(
        lazy, new_branch, Optional[NodeId](root), Optional[UInt32](root_slot), branch_r, Corners.all(4.0)
    )
    _eager(eager, new_branch, Optional[NodeId](root), branch_r, Corners.all(4.0))
    var leaves = List[NodeId]()
    for k in range(32):
        var id = NodeId(UInt64(100 + k))
        var r = Rect(4.0, Float32(k) * 16.0, 320.0, 14.0)
        _ = _lazy(lazy, id, Optional[NodeId](new_branch), Optional[UInt32](branch_slot), r, Corners.all(0.0))
        _eager(eager, id, Optional[NodeId](new_branch), r, Corners.all(0.0))
        leaves.append(id)

    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)

    assert_equal(lazy.materialized_len(), 0)
    _assert_u64s(_ids_of(lazy.changed()), [root.v, existing.v], "changed ids")
    _assert_u64s(_nids(lazy.paint_changed()), [root.v, existing.v], "paint_changed ids")
    # DEFERRED: `resting.bfs_queue.capacity() < 32` (storage-only, no logical-tier counterpart).

    var all = List[NodeId]()
    all.append(root)
    all.append(existing)
    all.append(pre_branch)
    all.append(new_branch)
    for id in leaves:
        all.append(id)
    _assert_scene_pose_eq(lazy, eager, all, "frame1")
    assert_true((lazy.presented(pre_branch).value().flags & flags.ANCESTOR_ANIMATED) != 0)
    assert_true((lazy.presented(new_branch).value().flags & flags.ANCESTOR_ANIMATED) != 0)

    # Once presented, a subsequent parent move emits the now-established subtree identically.
    var root_r2 = Rect(48.0, 16.0, 400.0, 640.0)
    lazy.set_frame(root, root_r2, LayoutAnim.INSTANT())
    eager.set_frame(root, root_r2, LayoutAnim.INSTANT())
    _ = lazy.frame_at(2.0 / 60.0)
    _ = eager.frame_at(2.0 / 60.0)

    var lc = lazy.changed()
    var ec = eager.changed()
    assert_equal(len(lc), len(ec), "frame2: changed len")
    for k in range(len(lc)):
        _assert_pres_bits_eq(lc[k], ec[k], "frame2")
    _assert_u64s(_nids(lazy.paint_changed()), _nids(eager.paint_changed()), "frame2: paint_changed")


def test_active_size_only_cascade_skips_new_resting_while_emitting_enter_and_animated_layout() raises:
    var lazy = Scene()
    var eager = Scene()

    var root = NodeId(1)
    var existing = NodeId(2)
    var mover = NodeId(3)
    var new_branch = NodeId(4)
    var entering = NodeId(5)
    var root_r0 = Rect(12.0, 16.0, 400.0, 200.0)
    var existing_r = Rect(8.0, 8.0, 80.0, 20.0)
    var mover_r0 = Rect(8.0, 36.0, 80.0, 20.0)

    lazy.insert(root, NodeSpec(root_r0), Mount.Initial)
    eager.insert(root, NodeSpec(root_r0), Mount.Initial)
    _ = _lazy(lazy, existing, Optional[NodeId](root), Optional[UInt32](), existing_r, Corners.all(0.0))
    _ = _lazy(lazy, mover, Optional[NodeId](root), Optional[UInt32](), mover_r0, Corners.all(0.0))
    _eager(eager, existing, Optional[NodeId](root), existing_r, Corners.all(0.0))
    _eager(eager, mover, Optional[NodeId](root), mover_r0, Corners.all(0.0))

    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)

    var root_r1 = Rect(12.0, 16.0, 560.0, 320.0)
    var mover_r1 = Rect(140.0, 36.0, 80.0, 20.0)
    var branch_r = Rect(8.0, 72.0, 200.0, 100.0)
    var enter_r = Rect(220.0, 72.0, 80.0, 24.0)

    lazy.set_frame(root, root_r1, LayoutAnim.INSTANT())
    eager.set_frame(root, root_r1, LayoutAnim.INSTANT())
    lazy.set_frame(mover, mover_r1, LayoutAnim.from_spring(SMOOTH()))
    eager.set_frame(mover, mover_r1, LayoutAnim.from_spring(SMOOTH()))
    lazy.insert(entering, NodeSpec(enter_r).with_parent(root).with_transition(Transition.opacity()), Mount.Animated)
    eager.insert(entering, NodeSpec(enter_r).with_parent(root).with_transition(Transition.opacity()), Mount.Animated)

    var branch_slot = _lazy(lazy, new_branch, Optional[NodeId](root), Optional[UInt32](), branch_r, Corners.all(0.0))
    _eager(eager, new_branch, Optional[NodeId](root), branch_r, Corners.all(0.0))
    var leaves = List[NodeId]()
    for k in range(8):
        var id = NodeId(UInt64(200 + k))
        var r = Rect(2.0, Float32(k) * 12.0, 120.0, 10.0)
        _ = _lazy(lazy, id, Optional[NodeId](new_branch), Optional[UInt32](branch_slot), r, Corners.all(0.0))
        _eager(eager, id, Optional[NodeId](new_branch), r, Corners.all(0.0))
        leaves.append(id)

    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)

    assert_true(lazy.is_resting(new_branch))
    var changed = _ids_of(lazy.changed())
    var paint = _nids(lazy.paint_changed())
    assert_false(_contains(changed, new_branch.v))
    assert_false(_contains(paint, new_branch.v))
    for leaf in leaves:
        assert_true(lazy.is_resting(leaf))
        assert_false(_contains(changed, leaf.v))
        assert_false(_contains(paint, leaf.v))
    for required in [root, mover, entering]:
        assert_true(_contains(changed, required.v), "node must still emit in changed()")
        assert_true(_contains(paint, required.v), "node must still emit in paint_changed()")

    var all = List[NodeId]()
    for id in [root, existing, mover, new_branch, entering]:
        all.append(id)
    for id in leaves:
        all.append(id)
    _assert_scene_pose_eq(lazy, eager, all, "mixed")


def test_active_parent_instant_shift_keeps_resting_descendants_unpromoted_with_eager_parity() raises:
    var lazy = Scene()
    var eager = Scene()
    lazy.set_pixel_scale(1.5)
    eager.set_pixel_scale(1.5)

    var root = NodeId(1)
    var a = NodeId(2)
    var b = NodeId(3)
    var a_c1 = NodeId(4)
    var a_c2 = NodeId(5)
    var a_g1 = NodeId(6)
    var ids = List[NodeId]()
    for id in [root, a, b, a_c1, a_c2, a_g1]:
        ids.append(id)
    var root_r = Rect(0.0, 0.0, 500.0, 300.0)
    var a0 = Rect(10.0, 10.0, 160.0, 80.0)
    var b0 = Rect(200.0, 10.0, 160.0, 80.0)
    var c1_0 = Rect(8.0, 8.0, 80.0, 20.0)
    var c2_0 = Rect(8.0, 36.0, 80.0, 20.0)
    var g1_0 = Rect(4.0, 4.0, 24.0, 12.0)

    lazy.insert(root, NodeSpec(root_r), Mount.Initial)
    eager.insert(root, NodeSpec(root_r), Mount.Initial)
    lazy.insert(a, NodeSpec(a0).with_parent(root), Mount.Initial)
    eager.insert(a, NodeSpec(a0).with_parent(root), Mount.Initial)
    lazy.insert(b, NodeSpec(b0).with_parent(root), Mount.Initial)
    eager.insert(b, NodeSpec(b0).with_parent(root), Mount.Initial)
    var c1_slot = _lazy(lazy, a_c1, Optional[NodeId](a), Optional[UInt32](), c1_0, Corners.all(0.0))
    _ = _lazy(lazy, a_c2, Optional[NodeId](a), Optional[UInt32](), c2_0, Corners.all(2.0))
    _ = _lazy(lazy, a_g1, Optional[NodeId](a_c1), Optional[UInt32](c1_slot), g1_0, Corners.all(0.0))
    _eager(eager, a_c1, Optional[NodeId](a), c1_0, Corners.all(0.0))
    _eager(eager, a_c2, Optional[NodeId](a), c2_0, Corners.all(2.0))
    _eager(eager, a_g1, Optional[NodeId](a_c1), g1_0, Corners.all(0.0))

    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)
    assert_equal(lazy.materialized_len(), 3)
    assert_equal(lazy.resting_len(), 3)

    # 1. Instant `land_frame` origin shift keeps all resting descendants unpromoted in BFS order.
    var a1 = Rect(42.25, 10.0, 160.0, 80.0)
    var b1 = Rect(230.0, 10.0, 160.0, 80.0)
    lazy.land_frame(a, a1)
    lazy.land_frame(b, b1)
    _ = lazy.frame_at(1.0 / 60.0)
    eager.land_frame(a, a1)
    eager.land_frame(b, b1)
    _ = eager.frame_at(1.0 / 60.0)
    assert_equal(lazy.materialized_len(), 3)
    assert_equal(lazy.resting_len(), 3)
    _assert_u64s(_ids_of(lazy.changed()), [a.v, b.v, a_c1.v, a_c2.v, a_g1.v], "land-frame-shift order")
    _assert_u64s(_nids(lazy.paint_changed()), [a.v, b.v, a_c1.v, a_c2.v, a_g1.v], "land-frame-shift paint")
    _assert_parity(lazy, eager, ids, "land-frame-shift")

    # 2. Counter-sliding active parent (+10) and resting child (-10) omits stationary grandchild.
    lazy.set_frame(a, Rect(52.25, 10.0, 160.0, 80.0), LayoutAnim.INSTANT())
    lazy.set_frame(a_c1, Rect(-2.0, 8.0, 80.0, 20.0), LayoutAnim.INSTANT())
    _ = lazy.frame_at(2.0 / 60.0)
    eager.set_frame(a, Rect(52.25, 10.0, 160.0, 80.0), LayoutAnim.INSTANT())
    eager.set_frame(a_c1, Rect(-2.0, 8.0, 80.0, 20.0), LayoutAnim.INSTANT())
    _ = eager.frame_at(2.0 / 60.0)
    assert_equal(lazy.materialized_len(), 3)
    assert_equal(lazy.resting_len(), 3)
    _assert_u64s(_nids(lazy.paint_changed()), [a.v, a_c1.v, a_c2.v], "counter-slide paint")
    _assert_parity(lazy, eager, ids, "counter-slide")

    # 3. Post-frame `land_frame` + `present()` preserves `ANCESTOR_ANIMATED` and opacity intent.
    lazy.animate(a, prop_OPACITY(), F32(0.5), Anim.from_spring(SMOOTH()))
    _ = lazy.frame_at(3.0 / 60.0)
    lazy.land_frame(a, Rect(60.0, 12.0, 160.0, 80.0))
    lazy.present()
    eager.animate(a, prop_OPACITY(), F32(0.5), Anim.from_spring(SMOOTH()))
    _ = eager.frame_at(3.0 / 60.0)
    eager.land_frame(a, Rect(60.0, 12.0, 160.0, 80.0))
    eager.present()
    assert_equal(lazy.materialized_len(), 3)
    assert_equal(lazy.resting_len(), 3)
    var c1_flags = lazy.presented(a_c1).value().flags
    assert_true((c1_flags & flags.ANCESTOR_ANIMATED) != 0)
    assert_true(((c1_flags >> 16) & Intent.OPACITY) != 0)
    _assert_parity(lazy, eager, ids, "post-frame-present")

    # 4. Child later starts an animated layout spring and promotes cleanly with its grandchild.
    lazy.set_frame(a_c1, Rect(30.0, 8.0, 80.0, 20.0), LayoutAnim.from_spring(SMOOTH()))
    _ = lazy.frame_at(4.0 / 60.0)
    eager.set_frame(a_c1, Rect(30.0, 8.0, 80.0, 20.0), LayoutAnim.from_spring(SMOOTH()))
    _ = eager.frame_at(4.0 / 60.0)
    assert_false(lazy.is_resting(a_c1))
    assert_false(lazy.is_resting(a_g1))
    assert_true(lazy.is_resting(a_c2))
    _assert_parity(lazy, eager, ids, "child-spring-after-shift")

    # 5. An `origin_moving` spring on the active parent still promotes its remaining resting child.
    lazy.set_frame(a, Rect(100.0, 10.0, 160.0, 80.0), LayoutAnim.from_spring(SMOOTH()))
    _ = lazy.frame_at(5.0 / 60.0)
    eager.set_frame(a, Rect(100.0, 10.0, 160.0, 80.0), LayoutAnim.from_spring(SMOOTH()))
    _ = eager.frame_at(5.0 / 60.0)
    assert_false(lazy.is_resting(a_c2))
    _assert_parity(lazy, eager, ids, "parent-origin-spring")


def _assert_parity(lazy: Scene, eager: Scene, ids: List[NodeId], label: String) raises:
    var lc = lazy.changed()
    var ec = eager.changed()
    assert_equal(len(lc), len(ec), label + ": changed len")
    for k in range(len(lc)):
        _assert_pres_bits_eq(lc[k], ec[k], label)
    _assert_u64s(_nids(lazy.paint_changed()), _nids(eager.paint_changed()), label + ": paint_changed")
    for id in ids:
        var tag = label + ": node " + String(id.v)
        _assert_pres_bits_eq(lazy.presented(id).value(), eager.presented(id).value(), tag)
        _assert_opt_rect_eq(lazy.exact_rect(id), eager.exact_rect(id), tag + " exact_rect")
        _assert_opt_f64_eq(lazy.exact_x_f64(id), eager.exact_x_f64(id), tag + " exact_x_f64")
        _assert_opt_f64_eq(lazy.exact_y_f64(id), eager.exact_y_f64(id), tag + " exact_y_f64")
        _assert_opt_rect_eq(lazy.rest(id), eager.rest(id), tag + " rest")
        _assert_opt_rect_eq(lazy.exact_rest(id), eager.exact_rest(id), tag + " exact_rest")


def _assert_opt_f64_eq(a: Optional[Float64], b: Optional[Float64], label: String) raises:
    assert_equal(Bool(a), Bool(b), label + ": presence")
    if a and b:
        assert_true(a.value().to_bits[DType.uint64]() == b.value().to_bits[DType.uint64](), label)


def test_parent_batched_resting_bfs_matches_eager_deep_leaves_pending_and_reordered() raises:
    var lazy = Scene()
    var eager = Scene()
    lazy.set_pixel_scale(1.5)
    eager.set_pixel_scale(1.5)

    var root = NodeId(1)
    var root_r = Rect(0.0, 0.0, 800.0, 600.0)
    _ = _lazy(lazy, root, Optional[NodeId](), Optional[UInt32](), root_r, Corners.all(0.0))
    _eager(eager, root, Optional[NodeId](), root_r, Corners.all(0.0))

    var all_ids = List[NodeId]()
    all_ids.append(root)
    var containers = List[NodeId]()
    var first_leaves = List[NodeId]()
    var next_id: UInt64 = 2
    for c in range(4):
        var cid = NodeId(next_id)
        next_id += 1
        var cr = Rect(8.0 + Float32(c) * 190.0, 12.0, 180.0, 400.0)
        var cslot = _lazy(lazy, cid, Optional[NodeId](root), Optional[UInt32](), cr, Corners.all(2.0))
        _eager(eager, cid, Optional[NodeId](root), cr, Corners.all(2.0))
        all_ids.append(cid)
        containers.append(cid)

        for l in range(8):
            var lid = NodeId(next_id)
            next_id += 1
            var lr = Rect(4.0, Float32(l) * 28.0, 160.0, 22.0)
            var lslot = _lazy(lazy, lid, Optional[NodeId](cid), Optional[UInt32](cslot), lr, Corners.all(0.0))
            _eager(eager, lid, Optional[NodeId](cid), lr, Corners.all(0.0))
            all_ids.append(lid)
            if l == 0:
                first_leaves.append(lid)
            if l < 2:
                var gid = NodeId(next_id)
                next_id += 1
                var gr = Rect(2.0, 2.0, 40.0, 14.0)
                _ = _lazy(lazy, gid, Optional[NodeId](lid), Optional[UInt32](lslot), gr, Corners.all(0.0))
                _eager(eager, gid, Optional[NodeId](lid), gr, Corners.all(0.0))
                all_ids.append(gid)

    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)
    assert_equal(lazy.materialized_len(), 0)

    # 1. Fast path 1 (single pending root) with size-only root, shifted container, and
    #    non-roundtripping edge frame on a leaf.
    var edge_rect = Rect(1000.1, 0.0, 0.0001, 20.0)
    lazy.set_frame(root, Rect(0.0, 0.0, 840.0, 600.0), LayoutAnim.INSTANT())
    eager.set_frame(root, Rect(0.0, 0.0, 840.0, 600.0), LayoutAnim.INSTANT())
    lazy.set_frame(containers[1], Rect(210.0, 12.0, 180.0, 400.0), LayoutAnim.INSTANT())
    eager.set_frame(containers[1], Rect(210.0, 12.0, 180.0, 400.0), LayoutAnim.INSTANT())
    lazy.set_frame(first_leaves[2], edge_rect, LayoutAnim.INSTANT())
    eager.set_frame(first_leaves[2], edge_rect, LayoutAnim.INSTANT())
    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)
    # DEFERRED: `resting.bfs_queue` / `batch_queue` capacity checks (storage-only, no counterpart).
    _assert_exact(lazy, eager, all_ids, "fast-path-1")

    # 2. Fast path 2 (multiple sibling roots sharing one parent, monotonic slots).
    lazy.set_frame(containers[3], Rect(590.0, 20.0, 180.0, 400.0), LayoutAnim.INSTANT())
    eager.set_frame(containers[3], Rect(590.0, 20.0, 180.0, 400.0), LayoutAnim.INSTANT())
    lazy.set_frame(containers[0], Rect(16.0, 12.0, 180.0, 400.0), LayoutAnim.INSTANT())
    eager.set_frame(containers[0], Rect(16.0, 12.0, 180.0, 400.0), LayoutAnim.INSTANT())
    _ = lazy.frame_at(2.0 / 60.0)
    _ = eager.frame_at(2.0 / 60.0)
    _assert_exact(lazy, eager, all_ids, "fast-path-2-monotonic")

    # 3. Fast path 2 with `slots_reordered == true` (recycle container 0's slot at tail).
    # DEFERRED: `resting.slots_reordered` flag checks (internal, no counterpart).
    var removed = containers[0]
    var removed_set = List[NodeId]()
    for id in all_ids:
        if id.v >= removed.v and id.v < containers[1].v:
            removed_set.append(id)
    lazy.unmount(removed)
    eager.unmount(removed)
    var kept = List[NodeId]()
    for id in all_ids:
        var drop = False
        for r in removed_set:
            if r.v == id.v:
                drop = True
        if not drop:
            kept.append(id)
    all_ids = kept^
    var tail_id = NodeId(next_id)
    next_id += 1
    var tail_r = Rect(780.0, 12.0, 120.0, 200.0)
    _ = _lazy(lazy, tail_id, Optional[NodeId](root), Optional[UInt32](), tail_r, Corners.all(0.0))
    _eager(eager, tail_id, Optional[NodeId](root), tail_r, Corners.all(0.0))
    all_ids.append(tail_id)
    _ = lazy.frame_at(3.0 / 60.0)
    _ = eager.frame_at(3.0 / 60.0)

    lazy.set_frame(tail_id, Rect(790.0, 16.0, 120.0, 200.0), LayoutAnim.INSTANT())
    eager.set_frame(tail_id, Rect(790.0, 16.0, 120.0, 200.0), LayoutAnim.INSTANT())
    lazy.set_frame(containers[2], Rect(400.0, 24.0, 180.0, 400.0), LayoutAnim.INSTANT())
    eager.set_frame(containers[2], Rect(400.0, 24.0, 180.0, 400.0), LayoutAnim.INSTANT())
    _ = lazy.frame_at(4.0 / 60.0)
    _ = eager.frame_at(4.0 / 60.0)
    _assert_exact(lazy, eager, all_ids, "fast-path-2-reordered")
    # DEFERRED: `shrink_to_live` checks on `batch_queue` / `pending_frames` (no counterpart).


def _assert_exact(lazy: Scene, eager: Scene, ids: List[NodeId], label: String) raises:
    # No limit is set on these builds, so no ids are recorded and nothing is truncated.
    assert_equal(len(lazy.changed_ids()), 0, label + ": changed_ids empty")
    assert_false(lazy.changed_snapshots_truncated(), label + ": not truncated")
    var lc = lazy.changed()
    var ec = eager.changed()
    assert_equal(len(lc), len(ec), label + ": changed len")
    for k in range(len(lc)):
        _assert_pres_bits_eq(lc[k], ec[k], label)
    _assert_u64s(_nids(lazy.paint_changed()), _nids(eager.paint_changed()), label + ": paint_changed")
    for id in ids:
        _assert_pres_bits_eq(lazy.presented(id).value(), eager.presented(id).value(), label + ": presented")


def test_present_mixed_sparse_tail_batching_matches_eager_and_capped_bfs() raises:
    # Deep resting forest under two active parents (`a1` with `Intent::OPACITY`, `a2` with no
    # intent) plus a third resting branch with pending frames and newly mounted children.
    var eager = Scene()
    var mix_u = Scene()
    eager.set_pixel_scale(1.052_083_4)
    mix_u.set_pixel_scale(1.052_083_4)
    var ids = List[NodeId]()
    _ = _build_tail(eager, True, ids)
    var unused = List[NodeId]()
    var b0_eager = _build_tail(mix_u, False, unused)

    # Mount a fresh unpresented resting child beneath `NodeId(10)` (first child of `a1`),
    # animate `a1` opacity (cascades `Intent::OPACITY`), move `a1`, and counter-slide `NodeId(10)`.
    var new_id = NodeId(999)
    _eager(eager, new_id, Optional[NodeId](NodeId(10)), Rect(1.0, 2.0, 10.0, 10.0), Corners.all(0.0))
    _ = _lazy(
        mix_u, new_id, Optional[NodeId](NodeId(10)), Optional[UInt32](b0_eager),
        Rect(1.0, 2.0, 10.0, 10.0), Corners.all(0.0),
    )
    # DEFERRED: the capped (`changed_snapshot_limit = 4`) variant of this build and its checks.

    eager.animate(NodeId(2), prop_OPACITY(), F32(0.4), Anim.from_spring(SMOOTH()))
    eager.land_frame(NodeId(2), Rect(22.0, 10.0, 300.0, 500.0))
    eager.land_frame(NodeId(10), Rect(-8.0, 0.0, 200.0, 24.0))  # counter-slides +12 -> -12
    eager.land_frame(NodeId(12), Rect(3.0, 1.0, 5.0, 10.0))  # deep pending frame in tail
    eager.land_frame(NodeId(3), Rect(330.0, 10.0, 300.0, 500.0))
    _ = eager.frame_at(1.0 / 60.0)
    mix_u.animate(NodeId(2), prop_OPACITY(), F32(0.4), Anim.from_spring(SMOOTH()))
    mix_u.land_frame(NodeId(2), Rect(22.0, 10.0, 300.0, 500.0))
    mix_u.land_frame(NodeId(10), Rect(-8.0, 0.0, 200.0, 24.0))
    mix_u.land_frame(NodeId(12), Rect(3.0, 1.0, 5.0, 10.0))
    mix_u.land_frame(NodeId(3), Rect(330.0, 10.0, 300.0, 500.0))
    _ = mix_u.frame_at(1.0 / 60.0)

    assert_true(mix_u.is_resting(NodeId(10)))
    assert_true(mix_u.is_resting(NodeId(12)))
    assert_true(mix_u.is_resting(new_id))
    # DEFERRED: `resting.batch_queue.capacity() > 0` (mixed tail batch handoff, storage-only).

    # `insert_lazy_resting` skips emitting newly mounted (unpresented) nodes on their first frame,
    # adopting them in O(1), whereas `eager.insert` emits `new_id`.
    var mu_changed = mix_u.changed()
    var mu_paint = _nids(mix_u.paint_changed())
    for p in mu_changed:
        assert_true(p.node != new_id, "new lazy node must not be emitted")
    assert_false(_contains(mu_paint, new_id.v))

    var ec_all = eager.changed()
    var exp_changed = List[Presented]()
    for p in ec_all:
        if p.node != new_id:
            exp_changed.append(p.copy())
    var exp_paint = List[UInt64]()
    for id in _nids(eager.paint_changed()):
        if id != new_id.v:
            exp_paint.append(id)
    assert_equal(len(ec_all), 83)
    assert_equal(len(exp_changed), 82)
    assert_equal(len(mu_changed), 82)
    for k in range(len(mu_changed)):
        _assert_pres_bits_eq(mu_changed[k], exp_changed[k], "mixed-tail-unbounded")
    _assert_u64s(_nids(mix_u.paint_changed()), exp_paint, "mixed-tail paint")

    # Deep grandchild under `a1` must retain `Intent::OPACITY`; grandchild under `a2` must not.
    var a1_deep = _find_changed(mix_u, NodeId(12))
    assert_true(((a1_deep.flags >> 16) & Intent.OPACITY) != 0)
    var a2_deep = _find_changed(mix_u, NodeId(52))
    assert_true(((a2_deep.flags >> 16) & Intent.OPACITY) == 0)

    var all = List[NodeId]()
    for id in ids:
        all.append(id)
    all.append(new_id)
    for id in all:
        _assert_pres_bits_eq(mix_u.presented(id).value(), eager.presented(id).value(), "pose-u")

    # Second frame: size-only change on `a1` keeps `paint_changed` free of unmoved descendants.
    eager.land_frame(NodeId(2), Rect(22.0, 10.0, 310.0, 500.0))
    _ = eager.frame_at(2.0 / 60.0)
    mix_u.land_frame(NodeId(2), Rect(22.0, 10.0, 310.0, 500.0))
    _ = mix_u.frame_at(2.0 / 60.0)
    assert_equal(len(mix_u.changed()), len(eager.changed()))
    _assert_u64s(_nids(mix_u.paint_changed()), _nids(eager.paint_changed()), "frame2 paint")


def _find_changed(s: Scene, id: NodeId) raises -> Presented:
    for p in s.changed():
        if p.node == id:
            return p.copy()
    raise Error("node not in changed(): " + String(id.v))


def _build_tail(mut s: Scene, eager: Bool, mut ids: List[NodeId]) raises -> UInt32:
    """Builds the shared tail forest. Returns the slot of `NodeId(10)` (0 when eager)."""
    var r = NodeId(1)
    var a1 = NodeId(2)
    var a2 = NodeId(3)
    s.insert(r, NodeSpec(Rect(0.0, 0.0, 800.0, 600.0)), Mount.Initial)
    s.insert(a1, NodeSpec(Rect(10.0, 10.0, 300.0, 500.0)).with_parent(r), Mount.Initial)
    s.insert(a2, NodeSpec(Rect(320.0, 10.0, 300.0, 500.0)).with_parent(r), Mount.Initial)
    ids.append(r)
    ids.append(a1)
    ids.append(a2)
    var first_slot = UInt32(0)
    var next_id: UInt64 = 10
    for parent in [a1, a2]:
        for b in range(4):
            var bid = NodeId(next_id)
            next_id += 1
            var bs = _tail_add(s, eager, bid, parent, Optional[UInt32](), Rect(4.0, Float32(b) * 30.0, 200.0, 24.0), ids)
            if parent == a1 and b == 0:
                first_slot = bs.value() if bs else UInt32(0)
            for c in range(3):
                var cid = NodeId(next_id)
                next_id += 1
                var cs = _tail_add(s, eager, cid, bid, bs, Rect(Float32(c) * 20.0, 2.0, 18.0, 16.0), ids)
                for g in range(2):
                    var gid = NodeId(next_id)
                    next_id += 1
                    _ = _tail_add(s, eager, gid, cid, cs, Rect(Float32(g) * 6.0, 1.0, 5.0, 10.0), ids)
    _ = s.frame_at(0.0)
    return first_slot


def _tail_add(
    mut s: Scene,
    eager: Bool,
    id: NodeId,
    parent: NodeId,
    pslot: Optional[UInt32],
    frame: Rect,
    mut ids: List[NodeId],
) raises -> Optional[UInt32]:
    ids.append(id)
    if eager:
        s.insert(id, NodeSpec(frame).with_parent(parent), Mount.Initial)
        return Optional[UInt32]()
    return Optional[UInt32](_lazy(s, id, Optional[NodeId](parent), pslot, frame, Corners.all(0.0)))


def _build_resting_forest(limit: Optional[Int], mut ids: List[NodeId], mut containers: List[NodeId]) raises -> Scene:
    # Root, 10 resting containers and 99 resting leaves each: 1,001 nodes, as in upstream's bounds test.
    var s = Scene()
    s.set_pixel_scale(1.5)
    s.set_changed_snapshot_limit(limit)
    var root = NodeId(1)
    var rs = _lazy(s, root, Optional[NodeId](), Optional[UInt32](), Rect(0.0, 0.0, 1000.0, 800.0), Corners.all(0.0))
    ids.append(root)
    var nid: UInt64 = 2
    for c in range(10):
        var cid = NodeId(nid)
        nid += 1
        var cs = _lazy(
            s, cid, Optional[NodeId](root), Optional[UInt32](rs), Rect(Float32(c) * 100.0, 0.0, 96.0, 760.0),
            Corners.all(1.0),
        )
        ids.append(cid)
        containers.append(cid)
        for l in range(99):
            var lid = NodeId(nid)
            nid += 1
            _ = _lazy(
                s, lid, Optional[NodeId](cid), Optional[UInt32](cs), Rect(2.0, Float32(l) * 7.0, 90.0, 6.0),
                Corners.all(0.0),
            )
            ids.append(lid)
    _ = s.frame_at(0.0)
    return s^


def test_changed_snapshot_limit_bounds_out_preserves_ids_poses_and_paint() raises:
    # Port of upstream `changed_snapshot_limit_bounds_out_preserves_ids_poses_and_trace_override`, without
    # its capacity asserts (no Vec capacity in Mojo) and without the trace override leg.
    var ids = List[NodeId]()
    var containers = List[NodeId]()
    var c4_ids = List[NodeId]()
    var c4_containers = List[NodeId]()
    var c0_ids = List[NodeId]()
    var c0_containers = List[NodeId]()
    var unbounded = _build_resting_forest(Optional[Int](), ids, containers)
    var capped4 = _build_resting_forest(Optional[Int](4), c4_ids, c4_containers)
    var capped0 = _build_resting_forest(Optional[Int](0), c0_ids, c0_containers)
    assert_equal(len(ids), 1001)

    # 1. Cap 4 and cap 0 match unbounded ids and poses; the snapshot list is bounded.
    var root = NodeId(1)
    unbounded.set_frame(root, Rect(12.0, 8.0, 1020.0, 800.0), LayoutAnim.INSTANT())
    capped4.set_frame(root, Rect(12.0, 8.0, 1020.0, 800.0), LayoutAnim.INSTANT())
    capped0.set_frame(root, Rect(12.0, 8.0, 1020.0, 800.0), LayoutAnim.INSTANT())
    for k in range(0, 10, 3):
        unbounded.set_frame(containers[k], Rect(1000.1, 4.0, 0.0001, 760.0), LayoutAnim.INSTANT())
        capped4.set_frame(c4_containers[k], Rect(1000.1, 4.0, 0.0001, 760.0), LayoutAnim.INSTANT())
        capped0.set_frame(c0_containers[k], Rect(1000.1, 4.0, 0.0001, 760.0), LayoutAnim.INSTANT())
    _ = unbounded.frame_at(1.0 / 60.0)
    _ = capped4.frame_at(1.0 / 60.0)
    _ = capped0.frame_at(1.0 / 60.0)
    var expected = _ids_of(unbounded.changed())
    assert_equal(len(expected), 1001)
    assert_equal(len(capped4.changed()), 4)
    assert_true(capped4.changed_snapshots_truncated())
    var u_changed = unbounded.changed()
    var c_changed = capped4.changed()
    for k in range(4):
        _assert_pres_bits_eq(c_changed[k], u_changed[k], "cap4-prefix")
    _assert_u64s(_nids(capped4.changed_ids()), expected, "cap4 changed_ids")
    _assert_u64s(_nids(capped4.paint_changed()), _nids(unbounded.paint_changed()), "cap4 paint_changed")
    assert_equal(len(capped0.changed()), 0)
    assert_true(capped0.changed_snapshots_truncated())
    _assert_u64s(_nids(capped0.changed_ids()), expected, "cap0 changed_ids")
    _assert_u64s(_nids(capped0.paint_changed()), _nids(unbounded.paint_changed()), "cap0 paint_changed")
    for id in ids:
        _assert_pres_bits_eq(capped4.presented(id).value(), unbounded.presented(id).value(), "cap4-pose")
        _assert_pres_bits_eq(capped0.presented(id).value(), unbounded.presented(id).value(), "cap0-pose")

    # 2. A post-frame `present()` while truncated keeps `changed` capped and still appends ids.
    unbounded.land_frame(containers[0], Rect(20.0, 0.0, 96.0, 760.0))
    unbounded.present()
    capped4.land_frame(c4_containers[0], Rect(20.0, 0.0, 96.0, 760.0))
    capped4.present()
    var expected_after = _ids_of(unbounded.changed())
    assert_equal(len(capped4.changed()), 4)
    assert_true(capped4.changed_snapshots_truncated())
    _assert_u64s(_nids(capped4.changed_ids()), expected_after, "cap4 changed_ids after present")

    # 3. Scale change on the capped tree stays bounded and keeps ids.
    unbounded.set_pixel_scale(2.0)
    _ = unbounded.frame_at(2.0 / 60.0)
    capped4.set_pixel_scale(2.0)
    _ = capped4.frame_at(2.0 / 60.0)
    var expected_scale = _ids_of(unbounded.changed())
    assert_equal(len(capped4.changed()), 4)
    assert_true(capped4.changed_snapshots_truncated())
    _assert_u64s(_nids(capped4.changed_ids()), expected_scale, "cap4 changed_ids after scale")

    # 4. A limit of 256 with 10 changing leaves does not truncate.
    var small_ids = List[NodeId]()
    var small_containers = List[NodeId]()
    var small_u_ids = List[NodeId]()
    var small_u_containers = List[NodeId]()
    var small_c = _build_resting_forest(Optional[Int](256), small_ids, small_containers)
    var small_u = _build_resting_forest(Optional[Int](), small_u_ids, small_u_containers)
    for k in range(10):
        small_c.set_frame(NodeId(UInt64(3 + k)), Rect(6.0, Float32(k) * 7.0, 90.0, 6.0), LayoutAnim.INSTANT())
        small_u.set_frame(NodeId(UInt64(3 + k)), Rect(6.0, Float32(k) * 7.0, 90.0, 6.0), LayoutAnim.INSTANT())
    _ = small_c.frame_at(1.0 / 60.0)
    _ = small_u.frame_at(1.0 / 60.0)
    assert_equal(len(small_c.changed()), 10)
    assert_false(small_c.changed_snapshots_truncated())
    assert_equal(len(small_c.changed_ids()), 10)
    var sc = small_c.changed()
    var su = small_u.changed()
    for k in range(10):
        _assert_pres_bits_eq(sc[k], su[k], "cap256-10")


def test_set_changed_snapshot_limit_toggle_clears_or_keeps_changed_ids() raises:
    # Port of upstream `set_changed_snapshot_limit_toggle_clears_or_keeps_changed_ids`.
    var s = Scene()
    for k in range(1, 7):
        s.insert(NodeId(UInt64(k)), NodeSpec(Rect(0.0, Float32(k) * 10.0, 20.0, 8.0)), Mount.Initial)
    s.set_changed_snapshot_limit(Optional[Int](2))
    _ = s.frame_at(0.0)
    s.land_frame(NodeId(1), Rect(1.0, 10.0, 20.0, 8.0))
    _ = s.frame_at(1.0 / 60.0)
    assert_false(s.changed_snapshots_truncated())
    var one = List[UInt64]()
    one.append(1)
    _assert_u64s(_nids(s.changed_ids()), one, "toggle ids after frame 1")
    s.set_changed_snapshot_limit(Optional[Int]())
    assert_equal(len(s.changed_ids()), 0)

    s.set_changed_snapshot_limit(Optional[Int](2))
    for k in range(1, 6):
        s.land_frame(NodeId(UInt64(k)), Rect(4.0, Float32(k) * 10.0, 20.0, 8.0))
    _ = s.frame_at(2.0 / 60.0)
    assert_true(s.changed_snapshots_truncated())
    assert_equal(len(s.changed()), 2)
    assert_equal(len(s.changed_ids()), 5)
    s.set_changed_snapshot_limit(Optional[Int]())
    s.land_frame(NodeId(6), Rect(4.0, 60.0, 20.0, 8.0))
    s.present()
    s.set_changed_snapshot_limit(Optional[Int](2))
    var six = List[UInt64]()
    for k in range(1, 7):
        six.append(UInt64(k))
    _assert_u64s(_nids(s.changed_ids()), six, "toggle ids kept after truncation")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
