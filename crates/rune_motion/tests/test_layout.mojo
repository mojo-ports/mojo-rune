# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/layout_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Layout and matched-geometry tests (layout_tests.rs) for the resting tier and the active tier.

The five layout tests that test_scene.mojo already ports (instant frame cancels an active spring, active
non-animating node keeps zero tracks, store_mut live spring cancelled by an instant set_frame, mid-flight
set_frame with an identical target, match_geometry completion) are not repeated here; see test_scene.mojo.

Deviations (behaviour kept, internals dropped):
- `Rect::read_lanes(edges)` is `Rect.from_edges(e[0], e[1], e[2], e[3])`.
- `Spring::SMOOTH` as a layout animation is `LayoutAnim.from_spring(SMOOTH())`.
- The Rust `Option<ExternalSlot>` / `slot` arguments of `insert_lazy_resting` are the Mojo `parent_slot`
  hints; the index is always used (scene.mojo header), so they do not change any result.
- `pending_frames.capacity()` and `shrink_to_live` are capacity checks with no Mojo counterpart (not
  applicable; scene.mojo header).
- `exact_scroll_pose` returns a tuple in Mojo; it is compared field by field, bit for bit.
- The `ride_trailing` / `ride_vertical` store oracle is driven through `Scene.store` directly, as in Rust.
"""
from std.testing import assert_true, assert_equal, assert_false, TestSuite
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.transition import Transition
from rune_motion.tokens import SMOOTH
from rune_motion.value import Color, Corners, Rect, Vec2


def _bits(x: Float32) -> UInt32:
    return x.to_bits[DType.uint32]()


def _dbits(x: Float64) -> UInt64:
    return x.to_bits[DType.uint64]()


def _rect_bits(r: Rect) -> SIMD[DType.uint32, 4]:
    return SIMD[DType.uint32, 4](_bits(r.x), _bits(r.y), _bits(r.w), _bits(r.h))


def _color_bits(c: Color) -> SIMD[DType.uint32, 4]:
    return SIMD[DType.uint32, 4](_bits(c.r), _bits(c.g), _bits(c.b), _bits(c.a))


def _assert_pres_bits_eq(a: Presented, b: Presented, label: String) raises:
    assert_true(a.node == b.node, label + ": node")
    assert_true(a.parent == b.parent, label + ": parent")
    assert_true(_bits(a.rect.x) == _bits(b.rect.x), label + ": rect.x")
    assert_true(_bits(a.rect.y) == _bits(b.rect.y), label + ": rect.y")
    assert_true(_bits(a.rect.w) == _bits(b.rect.w), label + ": rect.w")
    assert_true(_bits(a.rect.h) == _bits(b.rect.h), label + ": rect.h")
    assert_true(_bits(a.opacity) == _bits(b.opacity), label + ": opacity")
    assert_true(_bits(a.anchor.x) == _bits(b.anchor.x), label + ": anchor.x")
    assert_true(_bits(a.anchor.y) == _bits(b.anchor.y), label + ": anchor.y")
    assert_true(a.phase == b.phase, label + ": phase")
    assert_true(a.in_flow == b.in_flow, label + ": in_flow")
    assert_true(a.flags == b.flags, label + ": flags")


def _assert_changed_eq(a: List[Presented], b: List[Presented], label: String) raises:
    assert_equal(len(a), len(b), label + ": changed len")
    for k in range(len(a)):
        _assert_pres_bits_eq(a[k], b[k], label + " #" + String(k))


def _ids(c: List[Presented]) -> List[NodeId]:
    var out = List[NodeId]()
    for p in c:
        out.append(p.node)
    return out^


def _assert_ids(got: List[NodeId], want: List[NodeId], label: String) raises:
    assert_equal(len(got), len(want), label + ": len")
    for k in range(len(got)):
        assert_true(got[k] == want[k], label + ": #" + String(k))


def _lazy(
    mut s: Scene, id: NodeId, parent: Optional[NodeId], parent_slot: Optional[UInt32], frame: Rect
) -> UInt32:
    return s.insert_lazy_resting(
        id, parent, parent_slot, frame, 1.0, Corners.all(0.0), Color.TRANSPARENT(), Optional[Transition](), False, 0.0
    )


def _eager(mut s: Scene, id: NodeId, parent: Optional[NodeId], frame: Rect):
    var spec = NodeSpec(frame)
    if parent:
        spec = spec^.with_parent(parent.value())
    s.insert(id, spec, Mount.Initial)


def test_instant_frame_updates_1000_resting_nodes_in_place_with_zero_tracks_and_bit_identical_poses() raises:
    comptime COUNT = 1000
    var lazy = Scene()
    var eager = Scene()
    lazy.set_pixel_scale(1.5)
    eager.set_pixel_scale(1.5)

    var root = NodeId(1)
    var root_r = Rect(0.25, 0.5, 800.0, 24000.0)
    var root_slot = _lazy(lazy, root, Optional[NodeId](), Optional[UInt32](), root_r)
    _eager(eager, root, Optional[NodeId](), root_r)

    for k in range(COUNT):
        var id = NodeId(UInt64(100 + k))
        var r0 = Rect(8.25, Float32(k) * 20.5, 240.0, 18.0)
        _ = _lazy(lazy, id, Optional[NodeId](root), Optional[UInt32](root_slot), r0)
        _eager(eager, id, Optional[NodeId](root), r0)

    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)
    assert_equal(lazy.materialized_len(), 0)
    assert_equal(lazy.resting_len(), COUNT + 1)
    assert_equal(lazy.store.track_len(), 0)
    assert_equal(eager.store.track_len(), 0)

    for k in range(COUNT):
        var id = NodeId(UInt64(100 + k))
        var r1 = Rect(24.75, Float32(k) * 24.25 + 3.0, 320.5, 20.0)
        lazy.set_frame(id, r1, LayoutAnim.INSTANT())
        eager.set_frame(id, r1, LayoutAnim.INSTANT())

    # Pre-present queries still report the Frame 0 pose, while get / is_resting_at see r1.
    var sample = NodeId(100 + 42)
    var sample_r1 = Rect(24.75, 42.0 * 24.25 + 3.0, 320.5, 20.0)
    _assert_pres_bits_eq(lazy.presented(sample).value(), eager.presented(sample).value(), "pre-present sample")
    assert_equal(_dbits(lazy.exact_y_f64(sample).value()), _dbits(eager.exact_y_f64(sample).value()))
    assert_true(_rect_bits(lazy.get(sample, prop_FRAME()).value()) == _rect_bits(sample_r1))
    assert_true(lazy.is_resting_at(sample, sample_r1))
    assert_equal(lazy.materialized_len(), 0)
    assert_equal(lazy.store.track_len(), 0)

    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)
    assert_equal(lazy.materialized_len(), 0)
    assert_equal(lazy.resting_len(), COUNT + 1)
    assert_equal(lazy.store.track_len(), 0)
    assert_equal(eager.store.track_len(), 0)
    assert_equal(len(lazy.changed()), COUNT)
    _assert_changed_eq(lazy.changed(), eager.changed(), "changed parity")
    _assert_ids(lazy.paint_changed(), eager.paint_changed(), "paint_changed parity")

    for k in range(COUNT):
        var id = NodeId(UInt64(100 + k))
        _assert_pres_bits_eq(lazy.presented(id).value(), eager.presented(id).value(), "post-frame-1")
        assert_true(_rect_bits(lazy.exact_rect(id).value()) == _rect_bits(eager.exact_rect(id).value()))
        assert_equal(_dbits(lazy.exact_x_f64(id).value()), _dbits(eager.exact_x_f64(id).value()))
        assert_equal(_dbits(lazy.exact_y_f64(id).value()), _dbits(eager.exact_y_f64(id).value()))
        var lp = lazy.exact_scroll_pose(id).value()
        var ep = eager.exact_scroll_pose(id).value()
        assert_true(_rect_bits(lp[0]) == _rect_bits(ep[0]), "scroll pose rect")
        assert_equal(_dbits(lp[1]), _dbits(ep[1]))
        assert_equal(_bits(lp[2]), _bits(ep[2]))
        var lw = lazy.world(id).value()
        var ew = eager.world(id).value()
        assert_true(_rect_bits(lw) == _rect_bits(ew), "world")

    for k in range(COUNT):
        var id = NodeId(UInt64(100 + k))
        var r2 = Rect(40.0, Float32(k) * 26.0, 360.0, 22.0)
        lazy.land_frame(id, r2)
        eager.land_frame(id, r2)
    _ = lazy.frame_at(2.0 / 60.0)
    _ = eager.frame_at(2.0 / 60.0)
    assert_equal(lazy.materialized_len(), 0)
    assert_equal(lazy.store.track_len(), 0)
    assert_equal(eager.store.track_len(), 0)
    _assert_changed_eq(lazy.changed(), eager.changed(), "land parity")
    _assert_ids(lazy.paint_changed(), eager.paint_changed(), "land paint_changed parity")
    # Deviation: `shrink_to_live` / pending_frames capacity has no Mojo counterpart (not applicable).


def test_resting_instant_move_then_spring_animates_smoothly_from_new_frame() raises:
    var lazy = Scene()
    var eager = Scene()
    var a = NodeId(1)
    var b = NodeId(2)
    var r0 = Rect(0.0, 0.0, 80.0, 30.0)
    var r1 = Rect(100.0, 0.0, 80.0, 30.0)
    var r2 = Rect(200.0, 0.0, 80.0, 30.0)
    for id in [a, b]:
        _ = _lazy(lazy, id, Optional[NodeId](), Optional[UInt32](), r0)
        _eager(eager, id, Optional[NodeId](), r0)
    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)

    # Node a: Frame 1 instant 0 -> 100, then Frame 2 spring 100 -> 200.
    lazy.set_frame(a, r1, LayoutAnim.INSTANT())
    eager.set_frame(a, r1, LayoutAnim.INSTANT())
    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)
    assert_equal(lazy.materialized_len(), 0)
    assert_equal(lazy.store.track_len(), 0)
    assert_true(_rect_bits(lazy.presented(a).value().rect) == _rect_bits(r1))

    lazy.set_frame(a, r2, LayoutAnim.from_spring(SMOOTH()))
    eager.set_frame(a, r2, LayoutAnim.from_spring(SMOOTH()))

    # Node b: same-commit instant 0 -> 100 immediately followed by spring 100 -> 200.
    lazy.set_frame(b, r1, LayoutAnim.INSTANT())
    eager.set_frame(b, r1, LayoutAnim.INSTANT())
    lazy.set_frame(b, r2, LayoutAnim.from_spring(SMOOTH()))
    eager.set_frame(b, r2, LayoutAnim.from_spring(SMOOTH()))

    for step in range(2, 21):
        var t = Float64(step) / 60.0
        var lo = lazy.frame_at(t)
        var eo = eager.frame_at(t)
        assert_equal(lo.animating, eo.animating, "step " + String(step))
        for id in [a, b]:
            var lp = lazy.presented(id).value()
            _assert_pres_bits_eq(lp, eager.presented(id).value(), "spring-after-instant")
            if step == 4:
                assert_true(lp.rect.x > 100.0 and lp.rect.x < 200.0, "spring must move smoothly 100 -> 200")

    _ = lazy.frame_at(3.0)
    _ = eager.frame_at(3.0)
    for id in [a, b]:
        assert_true(_rect_bits(lazy.presented(id).value().rect) == _rect_bits(r2))
        assert_true(_rect_bits(eager.presented(id).value().rect) == _rect_bits(r2))


def test_resting_parent_size_only_resize_and_move_preserve_paint_changed_parity() raises:
    var lazy = Scene()
    var eager = Scene()
    var parent = NodeId(1)
    var child = NodeId(2)
    var grand = NodeId(3)
    var p0 = Rect(10.0, 20.0, 200.0, 100.0)
    var c0 = Rect(5.0, 8.0, 80.0, 30.0)
    var g0 = Rect(2.0, 4.0, 30.0, 12.0)
    var ps = _lazy(lazy, parent, Optional[NodeId](), Optional[UInt32](), p0)
    var cs = _lazy(lazy, child, Optional[NodeId](parent), Optional[UInt32](ps), c0)
    _ = _lazy(lazy, grand, Optional[NodeId](child), Optional[UInt32](cs), g0)
    _eager(eager, parent, Optional[NodeId](), p0)
    _eager(eager, child, Optional[NodeId](parent), c0)
    _eager(eager, grand, Optional[NodeId](child), g0)
    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)

    # 1. Size-only resize on a resting parent: descendants appear in changed but NOT paint_changed.
    var p1 = Rect(10.0, 20.0, 320.0, 160.0)
    lazy.set_frame(parent, p1, LayoutAnim.INSTANT())
    eager.set_frame(parent, p1, LayoutAnim.INSTANT())
    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)
    assert_equal(lazy.materialized_len(), 0)
    assert_equal(lazy.store.track_len(), 0)
    _assert_changed_eq(lazy.changed(), eager.changed(), "size-only changed parity")
    _assert_ids(lazy.paint_changed(), eager.paint_changed(), "size-only paint_changed parity")
    var only_parent: List[NodeId] = [parent]
    _assert_ids(lazy.paint_changed(), only_parent, "size-only paint_changed is the parent")

    # 2. Origin shift on a resting parent: parent, child and grandchild all appear in paint_changed.
    var p2 = Rect(40.0, 50.0, 320.0, 160.0)
    lazy.set_frame(parent, p2, LayoutAnim.INSTANT())
    eager.set_frame(parent, p2, LayoutAnim.INSTANT())
    _ = lazy.frame_at(2.0 / 60.0)
    _ = eager.frame_at(2.0 / 60.0)
    assert_equal(lazy.materialized_len(), 0)
    assert_equal(lazy.store.track_len(), 0)
    _assert_changed_eq(lazy.changed(), eager.changed(), "origin-shift changed parity")
    _assert_ids(lazy.paint_changed(), eager.paint_changed(), "origin-shift paint_changed parity")
    var all3: List[NodeId] = [parent, child, grand]
    _assert_ids(lazy.paint_changed(), all3, "origin-shift paint_changed is parent, child, grand")


def test_scattered_resting_updates_and_scale_change_match_eager_bfs_order() raises:
    var lazy = Scene()
    var eager = Scene()
    var root = NodeId(1)
    var left = NodeId(2)
    var right = NodeId(3)
    var l_leaf = NodeId(4)
    var r_leaf = NodeId(5)
    var root_r = Rect(0.0, 0.0, 400.0, 300.0)
    var left_r = Rect(0.0, 0.0, 180.0, 200.0)
    var right_r = Rect(200.0, 0.0, 180.0, 200.0)
    var leaf_r = Rect(10.0, 10.0, 60.0, 24.0)

    var rs = _lazy(lazy, root, Optional[NodeId](), Optional[UInt32](), root_r)
    var ls = _lazy(lazy, left, Optional[NodeId](root), Optional[UInt32](rs), left_r)
    var rrs = _lazy(lazy, right, Optional[NodeId](root), Optional[UInt32](rs), right_r)
    _ = _lazy(lazy, l_leaf, Optional[NodeId](left), Optional[UInt32](ls), leaf_r)
    _ = _lazy(lazy, r_leaf, Optional[NodeId](right), Optional[UInt32](rrs), leaf_r)

    _eager(eager, root, Optional[NodeId](), root_r)
    _eager(eager, left, Optional[NodeId](root), left_r)
    _eager(eager, right, Optional[NodeId](root), right_r)
    _eager(eager, l_leaf, Optional[NodeId](left), leaf_r)
    _eager(eager, r_leaf, Optional[NodeId](right), leaf_r)
    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)

    # Mutate scattered leaves in reverse tree order (r_leaf before l_leaf).
    var r_leaf_1 = Rect(22.0, 18.0, 70.0, 24.0)
    var l_leaf_1 = Rect(14.0, 26.0, 64.0, 24.0)
    lazy.set_frame(r_leaf, r_leaf_1, LayoutAnim.INSTANT())
    eager.set_frame(r_leaf, r_leaf_1, LayoutAnim.INSTANT())
    lazy.land_frame(l_leaf, l_leaf_1)
    eager.land_frame(l_leaf, l_leaf_1)
    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)
    assert_equal(lazy.materialized_len(), 0)
    assert_equal(lazy.store.track_len(), 0)
    _assert_changed_eq(lazy.changed(), eager.changed(), "scattered reverse-order BFS parity")
    _assert_ids(lazy.paint_changed(), eager.paint_changed(), "scattered paint parity")

    # Simultaneous scale change + instant frame update on a resting node emits each node once.
    var left_r1 = Rect(4.3, 2.7, 190.0, 200.0)
    lazy.set_pixel_scale(1.25)
    eager.set_pixel_scale(1.25)
    lazy.set_frame(left, left_r1, LayoutAnim.INSTANT())
    eager.set_frame(left, left_r1, LayoutAnim.INSTANT())
    _ = lazy.frame_at(2.0 / 60.0)
    _ = eager.frame_at(2.0 / 60.0)
    assert_equal(lazy.materialized_len(), 0)
    assert_equal(lazy.store.track_len(), 0)
    _assert_changed_eq(lazy.changed(), eager.changed(), "scale + pending resting frame parity")
    _assert_ids(lazy.paint_changed(), eager.paint_changed(), "scale paint parity")


def test_bfs_order_interleaves_cascaded_left_child_before_pending_right_cousin() raises:
    var lazy = Scene()
    var eager = Scene()
    var root = NodeId(1)
    var left = NodeId(2)
    var right = NodeId(3)
    var left_leaf = NodeId(4)
    var right_leaf = NodeId(5)
    var root_r = Rect(0.0, 0.0, 400.0, 300.0)
    var left_r = Rect(0.0, 0.0, 180.0, 200.0)
    var right_r = Rect(200.0, 0.0, 180.0, 200.0)
    var leaf_r = Rect(10.0, 10.0, 60.0, 24.0)

    var rs = _lazy(lazy, root, Optional[NodeId](), Optional[UInt32](), root_r)
    var ls = _lazy(lazy, left, Optional[NodeId](root), Optional[UInt32](rs), left_r)
    var rrs = _lazy(lazy, right, Optional[NodeId](root), Optional[UInt32](rs), right_r)
    _ = _lazy(lazy, left_leaf, Optional[NodeId](left), Optional[UInt32](ls), leaf_r)
    _ = _lazy(lazy, right_leaf, Optional[NodeId](right), Optional[UInt32](rrs), leaf_r)

    _eager(eager, root, Optional[NodeId](), root_r)
    _eager(eager, left, Optional[NodeId](root), left_r)
    _eager(eager, right, Optional[NodeId](root), right_r)
    _eager(eager, left_leaf, Optional[NodeId](left), leaf_r)
    _eager(eager, right_leaf, Optional[NodeId](right), leaf_r)
    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)

    # Move left (depth 1, cascades to left_leaf at depth 2) and right_leaf (depth 2).
    # Strict BFS must emit [left, left_leaf, right_leaf], never [left, right_leaf, left_leaf].
    var left_1 = Rect(12.0, 4.0, 180.0, 200.0)
    var right_leaf_1 = Rect(24.0, 18.0, 64.0, 24.0)
    lazy.set_frame(left, left_1, LayoutAnim.INSTANT())
    eager.set_frame(left, left_1, LayoutAnim.INSTANT())
    lazy.set_frame(right_leaf, right_leaf_1, LayoutAnim.INSTANT())
    eager.set_frame(right_leaf, right_leaf_1, LayoutAnim.INSTANT())
    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)
    assert_equal(lazy.materialized_len(), 0)
    assert_equal(lazy.store.track_len(), 0)
    var want: List[NodeId] = [left, left_leaf, right_leaf]
    _assert_ids(_ids(lazy.changed()), want, "BFS order")
    _assert_changed_eq(lazy.changed(), eager.changed(), "BFS changed parity")
    _assert_ids(lazy.paint_changed(), eager.paint_changed(), "BFS paint parity")


def test_mixed_active_sibling_emits_before_resting_grandchildren_and_size_only_cascade_matches_eager() raises:
    # 1. Active sibling b at depth 1 must emit BEFORE a's promoted resting descendants at depths 2 and 3.
    var lazy = Scene()
    var eager = Scene()
    var root = NodeId(1)
    var a = NodeId(2)
    var b = NodeId(3)
    var a_child = NodeId(4)
    var a_grand = NodeId(5)
    var root_r = Rect(0.0, 0.0, 500.0, 300.0)
    var a0 = Rect(10.0, 10.0, 180.0, 100.0)
    var b0 = Rect(220.0, 10.0, 180.0, 100.0)
    var ac0 = Rect(8.0, 8.0, 100.0, 40.0)
    var ag0 = Rect(4.0, 4.0, 40.0, 16.0)

    lazy.insert(root, NodeSpec(root_r), Mount.Initial)
    lazy.insert(a, NodeSpec(a0).with_parent(root), Mount.Initial)
    lazy.insert(b, NodeSpec(b0).with_parent(root), Mount.Initial)
    var ac_slot = _lazy(lazy, a_child, Optional[NodeId](a), Optional[UInt32](), ac0)
    _ = _lazy(lazy, a_grand, Optional[NodeId](a_child), Optional[UInt32](ac_slot), ag0)

    _eager(eager, root, Optional[NodeId](), root_r)
    _eager(eager, a, Optional[NodeId](root), a0)
    _eager(eager, b, Optional[NodeId](root), b0)
    _eager(eager, a_child, Optional[NodeId](a), ac0)
    _eager(eager, a_grand, Optional[NodeId](a_child), ag0)

    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)
    assert_equal(lazy.resting_len(), 2)

    var a1 = Rect(30.0, 10.0, 180.0, 100.0)
    var b1 = Rect(240.0, 10.0, 180.0, 100.0)
    lazy.set_frame(a, a1, LayoutAnim.INSTANT())
    eager.set_frame(a, a1, LayoutAnim.INSTANT())
    lazy.set_frame(b, b1, LayoutAnim.INSTANT())
    eager.set_frame(b, b1, LayoutAnim.INSTANT())
    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)
    var want: List[NodeId] = [a, b, a_child, a_grand]
    _assert_ids(_ids(lazy.changed()), want, "mixed order")
    _assert_changed_eq(lazy.changed(), eager.changed(), "mixed changed parity")
    _assert_ids(lazy.paint_changed(), eager.paint_changed(), "mixed paint parity")

    # 2. Size-only resize on an active parent cascades changed() to unqueued resting descendants without
    #    promoting them, while omitting unmoved descendants from paint_changed().
    var lazy2 = Scene()
    var eager2 = Scene()
    var r2 = NodeId(10)
    var c2 = NodeId(11)
    var d2 = NodeId(12)
    var c2_leaf = NodeId(13)
    lazy2.insert(r2, NodeSpec(root_r), Mount.Initial)
    var c2_slot = _lazy(lazy2, c2, Optional[NodeId](r2), Optional[UInt32](), a0)
    _ = _lazy(lazy2, d2, Optional[NodeId](r2), Optional[UInt32](), b0)
    _ = _lazy(lazy2, c2_leaf, Optional[NodeId](c2), Optional[UInt32](c2_slot), ac0)

    eager2.insert(r2, NodeSpec(root_r), Mount.Initial)
    _eager(eager2, c2, Optional[NodeId](r2), a0)
    _eager(eager2, d2, Optional[NodeId](r2), b0)
    _eager(eager2, c2_leaf, Optional[NodeId](c2), ac0)

    _ = lazy2.frame_at(0.0)
    _ = eager2.frame_at(0.0)

    var root_resized = Rect(0.0, 0.0, 640.0, 360.0)
    var leaf_moved = Rect(20.0, 12.0, 110.0, 40.0)
    lazy2.set_frame(r2, root_resized, LayoutAnim.INSTANT())
    eager2.set_frame(r2, root_resized, LayoutAnim.INSTANT())
    lazy2.set_frame(c2_leaf, leaf_moved, LayoutAnim.INSTANT())
    eager2.set_frame(c2_leaf, leaf_moved, LayoutAnim.INSTANT())
    _ = lazy2.frame_at(1.0 / 60.0)
    _ = eager2.frame_at(1.0 / 60.0)

    assert_equal(lazy2.materialized_len(), 1, "resting descendants must stay unpromoted")
    assert_equal(lazy2.resting_len(), 3)
    assert_equal(lazy2.store.track_len(), 0)
    _assert_changed_eq(lazy2.changed(), eager2.changed(), "size-only active cascade changed() parity")
    _assert_ids(lazy2.paint_changed(), eager2.paint_changed(), "size-only paint_changed() parity")
    var want2: List[NodeId] = [r2, c2_leaf]
    _assert_ids(lazy2.paint_changed(), want2, "size-only paint_changed() is root and leaf")


def test_edge_lane_roundtrip_ulp_parity_at_large_origin_and_fractional_size() raises:
    var r0 = Rect(0.0, 0.0, 40.0, 20.0)
    var r_ulp = Rect(1024.0, 1024.0, 20.1, 20.1)
    var e = r_ulp.edges()
    var expected_edge = Rect.from_edges(e[0], e[1], e[2], e[3])
    assert_true(_bits(expected_edge.w) != _bits(r_ulp.w), "fixture must exercise non-roundtripping f32 edges")

    var child_r = Rect(10.0, 10.0, 8.0, 8.0)
    var scene = Scene()
    scene.set_pixel_scale(1.5)
    var resting_set = NodeId(1)
    var resting_land = NodeId(2)
    var active_instant = NodeId(3)
    var active_child = NodeId(4)
    var store_ref = NodeId(5)
    var store_child = NodeId(6)

    _ = _lazy(scene, resting_set, Optional[NodeId](), Optional[UInt32](), r0)
    _ = _lazy(scene, resting_land, Optional[NodeId](), Optional[UInt32](), r0)
    scene.insert(active_instant, NodeSpec(r0), Mount.Initial)
    scene.insert(active_child, NodeSpec(child_r).with_parent(active_instant), Mount.Initial)
    scene.set_ride_trailing(active_child, True)
    scene.set_ride_vertical(active_child, 1.0)
    scene.insert(store_ref, NodeSpec(r0), Mount.Initial)
    scene.insert(store_child, NodeSpec(child_r).with_parent(store_ref), Mount.Initial)
    scene.set_ride_trailing(store_child, True)
    scene.set_ride_vertical(store_child, 1.0)

    _ = scene.frame_at(0.0)
    scene.set_frame(resting_set, r_ulp, LayoutAnim.INSTANT())
    scene.land_frame(resting_land, r_ulp)
    scene.set_frame(active_instant, r_ulp, LayoutAnim.INSTANT())
    # Force the reference node through AnimationStore for a true store-track oracle.
    _ = scene.store.set(store_ref, prop_FRAME(), r0)
    scene.set_frame(store_ref, r_ulp, LayoutAnim.INSTANT())
    _ = scene.frame_at(1.0 / 60.0)

    assert_equal(scene.resting_len(), 2, "resting ULP nodes stay resting without track allocation")
    assert_equal(scene.store.track_len(), 1, "only the store_ref oracle holds a prop FRAME track")

    var ref_exact = scene.exact_rect(store_ref).value()
    var ref_pres = scene.presented(store_ref).value()
    var ref_world = scene.world(store_ref).value()
    assert_equal(_bits(ref_exact.w), _bits(expected_edge.w))
    assert_equal(_bits(ref_exact.h), _bits(expected_edge.h))

    var same: List[NodeId] = [resting_set, resting_land, active_instant]
    for id in same:
        var ex = scene.exact_rect(id).value()
        var pr = scene.presented(id).value()
        var wd = scene.world(id).value()
        assert_equal(_bits(ex.x), _bits(ref_exact.x), "exact_rect.x")
        assert_equal(_bits(ex.y), _bits(ref_exact.y), "exact_rect.y")
        assert_equal(_bits(ex.w), _bits(ref_exact.w), "exact_rect.w")
        assert_equal(_bits(ex.h), _bits(ref_exact.h), "exact_rect.h")
        assert_equal(_bits(pr.rect.x), _bits(ref_pres.rect.x), "presented.rect.x")
        assert_equal(_bits(pr.rect.y), _bits(ref_pres.rect.y), "presented.rect.y")
        assert_equal(_bits(pr.rect.w), _bits(ref_pres.rect.w), "presented.rect.w")
        assert_equal(_bits(pr.rect.h), _bits(ref_pres.rect.h), "presented.rect.h")
        assert_equal(_bits(wd.w), _bits(ref_world.w), "world.w")
        assert_equal(_bits(wd.h), _bits(ref_world.h), "world.h")
        assert_true(_rect_bits(scene.get(id, prop_FRAME()).value()) == _rect_bits(expected_edge))

    var ac_ex = scene.exact_rect(active_child).value()
    var sc_ex = scene.exact_rect(store_child).value()
    assert_equal(_bits(ac_ex.x), _bits(sc_ex.x), "ride_trailing child exact_rect.x")
    assert_equal(_bits(ac_ex.y), _bits(sc_ex.y), "ride_vertical child exact_rect.y")
    assert_equal(_dbits(scene.exact_x_f64(active_child).value()), _dbits(scene.exact_x_f64(store_child).value()))
    assert_equal(_dbits(scene.exact_y_f64(active_child).value()), _dbits(scene.exact_y_f64(store_child).value()))



def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
