# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/frame_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# DEFERRED (58.3 frame, updated 2026-12-31): none by name; 10 of 10 ported. same_paint_pose_compact keeps the scene-level
# cases (test_same_paint_pose_matches_reference) and the storage cases (test_same_paint_pose_compact_storage_cases:
# PrevPaintPose, has_extra via a non-base fill and an anchor change, Phase::Exiting generation, mask). Its compute_plain
# half is ported (test_plain_active_fast_path_matches_compute; scene.mojo plain_active_frame / compute_plain). Not
# applicable: its PresentedExtra is built in the test from the
# last presented snapshot (the port keeps no presented_extras map and no snapshot_anchor_before_change).
# exact_scroll_pose_and_exact_rest_with_y_f64 is ported with the bundled exact_rest_with_y_f64 call replaced by the
# separate exact_rest and exact_rest_y_f64 queries (no bundled query in the port).
"""Frame tests (frame_tests.rs): exact_rect, counter-slide bit cancellation, rest() grid-cell rules,
custom-prop self-only ticks, paint_changed on size-only resize, shrink_to_live over many live nodes (order and
idempotence; Vec pointer and capacity checks dropped), and the exact scroll pose. present_dirty is ported with the
reference scene on `force_full_present` (no sparse dirty_slots path in the port); the Rust golden
golden/frame_full_walk supplies the sparse side (run.sh exit 0). same_paint_pose_compact: see the DEFERRED lines.
exact_scroll_pose_and_exact_rest_with_y_f64 is ported with the bundled exact_rest_with_y_f64 check replaced
by the separate exact_rest and exact_rest_y_f64 queries (no bundled query in the port)."""
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_motion.compact import shrink_to_live
from rune_motion.curve import Anim, Curve
from rune_motion.easing import Easing
from rune_motion.props import *
from rune_motion.scene import Scene, Rest
from rune_motion.scene_types import *
from rune_motion.snap import snap_rect
from rune_motion.spring import Spring
from rune_motion.trace import MotionTrace, TraceHeader, flags
from rune_motion.transition import Transition, Edge
from rune_motion.value import Color, Corners, F32, Rect, Sides, Vec2
from rune_motion.scene_storage import LastPose, PresentedExtra, PrevPaintPose, RestPose, same_paint_pose_compact


def spec(x: Float32, y: Float32, w: Float32, h: Float32) -> NodeSpec:
    return NodeSpec(Rect(x, y, w, h))


def lin(d: Float32) -> Anim:
    return Anim.from_curve(Curve.linear(d))


def test_exact_rect_preserves_unquantized_shown_rect() raises:
    var scales: List[Float32] = [1.0, 1.5, 2.0]
    for si in range(3):
        var scale = scales[si]
        var scene = Scene()
        scene.set_pixel_scale(scale)
        var parent = NodeId(1)
        var child = NodeId(2)
        var p_frame = Rect(1.1111, 2.2222, 200.0, 200.0)
        var c_frame = Rect(11.2345, 2.5669, 48.0049, 48.0049)
        scene.insert(parent, NodeSpec(p_frame), Mount.Initial)
        scene.insert(child, NodeSpec(c_frame).with_parent(parent), Mount.Initial)
        assert_true(not scene.exact_rect(child))
        _ = scene.frame_at(0.0)
        var expected = Rect(p_frame.x + c_frame.x, p_frame.y + c_frame.y, c_frame.w, c_frame.h)
        var exact = scene.exact_rect(child).value()
        var snapped = scene.presented(child).value().rect
        assert_true(exact == expected)
        assert_true(snapped != exact)
        var off = Vec2(0.0031, -0.0027)
        scene.set(child, prop_OFFSET(), off)
        _ = scene.frame_at(1.0 / 60.0)
        var expected_off = Rect(
            Float32(Float64(p_frame.x) + Float64(c_frame.x) + Float64(off.x)),
            Float32(Float64(p_frame.y) + Float64(c_frame.y) + Float64(off.y)),
            c_frame.w,
            c_frame.h,
        )
        assert_true(scene.exact_rect(child).value() == expected_off)
        scene.unmount(child)
        assert_true(not scene.exact_rect(child))


def test_counter_slide_cancels_bit_identically_across_binade_boundaries() raises:
    var scales: List[Float32] = [1.0, 1.5, 2.0]
    var bases: List[Float32] = [240.3, 250.25, 255.75, 490.3, 505.25, 511.75]
    for si in range(3):
        for bi in range(6):
            var scale = scales[si]
            var base_x = bases[bi]
            var scene = Scene()
            scene.set_pixel_scale(scale)
            var ancestor = NodeId(1)
            var label = NodeId(2)
            var base_text = NodeId(3)
            var sheen = NodeId(4)
            var lit = NodeId(5)
            var lit_text = NodeId(6)
            scene.insert(ancestor, NodeSpec(Rect(0.0, 0.0, 900.0, 80.0)), Mount.Initial)
            scene.insert(label, NodeSpec(Rect(base_x, 12.25, 160.0, 20.0)).with_parent(ancestor), Mount.Initial)
            scene.insert(base_text, NodeSpec(Rect(0.0, 0.0, 160.0, 20.0)).with_parent(label), Mount.Initial)
            scene.insert(sheen, NodeSpec(Rect(0.0, 0.0, 48.0, 20.0)).with_parent(label), Mount.Initial)
            scene.insert(lit, NodeSpec(Rect(0.0, 0.0, 48.0, 20.0)).with_parent(sheen), Mount.Initial)
            scene.insert(lit_text, NodeSpec(Rect(0.0, 0.0, 160.0, 20.0)).with_parent(lit), Mount.Initial)
            _ = scene.frame_at(0.0)
            for st in range(1, 41):
                var ow = Float32(-48.0) + Float32(st) * 5.7131
                scene.set(sheen, prop_OFFSET(), Vec2(ow, 0.0))
                scene.set(lit, prop_OFFSET(), Vec2(-ow, 0.0))
                _ = scene.frame_at(Float64(st) / 60.0)
                assert_equal(
                    scene.exact_rect(lit_text).value().x.to_bits[DType.uint32](),
                    scene.exact_rect(base_text).value().x.to_bits[DType.uint32](),
                )
                assert_equal(
                    scene.presented(lit_text).value().rect.x.to_bits[DType.uint32](),
                    scene.presented(base_text).value().rect.x.to_bits[DType.uint32](),
                )
                assert_true(not scene.rest(lit_text))
                var pc = scene.paint_changed()
                for j in range(len(pc)):
                    assert_true(pc[j] != lit_text)
            scene.animate(ancestor, prop_OFFSET(), Vec2(14.3, 0.0), Anim.from_spring(Spring(0.3, 0.0)))
            for st in range(1, 21):
                var ow = Float32(-48.0) + Float32(st) * 11.317
                scene.set(sheen, prop_OFFSET(), Vec2(ow, 0.0))
                scene.set(lit, prop_OFFSET(), Vec2(-ow, 0.0))
                _ = scene.frame_at(1.0 + Float64(st) / 60.0)
                assert_equal(
                    scene.exact_rect(lit_text).value().x.to_bits[DType.uint32](),
                    scene.exact_rect(base_text).value().x.to_bits[DType.uint32](),
                )
                var er_a = scene.exact_rest(lit_text)
                var er_b = scene.exact_rest(base_text)
                assert_equal(Bool(er_a), Bool(er_b))
                if er_a:
                    assert_equal(
                        er_a.value().x.to_bits[DType.uint32](), er_b.value().x.to_bits[DType.uint32]()
                    )
                var r_a = scene.rest(lit_text)
                var r_b = scene.rest(base_text)
                assert_equal(Bool(r_a), Bool(r_b))
                if r_a:
                    assert_equal(r_a.value().x.to_bits[DType.uint32](), r_b.value().x.to_bits[DType.uint32]())


def test_rest_omits_same_grid_cell_deltas_while_preserving_exact_rest_and_multi_cell_motion() raises:
    var scene = Scene()
    scene.set_pixel_scale(2.0)
    var id = NodeId(1)
    scene.insert(id, NodeSpec(Rect(0.0, 200.0, 400.0, 50.0)), Mount.Initial)
    _ = scene.frame_at(0.0)
    scene.animate(id, prop_OFFSET(), Vec2(0.0, 1.0), lin(1.0))
    var target = Rect(0.0, 201.0, 400.0, 50.0)
    _ = scene.frame_at(127.0 / 128.0)
    assert_true(scene.presented(id).value().rect == Rect(0.0, 200.0 + 127.0 / 128.0, 400.0, 50.0))
    assert_true(scene.rest(id).value() == target)
    assert_true(scene.exact_rest(id).value() == target)
    _ = scene.frame_at(0.998)
    assert_true(scene.presented(id).value().rect == target)
    assert_true(not scene.rest(id))
    assert_true(scene.exact_rest(id).value() == target)
    assert_true(scene.exact_rect(id).value() != target)
    _ = scene.frame_at(1.0 - 1.0 / 65536.0)
    assert_true(scene.presented(id).value().rect == target)
    assert_true(not scene.rest(id))
    assert_true(scene.exact_rest(id).value() == target)
    assert_equal(scene.exact_rect(id).value().y, Float32(201.0) - Float32(1.0) / Float32(65536.0))


def test_rest_uses_last_presented_pixel_scale_and_snaps_fractional_targets() raises:
    var scene = Scene()
    scene.set_pixel_scale(1.0)
    var id = NodeId(1)
    scene.insert(id, NodeSpec(Rect(0.0, 0.0, 40.0, 20.0)), Mount.Initial)
    _ = scene.frame_at(0.0)
    scene.animate(id, prop_OFFSET(), Vec2(0.0, 1.0), lin(1.0))
    _ = scene.frame_at(0.994)
    var target = Rect(0.0, 1.0, 40.0, 20.0)
    assert_true(scene.presented(id).value().rect == target)
    assert_true(not scene.rest(id))
    assert_true(scene.exact_rest(id).value() == target)
    scene.set_pixel_scale(4.0)
    assert_true(scene.presented(id).value().rect == target)
    assert_true(not scene.rest(id))
    scene.present()
    assert_true(scene.presented(id).value().rect == Rect(0.0, 254.0 / 256.0, 40.0, 20.0))
    assert_true(scene.rest(id).value() == target)
    var frac_id = NodeId(2)
    scene.insert(frac_id, NodeSpec(Rect(0.0, 200.0, 400.0, 50.0)), Mount.Initial)
    _ = scene.frame_at(2.0)
    scene.set_pixel_scale(2.0)
    scene.animate(frac_id, prop_OFFSET(), Vec2(0.0, 1.01), lin(1.0))
    _ = scene.frame_at(2.5)
    var exact_target = Rect(0.0, 201.01, 400.0, 50.0)
    var snapped_target = snap_rect(exact_target, 2.0)
    assert_true(snapped_target != exact_target)
    assert_true(scene.rest(frac_id).value() == snapped_target)
    assert_true(scene.exact_rest(frac_id).value() == exact_target)


def test_custom_prop_ticks_stay_self_only_without_cascading_to_descendants() raises:
    var custom_min = Prop[F32].custom(64, PropClass.Other)
    var custom_w = Prop[F32].custom(103, PropClass.Shape)
    var scene = Scene()
    var root = NodeId(1)
    var child = NodeId(2)
    var grand = NodeId(3)
    scene.insert(root, NodeSpec(Rect(0.0, 0.0, 200.0, 120.0)), Mount.Initial)
    scene.insert(child, NodeSpec(Rect(10.0, 12.0, 80.0, 30.0)).with_parent(root), Mount.Initial)
    scene.insert(grand, NodeSpec(Rect(4.0, 6.0, 24.0, 12.0)).with_parent(child), Mount.Initial)
    _ = scene.frame_at(0.0)
    var before_c = scene.presented(child).value()
    scene.set(root, custom_min, F32(0.0))
    scene.animate(root, custom_min, F32(1.0), Anim.from_spring(Spring.smooth()))
    scene.set(root, custom_w, F32(200.0))
    scene.animate(root, custom_w, F32(320.0), Anim.from_spring(Spring.smooth()))
    var ri = scene.slot(root).value()
    assert_true((not scene.nodes[ri].dirty) and scene.nodes[ri].paint_dirty)
    assert_true(scene.frame_at(1.0 / 60.0).animating)
    assert_equal(len(scene.changed()), 1)
    assert_true(scene.changed()[0].node == root)
    var w1 = scene.store.get(root, custom_w).value().v
    assert_true(w1 > 200.0 and w1 < 320.0)
    assert_equal(scene.get(root, custom_w).value().v, w1)
    assert_true(scene.frame_at(2.0 / 60.0).animating)
    assert_equal(len(scene.changed()), 1)
    var w2 = scene.store.get(root, custom_w).value().v
    assert_true(w2 > w1 and w2 < 320.0)
    assert_true(scene.presented(child).value().rect == before_c.rect)
    assert_true(not scene.frame_at(10.0).animating)
    assert_equal(len(scene.changed()), 1)
    assert_equal(scene.store.get(root, custom_w).value().v, 320.0)
    scene.land_frame(root, Rect(20.0, 0.0, 320.0, 120.0))
    scene.present()
    assert_equal(scene.presented(child).value().rect.x, 30.0)


def test_paint_changed_omits_unmoved_children_on_parent_size_only_resize() raises:
    var scene = Scene()
    var parent = NodeId(1)
    var fixed = NodeId(2)
    var grand = NodeId(3)
    var trailing = NodeId(4)
    scene.insert(parent, spec(0.0, 0.0, 300.0, 200.0), Mount.Initial)
    scene.insert(fixed, spec(10.0, 10.0, 50.0, 20.0).with_parent(parent), Mount.Initial)
    scene.insert(grand, spec(2.0, 2.0, 12.0, 12.0).with_parent(fixed), Mount.Initial)
    scene.insert(trailing, spec(260.0, 10.0, 30.0, 20.0).with_parent(parent), Mount.Initial)
    scene.set_ride_trailing(trailing, True)
    _ = scene.frame_at(0.0)

    # Width-only resize at the same origin: fixed and grand keep their paint pose.
    scene.land_frame(parent, Rect(0.0, 0.0, 301.0, 200.0))
    _ = scene.frame_at(1.0 / 165.0)
    assert_true(scene.paint_changed().__contains__(parent))
    assert_true(not scene.paint_changed().__contains__(fixed))
    assert_true(not scene.paint_changed().__contains__(grand))

    # A child with its own paint-only change is still reported.
    scene.land_frame(parent, Rect(0.0, 0.0, 302.0, 200.0))
    scene.set(fixed, prop_FILL(), Color.rgba(1.0, 0.0, 0.0, 1.0))
    _ = scene.frame_at(2.0 / 165.0)
    assert_true(scene.paint_changed().__contains__(fixed))
    assert_true(not scene.paint_changed().__contains__(grand))

    # An origin shift moves every descendant's root-space rect, so all children are reported.
    scene.land_frame(parent, Rect(1.0, 0.0, 302.0, 200.0))
    _ = scene.frame_at(3.0 / 165.0)
    assert_true(scene.paint_changed().__contains__(parent))
    assert_true(scene.paint_changed().__contains__(fixed))
    assert_true(scene.paint_changed().__contains__(grand))
    assert_true(scene.paint_changed().__contains__(trailing))


def test_shrink_to_live_with_many_live_nodes_preserves_order_and_is_idempotent() raises:
    var scene = Scene()
    scene.insert(NodeId(1), NodeSpec(Rect(0.0, 0.0, 800.0, 600.0)), Mount.Initial)
    for i in range(2, 101):
        scene.insert(NodeId(UInt64(i)), NodeSpec(Rect(0.0, Float32(i) * 10.0, 120.0, 8.0)).with_parent(NodeId(1)), Mount.Initial)
    _ = scene.frame_at(0.0)
    assert_equal(scene.len(), 100)

    # 100 live nodes and 0 dead nodes: shrink_to_live must not move anything.
    shrink_to_live(scene)
    assert_equal(scene.len(), 100)
    assert_true(Bool(scene.presented(NodeId(50))))

    # Insert 500 temporary nodes, then unmount them and 50 live nodes; dirty >= 33 live nodes.
    for i in range(200, 700):
        scene.insert(NodeId(UInt64(i)), NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)).with_parent(NodeId(1)), Mount.Initial)
    _ = scene.frame_at(0.1)
    for i in range(51, 101):
        scene.unmount(NodeId(UInt64(i)))
    for i in range(200, 700):
        scene.unmount(NodeId(UInt64(i)))
    _ = scene.frame_at(0.2)
    assert_equal(scene.len(), 50)
    for i in range(2, 41):
        scene.set(NodeId(UInt64(i)), prop_OPACITY(), F32(0.75))
    _ = scene.frame_at(0.3)
    assert_true(scene.presented(NodeId(2)).value().opacity == 0.75)

    shrink_to_live(scene)
    assert_equal(scene.len(), 50)
    assert_true(scene.presented(NodeId(2)).value().opacity == 0.75)
    assert_true(scene.presented(NodeId(40)).value().opacity == 0.75)
    assert_true(scene.presented(NodeId(41)).value().opacity != 0.75)
    assert_true(Bool(scene.presented(NodeId(1))))

    # The second call moves nothing, so the presented values stay the same.
    var rect_after_first = scene.presented(NodeId(10)).value().rect
    shrink_to_live(scene)
    assert_true(scene.presented(NodeId(10)).value().rect == rect_after_first)
    assert_equal(scene.len(), 50)


def test_exact_scroll_pose_and_exact_rest_matches_individual_queries() raises:
    var scene = Scene()
    scene.set_pixel_scale(1.5)
    var parent = NodeId(1)
    var default_child = NodeId(2)
    var anchored_child = NodeId(3)
    var custom_anchor = Vec2(0.2, 0.8)

    scene.insert(parent, NodeSpec(Rect(1.25, 3.125, 240.0, 200.0)), Mount.Initial)
    scene.insert(default_child, NodeSpec(Rect(4.0, 12.3333, 80.0, 24.0)).with_parent(parent), Mount.Initial)
    scene.insert(
        anchored_child,
        NodeSpec(Rect(4.0, 48.6667, 80.0, 24.0)).with_parent(parent).with_transition(
            Transition.asymmetric(
                Transition.scale_anchor(0.92, custom_anchor),
                Transition.scale_anchor(0.95, Vec2(0.9, 0.1)),
            )
        ),
        Mount.Initial,
    )

    # Before the first present, the pose query returns None.
    var ids = List[NodeId]()
    ids.append(parent)
    ids.append(default_child)
    ids.append(anchored_child)
    ids.append(NodeId(999))
    for k in range(len(ids)):
        assert_false(Bool(scene.exact_scroll_pose(ids[k])))

    _ = scene.frame_at(0.0)
    for k in range(3):
        var id = ids[k]
        var pose = scene.exact_scroll_pose(id).value()
        assert_true(pose[0] == scene.exact_rect(id).value())
        assert_equal(pose[1], scene.exact_y_f64(id).value())
        assert_equal(pose[2], scene.anchor_frac(id).value().y)
    assert_equal(scene.exact_scroll_pose(default_child).value()[2], 0.5)
    assert_equal(scene.exact_scroll_pose(anchored_child).value()[2], custom_anchor.y)

    # While animating, the exact rest and its f64 y match the separate queries.
    scene.animate(anchored_child, prop_OFFSET(), Vec2(0.0, 33.3333), Anim.from_spring(Spring(0.3, 0.0)))
    _ = scene.frame_at(1.0 / 60.0)
    assert_true(Bool(scene.exact_rest(anchored_child)))
    assert_true(Bool(scene.exact_rest_y_f64(anchored_child)))

    # The pose survives compaction and clears on unmount.
    shrink_to_live(scene)
    var pose2 = scene.exact_scroll_pose(anchored_child).value()
    assert_true(pose2[0] == scene.exact_rect(anchored_child).value())
    assert_equal(pose2[1], scene.exact_y_f64(anchored_child).value())
    assert_equal(pose2[2], scene.anchor_frac(anchored_child).value().y)
    scene.unmount(anchored_child)
    assert_false(Bool(scene.exact_scroll_pose(anchored_child)))


def _b32(x: Float32) -> UInt32:
    return x.to_bits[DType.uint32]()


def _b64(x: Float64) -> UInt64:
    return x.to_bits[DType.uint64]()


def _rect_bits_eq(a: Rect, b: Rect) -> Bool:
    return _b32(a.x) == _b32(b.x) and _b32(a.y) == _b32(b.y) and _b32(a.w) == _b32(b.w) and _b32(a.h) == _b32(b.h)


def _vec_bits_eq(a: Vec2, b: Vec2) -> Bool:
    return _b32(a.x) == _b32(b.x) and _b32(a.y) == _b32(b.y)


def _color_bits_eq(a: Color, b: Color) -> Bool:
    return _b32(a.r) == _b32(b.r) and _b32(a.g) == _b32(b.g) and _b32(a.b) == _b32(b.b) and _b32(a.a) == _b32(b.a)


def ref_same_paint_pose(
    prev: Presented, cur: Presented, pw: Rect, cw: Rect, po: Vec2, co: Vec2, pr: Rest, cr: Rest
) -> Bool:
    """Test-local reference: the upstream `same_paint_pose_compact` rules, compared by bit pattern."""
    comptime ANIM_MASK = flags.ANIMATED | flags.ANCESTOR_ANIMATED
    if not (
        _rect_bits_eq(prev.rect, cur.rect) and _rect_bits_eq(pw, cw) and _vec_bits_eq(po, co)
        and _b64(pr.origin_x) == _b64(cr.origin_x) and _b64(pr.origin_y) == _b64(cr.origin_y)
        and pr.moving == cr.moving
    ):
        return False
    if cr.moving:
        if not (
            _b32(pr.w) == _b32(cr.w) and _b32(pr.h) == _b32(cr.h)
            and _b64(pr.rest_x) == _b64(cr.rest_x) and _b64(pr.rest_y) == _b64(cr.rest_y)
            and ((prev.flags & ANIM_MASK) != 0) == ((cur.flags & ANIM_MASK) != 0)
        ):
            return False
    return (
        _b32(prev.opacity) == _b32(cur.opacity)
        and _vec_bits_eq(prev.transform.translate, cur.transform.translate)
        and _vec_bits_eq(prev.transform.scale, cur.transform.scale)
        and _b32(prev.transform.rotate) == _b32(cur.transform.rotate)
        and _vec_bits_eq(prev.anchor, cur.anchor)
        and _b32(prev.blur) == _b32(cur.blur)
        and prev.radius == cur.radius
        and _color_bits_eq(prev.fill, cur.fill)
        and prev.mask == cur.mask
        and prev.phase == cur.phase
        and prev.in_flow == cur.in_flow
        and _b32(prev.draw) == _b32(cur.draw)
    )


def test_same_paint_pose_matches_reference() raises:
    """Scene-level part of upstream same_paint_pose_compact_matches_reference_and_plain_active_fast_path.
    Mojo's `Scene.same_paint_pose` reads the current world, origin and rest from the scene, so each case
    sets `scene.rests[i]` for the current rest. The PrevPaintPose storage, anchor-snapshot and exiting-phase
    cases are not ported (no storage module in the port). The compute_plain half is in
    test_plain_active_fast_path_matches_compute."""
    var s = Scene()
    s.set_pixel_scale(1.0)
    var n = NodeId(1)
    var exact = NodeId(2)
    s.insert(n, NodeSpec(Rect(0.01, 0.0, 20.0, 10.0)).with_transition(Transition.opacity()), Mount.Initial)
    s.insert(exact, NodeSpec(Rect(1.0, 0.0, 20.0, 10.0)), Mount.Initial)
    _ = s.frame_at(0.0)
    var ni = Int(s.slot(n).value())
    var ei = Int(s.slot(exact).value())
    var prev_scale = s.presented_scale

    # Scale change: the fractional edge diverges at 2x, so the pose is not the same.
    var pres_n = s.presented(n).value()
    var prev_world_n = s.nodes[ni].world
    var prev_origin_n = s.nodes[ni].origin
    var prev_rest_n = s.rests[ni]
    var cur_2x = pres_n
    cur_2x.rect = snap_rect(Rect(0.01, 0.0, 20.0, 10.0), 2.0)
    assert_false(s.same_paint_pose(pres_n, cur_2x, prev_world_n, prev_origin_n, prev_rest_n, prev_scale, 2.0, ni))
    assert_false(ref_same_paint_pose(pres_n, cur_2x, prev_world_n, prev_world_n, prev_origin_n, prev_origin_n, prev_rest_n, prev_rest_n))

    # The integer-edged node matches at 4x.
    var pres_e = s.presented(exact).value()
    var prev_world_e = s.nodes[ei].world
    var prev_origin_e = s.nodes[ei].origin
    var prev_rest_e = s.rests[ei]
    var cur_4x = pres_e
    cur_4x.rect = snap_rect(Rect(1.0, 0.0, 20.0, 10.0), 4.0)
    assert_true(s.same_paint_pose(pres_e, cur_4x, prev_world_e, prev_origin_e, prev_rest_e, prev_scale, 4.0, ei))
    assert_true(ref_same_paint_pose(pres_e, cur_4x, prev_world_e, prev_world_e, prev_origin_e, prev_origin_e, prev_rest_e, prev_rest_e))

    # A changed fill at the same scale is not the same pose.
    var diff_fill = pres_n
    diff_fill.fill = Color.rgba(0.5, 0.2, 0.1, 1.0)
    assert_false(s.same_paint_pose(pres_n, diff_fill, prev_world_n, prev_origin_n, prev_rest_n, prev_scale, prev_scale, ni))
    assert_false(ref_same_paint_pose(pres_n, diff_fill, prev_world_n, prev_world_n, prev_origin_n, prev_origin_n, prev_rest_n, prev_rest_n))

    # `rest.moving` gates the rest-rect and ANIMATED | ANCESTOR_ANIMATED comparisons.
    var p_rest = prev_rest_n
    p_rest.moving = True
    var r_rest = p_rest
    var prev_mov = pres_n
    prev_mov.flags = flags.ANIMATED
    var cur_mov = pres_n
    cur_mov.flags = 0
    s.rests[ni] = r_rest
    assert_false(s.same_paint_pose(prev_mov, cur_mov, prev_world_n, prev_origin_n, p_rest, prev_scale, prev_scale, ni))
    assert_false(ref_same_paint_pose(prev_mov, cur_mov, prev_world_n, prev_world_n, prev_origin_n, prev_origin_n, p_rest, r_rest))

    cur_mov.flags = flags.ANIMATED
    r_rest.rest_x += 1.0
    s.rests[ni] = r_rest
    assert_false(s.same_paint_pose(prev_mov, cur_mov, prev_world_n, prev_origin_n, p_rest, prev_scale, prev_scale, ni))
    assert_false(ref_same_paint_pose(prev_mov, cur_mov, prev_world_n, prev_world_n, prev_origin_n, prev_origin_n, p_rest, r_rest))

    p_rest.moving = False
    r_rest.moving = False
    cur_mov.flags = 0
    s.rests[ni] = r_rest
    assert_true(s.same_paint_pose(prev_mov, cur_mov, prev_world_n, prev_origin_n, p_rest, prev_scale, prev_scale, ni))
    assert_true(ref_same_paint_pose(prev_mov, cur_mov, prev_world_n, prev_world_n, prev_origin_n, prev_origin_n, p_rest, r_rest))


def _rest_pose(r: Rest) -> RestPose:
    return RestPose(r.origin_x, r.origin_y, r.rest_x, r.rest_y, r.w, r.h, r.moving)


def _capture(s: Scene, i: Int, with_extra: Bool, exiting_gen: UInt32) -> Tuple[PrevPaintPose, Presented]:
    """Upstream `capture`: the node's last pose, world, origin, rest and presented scale. The port keeps no
    `presented_extras` map, so `with_extra` builds the extra from the last presented snapshot (what upstream
    stores when the presented visuals leave the base, or before an anchor change)."""
    var p = s.presented(s.nodes[i].id).value()
    var extra = Optional[PresentedExtra]()
    if with_extra:
        extra = Optional[PresentedExtra](PresentedExtra(p.radius, p.fill, p.mask, p.anchor, exiting_gen))
    var last = LastPose.from_presented(p, with_extra, s.nodes[i].cascaded_intent)
    var prev = PrevPaintPose(last, extra, s.nodes[i].world, s.nodes[i].origin, _rest_pose(s.rests[i]), s.presented_scale)
    return (prev^, p)


def test_same_paint_pose_compact_storage_cases() raises:
    """Storage half of upstream same_paint_pose_compact_matches_reference_and_plain_active_fast_path: the
    `scene_storage.same_paint_pose_compact` rules on a captured PrevPaintPose (scale change, non-base fill,
    rest.moving gates, has_extra with an anchor change, Phase::Exiting generation and mask). The
    compute_plain half is in test_plain_active_fast_path_matches_compute."""
    var s = Scene()
    s.set_pixel_scale(1.0)
    var n = NodeId(1)
    var exact = NodeId(2)
    s.insert(n, NodeSpec(Rect(0.01, 0.0, 20.0, 10.0)).with_transition(Transition.opacity()), Mount.Initial)
    s.insert(exact, NodeSpec(Rect(1.0, 0.0, 20.0, 10.0)), Mount.Initial)
    _ = s.frame_at(0.0)
    var ni = s.slot(n).value()
    var ei = s.slot(exact).value()

    # Scale change: the fractional edge diverges between 1x and 2x; the integer edge matches at 4x.
    var cn = _capture(s, ni, False, 0)
    var prev_n = cn[0].copy()
    var pres_n = cn[1]
    var cur_2x = pres_n
    cur_2x.rect = snap_rect(Rect(0.01, 0.0, 20.0, 10.0), 2.0)
    var vis_n = s.node_visual(ni)
    var anc_n = s.anchor_frac(n).value()
    var got_2x = same_paint_pose_compact(
        prev_n, cur_2x, prev_n.world, prev_n.origin, prev_n.rest, 2.0, vis_n[0], vis_n[1], anc_n, 0, True
    )
    assert_false(got_2x)
    var rn = s.rests[ni]
    assert_equal(got_2x, ref_same_paint_pose(pres_n, cur_2x, prev_n.world, prev_n.world, prev_n.origin, prev_n.origin, rn, rn))

    var ce = _capture(s, ei, False, 0)
    var prev_e = ce[0].copy()
    var cur_4x = ce[1]
    cur_4x.rect = snap_rect(Rect(1.0, 0.0, 20.0, 10.0), 4.0)
    var vis_e = s.node_visual(ei)
    assert_true(same_paint_pose_compact(
        prev_e, cur_4x, prev_e.world, prev_e.origin, prev_e.rest, 4.0, vis_e[0], vis_e[1], s.anchor_frac(exact).value(), 0, False
    ))

    # Non-base visual difference with no extra (`cur_matches_base = false`).
    var diff_fill = pres_n
    diff_fill.fill = Color.rgba(0.5, 0.2, 0.1, 1.0)
    assert_false(same_paint_pose_compact(
        prev_n, diff_fill, prev_n.world, prev_n.origin, prev_n.rest, 1.0, vis_n[0], vis_n[1], anc_n, 0, False
    ))

    # `rest.moving` gates the rest-rect and ANIMATED | ANCESTOR_ANIMATED comparisons.
    var p_mov = prev_n.copy()
    var r_mov = prev_n.rest
    p_mov.rest.moving = True
    r_mov.moving = True
    p_mov.last.flags = flags.ANIMATED
    var c_mov = pres_n
    c_mov.flags = 0
    var pres_mov = pres_n
    pres_mov.flags = flags.ANIMATED
    var p_rest = rn
    p_rest.moving = True
    var r_rest = rn
    r_rest.moving = True
    assert_equal(
        same_paint_pose_compact(p_mov, c_mov, p_mov.world, p_mov.origin, r_mov, 1.0, vis_n[0], vis_n[1], anc_n, 0, True),
        ref_same_paint_pose(pres_mov, c_mov, p_mov.world, p_mov.world, p_mov.origin, p_mov.origin, p_rest, r_rest),
    )
    assert_false(same_paint_pose_compact(p_mov, c_mov, p_mov.world, p_mov.origin, r_mov, 1.0, vis_n[0], vis_n[1], anc_n, 0, True))
    c_mov.flags = flags.ANIMATED
    r_mov.rest_x += 1.0
    assert_false(same_paint_pose_compact(p_mov, c_mov, p_mov.world, p_mov.origin, r_mov, 1.0, vis_n[0], vis_n[1], anc_n, 0, True))
    p_mov.rest.moving = False
    r_mov.moving = False
    c_mov.flags = 0
    assert_true(same_paint_pose_compact(p_mov, c_mov, p_mov.world, p_mov.origin, r_mov, 1.0, vis_n[0], vis_n[1], anc_n, 0, True))
    p_rest.moving = False
    r_rest.moving = False
    r_rest.rest_x += 1.0
    assert_true(ref_same_paint_pose(pres_mov, c_mov, p_mov.world, p_mov.world, p_mov.origin, p_mov.origin, p_rest, r_rest))

    # has_extra through an anchor change: the extra keeps the old anchor, so a shifted anchor differs.
    var next_anc = Vec2(0.2, 0.8)
    var ca = _capture(s, ei, True, 0)
    var prev_anc = ca[0].copy()
    var shifted_anc = ca[1]
    shifted_anc.anchor = Vec2(1.0 + 0.2 * 20.0, 0.8 * 10.0)
    assert_true(Bool(prev_anc.extra))
    assert_false(same_paint_pose_compact(
        prev_anc, shifted_anc, prev_anc.world, prev_anc.origin, prev_anc.rest, 1.0, vis_e[0], vis_e[1], next_anc, 0, False
    ))

    # A non-base fill then an exit: the extra carries the exiting generation.
    s.set(n, prop_FILL(), Color.rgba(0.9, 0.2, 0.1, 1.0))
    _ = s.frame_at(0.01)
    s.remove(n)
    _ = s.frame_at(0.02)
    var pres_ex0 = s.presented(n).value()
    assert_true(pres_ex0.phase.is_exiting(), "expected exiting phase")
    var generation = pres_ex0.phase.generation()
    var cx = _capture(s, ni, True, generation)
    var prev_ex = cx[0].copy()
    var pres_ex = cx[1]
    assert_true(Bool(prev_ex.extra))
    var vis_x = s.node_visual(ni)
    assert_true(same_paint_pose_compact(
        prev_ex, pres_ex, prev_ex.world, prev_ex.origin, prev_ex.rest, 1.0, vis_x[0], vis_x[1], anc_n, 0, False
    ))
    var bad_gen = pres_ex
    bad_gen.phase = Phase.Exiting(generation + 1)
    assert_false(same_paint_pose_compact(
        prev_ex, bad_gen, prev_ex.world, prev_ex.origin, prev_ex.rest, 1.0, vis_x[0], vis_x[1], anc_n, 0, False
    ))
    var bad_mask = pres_ex
    bad_mask.mask = Mask(Sides.all(1.0), Sides())
    assert_false(same_paint_pose_compact(
        prev_ex, bad_mask, prev_ex.world, prev_ex.origin, prev_ex.rest, 1.0, vis_x[0], vis_x[1], anc_n, 0, False
    ))


def _presented_eq(a: Presented, b: Presented) -> Bool:
    return (
        a.node == b.node
        and _rect_bits_eq(a.rect, b.rect)
        and _b32(a.opacity) == _b32(b.opacity)
        and _vec_bits_eq(a.transform.translate, b.transform.translate)
        and _vec_bits_eq(a.transform.scale, b.transform.scale)
        and _b32(a.transform.rotate) == _b32(b.transform.rotate)
        and _vec_bits_eq(a.anchor, b.anchor)
        and _b32(a.blur) == _b32(b.blur)
        and a.radius == b.radius
        and _color_bits_eq(a.fill, b.fill)
        and a.mask == b.mask
        and a.phase == b.phase
        and a.in_flow == b.in_flow
        and a.flags == b.flags
        and _b32(a.draw) == _b32(b.draw)
    )


def _opt_presented_eq(a: Optional[Presented], b: Optional[Presented]) -> Bool:
    if Bool(a) != Bool(b):
        return False
    if not Bool(a):
        return True
    return _presented_eq(a.value(), b.value())


def _opt_rect_eq(a: Optional[Rect], b: Optional[Rect]) -> Bool:
    if Bool(a) != Bool(b):
        return False
    if not Bool(a):
        return True
    return _rect_bits_eq(a.value(), b.value())


def _changed_eq(a: List[Presented], b: List[Presented]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if not _presented_eq(a[i], b[i]):
            return False
    return True


def _assert_scenes_match(mut fast: Scene, mut reference: Scene, ids: List[NodeId], step: String) raises:
    """Upstream assert_scenes_match. Mojo has no dirty_slots or dirty_all, so only the per-node dirty and
    paint_dirty flags are checked. `cascades` is recomputed on every present and is not cleared, so it is
    not checked."""
    assert_true(_changed_eq(fast.changed(), reference.changed()), step + ": changed slice mismatch")
    for k in range(len(ids)):
        var id = ids[k]
        assert_true(fast.contains(id) == reference.contains(id), step + ": contains")
        assert_true(_opt_presented_eq(fast.presented(id), reference.presented(id)), step + ": presented")
        assert_true(_opt_rect_eq(fast.exact_rect(id), reference.exact_rect(id)), step + ": exact_rect")
        assert_true(_opt_rect_eq(fast.world(id), reference.world(id)), step + ": world")
        assert_true(_opt_rect_eq(fast.rest(id), reference.rest(id)), step + ": rest")
    for i in range(len(fast.nodes)):
        assert_true(not fast.nodes[i].dirty and not fast.nodes[i].paint_dirty, step + ": stale dirty flags")


def _build_hierarchy(mut s: Scene) raises:
    """The 30-node, 3-level hierarchy of upstream present_dirty_matches_full_walk."""
    s.insert(NodeId(1), NodeSpec(Rect(0.0, 0.0, 500.0, 400.0)), Mount.Initial)
    s.insert(NodeId(2), NodeSpec(Rect(520.0, 0.0, 300.0, 400.0)), Mount.Initial)
    for p in range(3, 9):
        var root = NodeId(1) if p <= 6 else NodeId(2)
        s.insert(
            NodeId(UInt64(p)),
            NodeSpec(Rect(10.0, Float32(p - 3) * 50.0, 200.0, 40.0))
            .with_parent(root)
            .with_transition(Transition.opacity()),
            Mount.Initial,
        )
    for c in range(9, 21):
        var p = NodeId(UInt64(3 + ((c - 9) % 6)))
        s.insert(
            NodeId(UInt64(c)),
            NodeSpec(Rect(4.0, 4.0, 80.0, 16.0))
            .with_parent(p)
            .with_fill(Color.rgba(0.2, 0.3, 0.4, 1.0))
            .with_radius(Corners.all(4.0)),
            Mount.Initial,
        )
    for g in range(21, 31):
        var c = NodeId(UInt64(9 + ((g - 21) % 10)))
        s.insert(NodeId(UInt64(g)), NodeSpec(Rect(2.0, 2.0, 20.0, 10.0)).with_parent(c), Mount.Initial)
    s.set_ride_trailing(NodeId(9), True)
    s.set_ride_vertical(NodeId(10), 1.0)


def _step_both(
    mut fast: Scene, mut reference: Scene, t: Float64, step: String, ids: List[NodeId]
) raises:
    var fo = fast.frame_at(t)
    var ro = reference.frame_at(t)
    assert_true(_changed_eq(fo.changed, ro.changed), step + ": frame changed mismatch")
    _assert_scenes_match(fast, reference, ids, step)


def test_present_dirty_matches_full_walk_across_clean_paint_only_cascade_present_and_compact() raises:
    """Upstream present_dirty_matches_full_walk_across_clean_paint_only_cascade_present_and_compact. The
    reference scene sets `force_full_present`, as upstream. The port has no sparse dirty_slots path, so the
    fast scene also walks the full order (with the clean early exit); the Rust golden golden/frame_full_walk
    supplies the sparse side."""
    var fast = Scene()
    var reference = Scene()
    reference.force_full_present = True
    _build_hierarchy(fast)
    _build_hierarchy(reference)
    var ids = List[NodeId]()
    for k in range(1, 31):
        ids.append(NodeId(UInt64(k)))

    # 1. Initial full mount.
    _step_both(fast, reference, 0.0, "initial mount", ids)

    # 2. Clean frame, then a clean present(): zero changed nodes.
    _step_both(fast, reference, 1.0 / 120.0, "clean frame 1", ids)
    assert_equal(len(fast.changed()), 0)
    fast.present()
    reference.present()
    assert_equal(len(fast.changed()), 0)
    _assert_scenes_match(fast, reference, ids, "clean present()")

    # 3. Paint-only dirty on NodeId(12) and NodeId(9). Their children and grandchildren must not cascade.
    fast.set(NodeId(12), prop_FILL(), Color.rgba(0.8, 0.1, 0.2, 1.0))
    fast.set(NodeId(9), prop_RADIUS(), Corners.all(8.0))
    reference.set(NodeId(12), prop_FILL(), Color.rgba(0.8, 0.1, 0.2, 1.0))
    reference.set(NodeId(9), prop_RADIUS(), Corners.all(8.0))
    _step_both(fast, reference, 2.0 / 120.0, "sparse paint-only set", ids)
    var ch = fast.changed()
    assert_equal(len(ch), 2)
    assert_true(ch[0].node == NodeId(9))
    assert_true(ch[1].node == NodeId(12))

    # 4. A child is paint_dirty before its parent is dirty in the same commit. The cascade must still reach
    #    the grandchildren.
    fast.set(NodeId(9), prop_FILL(), Color.rgba(0.1, 0.9, 0.3, 1.0))
    fast.set_frame(NodeId(3), Rect(24.0, 0.0, 240.0, 48.0), LayoutAnim.from_spring(Spring.smooth()))
    reference.set(NodeId(9), prop_FILL(), Color.rgba(0.1, 0.9, 0.3, 1.0))
    reference.set_frame(NodeId(3), Rect(24.0, 0.0, 240.0, 48.0), LayoutAnim.from_spring(Spring.smooth()))
    _step_both(fast, reference, 3.0 / 120.0, "child paint_dirty before parent dirty", ids)
    _step_both(fast, reference, 4.0 / 120.0, "cascading spring tick", ids)

    # 5. Trace enabled, then land_frame and a paint-only set, then present().
    var hdr = TraceHeader("test", 800.0, 600.0, 120.0, 1.0)
    fast.set_trace(Optional[MotionTrace](MotionTrace.in_memory(hdr)))
    reference.set_trace(Optional[MotionTrace](MotionTrace.in_memory(hdr)))
    _step_both(fast, reference, 5.0 / 120.0, "trace enabled dirty_all", ids)
    fast.land_frame(NodeId(5), Rect(18.0, 102.0, 200.0, 40.0))
    fast.set(NodeId(14), prop_RADIUS(), Corners.all(6.0))
    fast.present()
    reference.land_frame(NodeId(5), Rect(18.0, 102.0, 200.0, 40.0))
    reference.set(NodeId(14), prop_RADIUS(), Corners.all(6.0))
    reference.present()
    _assert_scenes_match(fast, reference, ids, "present() after frame()")

    # 6. Settle, unmount with an animated exit, pixel scale, compact.
    for k in range(6, 120):
        _step_both(fast, reference, Float64(k) / 120.0, "settling", ids)
    fast.remove(NodeId(8))
    reference.remove(NodeId(8))
    for k in range(40):
        _step_both(fast, reference, 1.1 + Float64(k) / 120.0, "animated exit + retire", ids)
    fast.unmount(NodeId(7))
    fast.set_pixel_scale(2.0)
    reference.unmount(NodeId(7))
    reference.set_pixel_scale(2.0)
    _step_both(fast, reference, 2.0, "unmount + pixel scale", ids)
    fast.set(NodeId(11), prop_FILL(), Color.rgba(0.5, 0.5, 0.5, 1.0))
    shrink_to_live(fast)
    reference.set(NodeId(11), prop_FILL(), Color.rgba(0.5, 0.5, 0.5, 1.0))
    shrink_to_live(reference)
    _step_both(fast, reference, 2.01, "dirty across shrink_to_live", ids)

    # 7. A timed paint-only animation ticks only that one node per frame.
    fast.animate(NodeId(11), prop_RADIUS(), Corners.all(12.0), Anim.from_curve(Curve.tween(0.1, Easing.ease_out())))
    reference.animate(NodeId(11), prop_RADIUS(), Corners.all(12.0), Anim.from_curve(Curve.tween(0.1, Easing.ease_out())))
    _step_both(fast, reference, 2.02, "timed radius start", ids)
    _step_both(fast, reference, 2.05, "timed radius mid", ids)
    assert_equal(len(fast.changed()), 1)
    assert_true(fast.changed()[0].node == NodeId(11))
    var tf = fast.trace.value().contents()
    var tr = reference.trace.value().contents()
    assert_true(tf.byte_length() > 0)
    assert_true(tf == tr, "JSONL motion trace matches")


def _plain_setup(mut sc: Scene, parent: NodeId, child: NodeId, edge_rect: Rect) raises:
    """A moving parent with a plain active child that sits on an edge-lane frame (the upstream fixture)."""
    sc.set_pixel_scale(1.5)
    sc.insert(parent, NodeSpec(Rect(5.0, 8.0, 200.0, 100.0)), Mount.Initial)
    sc.insert(
        child,
        NodeSpec(Rect(0.0, 0.0, 10.0, 10.0)).with_parent(parent).with_opacity(0.75).with_radius(Corners.all(4.0)),
        Mount.Initial,
    )
    _ = sc.frame_at(0.0)
    sc.land_frame(child, edge_rect)
    sc.set_frame(parent, Rect(60.0, 20.0, 200.0, 100.0), LayoutAnim.from_spring(Spring.smooth()))
    sc.set_time(0.02)
    sc.store.tick()


def test_plain_active_fast_path_matches_compute() raises:
    """Plain-active half of upstream same_paint_pose_compact_matches_reference_and_plain_active_fast_path:
    `compute_plain` on a plain active child (edge-lane frame, moving parent) gives the same presented value
    and the same rests as `compute` on an identical scene."""
    var parent = NodeId(10)
    var child = NodeId(11)
    var edge_rect = Rect(1000.0, 0.0, 1e-4, 10.0)
    var fast = Scene()
    var reference = Scene()
    _plain_setup(fast, parent, child, edge_rect)
    _plain_setup(reference, parent, child, edge_rect)
    var pi = Int(fast.slot(parent).value())
    var ci = Int(fast.slot(child).value())
    assert_true(fast.nodes[ci].edge_frame)
    assert_false(Bool(fast.plain_active_frame(pi)))
    var fp = fast.compute(pi, Float32(1.5), False, True, False)
    fast.nodes[pi].last = Optional[Presented](fp)
    var rp = reference.compute(pi, Float32(1.5), False, True, False)
    reference.nodes[pi].last = Optional[Presented](rp)
    var local = fast.plain_active_frame(ci)
    assert_true(Bool(local))
    var fpc = fast.compute_plain(ci, local.value(), Float32(1.5), False, True)
    var rpc = reference.compute(ci, Float32(1.5), False, False, True)
    assert_true(_presented_eq(fpc, rpc))
    assert_equal(_b64(fast.rests[ci].origin_x), _b64(reference.rests[ci].origin_x))
    assert_equal(_b64(fast.rests[ci].origin_y), _b64(reference.rests[ci].origin_y))
    assert_equal(_b64(fast.rests[ci].rest_x), _b64(reference.rests[ci].rest_x))
    assert_equal(_b64(fast.rests[ci].rest_y), _b64(reference.rests[ci].rest_y))
    assert_equal(fast.rests[ci].moving, reference.rests[ci].moving)
    assert_true(fast.rests[ci].moving)
    assert_true(_rect_bits_eq(fast.nodes[ci].world, reference.nodes[ci].world))
    assert_true(_vec_bits_eq(fast.nodes[ci].origin, reference.nodes[ci].origin))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
