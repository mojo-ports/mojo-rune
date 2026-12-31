# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/index_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Interned table test (index_tests.rs `intern_tables_preserve_ids_across_lookup_promotion_and_compaction`).

The standalone VisualTable and TransitionTable part is ported in full: default id, negative-zero
distinctness, ids across the linear-scan limit (32) and the first hash-table capacity boundary (56),
re-interning returning the same ids, and the table lengths (66 and 64).

The Scene-level half is ported too (the Scene carries the interned tables since 58.3 N4): the table
lengths after two shrink_to_live passes (61/60, then 56/55), idempotence of shrink_to_live, node_transition
and the presented values after compaction.
"""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.compact import shrink_to_live, estimated_bytes
from rune_motion.scene import Scene
from rune_motion.scene_intern import VisualTable, TransitionTable
from rune_motion.scene_types import *
from rune_motion.props import *
from rune_motion.transition import Transition
from rune_motion.value import Color, Corners, Rect


def test_intern_tables_preserve_ids_across_lookup_promotion() raises:
    var visuals = VisualTable()
    var transitions = TransitionTable()
    assert_equal(visuals.intern_fresh(NodeId(0), Corners(), Color.TRANSPARENT()), 0)

    var neg_zero_corners = Corners(SIMD[DType.float32, 4](-0.0, 0.0, 0.0, 0.0))
    var neg_zero = visuals.intern_fresh(NodeId(1), neg_zero_corners, Color.TRANSPARENT())
    assert_true(neg_zero != 0)

    # Cross both LINEAR_SCAN_LIMIT (32) and the first hash-table capacity boundary (56).
    var vids = List[Int]()
    var tids = List[Int]()
    for i in range(1, 65):
        var r = Corners.all(Float32(i))
        var c = Color.rgba(Float32(i) / 64.0, 0.25, 0.5, 1.0)
        var t = Transition.offset(Float32(i), 0.0)
        vids.append(visuals.intern(NodeId(UInt64(i)), r, c))
        tids.append(transitions.intern(NodeId(UInt64(i)), t))
    assert_equal(visuals.len(), 66)
    assert_equal(transitions.len(), 64)

    for i in range(1, 65):
        var r = Corners.all(Float32(i))
        var c = Color.rgba(Float32(i) / 64.0, 0.25, 0.5, 1.0)
        var t = Transition.offset(Float32(i), 0.0)
        assert_equal(visuals.intern(NodeId(UInt64(1000 + i)), r, c), vids[i - 1])
        assert_equal(transitions.intern(NodeId(UInt64(1000 + i)), t), tids[i - 1])
    assert_equal(visuals.len(), 66)
    assert_equal(transitions.len(), 64)
    assert_equal(visuals.intern_fresh(NodeId(2000), Corners(), Color.TRANSPARENT()), 0)


def test_intern_tables_preserve_ids_across_scene_compaction() raises:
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
    assert_equal(scene.visuals.len(), 61)
    assert_equal(scene.transitions.len(), 60)
    for i in range(20, 25):
        scene.unmount(NodeId(UInt64(i)))
        scene.unmount(NodeId(UInt64(1000 + i)))
    shrink_to_live(scene)
    assert_equal(scene.visuals.len(), 56)
    assert_equal(scene.transitions.len(), 55)
    var bytes = estimated_bytes(scene)
    shrink_to_live(scene)
    assert_equal(scene.visuals.len(), 56)
    assert_equal(scene.transitions.len(), 55)
    assert_equal(estimated_bytes(scene), bytes)
    _ = scene.frame_at(0.0)
    for i in range(25, 80):
        var expected_r = Corners.all(Float32(i % 70 + 1))
        var expected_c = Color.rgba(0.1, 0.2, Float32(i % 70 + 1) / 70.0, 1.0)
        var expected_t = Transition.offset(Float32(i % 70 + 1), 0.0)
        var slot = scene.slot(NodeId(UInt64(i))).value()
        assert_true(scene.node_transition(slot).insertion == expected_t.insertion)
        assert_true(scene.node_transition(slot).removal == expected_t.removal)
        var active = scene.presented(NodeId(UInt64(i))).value()
        assert_equal(active.radius.v[0], expected_r.v[0])
        assert_equal(active.fill.g, expected_c.g)
        var resting = scene.presented(NodeId(UInt64(1000 + i))).value()
        assert_equal(resting.radius.v[0], expected_r.v[0])
        assert_equal(resting.fill.b, expected_c.b)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
