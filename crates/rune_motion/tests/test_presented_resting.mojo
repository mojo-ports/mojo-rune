# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/external_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`insert_presented_resting_with_slot` and `insert_implicit_resting` tests (external_tests.rs), plus the
ancestor_pose checks at the end of the first one. Upstream's `Scene::present_gen` after an empty `present()`
and `frame()` is checked as well. The pixel scale is set through `set_pixel_scale`, as in the Rust test."""
from std.testing import assert_true, assert_false, assert_equal, assert_not_equal, TestSuite
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.spring import Spring
from rune_motion.tokens import SMOOTH
from rune_motion.store import NONE
from rune_motion.value import Color, Corners, Rect


def test_insert_presented_resting_with_slot_is_presented_without_bumping_gens() raises:
    var s = Scene()
    s.set_pixel_scale(1.5)
    _ = s.frame_at(0.0)
    var pg0 = s.presence_gen()
    var mg0 = s.mutation_gen()
    var pres_gen0 = s.present_gen()

    var r0 = NodeId(10)
    var r1 = NodeId(11)
    var f0 = Rect(10.0, 20.0, 200.0, 100.0)
    var f1 = Rect(5.5, 12.25, 80.0, 30.0)

    var raw0 = s.insert_presented_resting_with_slot(
        0, r0, Optional[NodeId](), Optional[UInt32](), f0, 1.0, Corners.all(0.0), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )
    var raw1 = s.insert_presented_resting_with_slot(
        3, r1, Optional[NodeId](r0), Optional[UInt32](UInt32(raw0)), f1, 0.75, Corners.all(4.0), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )

    assert_true(raw0 != NONE)
    assert_true(raw1 != NONE)
    assert_equal(s.slot_raw(0), raw0)
    assert_equal(s.slot_raw(3), raw1)
    assert_equal(s.presence_gen(), pg0)
    assert_equal(s.mutation_gen(), mg0)
    assert_equal(s.materialized_len(), 0)
    assert_equal(s.resting_len(), 2)
    assert_false(s.has_pending_present())
    assert_true(s.is_presented_by_slot(0))
    assert_true(s.is_presented_by_slot(3))
    assert_true(s.exact_rect_by_slot(0).value() == f0)
    assert_true(s.exact_rect_by_slot(3).value() == Rect(15.5, 32.25, 80.0, 30.0))
    assert_equal(s.presented_by_slot(3).value().opacity, 0.75)
    assert_true(s.presented_by_slot(3).value().radius == Corners.all(4.0))
    assert_equal(s.presented_by_slot(3).value().parent.value().v, r0.v)

    # Idempotent re-insert returns the existing handle without bumping gens or moving the node.
    var raw1_again = s.insert_presented_resting_with_slot(
        3, r1, Optional[NodeId](r0), Optional[UInt32](UInt32(raw0)), Rect(99.0, 99.0, 1.0, 1.0), 0.1,
        Corners.all(0.0), Color.TRANSPARENT(), Optional[Transition](), False, 0.0,
    )
    assert_equal(raw1_again, raw1)
    assert_equal(s.presence_gen(), pg0)
    assert_true(s.exact_rect_by_slot(3).value() == Rect(15.5, 32.25, 80.0, 30.0))

    # An immediate animated set_frame starts smoothly from the seeded presented pose.
    s.set_frame_by_slot(3, Rect(105.5, 12.25, 80.0, 30.0), LayoutAnim.from_spring(SMOOTH()))
    _ = s.frame_at(1.0 / 60.0)
    assert_not_equal(s.present_gen(), pres_gen0)
    var mid = s.exact_rect_by_slot(3).value()
    assert_true(mid.x > 15.5 and mid.x < 115.5, "expected smooth spring from 15.5 toward 115.5")
    assert_equal(s.slot_raw(0), s.slot_of(r0).value())
    assert_equal(s.slot_raw(3), s.slot_of(r1).value())

    # AncestorPose: a stationary active root, and a child whose parent moves.
    var ap0 = s.ancestor_pose_by_slot(0).value()
    assert_true(ap0.is_active)
    assert_true(ap0.origin_x == 10.0 and ap0.origin_y == 20.0)
    assert_true(ap0.settled_stationary)
    var ap1 = s.ancestor_pose_by_slot(3).value()
    assert_true(ap1.is_active)
    assert_true(ap1.anc_moving)
    assert_false(ap1.settled_stationary)


def test_insert_implicit_resting_unpresented_and_empty_present_gen() raises:
    var s = Scene()
    var g0 = s.present_gen()
    s.present()
    var g1 = s.present_gen()
    assert_not_equal(g0, g1)
    _ = s.frame_at(0.0)
    var g2 = s.present_gen()
    assert_not_equal(g1, g2)

    var pg = s.presence_gen()
    var id = NodeId(42)
    var raw = s.insert_implicit_resting(
        Optional[UInt32](1), False, id, Optional[NodeId](), Optional[UInt32](), Rect(0.0, 0.0, 50.0, 20.0),
        1.0, Corners.all(0.0), Color.TRANSPARENT(), Optional[Transition](), False, 0.0,
    )
    assert_equal(s.slot_raw(1), raw)
    assert_equal(s.presence_gen(), pg)
    assert_false(s.is_presented_by_slot(1))
    assert_false(s.ancestor_pose_by_slot(1))
    s.present()
    assert_true(s.is_presented_by_slot(1))
    assert_true(s.ancestor_pose_by_slot(1))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
