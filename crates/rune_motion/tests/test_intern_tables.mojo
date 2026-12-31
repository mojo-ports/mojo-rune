# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/index_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Interned table test (index_tests.rs `intern_tables_preserve_ids_across_lookup_promotion_and_compaction`), first half.

The standalone VisualTable and TransitionTable part is ported in full: default id, negative-zero
distinctness, ids across the linear-scan limit (32) and the first hash-table capacity boundary (56),
re-interning returning the same ids, and the table lengths (66 and 64).

Not ported here: the Scene-level half (scene.visuals / scene.transitions counts after shrink_to_live,
node_transition, and the presented values after compaction). The Scene has no intern-table fields yet
(scene_intern.mojo header: N4 wires them in), so that half waits for that wiring.
"""
from std.testing import assert_true, assert_equal, TestSuite
from rune_motion.scene_intern import VisualTable, TransitionTable
from rune_motion.props import NodeId
from rune_motion.transition import Transition
from rune_motion.value import Color, Corners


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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
