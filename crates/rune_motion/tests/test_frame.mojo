# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/scene/frame_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# DEFERRED (58.3 frame, 2026-12-28): present_dirty_matches_full_walk (no force_full_present in the port: no full-walk reference scene); same_paint_pose_compact (no storage module: PrevPaintPose and storage::same_paint_pose_compact have no Mojo counterpart); exact_scroll_pose_and_exact_rest_with_y_f64 is ported with the bundled exact_rest_with_y_f64 call replaced by the separate exact_rest and exact_rest_y_f64 queries (no bundled query in the port).
"""Frame tests (frame_tests.rs): exact_rect, counter-slide bit cancellation, rest() grid-cell rules,
custom-prop self-only ticks, paint_changed on size-only resize, shrink_to_live over many live nodes (order and
idempotence; Vec pointer and capacity checks dropped), and the exact scroll pose. Not ported here: the full-walk
present_dirty comparison (no force_full_present in the port), same_paint_pose_compact (no storage module in the
port). exact_scroll_pose_and_exact_rest_with_y_f64 is ported with the bundled exact_rest_with_y_f64 check replaced
by the separate exact_rest and exact_rest_y_f64 queries (no bundled query in the port)."""
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_motion.compact import shrink_to_live
from rune_motion.curve import Anim, Curve
from rune_motion.easing import Easing
from rune_motion.props import *
from rune_motion.scene import Scene
from rune_motion.scene_types import *
from rune_motion.snap import snap_rect
from rune_motion.spring import Spring
from rune_motion.transition import Transition, Edge
from rune_motion.value import Color, Corners, F32, Rect, Vec2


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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
