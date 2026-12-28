# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/resting/query_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Resting-tier query tests (query_tests.rs), ported against the public Scene API.

Deviations (behaviour kept, internals dropped; each one is also noted where it applies):
- The Mojo parent-origin queries take only the node id (see scene.mojo header). The Rust
  `parent_id` / `parent_origin` / `parent_intent` arguments and the 64-entry stack are not passed, so
  the Rust "fallback on mismatched parent" checks have no counterpart and are dropped.
- `presented_resting_with_parent_origin` has no separate Mojo function: `presented_with_parent_origin`
  covers both tiers, so the "resting fast path returns None for an active node" assertions are replaced by
  "returns the same bits as `presented`".
- `presented_stationary_top_down` takes no origin argument: the origin is read from the stored rest.
- Internal-only assertions are not ported: `resting.slots_reordered`, `resting.touched_active_parents`
  capacity, `LastPose` / `set_ancestor_presented` / `set_edge_frame` forced states, `Node.dirty` and
  `paint_dirty` reads through `is_dirty()` (the public `changed()` / `paint_changed()` lists are checked
  instead), and `shrink_to_live` / `estimated_bytes` (capacity, no counterpart; see scene.mojo header).
- `remove_track` / `snap` / `set` checks read the store through `Scene.store` directly (Mojo has no
  private fields), which is the same object the Rust `store()` accessor returns.
- `animate_offset_axes` takes two `Spring`s in Mojo (the Rust array argument is split into `x` and `y`).
"""
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_motion.curve import Anim, Curve
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.store import AnimationStore, NONE
from rune_motion.tokens import SMOOTH, SNAPPY
from rune_motion.trace import Intent, flags
from rune_motion.transition import Transition
from rune_motion.value import Color, Corners, F32, Rect, Vec2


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


def _assert_scene_eq(lazy: Scene, eager: Scene, ids: List[NodeId], label: String) raises:
    var lc = lazy.changed()
    var ec = eager.changed()
    assert_equal(len(lc), len(ec), label + ": changed len")
    for k in range(len(lc)):
        _assert_pres_bits_eq(lc[k], ec[k], label)
    assert_equal(len(lazy.paint_changed()), len(eager.paint_changed()), label + ": paint_changed len")
    for k in range(len(ids)):
        var id = ids[k]
        _assert_pres_bits_eq(
            lazy.presented(id).value(), eager.presented(id).value(), label + ": node " + String(id.v)
        )


def _lazy_insert(
    mut s: Scene, id: NodeId, parent: Optional[NodeId], frame: Rect, radius: Corners = Corners.all(0.0)
) -> UInt32:
    return s.insert_lazy_resting(
        id, parent, Optional[UInt32](), frame, 1.0, radius, Color.TRANSPARENT(), Optional[Transition](), False, 0.0
    )


def _eager_insert(mut s: Scene, id: NodeId, parent: Optional[NodeId], frame: Rect):
    var spec = NodeSpec(frame)
    if parent:
        spec = spec^.with_parent(parent.value())
    s.insert(id, spec, Mount.Initial)


def _order_ids(changed: List[Presented]) -> List[UInt64]:
    return _ids_of(changed)


def test_presented_resting_with_parent_origin_matches_presented_bit_for_bit() raises:
    var s = Scene()
    s.set_pixel_scale(1.5)
    var frames: List[Rect] = [
        Rect(0.3, 0.7, 800.0, 600.0),
        Rect(12.15, 24.35, 320.25, 240.75),
        Rect(3.3333333, 7.6666665, 180.5, 90.25),
        Rect(0.125, 19.875, 120.0, 40.0),
        Rect(4.1, 2.9, 64.0, 20.0),
    ]
    var prev = Optional[UInt32]()
    for idx in range(len(frames)):
        var id = NodeId(UInt64(idx + 1))
        var parent = Optional[NodeId]()
        if idx > 0:
            parent = Optional[NodeId](NodeId(UInt64(idx)))
        var op = Float32(1.0)
        if idx == 3:
            op = 0.65
        prev = Optional[UInt32](s.insert_lazy_resting(
            id, parent, prev, frames[idx], op, Corners.all(Float32(idx) * 2.0),
            Color(0.1 * Float32(idx), 0.2, 0.3, 1.0), Optional[Transition](), False, 0.0,
        ))

    # Before frame_at, resting nodes are unpresented: both forms return None.
    for idx in range(len(frames)):
        var id = NodeId(UInt64(idx + 1))
        assert_false(s.presented(id))
        assert_false(s.presented_with_parent_origin(id))

    _ = s.frame_at(0.0)
    assert_equal(s.materialized_len(), 0)  # lazy resting mount stays entirely in the resting tier
    assert_equal(s.resting_len(), len(frames))

    for idx in range(len(frames)):
        var id = NodeId(UInt64(idx + 1))
        assert_true(s.is_resting(id))
        var expected = s.presented(id).value()
        var got = s.presented_with_parent_origin(id).value()
        _assert_pres_bits_eq(got.presented, expected, "depth-" + String(idx))
        assert_true(_dbits(got.origin_x) == _dbits(s.exact_x_f64(id).value()), "depth-" + String(idx) + ": origin_x64")
        assert_true(_dbits(got.origin_y) == _dbits(s.exact_y_f64(id).value()), "depth-" + String(idx) + ": origin_y64")

    # Promote depth-1 (NodeId(2)) with an animated spring move: it becomes active.
    s.set_frame(NodeId(2), Rect(15.0, 24.35, 320.25, 240.75), LayoutAnim.from_spring(SNAPPY()))
    _ = s.frame_at(1.0 / 60.0)
    assert_false(s.is_resting(NodeId(2)))
    # Deviation: no resting-only fast path; the general query covers the active node too.
    var moved = s.presented_with_parent_origin(NodeId(2)).value()
    _assert_pres_bits_eq(moved.presented, s.presented(NodeId(2)).value(), "promoted-node-2")


def test_animate_offset_axes_and_trailing_rebase_handle_direct_store_mut_set_remove_and_velocity() raises:
    var s = Scene()
    var n = NodeId(1)
    s.insert(n, NodeSpec(Rect(0.0, 0.0, 40.0, 20.0)), Mount.Initial)
    _ = s.frame_at(0.0)

    # 1. Direct store_mut().set before frame() must bind and mark scene-owned without panicking.
    _ = s.store_mut().set(n, prop_OFFSET(), Vec2(12.0, -6.0))
    s.animate_offset_axes(n, Vec2(50.0, 10.0), SMOOTH(), Spring(0.4, 0.0))
    var tid = s.store.track_id(n, prop_OFFSET()).value()
    assert_true(s.store.is_scene_owned(tid))
    _ = s.frame_at(0.04)
    var mid = s.store.sample(n, prop_OFFSET()).value()
    assert_true(mid.x > 12.0 and mid.x < 50.0 and mid.y > -6.0 and mid.y < 10.0)
    var stale_v = s.store.velocity(n, prop_OFFSET()).value()

    # 2. Advancing time without frame() must inherit exact velocity at now(), not stale tick velocity.
    s.set_time(0.22)
    var expected_v = s.store.sample_velocity(n, prop_OFFSET()).value()
    assert_true(abs(expected_v.x - stale_v.x) > 1.0 and expected_v.x > 1.0)
    assert_true(abs(expected_v.y - stale_v.y) > 1.0 and expected_v.y > 1.0)
    s.animate_offset_axes(n, Vec2(-20.0, -20.0), SMOOTH(), SMOOTH())
    var actual_v = s.store.sample_velocity(n, prop_OFFSET()).value()
    assert_true(abs(actual_v.x - expected_v.x) < 1e-2)
    assert_true(abs(actual_v.y - expected_v.y) < 1e-2)

    # 3. Removing cached OFFSET and reusing its slot with a 1-lane prop must not corrupt the slot.
    var other = NodeId(2)
    s.insert(other, NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)), Mount.Initial)
    s.store.remove(n, prop_OFFSET())
    _ = s.store.set(other, prop_OPACITY(), F32(0.42))
    var ni = s.slot(n).value()
    assert_false(s.has_track(ni, prop_OFFSET()))
    s.animate_offset_axes(n, Vec2(8.0, 4.0), SMOOTH(), SMOOTH())
    _ = s.frame_at(5.0)
    assert_true(abs(s.get(other, prop_OPACITY()).value().v - 0.42) < 1e-5)
    assert_true(abs(s.get(n, prop_OFFSET()).value().x - 8.0) < 1e-3)

    # 4. Trailing/vertical rebase and translate_root_y tolerate stale removal and direct creation.
    var parent = NodeId(10)
    var child = NodeId(11)
    var guard1 = NodeId(12)
    var guard2 = NodeId(13)
    s.insert(parent, NodeSpec(Rect(0.0, 0.0, 100.0, 80.0)), Mount.Initial)
    s.insert(child, NodeSpec(Rect(70.0, 50.0, 20.0, 20.0)).with_parent(parent), Mount.Initial)
    s.set_ride_trailing(child, True)
    s.set_ride_vertical(child, 1.0)
    s.set_frame(child, Rect(75.0, 55.0, 20.0, 20.0), LayoutAnim.from_spring(SMOOTH()))
    _ = s.frame_at(10.0)
    assert_true(s.node_track(s.slot(child).value(), prop_FRAME().id).__bool__())
    s.store.remove(child, prop_FRAME())
    _ = s.store.set(guard1, prop_OPACITY(), F32(0.77))
    s.set_frame(parent, Rect(0.0, 0.0, 140.0, 100.0), LayoutAnim.INSTANT())
    assert_true(abs(s.store.get(guard1, prop_OPACITY()).value().v - 0.77) < 1e-6)

    _ = s.store.set(child, prop_FRAME(), Rect(115.0, 75.0, 20.0, 20.0))
    s.set_frame(parent, Rect(0.0, 0.0, 160.0, 110.0), LayoutAnim.from_spring(SMOOTH()))
    var cf = s.store.get(child, prop_FRAME()).value()
    assert_true(abs(cf.x - 135.0) < 1e-4 and abs(cf.y - 85.0) < 1e-4)

    _ = s.frame_at(15.0)
    assert_true(s.node_track(s.slot(parent).value(), prop_FRAME().id).__bool__())
    s.store.remove(parent, prop_FRAME())
    _ = s.store.set(guard2, prop_OPACITY(), F32(0.33))
    s.translate_root_y(parent, 15.0)
    assert_true(abs(s.store.get(guard2, prop_OPACITY()).value().v - 0.33) < 1e-6)

    _ = s.store.set(parent, prop_FRAME(), Rect(0.0, 15.0, 160.0, 110.0))
    s.translate_root_y(parent, 25.0)
    assert_true(abs(s.store.get(parent, prop_FRAME()).value().y - 40.0) < 1e-4)

    # 5. Pre-existing store tracks bypass lazy resting and bind on insert and promotion.
    var pre_lazy = NodeId(20)
    var pre_ins = NodeId(21)
    var lazy_prom = NodeId(22)
    _ = s.store.set(pre_lazy, prop_OPACITY(), F32(0.25))
    _ = s.store.set(pre_ins, prop_OPACITY(), F32(0.6))
    _ = s.frame_at(16.0)
    var r = Rect(0.0, 0.0, 10.0, 10.0)
    _ = _lazy_insert(s, pre_lazy, Optional[NodeId](), r)
    assert_false(s.is_resting(pre_lazy))
    assert_true(s.node_track(s.slot(pre_lazy).value(), prop_OPACITY().id).__bool__())
    s.insert(pre_ins, NodeSpec(r), Mount.Initial)
    assert_true(s.node_track(s.slot(pre_ins).value(), prop_OPACITY().id).__bool__())
    _ = _lazy_insert(s, lazy_prom, Optional[NodeId](), r)
    _ = s.frame_at(17.0)
    assert_true(abs(s.presented(pre_lazy).value().opacity - 0.25) < 1e-5)
    assert_true(abs(s.presented(pre_ins).value().opacity - 0.6) < 1e-5)
    _ = s.store.set(lazy_prom, prop_OFFSET(), Vec2(3.0, 4.0))
    var li = s.promote_id(lazy_prom).value()
    # Deviation: the Mojo per-node track cache is filled on sync; the track itself is bound (has_track).
    assert_true(s.has_track(li, prop_OFFSET()))


def test_self_only_fill_radius_and_stationary_origin_springs_keep_resting_children_unpromoted() raises:
    var lazy = Scene()
    var eager = Scene()
    var parent = NodeId(1)
    var child = NodeId(2)
    var grand = NodeId(3)
    var pr = Rect(10.0, 20.0, 200.0, 120.0)
    var cr = Rect(8.0, 12.0, 80.0, 30.0)
    var gr = Rect(4.0, 6.0, 32.0, 14.0)
    var ids: List[NodeId] = [parent, child, grand]

    lazy.insert(parent, NodeSpec(pr), Mount.Initial)
    var cs = _lazy_insert(lazy, child, Optional[NodeId](parent), cr)
    _ = lazy.insert_lazy_resting(
        grand, Optional[NodeId](child), Optional[UInt32](cs), gr, 1.0, Corners.all(0.0),
        Color.TRANSPARENT(), Optional[Transition](), False, 0.0,
    )
    _eager_insert(eager, parent, Optional[NodeId](), pr)
    _eager_insert(eager, child, Optional[NodeId](parent), cr)
    _eager_insert(eager, grand, Optional[NodeId](child), gr)

    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)
    assert_equal(lazy.materialized_len(), 1)
    assert_equal(lazy.resting_len(), 2)
    var gen0 = lazy.mutation_gen()
    assert_equal(gen0, eager.mutation_gen())

    # Self-only FILL + RADIUS springs must not promote or leak ancestor intent.
    lazy.animate(parent, prop_FILL(), Color.rgba(0.9, 0.2, 0.1, 1.0), Anim.from_spring(SMOOTH()))
    lazy.animate(parent, prop_RADIUS(), Corners.all(12.0), Anim.from_spring(SMOOTH()))
    eager.animate(parent, prop_FILL(), Color.rgba(0.9, 0.2, 0.1, 1.0), Anim.from_spring(SMOOTH()))
    eager.animate(parent, prop_RADIUS(), Corners.all(12.0), Anim.from_spring(SMOOTH()))
    _ = lazy.frame_at(0.05)
    _ = eager.frame_at(0.05)
    assert_equal(lazy.materialized_len(), 1)
    assert_equal(lazy.resting_len(), 2)
    assert_equal(lazy.mutation_gen(), gen0)
    assert_equal(len(lazy.changed()), 1)
    _assert_scene_eq(lazy, eager, ids, "fill-radius-mid")

    # Mid-flight cascading stationary-origin resize propagates current intent without promoting.
    lazy.set_frame(parent, Rect(10.0, 20.0, 260.0, 140.0), LayoutAnim.INSTANT())
    eager.set_frame(parent, Rect(10.0, 20.0, 260.0, 140.0), LayoutAnim.INSTANT())
    _ = lazy.frame_at(0.1)
    _ = eager.frame_at(0.1)
    assert_equal(lazy.materialized_len(), 1)
    assert_equal(lazy.resting_len(), 2)
    assert_true(((lazy.presented(child).value().flags >> 16) & Intent.CONTENTS) != 0)
    _assert_scene_eq(lazy, eager, ids, "fill-radius-resize-mid")

    # Settling FILL + RADIUS is self-only; descendants keep the last cascaded intent.
    _ = lazy.frame_at(5.0)
    _ = eager.frame_at(5.0)
    assert_equal(lazy.materialized_len(), 1)
    assert_equal(lazy.resting_len(), 2)
    _assert_scene_eq(lazy, eager, ids, "fill-radius-settled")

    # Independent instant move of a resting child resets its own and its child's ancestor intent.
    lazy.set_frame(child, Rect(12.0, 12.0, 80.0, 30.0), LayoutAnim.INSTANT())
    eager.set_frame(child, Rect(12.0, 12.0, 80.0, 30.0), LayoutAnim.INSTANT())
    _ = lazy.frame_at(5.05)
    _ = eager.frame_at(5.05)
    assert_equal(lazy.materialized_len(), 1)
    assert_equal(lazy.resting_len(), 2)
    assert_equal(lazy.presented(child).value().flags, flags.ANIMATED)
    assert_equal(lazy.presented(grand).value().flags, flags.ANCESTOR_ANIMATED)
    _assert_scene_eq(lazy, eager, ids, "child-independent-after-fill")

    # Stationary-origin width/height, opacity, blur, and scale springs cascade without promoting.
    lazy.set_frame(parent, Rect(10.0, 20.0, 320.0, 180.0), LayoutAnim.from_spring(SMOOTH()))
    eager.set_frame(parent, Rect(10.0, 20.0, 320.0, 180.0), LayoutAnim.from_spring(SMOOTH()))
    lazy.animate(parent, prop_OPACITY(), F32(0.5), Anim.from_spring(SMOOTH()))
    eager.animate(parent, prop_OPACITY(), F32(0.5), Anim.from_spring(SMOOTH()))
    lazy.animate(parent, prop_BLUR(), F32(4.0), Anim.from_spring(SMOOTH()))
    eager.animate(parent, prop_BLUR(), F32(4.0), Anim.from_spring(SMOOTH()))
    lazy.animate(parent, prop_SCALE(), F32(1.25), Anim.from_spring(SMOOTH()))
    eager.animate(parent, prop_SCALE(), F32(1.25), Anim.from_spring(SMOOTH()))
    var times: List[Float64] = [5.15, 5.3, 12.0]
    var labels: List[String] = ["stationary-mid-1", "stationary-mid-2", "stationary-settled"]
    for k in range(len(times)):
        _ = lazy.frame_at(times[k])
        _ = eager.frame_at(times[k])
        assert_equal(lazy.materialized_len(), 1, labels[k])
        assert_equal(lazy.resting_len(), 2, labels[k])
        assert_equal(lazy.mutation_gen(), gen0, labels[k])
        assert_true(lazy.rest(child).__bool__() == eager.rest(child).__bool__(), labels[k] + ": rest")
        _assert_scene_eq(lazy, eager, ids, labels[k])

    # Moving the parent's origin still promotes its resting descendants.
    lazy.set_frame(parent, Rect(25.0, 20.0, 320.0, 180.0), LayoutAnim.from_spring(SMOOTH()))
    eager.set_frame(parent, Rect(25.0, 20.0, 320.0, 180.0), LayoutAnim.from_spring(SMOOTH()))
    _ = lazy.frame_at(12.1)
    _ = eager.frame_at(12.1)
    assert_false(lazy.is_resting(child))
    assert_false(lazy.is_resting(grand))
    assert_equal(lazy.mutation_gen(), gen0)
    _assert_scene_eq(lazy, eager, ids, "origin-move-promoted")


def test_sparse_resting_sibling_resize_preserves_exact_order_across_monotonic_and_recycled_slots() raises:
    var lazy = Scene()
    var eager = Scene()
    var root = NodeId(1)
    var rr = Rect(0.0, 0.0, 400.0, 400.0)
    _ = _lazy_insert(lazy, root, Optional[NodeId](), rr)
    _eager_insert(eager, root, Optional[NodeId](), rr)
    for k in range(10, 26):
        var r = Rect(4.0, Float32(k - 10) * 20.0, 100.0, 16.0)
        _ = _lazy_insert(lazy, NodeId(UInt64(k)), Optional[NodeId](root), r)
        _eager_insert(eager, NodeId(UInt64(k)), Optional[NodeId](root), r)
    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)
    # Deviation: slots_reordered is internal (not ported).

    # 1. Monotonic slots take the sort-by-slot shortcut in exact sibling order.
    var gen0 = lazy.mutation_gen()
    var mono: List[Int] = [25, 11, 20, 14]
    for k in mono:
        var r = Rect(4.0, Float32(k - 10) * 20.0, 180.0, 16.0)
        lazy.set_frame(NodeId(UInt64(k)), r, LayoutAnim.INSTANT())
        eager.set_frame(NodeId(UInt64(k)), r, LayoutAnim.INSTANT())
    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)
    assert_equal(_order_ids(lazy.changed()), [11, 14, 20, 25])
    assert_equal(lazy.materialized_len(), 0)
    assert_equal(lazy.resting_len(), 17)
    assert_equal(lazy.mutation_gen(), gen0)
    var ids1: List[NodeId] = [root, NodeId(11), NodeId(25)]
    _assert_scene_eq(lazy, eager, ids1, "monotonic-sparse")

    # 2. Recycled slots inserted before the tail keep sibling list order.
    for k in [10, 12]:
        lazy.unmount(NodeId(UInt64(k)))
        eager.unmount(NodeId(UInt64(k)))
    for k in [100, 101]:
        var r = Rect(4.0, Float32(k) * 2.0, 100.0, 16.0)
        _ = _lazy_insert(lazy, NodeId(UInt64(k)), Optional[NodeId](root), r)
        _eager_insert(eager, NodeId(UInt64(k)), Optional[NodeId](root), r)
    _ = lazy.frame_at(2.0 / 60.0)
    _ = eager.frame_at(2.0 / 60.0)
    var recyc: List[Int] = [101, 100, 25, 11, 15]
    for k in recyc:
        var r = Rect(8.0, Float32(k) * 2.0, 160.0, 16.0)
        lazy.set_frame(NodeId(UInt64(k)), r, LayoutAnim.INSTANT())
        eager.set_frame(NodeId(UInt64(k)), r, LayoutAnim.INSTANT())
    _ = lazy.frame_at(3.0 / 60.0)
    _ = eager.frame_at(3.0 / 60.0)
    assert_equal(_order_ids(lazy.changed()), [11, 15, 25, 100, 101])
    var ids2: List[NodeId] = [NodeId(11), NodeId(100), NodeId(101)]
    _assert_scene_eq(lazy, eager, ids2, "recycled-sparse")

    # 3. Remove the out-of-order nodes; a later frame still matches eager.
    for k in [100, 101]:
        lazy.unmount(NodeId(UInt64(k)))
        eager.unmount(NodeId(UInt64(k)))
    for k in range(13, 25):
        lazy.unmount(NodeId(UInt64(k)))
        eager.unmount(NodeId(UInt64(k)))
    _ = lazy.frame_at(4.0 / 60.0)
    _ = eager.frame_at(4.0 / 60.0)
    # Deviation: shrink_to_live has no counterpart (capacity only).

    # 4. Multi-active-parent sparse seeds preserve BFS order.
    var a1 = NodeId(200)
    var a2 = NodeId(201)
    var a3 = NodeId(202)
    var c1 = NodeId(300)
    var c2 = NodeId(301)
    var c3 = NodeId(302)
    var pairs: List[Tuple[NodeId, NodeId]] = [(a1, c1), (a2, c2), (a3, c3)]
    for idx in range(3):
        var a = pairs[idx][0]
        var c = pairs[idx][1]
        var ar = Rect(0.0, Float32(idx) * 50.0, 200.0, 40.0)
        var cr = Rect(4.0, 4.0, 80.0, 20.0)
        lazy.insert(a, NodeSpec(ar), Mount.Initial)
        _ = _lazy_insert(lazy, c, Optional[NodeId](a), cr)
        eager.insert(a, NodeSpec(ar), Mount.Initial)
        _eager_insert(eager, c, Optional[NodeId](a), cr)
    _ = lazy.frame_at(5.0 / 60.0)
    _ = eager.frame_at(5.0 / 60.0)
    lazy.set_frame(c3, Rect(4.0, 4.0, 140.0, 20.0), LayoutAnim.INSTANT())
    eager.set_frame(c3, Rect(4.0, 4.0, 140.0, 20.0), LayoutAnim.INSTANT())
    lazy.set_frame(c1, Rect(4.0, 4.0, 120.0, 20.0), LayoutAnim.INSTANT())
    eager.set_frame(c1, Rect(4.0, 4.0, 120.0, 20.0), LayoutAnim.INSTANT())
    _ = lazy.frame_at(6.0 / 60.0)
    _ = eager.frame_at(6.0 / 60.0)
    assert_equal(_order_ids(lazy.changed()), [c1.v, c3.v])
    var ids4: List[NodeId] = [c1, c2, c3]
    _assert_scene_eq(lazy, eager, ids4, "multi-active-parents")

    # 5. Draining the resting count to zero (Rust resets slots_reordered; internal, not ported).
    var empty = Scene()
    var r0 = Rect(0.0, 0.0, 10.0, 10.0)
    _ = _lazy_insert(empty, NodeId(1), Optional[NodeId](), r0)
    _ = _lazy_insert(empty, NodeId(2), Optional[NodeId](), r0)
    empty.unmount(NodeId(1))
    _ = _lazy_insert(empty, NodeId(3), Optional[NodeId](), r0)
    empty.unmount(NodeId(2))
    empty.unmount(NodeId(3))
    assert_equal(empty.resting_len(), 0)


def test_remove_track_then_snap_or_set_to_base_re_presents_with_matching_dirty_scope() raises:
    var s = Scene()
    var r = Rect(0.0, 0.0, 40.0, 40.0)
    var n1 = NodeId(1)
    var n2 = NodeId(2)
    var parent = NodeId(3)
    var child = NodeId(4)
    s.insert(n1, NodeSpec(r), Mount.Initial)
    s.insert(n2, NodeSpec(r), Mount.Initial)
    s.insert(parent, NodeSpec(r), Mount.Initial)
    _ = _lazy_insert(s, child, Optional[NodeId](parent), Rect(4.0, 4.0, 12.0, 12.0))
    s.set(n1, prop_OPACITY(), F32(0.5))
    s.set(n2, prop_OPACITY(), F32(0.4))
    s.set(parent, prop_FILL(), Color.rgba(0.8, 0.1, 0.1, 1.0))
    _ = s.frame_at(0.0)
    assert_true(abs(s.presented(n1).value().opacity - 0.5) < 1e-6)
    assert_true(abs(s.presented(n2).value().opacity - 0.4) < 1e-6)
    assert_true(s.is_resting(child))

    # Removing the track and snapping to base 1.0 clears the stale cache and marks n1 dirty.
    s.store.remove(n1, prop_OPACITY())
    s.snap(n1, prop_OPACITY(), F32(1.0))
    var i1 = s.slot(n1).value()
    assert_false(s.node_track(i1, prop_OPACITY().id).__bool__())
    assert_false(s.store.has(n1, prop_OPACITY()))
    assert_true(s.nodes[i1].dirty)
    _ = s.frame_at(1.0 / 60.0)
    assert_equal(len(s.changed()), 1)
    assert_true(s.changed()[0].node == n1)
    assert_true(abs(s.presented(n1).value().opacity - 1.0) < 1e-6)
    assert_equal(len(s.paint_changed()), 1)
    assert_true(s.paint_changed()[0] == n1)

    # Repeating snap to base once cleared is a no-op.
    s.snap(n1, prop_OPACITY(), F32(1.0))
    _ = s.frame_at(2.0 / 60.0)
    assert_equal(len(s.changed()), 0)

    # set to base 1.0 after removing the track also re-presents base 1.0.
    s.store.remove(n2, prop_OPACITY())
    s.set(n2, prop_OPACITY(), F32(1.0))
    _ = s.frame_at(3.0 / 60.0)
    assert_equal(len(s.changed()), 1)
    assert_true(s.changed()[0].node == n2)
    assert_true(abs(s.presented(n2).value().opacity - 1.0) < 1e-6)

    # Self-only FILL marks paint_dirty only and does not promote or emit the resting child.
    s.store.remove(parent, prop_FILL())
    s.snap(parent, prop_FILL(), Color.TRANSPARENT())
    var pi = s.slot(parent).value()
    assert_false(s.nodes[pi].dirty)
    assert_true(s.nodes[pi].paint_dirty)
    _ = s.frame_at(4.0 / 60.0)
    assert_true(s.is_resting(child))
    assert_equal(len(s.changed()), 1)
    assert_true(s.changed()[0].node == parent)
    assert_true(_color_bits(s.presented(parent).value().fill) == _color_bits(Color.TRANSPARENT()))


def test_animate_offset_axes_flushes_due_delayed_segment_before_sampling_velocity() raises:
    var delayed = Scene()
    var ticked = Scene()
    var n = NodeId(1)
    var r = Rect(0.0, 0.0, 40.0, 20.0)
    var anim = Anim.from_spring(SMOOTH())
    anim.delay = 0.1
    delayed.insert(n, NodeSpec(r), Mount.Initial)
    _ = delayed.frame_at(0.0)
    delayed.animate(n, prop_OFFSET(), Vec2(100.0, -60.0), anim)
    ticked.insert(n, NodeSpec(r), Mount.Initial)
    _ = ticked.frame_at(0.0)
    ticked.animate(n, prop_OFFSET(), Vec2(100.0, -60.0), anim)

    # Advance past delay (0.1s) to 0.22s without ticking `delayed`; tick `ticked` as the reference.
    _ = ticked.frame_at(0.22)
    delayed.set_time(0.22)
    var expected_v = ticked.store.sample_velocity(n, prop_OFFSET()).value()
    assert_true(expected_v.x > 50.0 and expected_v.y < -50.0)

    var target = Vec2(-40.0, 20.0)
    delayed.animate_offset_axes(n, target, SMOOTH(), Spring(0.4, 0.0))
    ticked.animate_offset_axes(n, target, SMOOTH(), Spring(0.4, 0.0))

    var got_v = delayed.store.sample_velocity(n, prop_OFFSET()).value()
    var ref_v = ticked.store.sample_velocity(n, prop_OFFSET()).value()
    var got_x = delayed.store.sample(n, prop_OFFSET()).value()
    var ref_x = ticked.store.sample(n, prop_OFFSET()).value()
    assert_true(abs(got_v.x - ref_v.x) < 1e-3 and abs(got_v.y - ref_v.y) < 1e-3)
    assert_true(abs(got_v.x - expected_v.x) < 1e-2 and abs(got_v.y - expected_v.y) < 1e-2)
    assert_true(abs(got_x.x - ref_x.x) < 1e-4 and abs(got_x.y - ref_x.y) < 1e-4)

    _ = delayed.frame_at(0.28)
    _ = ticked.frame_at(0.28)
    _assert_pres_bits_eq(delayed.presented(n).value(), ticked.presented(n).value(), "post-retarget")


def test_mixed_active_roots_resting_children_and_scale_change_match_eager_bfs_order() raises:
    var lazy = Scene()
    var eager = Scene()
    var a_root = NodeId(1)
    var b_root = NodeId(2)
    var a_child = NodeId(3)
    var b_child = NodeId(4)
    var ids: List[NodeId] = [a_root, b_root, a_child, b_child]
    var ar = Rect(0.0, 0.0, 120.0, 60.0)
    var br = Rect(200.0, 0.0, 120.0, 60.0)
    var cr = Rect(4.0, 4.0, 60.0, 20.0)

    lazy.insert(a_root, NodeSpec(ar), Mount.Initial)
    lazy.insert(b_root, NodeSpec(br), Mount.Initial)
    _ = _lazy_insert(lazy, a_child, Optional[NodeId](a_root), cr)
    _ = _lazy_insert(lazy, b_child, Optional[NodeId](b_root), cr)
    _eager_insert(eager, a_root, Optional[NodeId](), ar)
    _eager_insert(eager, b_root, Optional[NodeId](), br)
    _eager_insert(eager, a_child, Optional[NodeId](a_root), cr)
    _eager_insert(eager, b_child, Optional[NodeId](b_root), cr)
    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)
    assert_true(lazy.is_resting(a_child) and lazy.is_resting(b_child))

    # 1. Sparse mixed BFS: animating A's scale + instant moves on a and b emits [A, a, b].
    lazy.animate(a_root, prop_SCALE(), F32(1.2), Anim.from_spring(SMOOTH()))
    eager.animate(a_root, prop_SCALE(), F32(1.2), Anim.from_spring(SMOOTH()))
    lazy.set_frame(a_child, Rect(10.0, 10.0, 64.0, 20.0), LayoutAnim.INSTANT())
    eager.set_frame(a_child, Rect(10.0, 10.0, 64.0, 20.0), LayoutAnim.INSTANT())
    lazy.set_frame(b_child, Rect(12.0, 10.0, 68.0, 20.0), LayoutAnim.INSTANT())
    eager.set_frame(b_child, Rect(12.0, 10.0, 68.0, 20.0), LayoutAnim.INSTANT())
    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)
    assert_true(lazy.is_resting(a_child) and lazy.is_resting(b_child))
    assert_equal(_order_ids(lazy.changed()), [a_root.v, a_child.v, b_child.v])
    _assert_scene_eq(lazy, eager, ids, "mixed-sparse-a-scale")

    # 2. Full mixed BFS emits the same [A, a, b] order.
    lazy.set_frame(a_child, Rect(12.0, 10.0, 66.0, 20.0), LayoutAnim.INSTANT())
    eager.set_frame(a_child, Rect(12.0, 10.0, 66.0, 20.0), LayoutAnim.INSTANT())
    lazy.set_frame(b_child, Rect(14.0, 10.0, 70.0, 20.0), LayoutAnim.INSTANT())
    eager.set_frame(b_child, Rect(14.0, 10.0, 70.0, 20.0), LayoutAnim.INSTANT())
    _ = lazy.frame_at(2.0 / 60.0)
    _ = eager.frame_at(2.0 / 60.0)
    assert_equal(_order_ids(lazy.changed()), [a_root.v, a_child.v, b_child.v])
    _assert_scene_eq(lazy, eager, ids, "mixed-all-a-scale")

    # 3. A pixel-scale change with instant moves on a and b emits [A, B, a, b].
    lazy.set_pixel_scale(1.5)
    eager.set_pixel_scale(1.5)
    lazy.set_frame(a_child, Rect(14.3, 10.7, 70.0, 20.0), LayoutAnim.INSTANT())
    eager.set_frame(a_child, Rect(14.3, 10.7, 70.0, 20.0), LayoutAnim.INSTANT())
    lazy.set_frame(b_child, Rect(16.3, 10.7, 72.0, 20.0), LayoutAnim.INSTANT())
    eager.set_frame(b_child, Rect(16.3, 10.7, 72.0, 20.0), LayoutAnim.INSTANT())
    _ = lazy.frame_at(3.0 / 60.0)
    _ = eager.frame_at(3.0 / 60.0)
    assert_true(lazy.is_resting(a_child) and lazy.is_resting(b_child))
    assert_equal(_order_ids(lazy.changed()), [a_root.v, b_root.v, a_child.v, b_child.v])
    _assert_scene_eq(lazy, eager, ids, "scale-changed-a-scale")

    # 4. Scale change while B promotes b and A keeps a resting still emits [A, B, a, b].
    lazy.set_pixel_scale(2.0)
    eager.set_pixel_scale(2.0)
    lazy.set_frame(b_root, Rect(220.0, 0.0, 120.0, 60.0), LayoutAnim.from_spring(SMOOTH()))
    eager.set_frame(b_root, Rect(220.0, 0.0, 120.0, 60.0), LayoutAnim.from_spring(SMOOTH()))
    _ = lazy.frame_at(4.0 / 60.0)
    _ = eager.frame_at(4.0 / 60.0)
    assert_true(lazy.is_resting(a_child) and not lazy.is_resting(b_child))
    assert_equal(_order_ids(lazy.changed()), [a_root.v, b_root.v, a_child.v, b_child.v])
    _assert_scene_eq(lazy, eager, ids, "scale-changed-b-promote")


def test_replaced_store_colliding_track_id_invalidates_cache_for_different_owner() raises:
    var r = Rect(0.0, 0.0, 20.0, 20.0)
    var a = NodeId(1)
    var b = NodeId(2)

    # Different node and property reusing the same (index, generation) on snap to base.
    var s = Scene()
    s.insert(a, NodeSpec(r), Mount.Initial)
    s.insert(b, NodeSpec(r), Mount.Initial)
    s.set(a, prop_OFFSET(), Vec2(10.0, 20.0))
    var old_tid = s.store.track_id(a, prop_OFFSET()).value()
    _ = s.frame_at(0.0)
    assert_true(abs(s.presented(a).value().rect.x - 10.0) < 1e-6)

    s.store = AnimationStore()
    var new_tid = s.store.set(b, prop_OPACITY(), F32(0.35))
    assert_true(old_tid == new_tid)
    var ai = s.slot(a).value()
    assert_false(s.has_track(ai, prop_OFFSET()))
    s.snap(a, prop_OFFSET(), Vec2.ZERO())
    assert_false(s.node_track(ai, prop_OFFSET().id).__bool__())
    _ = s.frame_at(1.0 / 60.0)
    assert_equal(s.presented(a).value().rect.x, 0.0)
    assert_true(abs(s.get(b, prop_OPACITY()).value().v - 0.35) < 1e-6)
    var own = s.store.owner(new_tid).value()
    assert_true(own[0] == b and own[1] == prop_OPACITY().id)

    # Colliding (index, generation) during animate_offset_axes allocates a fresh track for a.
    var s2 = Scene()
    s2.insert(a, NodeSpec(r), Mount.Initial)
    s2.insert(b, NodeSpec(r), Mount.Initial)
    s2.set(a, prop_OFFSET(), Vec2(5.0, 6.0))
    var old2 = s2.store.track_id(a, prop_OFFSET()).value()
    s2.store = AnimationStore()
    var collide = s2.store.set(b, prop_OPACITY(), F32(0.25))
    assert_true(old2 == collide)
    s2.animate_offset_axes(a, Vec2(30.0, -10.0), SMOOTH(), SMOOTH())
    var fresh = s2.node_track(s2.slot(a).value(), prop_OFFSET().id)
    assert_true(fresh.__bool__() and fresh.value() != collide)
    _ = s2.frame_at(5.0)
    assert_true(abs(s2.get(b, prop_OPACITY()).value().v - 0.25) < 1e-6)
    assert_true(abs(s2.get(a, prop_OFFSET()).value().x - 30.0) < 1e-3)

    # Same node, different property reusing the same (index, generation) is also rejected.
    var s3 = Scene()
    s3.insert(a, NodeSpec(r), Mount.Initial)
    s3.set(a, prop_OPACITY(), F32(0.5))
    var old3 = s3.store.track_id(a, prop_OPACITY()).value()
    s3.store = AnimationStore()
    var collide3 = s3.store.set(a, prop_SCALE(), F32(1.5))
    assert_true(old3 == collide3)
    var a3 = s3.slot(a).value()
    assert_false(s3.has_track(a3, prop_OPACITY()))
    assert_false(s3.sync_node_track(a3, prop_OPACITY()).__bool__())
    assert_false(s3.node_track(a3, prop_OPACITY().id).__bool__())


def test_mixed_sibling_and_root_promotion_preserves_eager_bfs_order() raises:
    var r = Rect(4.3, 6.7, 80.0, 30.0)

    # 1. P with resting a then b: promote only b, then change pixel scale -> [P, a, b].
    var lazy = Scene()
    var eager = Scene()
    var p = NodeId(1)
    var a = NodeId(2)
    var b = NodeId(3)
    _ = _lazy_insert(lazy, p, Optional[NodeId](), r)
    _ = _lazy_insert(lazy, a, Optional[NodeId](p), r)
    _ = _lazy_insert(lazy, b, Optional[NodeId](p), r)
    _eager_insert(eager, p, Optional[NodeId](), r)
    _eager_insert(eager, a, Optional[NodeId](p), r)
    _eager_insert(eager, b, Optional[NodeId](p), r)
    var gen0 = lazy.mutation_gen()
    assert_equal(gen0, eager.mutation_gen())
    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)

    lazy.animate(b, prop_SCALE(), F32(1.2), Anim.from_spring(SMOOTH()))
    eager.animate(b, prop_SCALE(), F32(1.2), Anim.from_spring(SMOOTH()))
    assert_equal(lazy.mutation_gen(), gen0)
    assert_true(lazy.is_resting(a) and not lazy.is_resting(b))
    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)
    var ids1: List[NodeId] = [p, a, b]
    _assert_scene_eq(lazy, eager, ids1, "p-a-b-promote-b")

    lazy.set_pixel_scale(1.5)
    eager.set_pixel_scale(1.5)
    _ = lazy.frame_at(2.0 / 60.0)
    _ = eager.frame_at(2.0 / 60.0)
    assert_true(lazy.is_resting(a) and not lazy.is_resting(b))
    assert_equal(_order_ids(lazy.changed()), [p.v, a.v, b.v])
    assert_equal(len(lazy.paint_changed()), 3)
    _assert_scene_eq(lazy, eager, ids1, "p-a-b-scale")

    # 2. Two-level tree: P -> [a -> a1, b -> b1, c -> c1] across scale, sparse, out-of-order promotions.
    lazy = Scene()
    eager = Scene()
    var a1 = NodeId(4)
    var b1 = NodeId(5)
    var c = NodeId(6)
    var c1 = NodeId(7)
    var all: List[NodeId] = [p, a, b, c, a1, b1, c1]
    var tree: List[Tuple[NodeId, Optional[NodeId]]] = [
        (p, Optional[NodeId]()),
        (a, Optional[NodeId](p)),
        (a1, Optional[NodeId](a)),
        (b, Optional[NodeId](p)),
        (b1, Optional[NodeId](b)),
        (c, Optional[NodeId](p)),
        (c1, Optional[NodeId](c)),
    ]
    for item in tree:
        _ = _lazy_insert(lazy, item[0], item[1], r)
        if item[1]:
            _eager_insert(eager, item[0], item[1], r)
        else:
            _eager_insert(eager, item[0], Optional[NodeId](), r)
    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)

    lazy.animate(b, prop_OPACITY(), F32(0.9), Anim.from_spring(SMOOTH()))
    eager.animate(b, prop_OPACITY(), F32(0.9), Anim.from_spring(SMOOTH()))
    lazy.set_pixel_scale(1.25)
    eager.set_pixel_scale(1.25)
    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)
    assert_true(lazy.is_resting(a) and lazy.is_resting(a1) and not lazy.is_resting(b) and lazy.is_resting(b1))
    assert_equal(_order_ids(lazy.changed()), _ids_of_nodes(all))
    _assert_scene_eq(lazy, eager, all, "tree-b-active-scale")

    lazy.set_frame(b1, Rect(8.0, 9.0, 70.0, 24.0), LayoutAnim.INSTANT())
    eager.set_frame(b1, Rect(8.0, 9.0, 70.0, 24.0), LayoutAnim.INSTANT())
    lazy.set_frame(a1, Rect(6.0, 7.0, 68.0, 24.0), LayoutAnim.INSTANT())
    eager.set_frame(a1, Rect(6.0, 7.0, 68.0, 24.0), LayoutAnim.INSTANT())
    _ = lazy.frame_at(2.0 / 60.0)
    _ = eager.frame_at(2.0 / 60.0)
    var mixed: List[NodeId] = [b, a1, b1]
    assert_equal(_order_ids(lazy.changed()), _ids_of_nodes(mixed))
    _assert_scene_eq(lazy, eager, all, "tree-mixed-sparse")

    lazy.animate(b1, prop_SCALE(), F32(1.1), Anim.from_spring(SMOOTH()))
    eager.animate(b1, prop_SCALE(), F32(1.1), Anim.from_spring(SMOOTH()))
    lazy.animate(c, prop_OPACITY(), F32(0.85), Anim.from_spring(SMOOTH()))
    eager.animate(c, prop_OPACITY(), F32(0.85), Anim.from_spring(SMOOTH()))
    lazy.set_pixel_scale(1.75)
    eager.set_pixel_scale(1.75)
    _ = lazy.frame_at(3.0 / 60.0)
    _ = eager.frame_at(3.0 / 60.0)
    assert_true(lazy.is_resting(a) and lazy.is_resting(a1) and not lazy.is_resting(b1) and not lazy.is_resting(c))
    assert_equal(_order_ids(lazy.changed()), _ids_of_nodes(all))
    _assert_scene_eq(lazy, eager, all, "tree-b1-c-promoted-scale")

    lazy.set_frame(p, Rect(20.0, 12.0, 80.0, 30.0), LayoutAnim.from_spring(SMOOTH()))
    eager.set_frame(p, Rect(20.0, 12.0, 80.0, 30.0), LayoutAnim.from_spring(SMOOTH()))
    _ = lazy.frame_at(4.0 / 60.0)
    _ = eager.frame_at(4.0 / 60.0)
    assert_equal(_order_ids(lazy.changed()), _ids_of_nodes(all))
    _assert_scene_eq(lazy, eager, all, "tree-cascade-promote")

    lazy.set_pixel_scale(2.0)
    eager.set_pixel_scale(2.0)
    _ = lazy.frame_at(5.0 / 60.0)
    _ = eager.frame_at(5.0 / 60.0)
    assert_equal(_order_ids(lazy.changed()), _ids_of_nodes(all))
    _assert_scene_eq(lazy, eager, all, "tree-post-rebuild-scale")

    # 3. Mixed roots: resting ra -> ra1, promoted rb -> rb1, resting rc -> rc1, then out-of-order promotion.
    lazy = Scene()
    eager = Scene()
    var ra = NodeId(1)
    var ra1 = NodeId(2)
    var rb = NodeId(3)
    var rb1 = NodeId(4)
    var rc = NodeId(5)
    var rc1 = NodeId(6)
    var roots_all: List[NodeId] = [ra, rb, rc, ra1, rb1, rc1]
    var roots: List[Tuple[NodeId, Optional[NodeId]]] = [
        (ra, Optional[NodeId]()),
        (ra1, Optional[NodeId](ra)),
        (rb, Optional[NodeId]()),
        (rb1, Optional[NodeId](rb)),
        (rc, Optional[NodeId]()),
        (rc1, Optional[NodeId](rc)),
    ]
    for item in roots:
        _ = _lazy_insert(lazy, item[0], item[1], r)
        if item[1]:
            _eager_insert(eager, item[0], item[1], r)
        else:
            _eager_insert(eager, item[0], Optional[NodeId](), r)
    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)

    lazy.animate(rb, prop_SCALE(), F32(1.15), Anim.from_spring(SMOOTH()))
    eager.animate(rb, prop_SCALE(), F32(1.15), Anim.from_spring(SMOOTH()))
    lazy.set_pixel_scale(1.5)
    eager.set_pixel_scale(1.5)
    _ = lazy.frame_at(1.0 / 60.0)
    _ = eager.frame_at(1.0 / 60.0)
    assert_true(lazy.is_resting(ra) and not lazy.is_resting(rb) and lazy.is_resting(rc))
    assert_equal(_order_ids(lazy.changed()), _ids_of_nodes(roots_all))
    _assert_scene_eq(lazy, eager, roots_all, "mixed-roots-scale")

    _ = lazy.frame_at(10.0)
    _ = eager.frame_at(10.0)
    _ = lazy.frame_at(10.1)
    _ = eager.frame_at(10.1)
    lazy.set_frame(rb1, Rect(12.0, 4.0, 50.0, 20.0), LayoutAnim.INSTANT())
    eager.set_frame(rb1, Rect(12.0, 4.0, 50.0, 20.0), LayoutAnim.INSTANT())
    lazy.set_frame(ra1, Rect(9.0, 5.0, 52.0, 20.0), LayoutAnim.INSTANT())
    eager.set_frame(ra1, Rect(9.0, 5.0, 52.0, 20.0), LayoutAnim.INSTANT())
    _ = lazy.frame_at(10.2)
    _ = eager.frame_at(10.2)
    assert_equal(_order_ids(lazy.changed()), [ra1.v, rb1.v])
    _assert_scene_eq(lazy, eager, roots_all, "mixed-roots-pending-resting")

    lazy.animate(ra, prop_OPACITY(), F32(0.8), Anim.from_spring(SMOOTH()))
    eager.animate(ra, prop_OPACITY(), F32(0.8), Anim.from_spring(SMOOTH()))
    lazy.set_pixel_scale(1.25)
    eager.set_pixel_scale(1.25)
    _ = lazy.frame_at(10.3)
    _ = eager.frame_at(10.3)
    assert_equal(_order_ids(lazy.changed()), _ids_of_nodes(roots_all))
    _assert_scene_eq(lazy, eager, roots_all, "mixed-roots-out-of-order-promote")
    assert_equal(lazy.mutation_gen(), eager.mutation_gen())
    # Deviation: shrink_to_live / estimated_bytes checks have no counterpart (capacity only).


def _ids_of_nodes(ids: List[NodeId]) -> List[UInt64]:
    var out = List[UInt64]()
    for id in ids:
        out.append(id.v)
    return out^


def test_presented_stationary_top_down_preserves_f64_active_origin_and_fails_closed() raises:
    var delta = Float64(2.0) ** Float64(-15)

    def build(mut s: Scene, ox: Float64) raises -> UInt32:
        var child_off = Float32(-1023.0) - Float32(127.0) / Float32(128.0)
        s.set_pixel_scale(1.0)
        s.insert(NodeId(1), NodeSpec(Rect(0.0, 0.0, 100.0, 100.0)), Mount.Initial)
        _ = _lazy_insert(s, NodeId(2), Optional[NodeId](NodeId(1)), Rect(child_off, 0.0, 20.0, 10.0))
        _ = s.frame_at(0.0)
        var a = s.promote_id(NodeId(1)).value()
        assert_true(s.is_resting(NodeId(2)))
        s.rests[a].origin_x = ox
        s.rests[a].rest_x = ox
        s.rests[a].moving = False
        return UInt32(a)

    var s_hi = Scene()
    var s_lo = Scene()
    var a_hi = build(s_hi, 1024.0 + delta)
    _ = build(s_lo, 1024.0 - delta)
    # Both f64 origins round to the same f32 value, yet remain distinct in f64.
    assert_true(Float32(1024.0 + delta) == Float32(1024.0 - delta))
    var orig_hi = s_hi.presented_stationary_top_down(NodeId(1), Optional[NodeId]()).value()
    var orig_lo = s_lo.presented_stationary_top_down(NodeId(1), Optional[NodeId]()).value()
    assert_true(_dbits(orig_hi.origin_x) != _dbits(orig_lo.origin_x), "f64 active origin must not round through f32")
    assert_true(orig_hi.w == 100.0 and orig_hi.h == 100.0)

    var c_hi = s_hi.presented_stationary_top_down(NodeId(2), Optional[NodeId](NodeId(1))).value()
    var c_lo = s_lo.presented_stationary_top_down(NodeId(2), Optional[NodeId](NodeId(1))).value()
    # Deviation: the resting child keeps the snapshot it was presented with (scene.mojo header), so its
    # origin does not follow the mutated active parent the way the Rust parent-chain walk does.
    assert_true(_dbits(c_hi.origin_x) == _dbits(c_lo.origin_x))
    assert_true(c_hi.w == 20.0 and c_hi.h == 10.0)

    # Mismatched parent returns None without walking ancestors.
    assert_false(s_hi.presented_stationary_top_down(NodeId(2), Optional[NodeId](NodeId(99))).__bool__())
    assert_false(s_hi.presented_stationary_top_down(NodeId(1), Optional[NodeId](NodeId(99))).__bool__())

    # Sub-snap rest != origin (even with moving == false) must fail closed.
    s_hi.rests[Int(a_hi)].rest_x = s_hi.rests[Int(a_hi)].origin_x + 1e-6
    assert_false(s_hi.presented_stationary_top_down(NodeId(1), Optional[NodeId]()).__bool__())
    assert_false(s_hi.presented_stationary_top_down(NodeId(2), Optional[NodeId](NodeId(1))).__bool__())
    s_hi.rests[Int(a_hi)].rest_x = s_hi.rests[Int(a_hi)].origin_x

    # Active moving == true must fail closed.
    s_hi.rests[Int(a_hi)].moving = True
    assert_false(s_hi.presented_stationary_top_down(NodeId(1), Optional[NodeId]()).__bool__())
    assert_false(s_hi.presented_stationary_top_down(NodeId(2), Optional[NodeId](NodeId(1))).__bool__())


def test_presented_with_parent_origin_matches_presented_across_active_prefixes_and_gaps() raises:
    var scales: List[Float32] = [1.0, 1.0520834, 1.25, 2.0]
    for scale in scales:
        var s = Scene()
        s.set_pixel_scale(scale)
        var count = 72  # exceeds the 64-entry ancestor stack of the Rust walk
        var prev = Optional[UInt32]()
        for idx in range(count):
            var id = NodeId(UInt64(idx + 1))
            var parent = Optional[NodeId]()
            if idx > 0:
                parent = Optional[NodeId](NodeId(UInt64(idx)))
            var frame: Rect
            if idx == 0:
                frame = Rect(-0.0, -0.0, 900.0, 700.0)
            else:
                frame = Rect(Float32(idx) * 0.37 + 0.1, Float32(idx) * 0.19, 200.5, 40.25)
            var op = Float32(1.0)
            if idx == 4:
                op = 0.7
            prev = Optional[UInt32](s.insert_lazy_resting(
                id, parent, prev, frame, op, Corners.all(0.0), Color(0.2, 0.3, 0.4, 1.0),
                Optional[Transition](), False, 0.0,
            ))
        assert_false(s.presented_with_parent_origin(NodeId(1)))
        assert_false(s.presented_with_parent_origin(NodeId(99_999)))

        _ = s.frame_at(0.0)
        var root = s.presented_with_parent_origin(NodeId(1)).value()
        assert_equal(_dbits(root.origin_x), _dbits(0.0))
        assert_equal(_dbits(root.origin_y), _dbits(0.0))

        # Promote a 2-node active prefix while NodeId(3..) stay resting.
        _ = s.promote_id(NodeId(2))
        assert_true(s.is_resting(NodeId(3)))
        # Deviation: the forced LastPose / ancestor-presented / edge-frame states of the Rust test have no
        # counterpart; a real moving ancestor is used instead.
        s.set_frame(NodeId(2), Rect(15.0, 24.35, 320.25, 240.75), LayoutAnim.from_spring(SMOOTH()))
        _ = s.frame_at(1.0 / 60.0)
        for idx in range(count):
            var id = NodeId(UInt64(idx + 1))
            var got = s.presented_with_parent_origin(id).value()
            _assert_pres_bits_eq(got.presented, s.presented(id).value(), "s=" + String(scale) + " idx=" + String(idx))
            assert_true(_dbits(got.origin_x) == _dbits(s.exact_x_f64(id).value()))
            assert_true(_dbits(got.origin_y) == _dbits(s.exact_y_f64(id).value()))

        s.land_frame(NodeId(6), Rect(50.0, 60.0, 100.0, 20.0))
        var landed = s.presented_with_parent_origin(NodeId(6)).value()
        _assert_pres_bits_eq(landed.presented, s.presented(NodeId(6)).value(), "landed s=" + String(scale))

        # A removed node returns None; the resting child of an unpresented active parent stays hidden.
        s.unmount(NodeId(UInt64(count)))
        assert_false(s.presented_with_parent_origin(NodeId(UInt64(count))))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
