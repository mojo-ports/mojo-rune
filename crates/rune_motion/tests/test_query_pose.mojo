# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/resting/query_pose_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Offscreen, rigid-pose and is_presented checks over a 70-deep resting chain (query_pose_tests.rs).

Deviations (behaviour kept, internals dropped):
- The Mojo parent-origin queries take only the node id (the arena holds every node's pose), so the
  Rust parent-id / parent-origin / parent-intent / parent-moving arguments and the 64-entry stack walk
  are not passed. Each node is checked against the origin its own query returns, which is the value
  the walk would have fed it for consistent inputs.
- The Rust forced states (`LastPose` flags, `set_ancestor_presented`, `set_edge_frame`, `nodes[..].last`
  overrides) have no counterpart. The moving ancestor is produced through `set_frame` with a spring and
  a frame advance, and the unpresented active parent is an active node inserted before its first frame.
- Bit comparisons of f32 / f64 values use the same bit patterns as the Rust `to_bits` checks."""
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.tokens import SMOOTH
from rune_motion.store import NONE
from rune_motion.value import Color, Corners, Rect, Sides


def _bits(x: Float32) -> UInt32:
    return x.to_bits[DType.uint32]()


def _dbits(x: Float64) -> UInt64:
    return x.to_bits[DType.uint64]()


def _rect_bits(r: Rect) -> SIMD[DType.uint32, 4]:
    return SIMD[DType.uint32, 4](_bits(r.x), _bits(r.y), _bits(r.w), _bits(r.h))


def _edges_bits(e: SIMD[DType.float32, 4]) -> SIMD[DType.uint32, 4]:
    return SIMD[DType.uint32, 4](_bits(e[0]), _bits(e[1]), _bits(e[2]), _bits(e[3]))


def _chain(mut s: Scene, count: Int, scale: Float32) -> None:
    s.set_pixel_scale(scale)
    var prev = Optional[UInt32]()
    for idx in range(count):
        var id = NodeId(UInt64(idx + 1))
        var parent = Optional[NodeId]()
        if idx > 0:
            parent = Optional[NodeId](NodeId(UInt64(idx)))
        var frame: Rect
        if idx == 0:
            frame = Rect(-0.0, -0.0, 900.0, 700.0)
        elif idx == 4:
            frame = Rect(0.1, 0.2, 100.3, 33.7)
        else:
            frame = Rect(Float32(idx) * 0.37 + 0.1, Float32(idx) * 0.19, 200.5, 40.25)
        var op = Float32(1.0)
        if idx == 4:
            op = 0.7
        elif idx == 6:
            op = 1.5  # clamps to 1.0
        var rad = Corners.all(6.0) if idx == 3 else Corners.all(0.0)
        var c = Color(0.2, 0.3, 0.4, 1.0)
        prev = Optional[UInt32](s.insert_lazy_resting(
            id, parent, prev, frame, op, rad, c, Optional[Transition](), False, 0.0,
        ))


def _check_query_rows(s: Scene, count: Int, scale: Float32, tag: String) raises:
    """Every node: the offscreen and rigid queries agree with `presented` and `rest` (bit for bit)."""
    for idx in range(count):
        var id = NodeId(UInt64(idx + 1))
        var exp = s.presented(id).value()
        var exp_rest = s.rest(id).__bool__()
        var exp_plain = (
            exp.opacity == 1.0 and exp.blur == 0.0 and exp.mask.is_none() and exp.transform.rotate == 0.0
            and exp.transform.scale.x == 1.0 and exp.phase.is_present()
        )
        var off = s.offscreen_rect_with_parent_origin(id)
        if off:
            var ov = off.value()
            assert_true(exp_plain, tag + " idx=" + String(idx) + " expected plain")
            var r = Rect.from_edges(ov.edges[0], ov.edges[1], ov.edges[2], ov.edges[3])
            assert_true(_rect_bits(r) == _rect_bits(exp.rect), tag + " off rect idx=" + String(idx))
            assert_true(_dbits(ov.origin_x) == _dbits(s.exact_x_f64(id).value()), tag + " off ox idx=" + String(idx))
            assert_true(_dbits(ov.origin_y) == _dbits(s.exact_y_f64(id).value()), tag + " off oy idx=" + String(idx))
        else:
            assert_false(exp_plain, tag + " idx=" + String(idx) + " expected None")

        var rig = s.rigid_child_pose_with_parent_origin(id).value()
        assert_true(rig.pose.has_rest == exp_rest, tag + " has_rest idx=" + String(idx))
        assert_true(rig.pose.is_resting == s.is_resting(id), tag + " is_resting idx=" + String(idx))
        assert_true(_rect_bits(rig.pose.rect) == _rect_bits(exp.rect), tag + " rig rect idx=" + String(idx))
        assert_true(_dbits(rig.origin_x) == _dbits(s.exact_x_f64(id).value()), tag + " rig ox idx=" + String(idx))
        assert_true(_dbits(rig.origin_y) == _dbits(s.exact_y_f64(id).value()), tag + " rig oy idx=" + String(idx))
        if rig.pose.is_resting:
            assert_true(_bits(rig.pose.anchor.x) == _bits(exp.anchor.x), tag + " anchor x idx=" + String(idx))
            assert_true(_bits(rig.pose.anchor.y) == _bits(exp.anchor.y), tag + " anchor y idx=" + String(idx))
            assert_true(_bits(rig.pose.opacity) == _bits(exp.opacity), tag + " opacity idx=" + String(idx))
            assert_true(rig.pose.radius == exp.radius, tag + " radius idx=" + String(idx))
            assert_true(rig.pose.fill == exp.fill, tag + " fill idx=" + String(idx))
            assert_true(rig.pose.flags == exp.flags, tag + " flags idx=" + String(idx))


def test_offscreen_and_rigid_pose_match_presented_and_rest() raises:
    var scales: List[Float32] = [1.0, 1.0520834, 1.25, 2.0]
    for k in range(len(scales)):
        var scale = scales[k]
        var s = Scene()
        var count = 70  # exceeds the 64-entry stack of the Rust walk
        _chain(s, count, scale)
        assert_false(s.offscreen_rect_with_parent_origin(NodeId(1)))  # unpresented before frame_at
        assert_false(s.rigid_child_pose_with_parent_origin(NodeId(1)))
        assert_false(s.offscreen_rect_with_parent_origin(NodeId(99_999)))

        # Active siblings under the resting root: plain, opacity, blur, rotate, scale and mask.
        var root = NodeId(1)
        var a_plain = NodeId(200)
        var a_op = NodeId(201)
        var a_blur = NodeId(202)
        var a_rot = NodeId(203)
        var a_scale = NodeId(204)
        var a_mask = NodeId(205)
        var sib: List[NodeId] = [a_plain, a_op, a_blur, a_rot, a_scale, a_mask]
        for j in range(len(sib)):
            s.insert(sib[j], NodeSpec(Rect(12.3, 45.6, 80.0, 20.0)).with_parent(root), Mount.Initial)
        s.set(a_op, prop_OPACITY(), F32(0.5))
        s.set(a_blur, prop_BLUR(), F32(2.0))
        s.set(a_rot, prop_ROTATION(), F32(0.25))
        s.set(a_scale, prop_SCALE(), F32(1.25))
        s.set(a_mask, prop_MASK(), Sides.all(2.0))

        # Frame 0 presents the resting chain and the active siblings.
        _ = s.frame_at(0.0)
        assert_true(_bits(s.presented_snap.scale()) == _bits(scale))

        # Stationary chain.
        _check_query_rows(s, count, scale, "stationary s=" + String(scale))

        # Moving ancestor: node 2 is promoted by a spring move, then sampled mid-flight and late.
        s.set_frame(NodeId(2), Rect(15.0, 24.35, 320.25, 240.75), LayoutAnim.from_spring(SMOOTH()))
        _ = s.frame_at(1.0 / 60.0)
        assert_false(s.is_resting(NodeId(2)))
        _check_query_rows(s, count, scale, "moving-early s=" + String(scale))
        _ = s.frame_at(0.4)
        _check_query_rows(s, count, scale, "moving-late s=" + String(scale))

        # Active plain vs filtered nodes.
        var pe = s.offscreen_rect_with_parent_origin(a_plain).value()
        assert_true(
            _rect_bits(Rect.from_edges(pe.edges[0], pe.edges[1], pe.edges[2], pe.edges[3]))
            == _rect_bits(s.presented(a_plain).value().rect)
        )
        for j in range(1, len(sib)):
            assert_false(s.offscreen_rect_with_parent_origin(sib[j]), "filtered active " + String(sib[j].v))

        # Unpresented active parent hides a resting child: an active node inserted before its first frame.
        var late_parent = NodeId(300)
        s.insert(late_parent, NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)), Mount.Initial)
        var late_child = NodeId(301)
        _ = s.insert_lazy_resting(
            late_child, Optional[NodeId](late_parent), Optional[UInt32](), Rect(1.0, 1.0, 4.0, 4.0),
            1.0, Corners.all(0.0), Color.TRANSPARENT(), Optional[Transition](), False, 0.0,
        )
        assert_false(s.is_presented(late_child))
        assert_false(s.offscreen_rect_with_parent_origin(late_child))
        assert_false(s.rigid_child_pose_with_parent_origin(late_child))


def test_is_presented_matches_presented_is_some_across_states() raises:
    var s = Scene()
    var count = 70  # exceeds the 64-entry resting pose stack
    var c = Color(0.1, 0.2, 0.3, 1.0)
    var prev = Optional[UInt32]()
    for k in range(1, count + 1):
        var parent = Optional[NodeId]()
        if k > 1:
            parent = Optional[NodeId](NodeId(UInt64(k - 1)))
        prev = Optional[UInt32](s.insert_lazy_resting(
            NodeId(UInt64(k)), parent, prev, Rect(1.0, 2.0, 30.0, 12.0), 1.0, Corners.all(0.0), c,
            Optional[Transition](), False, 0.0,
        ))
    var active_child = NodeId(200)
    s.insert(active_child, NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)).with_parent(NodeId(1)), Mount.Initial)

    # Before the first frame nothing is presented.
    assert_false(s.is_presented(NodeId(99_999)))
    for k in range(1, count + 1):
        assert_false(s.is_presented(NodeId(UInt64(k))))
    assert_false(s.is_presented(NodeId(1)))
    assert_false(s.is_presented(active_child))

    _ = s.frame_at(0.0)
    for k in range(1, count + 1):
        assert_equal(s.is_presented(NodeId(UInt64(k))), s.presented(NodeId(UInt64(k))).__bool__())
    assert_true(s.is_presented(NodeId(UInt64(count))))
    assert_true(s.is_presented(active_child))

    # A pending frame on a presented resting node keeps it presented.
    s.land_frame(NodeId(7), Rect(5.0, 6.0, 20.0, 10.0))
    assert_true(s.is_presented(NodeId(7)))
    assert_equal(s.is_presented(NodeId(7)), s.presented(NodeId(7)).__bool__())

    # A resting child inserted before the next frame is unpresented while its parent stays presented.
    _ = s.insert_lazy_resting(
        NodeId(201), Optional[NodeId](NodeId(1)), Optional[UInt32](), Rect(0.0, 0.0, 8.0, 8.0),
        1.0, Corners.all(0.0), c, Optional[Transition](), False, 0.0,
    )
    assert_false(s.is_presented(NodeId(201)))
    assert_equal(s.is_presented(NodeId(201)), s.presented(NodeId(201)).__bool__())
    assert_true(s.is_presented(NodeId(1)))

    # Unmounting removes presentation.
    s.unmount(NodeId(UInt64(count)))
    s.unmount(active_child)
    assert_false(s.is_presented(NodeId(UInt64(count))))
    assert_false(s.is_presented(active_child))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
