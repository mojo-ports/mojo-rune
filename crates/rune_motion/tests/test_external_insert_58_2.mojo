# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/external_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""External-slot insert tests, step 58.2 gap ports: insert_presented_resting_with_slot_is_presented_without_bumping_gens
and insert_implicit_resting_unpresented_and_empty_present_gen. Both need the resting insert family in scene.mojo
(insert_presented_resting_with_slot, insert_implicit_resting). The Rust Option<&T> arguments are Optional[T] here. Mojo's slot_of returns the untagged arena index, so the
Rust slot_of comparison is made against that index (slot_raw carries RESTING_BIT only where the node is flagged)."""
from std.testing import assert_true, assert_false, assert_equal, assert_not_equal, TestSuite
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.store import NONE
from rune_motion.tokens import SMOOTH
from rune_motion.transition import Transition
from rune_motion.value import Color, Corners, Rect


def test_insert_presented_resting_with_slot_is_presented_without_bumping_gens() raises:
    var scene = Scene()
    scene.set_pixel_scale(1.5)
    _ = scene.frame_at(0.0)
    var pg0 = scene.presence_gen()
    var mg0 = scene.mutation_gen()
    var pres_gen0 = scene.present_gen()

    var r0 = NodeId(10)
    var r1 = NodeId(11)
    var f0 = Rect(10.0, 20.0, 200.0, 100.0)
    var f1 = Rect(5.5, 12.25, 80.0, 30.0)

    var raw0 = scene.insert_presented_resting_with_slot(
        0, r0, Optional[NodeId](), Optional[UInt32](), f0, 1.0, Corners.all(0.0), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )
    var raw1 = scene.insert_presented_resting_with_slot(
        3, r1, Optional[NodeId](r0), Optional[UInt32](raw0), f1, 0.75, Corners.all(4.0), Color.TRANSPARENT(),
        Optional[Transition](), False, 0.0,
    )

    assert_not_equal(raw0, NONE)
    assert_not_equal(raw1, NONE)
    assert_equal(scene.slot_raw(0), raw0)
    assert_equal(scene.slot_raw(3), raw1)
    assert_equal(scene.presence_gen(), pg0)  # must not bump presence_gen
    assert_equal(scene.mutation_gen(), mg0)  # must not bump mutation_gen
    assert_equal(scene.materialized_len(), 0)
    assert_equal(scene.resting_len(), 2)
    assert_false(scene.has_pending_present())  # must not mark has_unpresented or queue pending_frames
    assert_true(scene.is_presented_by_slot(0))
    assert_true(scene.is_presented_by_slot(3))
    assert_true(scene.exact_rect_by_slot(0).value() == f0)
    assert_true(scene.exact_rect_by_slot(3).value() == Rect(15.5, 32.25, 80.0, 30.0))
    assert_equal(scene.presented_by_slot(3).value().opacity, 0.75)
    assert_true(scene.presented_by_slot(3).value().radius == Corners.all(4.0))
    assert_true(scene.presented_by_slot(3).value().parent.value() == r0)

    # Idempotent re-insert returns existing handle without bumping gens.
    var raw1_again = scene.insert_presented_resting_with_slot(
        3, r1, Optional[NodeId](r0), Optional[UInt32](raw0), Rect(99.0, 99.0, 1.0, 1.0), 0.1, Corners.all(0.0),
        Color.TRANSPARENT(), Optional[Transition](), False, 0.0,
    )
    assert_equal(raw1_again, raw1)
    assert_equal(scene.presence_gen(), pg0)
    assert_true(scene.exact_rect_by_slot(3).value() == Rect(15.5, 32.25, 80.0, 30.0))

    # Immediate animated set_frame starts smoothly from seeded presented pose (not an unpresented snap).
    scene.set_frame_by_slot(3, Rect(105.5, 12.25, 80.0, 30.0), LayoutAnim.from_spring(SMOOTH()))
    _ = scene.frame_at(Float64(1.0) / 60.0)
    assert_not_equal(scene.present_gen(), pres_gen0)
    var mid = scene.exact_rect_by_slot(3).value()
    assert_true(mid.x > 15.5 and mid.x < 115.5)
    assert_equal(scene.slot_raw(0), scene.slot_of(r0).value())
    assert_equal(scene.slot_raw(3), scene.slot_of(r1).value())

    # AncestorPose reflects moving active parent vs stationary resting sibling.
    var ap0 = scene.ancestor_pose_by_slot(0).value()
    assert_true(ap0.is_active)
    assert_equal(ap0.origin_x, Float64(10.0))
    assert_equal(ap0.origin_y, Float64(20.0))
    assert_true(ap0.settled_stationary)
    var ap1 = scene.ancestor_pose_by_slot(3).value()
    assert_true(ap1.is_active)
    assert_true(ap1.anc_moving)
    assert_false(ap1.settled_stationary)


def test_insert_implicit_resting_unpresented_and_empty_present_gen() raises:
    var scene = Scene()
    var g0 = scene.present_gen()
    scene.present()
    var g1 = scene.present_gen()
    assert_not_equal(g0, g1)  # empty present() must advance present_gen
    _ = scene.frame_at(0.0)
    var g2 = scene.present_gen()
    assert_not_equal(g1, g2)  # empty frame() must advance present_gen

    var pg = scene.presence_gen()
    var id = NodeId(42)
    var raw = scene.insert_implicit_resting(
        Optional[UInt32](1), False, id, Optional[NodeId](), Optional[UInt32](), Rect(0.0, 0.0, 50.0, 20.0),
        1.0, Corners.all(0.0), Color.TRANSPARENT(), Optional[Transition](), False, 0.0,
    )
    assert_equal(scene.slot_raw(1), raw)
    assert_equal(scene.presence_gen(), pg)
    assert_false(scene.is_presented_by_slot(1))
    assert_false(Bool(scene.ancestor_pose_by_slot(1)))
    scene.present()
    assert_true(scene.is_presented_by_slot(1))
    assert_true(Bool(scene.ancestor_pose_by_slot(1)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
