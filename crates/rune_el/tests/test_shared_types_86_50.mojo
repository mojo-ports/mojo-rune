# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/handlers.rs, handlers/pointer.rs,
# scroll/drag_auto_scroll.rs (inline tests and the `speed` cases)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import nan, inf
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_core.keys import Mods
from rune_el.shared_types_86_50 import (
    Drag,
    DragAutoScroll,
    Phase,
    PointerKind,
    PointerMetrics,
    PointerTelemetry,
    SwipeEdge,
)


def sample_drag(edge: Optional[SwipeEdge]) -> Drag:
    return Drag(
        Phase.Move,
        1.0,
        2.0,
        3.0,
        4.0,
        0.5,
        0.25,
        7.0,
        -7.0,
        0.125,
        SIMD[DType.float32, 2](1.0, 2.0),
        SIMD[DType.float32, 4](1.0, 2.0, 3.0, 4.0),
        2,
        False,
        False,
        False,
        True,
        SIMD[DType.float32, 2](10.0, 20.0),
        Optional[SIMD[DType.int32, 2]](SIMD[DType.int32, 2](5, 6)),
        edge,
        Mods(True, False, False, False, False),
        SIMD[DType.float32, 2](0.0, 0.0),
        1.5,
        UInt64(9),
        PointerTelemetry(PointerKind.Touch, UInt64(3), Optional[PointerMetrics]()),
    )


def test_swipe_edge_index_order() raises:
    assert_equal(SwipeEdge.Left.index(), 0)
    assert_equal(SwipeEdge.Right.index(), 1)
    assert_equal(SwipeEdge.Top.index(), 2)
    assert_equal(SwipeEdge.Bottom.index(), 3)


def test_phase_and_kind_equality() raises:
    assert_true(Phase.Down != Phase.Up)
    assert_true(PointerKind.Touch != PointerKind.Mouse)
    assert_true(PointerKind.Pen == PointerKind.Pen)


def test_pointer_telemetry_mouse_default() raises:
    var t = PointerTelemetry.mouse()
    assert_true(t.kind == PointerKind.Mouse)
    assert_equal(t.id, UInt64(0))
    assert_false(Bool(t.metrics))


def test_drag_fields_and_optionals() raises:
    var d = sample_drag(Optional[SwipeEdge](SwipeEdge.Bottom))
    assert_equal(d.dx, 7.0)
    assert_equal(d.clicks, UInt32(2))
    assert_true(d.phase == Phase.Move)
    assert_true(d.edge.value() == SwipeEdge.Bottom)
    assert_equal(d.screen.value()[1], 6)
    assert_true(d.press_mods.shift)
    assert_true(d.telemetry.kind == PointerKind.Touch)
    var none_edge = sample_drag(Optional[SwipeEdge]())
    assert_false(Bool(none_edge.edge))


def test_drag_auto_scroll_defaults() raises:
    var d = DragAutoScroll.default()
    assert_true(d.is_enabled())
    assert_equal(d.edge_zone_points(), 48.0)
    assert_equal(d.max_speed_points(), 900.0)
    assert_equal(d.min_speed_points(), 0.0)
    assert_false(d.allows_pointer_drag())
    assert_true(d.max_zone_fraction_value() == Float32(1.0) / Float32(3.0))


def test_new_clamps_invalid_and_disabled() raises:
    var n = DragAutoScroll.new(-4.0, nan[DType.float32]())
    assert_equal(n.edge_zone_points(), 0.0)
    assert_equal(n.max_speed_points(), 0.0)
    assert_false(n.is_enabled())
    assert_false(DragAutoScroll.disabled().is_enabled())


def test_builders_clamp_and_order() raises:
    var b = DragAutoScroll.new(20.0, 300.0).min_speed(500.0)
    assert_equal(b.min_speed_points(), 300.0)
    var c = DragAutoScroll.new(20.0, 300.0).max_speed(100.0)
    assert_equal(c.max_speed_points(), 100.0)
    assert_equal(c.min_speed_points(), 0.0)
    var f = DragAutoScroll.default().max_zone_fraction(2.0)
    assert_equal(f.max_zone_fraction_value(), 0.5)
    var g = DragAutoScroll.default().max_zone_fraction(inf[DType.float32]())
    assert_equal(g.max_zone_fraction_value(), 0.0)
    assert_true(DragAutoScroll.default().on_pointer_drag(True).allows_pointer_drag())


def test_speed_ramp_default_curve() raises:
    var d = DragAutoScroll.default()
    assert_equal(d.speed(0.0, 0.0, 1000.0), -900.0)
    assert_equal(d.speed(24.0, 0.0, 1000.0), -225.0)
    assert_equal(d.speed(500.0, 0.0, 1000.0), 0.0)
    assert_equal(d.speed(976.0, 0.0, 1000.0), 225.0)
    assert_equal(d.speed(1000.0, 0.0, 1000.0), 900.0)


def test_speed_rejects_invalid_inputs() raises:
    var d = DragAutoScroll.default()
    assert_equal(d.speed(nan[DType.float32](), 0.0, 100.0), 0.0)
    assert_equal(d.speed(0.0, 100.0, 100.0), 0.0)
    assert_equal(d.speed(0.0, 100.0, 50.0), 0.0)
    assert_equal(DragAutoScroll.disabled().speed(0.0, 0.0, 100.0), 0.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
