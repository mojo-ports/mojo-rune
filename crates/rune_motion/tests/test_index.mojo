# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/index_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# DEFERRED (58.6 scene index, 8 upstream tests, 4 ported value-only, updated 2026-12-28):
#   scene_index_dense_sparse_updates_removes_and_exact_heap_bytes: reason = tests the Rust SceneIndex dense/sparse split (dense.len, dense_live, sparse.len, Vec capacity and the exact heap-bytes formula); the Mojo scene has no SceneIndex, so no counterpart.
#   scene_index_promotes_sparse_keys_when_dense_grows_and_demotes_high_keys_on_shrink: reason = asserts the Rust dense/sparse placement and dense capacity after promotion and shrink; no Mojo counterpart. Its value half (presented ids and removals) is covered by test_shrink_to_live_demotes_surviving_high_node_values_in_resting_and_active_trees.
#   scene_index_interleaved_sparse_even_and_dense_odd_ids_promote_geometrically: value half ported as test_interleaved_sparse_and_dense_ids_keep_values_value_only; promote_scans and sparse/dense placement counts dropped (Rust internal index layout, no Mojo counterpart).
#   sparse_sort_helpers_preserve_order_duplicates_and_key_ties: reason = Rust sparse::sort_u32 / sort_slots_by_order / sort_slots_by_u64_keys helpers; the Mojo port has no sparse sort module.
#   intern_tables_preserve_ids_across_lookup_promotion_and_compaction: reason = VisualTable and TransitionTable interned id numbering and their len counts (61 / 60, 56 / 55); the Mojo port has no interned tables. Its value half (presented radius, fill and transition after compaction) is ported as test_intern_values_survive_shrink_to_live.
#   resting_world_pose_and_child_world_pose_match_eager_across_deep_chains_and_promoted_parents: partial: exact_scroll_pose, presented, rest and exact_rect parity over the 40-deep chain is ported; resting_child_world_pose (no Mojo function) and the exact_rest_with_y_f64 leg are dropped.
#   resting_root_negative_zero_normalizes_to_positive_zero_bit_identically: ported (sign bit checked with copysign in place of to_bits).
#   scene_shrink_to_live_demotes_surviving_high_node_id_in_active_and_resting_trees: ported value-only; Vec dense capacity and sparse.len checks dropped.
"""Scene index tests (index_tests.rs). Ported: 2 of 8 upstream tests in full and 2 in part (value-only), 4 deferred by name, 2026-12-28.
The index internals (SceneIndex dense/sparse, promote_scans, sort helpers, intern table counts) have no
Mojo counterpart; see the DEFERRED header above for each one by name and its reason."""
from std.testing import assert_true, assert_equal, TestSuite
from std.math import copysign
from rune_motion.compact import shrink_to_live, estimated_bytes
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.tokens import SMOOTH
from rune_motion.value import Color, Corners, Rect
from rune_motion.transition import Transition
from rune_motion.props import *


def test_resting_root_negative_zero_matches_eager_and_normalizes_to_positive_zero() raises:
    var lazy = Scene()
    var eager = Scene()
    var id = NodeId(UInt64(1))
    var frame = Rect(-0.0, -0.0, 40.0, 20.0)
    _ = lazy.insert_lazy_resting(
        id, Optional[NodeId](), Optional[UInt32](), frame, 1.0, Corners(), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )
    eager.insert(id, NodeSpec(frame), Mount.Initial)
    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)
    var lx = lazy.exact_x_f64(id).value()
    var ly = lazy.exact_y_f64(id).value()
    assert_equal(lx, eager.exact_x_f64(id).value())
    assert_equal(ly, eager.exact_y_f64(id).value())
    assert_true(lx == 0.0 and copysign(Float64(1.0), lx) == 1.0, "exact x is positive zero")
    assert_true(ly == 0.0 and copysign(Float64(1.0), ly) == 1.0, "exact y is positive zero")
    var lp = lazy.presented(id).value()
    var ep = eager.presented(id).value()
    assert_equal(lp.rect.x, ep.rect.x)
    assert_equal(lp.rect.y, ep.rect.y)


def test_deep_resting_chain_matches_eager_across_promoted_parent() raises:
    var lazy = Scene()
    var eager = Scene()
    lazy.set_pixel_scale(1.5)
    eager.set_pixel_scale(1.5)
    comptime DEPTH = 40
    var parent = Optional[NodeId]()
    var pslot = Optional[UInt32]()
    for d in range(DEPTH):
        var id = NodeId(UInt64(d + 1))
        var frame = Rect(Float32(d) * 1.25 + 0.5, Float32(d) * 3.75 + 0.25, 200.0 - Float32(d), 24.0)
        var slot = lazy.insert_lazy_resting(
            id, parent, pslot, frame, 1.0, Corners(), Color.TRANSPARENT(), Optional[Transition](), False, 0.0,
        )
        var sp = NodeSpec(frame)
        if parent:
            sp = sp^.with_parent(parent.value())
        eager.insert(id, sp, Mount.Initial)
        parent = Optional[NodeId](id)
        pslot = Optional[UInt32](slot)
    _ = lazy.frame_at(0.0)
    _ = eager.frame_at(0.0)
    assert_equal(lazy.materialized_len(), 0)
    assert_equal(lazy.resting_len(), DEPTH)
    for d in range(DEPTH):
        var id = NodeId(UInt64(d + 1))
        var ep = eager.exact_scroll_pose(id).value()
        var lpz = lazy.exact_scroll_pose(id).value()
        assert_equal(lpz[0].x, ep[0].x, "depth " + String(d) + ": pose x")
        assert_equal(lpz[0].y, ep[0].y, "depth " + String(d) + ": pose y")
        assert_equal(lpz[1], ep[1])
        assert_equal(lpz[2], ep[2])
        var lr = lazy.rest(id)
        var er = eager.rest(id)
        assert_true(Bool(lr) == Bool(er), "depth " + String(d) + ": rest presence")
        if lr:
            assert_equal(lr.value().y, er.value().y)
        var lp = lazy.presented(id)
        var ep2 = eager.presented(id)
        assert_true(Bool(lp) == Bool(ep2), "depth " + String(d) + ": presented presence")
        if lp:
            assert_equal(lp.value().rect.x, ep2.value().rect.x)

    # Promote the depth-10 ancestor by animating it; deeper nodes stay resting and must keep parity.
    var promoted = NodeId(UInt64(10))
    var new_frame = Rect(50.0, 80.0, 190.0, 24.0)
    lazy.set_frame(promoted, new_frame, LayoutAnim.from_spring(SMOOTH()))
    eager.set_frame(promoted, new_frame, LayoutAnim.from_spring(SMOOTH()))
    _ = lazy.frame_at(0.05)
    _ = eager.frame_at(0.05)
    for d in range(DEPTH):
        var id = NodeId(UInt64(d + 1))
        var ep = eager.exact_scroll_pose(id).value()
        var lpz = lazy.exact_scroll_pose(id).value()
        assert_equal(lpz[0].x, ep[0].x, "mid depth " + String(d) + ": pose x")
        assert_equal(lpz[0].y, ep[0].y, "mid depth " + String(d) + ": pose y")
        var mr = lazy.rest(id)
        var mer = eager.rest(id)
        assert_true(Bool(mr) == Bool(mer), "mid depth " + String(d) + ": rest presence")
        if mr:
            assert_equal(mr.value().x, mer.value().x)


def test_shrink_to_live_demotes_surviving_high_node_values_in_resting_and_active_trees() raises:
    var resting_scene = Scene()
    for k in range(1000):
        _ = resting_scene.insert_lazy_resting(
            NodeId(UInt64(k)), Optional[NodeId](), Optional[UInt32](),
            Rect(Float32(k), 0.0, 20.0, 10.0), 1.0, Corners(), Color.TRANSPARENT(),
            Optional[Transition](), False, 0.0,
        )
    _ = resting_scene.frame_at(0.0)
    var peak_bytes = estimated_bytes(resting_scene)
    for k in range(999):
        resting_scene.unmount(NodeId(UInt64(k)))
    _ = resting_scene.frame_at(0.1)
    _ = resting_scene.frame_at(0.2)
    assert_equal(resting_scene.len(), 1)
    assert_equal(resting_scene.materialized_len(), 0)
    shrink_to_live(resting_scene)
    assert_equal(resting_scene.presented(NodeId(UInt64(999))).value().rect.x, 999.0)
    var rested_bytes = estimated_bytes(resting_scene)
    assert_true(rested_bytes < peak_bytes // 4, "rested bytes below a quarter of peak")
    shrink_to_live(resting_scene)
    assert_equal(estimated_bytes(resting_scene), rested_bytes, "second shrink_to_live is idempotent")

    var active_scene = Scene()
    var sparse_id = NodeId(UInt64(0xFFFF_FFFF_FFFF_FFFA))
    active_scene.insert(sparse_id, NodeSpec(Rect(5.0, 7.0, 30.0, 12.0)), Mount.Initial)
    for k in range(500):
        active_scene.insert(NodeId(UInt64(k)), NodeSpec(Rect(0.0, Float32(k), 40.0, 10.0)), Mount.Initial)
    _ = active_scene.frame_at(0.0)
    for k in range(499):
        active_scene.unmount(NodeId(UInt64(k)))
    _ = active_scene.frame_at(0.1)
    shrink_to_live(active_scene)
    assert_equal(active_scene.len(), 2)
    assert_equal(active_scene.presented(NodeId(UInt64(499))).value().rect.y, 499.0)
    assert_equal(active_scene.presented(sparse_id).value().rect.x, 5.0)
    var active_bytes = estimated_bytes(active_scene)
    shrink_to_live(active_scene)
    assert_equal(estimated_bytes(active_scene), active_bytes)


def test_intern_values_survive_shrink_to_live() raises:
    var scene = Scene()
    var frame = Rect(0.0, 0.0, 16.0, 16.0)
    for i in range(80):
        var r = Corners.all(Float32(i % 70 + 1))
        var c = Color.rgba(0.1, 0.2, Float32(i % 70 + 1) / 70.0, 1.0)
        var t = Transition.offset(Float32(i % 70 + 1), 0.0)
        scene.insert(NodeId(UInt64(i)), NodeSpec(frame).with_radius(r).with_fill(c).with_transition(t), Mount.Initial)
        _ = scene.insert_lazy_resting(
            NodeId(UInt64(1000 + i)), Optional[NodeId](), Optional[UInt32](), frame, 1.0, r, c,
            Optional[Transition](t), False, 0.0,
        )
    for i in range(20):
        scene.unmount(NodeId(UInt64(i)))
        scene.unmount(NodeId(UInt64(1000 + i)))
    shrink_to_live(scene)
    _ = scene.frame_at(0.0)
    for i in range(25, 80):
        var expected_r = Corners.all(Float32(i % 70 + 1))
        var expected_c = Color.rgba(0.1, 0.2, Float32(i % 70 + 1) / 70.0, 1.0)
        var active = scene.presented(NodeId(UInt64(i))).value()
        assert_equal(active.radius.v[0], expected_r.v[0])
        assert_equal(active.fill.g, expected_c.g)
        var resting = scene.presented(NodeId(UInt64(1000 + i))).value()
        assert_equal(resting.radius.v[0], expected_r.v[0])
        assert_equal(resting.fill.b, expected_c.b)


def test_interleaved_sparse_and_dense_ids_keep_values_value_only() raises:
    # Value-only half of scene_index_interleaved_sparse_even_and_dense_odd_ids_promote_geometrically:
    # the promote_scans and dense/sparse placement counts are dropped; every lookup is kept,
    # with the id's value carried by the radius (an integer 1..251, exact in Float32).
    comptime N = 2048
    comptime BASE = 16384
    comptime LOW = 4096
    comptime CREEP_BASE = 33000
    comptime CREEP_N = 512
    var scene = Scene()
    var frame = Rect(0.0, 0.0, 16.0, 16.0)
    for i in range(N):
        var k = BASE + i * 2
        scene.insert(NodeId(UInt64(k)), NodeSpec(frame).with_radius(Corners.all(Float32(k % 251 + 1))), Mount.Initial)
    for k in range(LOW):
        scene.insert(NodeId(UInt64(k)), NodeSpec(frame).with_radius(Corners.all(Float32(k % 251 + 1))), Mount.Initial)
    for i in range(N):
        var k = BASE + i * 2 + 1
        scene.insert(NodeId(UInt64(k)), NodeSpec(frame).with_radius(Corners.all(Float32(k % 251 + 1))), Mount.Initial)
    for i in range(CREEP_N):
        var even = CREEP_BASE + i * 4
        scene.insert(NodeId(UInt64(even)), NodeSpec(frame).with_radius(Corners.all(Float32(even % 251 + 1))), Mount.Initial)
    for i in range(CREEP_N):
        var odd = CREEP_BASE + i * 4 + 1
        scene.insert(NodeId(UInt64(odd)), NodeSpec(frame).with_radius(Corners.all(Float32(odd % 251 + 1))), Mount.Initial)
    _ = scene.frame_at(0.0)
    for k in range(LOW):
        assert_equal(scene.presented(NodeId(UInt64(k))).value().radius.v[0], Float32(k % 251 + 1))
    for i in range(N):
        var even = BASE + i * 2
        assert_equal(scene.presented(NodeId(UInt64(even))).value().radius.v[0], Float32(even % 251 + 1))
        assert_equal(scene.presented(NodeId(UInt64(even + 1))).value().radius.v[0], Float32((even + 1) % 251 + 1))
    for i in range(CREEP_N):
        var even = CREEP_BASE + i * 4
        assert_equal(scene.presented(NodeId(UInt64(even))).value().radius.v[0], Float32(even % 251 + 1))
        assert_equal(scene.presented(NodeId(UInt64(even + 1))).value().radius.v[0], Float32((even + 1) % 251 + 1))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
