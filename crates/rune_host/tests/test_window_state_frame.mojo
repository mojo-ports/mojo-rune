# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/state/frame.rs
# Upstream frame_tests.rs covers the App/Tx paths (deferred); these cover the pure frame math.
from std.testing import assert_true, assert_false, assert_equal, TestSuite
from rune_motion.spring import Spring
from rune_host.window.spec.display import ResizeAnchor
from rune_host.window.state.frame import (
    AspectConstraint,
    FrameAnim,
    clamp_outer_to_visible,
    clamp_size,
    clamp_size_with_aspect,
    target,
    pick_visible_area,
    outer_rect_from_insets,
    content_rect_from_insets,
    snap,
    snap_anchored,
    snap_edges,
    rescaled,
    scale_change_size,
    retarget,
)


def f2(a: Float32, b: Float32) -> Tuple[Float32, Float32]:
    return Tuple[Float32, Float32](a, b)


def some2(a: Float32, b: Float32) -> Optional[Tuple[Float32, Float32]]:
    return Optional[Tuple[Float32, Float32]](Tuple[Float32, Float32](a, b))


def rect(x: Float32, y: Float32, w: Float32, h: Float32) -> SIMD[DType.float32, 4]:
    return SIMD[DType.float32, 4](x, y, w, h)


def test_clamp_outer_leaves_fitting_sizes_alone() raises:
    var r = clamp_outer_to_visible(f2(50.0, 50.0), f2(100.0, 100.0), f2(500.0, 400.0), None)
    assert_equal(r[0], 50.0)
    assert_equal(r[1], 50.0)


def test_clamp_outer_shrinks_to_visible_and_not_below_min() raises:
    var r = clamp_outer_to_visible(f2(800.0, 600.0), f2(100.0, 100.0), f2(500.0, 400.0), None)
    assert_equal(r[0], 500.0)
    assert_equal(r[1], 400.0)
    var tiny = clamp_outer_to_visible(f2(800.0, 600.0), f2(300.0, 300.0), f2(200.0, 200.0), None)
    assert_equal(tiny[0], 300.0)


def test_clamp_outer_keeps_aspect() raises:
    var a = AspectConstraint(f2(2.0, 1.0), f2(0.0, 0.0))
    var r = clamp_outer_to_visible(f2(800.0, 800.0), f2(10.0, 10.0), f2(400.0, 400.0), Optional[AspectConstraint](a))
    assert_equal(r[0], 400.0)
    assert_equal(r[1], 200.0)


def test_centred_target_sits_across_and_a_quarter_up() raises:
    var t = target(
        rect(0.0, 0.0, 100.0, 100.0),
        None,
        f2(10.0, 10.0),
        True,
        rect(0.0, 0.0, 1000.0, 800.0),
        ResizeAnchor.TopLeft,
        None,
    )
    assert_equal(t[0], 450.0)
    assert_equal(t[1], 175.0)
    assert_equal(t[2], 100.0)


def test_anchor_pins_the_bottom_right_edge_on_resize() raises:
    var t = target(
        rect(100.0, 100.0, 200.0, 200.0),
        some2(300.0, 150.0),
        f2(10.0, 10.0),
        False,
        rect(0.0, 0.0, 2000.0, 2000.0),
        ResizeAnchor.BottomRight,
        None,
    )
    assert_equal(t[0] + t[2], 300.0)
    assert_equal(t[1] + t[3], 300.0)


def test_pick_visible_area_prefers_the_largest_overlap() raises:
    var screens = List[Tuple[SIMD[DType.float32, 4], SIMD[DType.float32, 4]]]()
    screens.append((rect(0.0, 0.0, 100.0, 100.0), rect(1.0, 1.0, 50.0, 50.0)))
    screens.append((rect(200.0, 0.0, 100.0, 100.0), rect(201.0, 1.0, 50.0, 50.0)))
    var picked = pick_visible_area(rect(0.0, 0.0, 10.0, 10.0), screens)
    assert_true(picked)
    assert_equal(picked.value()[0], 1.0)


def test_pick_visible_area_falls_back_to_the_nearest_screen() raises:
    var screens = List[Tuple[SIMD[DType.float32, 4], SIMD[DType.float32, 4]]]()
    screens.append((rect(0.0, 0.0, 100.0, 100.0), rect(1.0, 1.0, 50.0, 50.0)))
    screens.append((rect(200.0, 0.0, 100.0, 100.0), rect(201.0, 1.0, 50.0, 50.0)))
    var picked = pick_visible_area(rect(-100.0, -100.0, 10.0, 10.0), screens)
    assert_equal(picked.value()[0], 1.0)
    var none = List[Tuple[SIMD[DType.float32, 4], SIMD[DType.float32, 4]]]()
    assert_false(pick_visible_area(rect(0.0, 0.0, 1.0, 1.0), none))


def test_insets_round_trip() raises:
    var outer = outer_rect_from_insets(rect(10.0, 10.0, 100.0, 100.0), rect(2.0, 3.0, 4.0, 5.0))
    assert_equal(outer[0], 8.0)
    assert_equal(outer[1], 7.0)
    assert_equal(outer[2], 106.0)
    assert_equal(outer[3], 108.0)
    var content = content_rect_from_insets(outer, rect(2.0, 3.0, 4.0, 5.0))
    assert_equal(content[0], 10.0)
    assert_equal(content[2], 100.0)
    assert_equal(content[3], 100.0)


def test_snapping_rounds_to_device_pixels() raises:
    var s = snap(rect(1.4, 2.6, 3.0, 4.0), 1.0)
    assert_equal(s[0], 1.0)
    assert_equal(s[1], 3.0)
    var a = snap_anchored(rect(1.4, 2.6, 3.4, 4.0), 1.0, ResizeAnchor.BottomRight)
    assert_equal(a[0] + a[2], snap(rect(0.0, 0.0, 1.4 + 3.4, 0.0), 1.0)[2])
    var e = snap_edges(rect(1.4, 2.6, 3.0, 4.0), 1.0)
    assert_equal(e[0], 1.0)
    assert_equal(e[2], 3.0)


def test_rescale_keeps_logical_size() raises:
    var r = rescaled((100, 50), 1.0, 2.0)
    assert_equal(r[0], 200)
    assert_equal(r[1], 100)
    var kept = scale_change_size((100, 50), 1.0, 2.0, True, False)
    assert_equal(kept[0], 100)


def test_clamp_size_with_aspect() raises:
    var plain = clamp_size(f2(500.0, 500.0), f2(100.0, 100.0), some2(300.0, 300.0))
    assert_equal(plain[0], 300.0)
    var ratio = clamp_size_with_aspect(
        f2(800.0, 800.0),
        f2(10.0, 10.0),
        some2(400.0, 400.0),
        some2(2.0, 1.0),
    )
    assert_equal(ratio[0], 400.0)
    assert_equal(ratio[1], 200.0)


def test_frame_anim_without_spring_is_at_rest_on_the_target() raises:
    var a = FrameAnim(None, 0.0, rect(0.0, 0.0, 10.0, 10.0), SIMD[DType.float32, 4](0.0), rect(5.0, 5.0, 20.0, 20.0))
    assert_true(a.done(0.0))
    var s = a.sample(0.0)
    assert_equal(s[0][2], 20.0)


def test_frame_anim_spring_settles_on_the_target() raises:
    var a = FrameAnim(
        Optional[Spring](Spring.smooth()), 0.0, rect(0.0, 0.0, 10.0, 10.0), SIMD[DType.float32, 4](0.0), rect(0.0, 0.0, 40.0, 40.0)
    )
    assert_false(a.done(0.0))
    var mid = a.sample(0.05)
    assert_true(mid[0][2] > 10.0 and mid[0][2] < 40.0)
    assert_true(a.done(100.0))
    assert_equal(a.sample(100.0)[0][2], 40.0)


def test_retarget_starts_from_where_the_previous_animation_is() raises:
    var first = FrameAnim(
        Optional[Spring](Spring.smooth()), 0.0, rect(0.0, 0.0, 10.0, 10.0), SIMD[DType.float32, 4](0.0), rect(0.0, 0.0, 40.0, 40.0)
    )
    var prev = Optional[FrameAnim](first)
    var next = retarget(prev, Optional[Spring](Spring.smooth()), 0.05, rect(0.0, 0.0, 10.0, 10.0), rect(0.0, 0.0, 80.0, 80.0))
    assert_equal(next.to_rect[2], 80.0)
    assert_equal(next.start, 0.05)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
