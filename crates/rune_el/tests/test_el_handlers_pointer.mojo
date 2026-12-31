# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/handlers/pointer_tests.rs
# (the five tests that need no El, Tx, threads, unwinding or GPU). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.math import abs, pi
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_el.handlers.pointer import (
    PointerEvent,
    altitude_azimuth_to_tilt,
    android_tilt_orientation_to_tilt,
    metrics_is_empty,
    metrics_new,
    metrics_sanitized,
    metrics_with_barrel,
    metrics_with_contact_size,
    metrics_with_eraser,
    metrics_with_pressure,
    metrics_with_tangential_pressure,
    metrics_with_tilt,
    metrics_with_twist,
    metrics_div_contact_size,
    pointer_event_kind,
    pointer_event_id,
    pointer_event_metrics,
    pointer_event_touch,
    pointer_event_with_mouse,
    pointer_event_with_touch,
    sanitize_contact_size,
    sanitize_pressure,
    sanitize_tangential_pressure,
    sanitize_tilt,
    sanitize_twist,
    telemetry_sanitized,
)
from rune_el.shared_types_86_50 import PointerKind, PointerMetrics, PointerTelemetry


def approx(a: Float32, b: Float32) -> Bool:
    return abs(a - b) < 1e-2


def default_event() -> PointerEvent:
    return PointerEvent(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, False, PointerTelemetry.mouse())


def test_pointer_event_defaults_to_mouse_with_no_metrics() raises:
    var ev = default_event()
    assert_true(pointer_event_kind(ev) == PointerKind.Mouse)
    assert_equal(pointer_event_id(ev), UInt64(0))
    assert_false(Bool(pointer_event_metrics(ev)))
    assert_false(pointer_event_touch(ev))
    assert_false(ev.pressing)


def test_metrics_builders_and_sanitization_clamp_and_strip_non_finite() raises:
    assert_true(metrics_is_empty(metrics_new()))

    var m = metrics_new()
    m = metrics_with_pressure(m, 1.8)
    m = metrics_with_tilt(m, -120.0, 95.0)
    m = metrics_with_twist(m, 450.0)
    m = metrics_with_contact_size(m, -3.0, 12.5)
    m = metrics_with_tangential_pressure(m, -2.5)
    m = metrics_with_eraser(m, True)
    m = metrics_with_barrel(m, True)
    assert_false(metrics_is_empty(m))
    assert_equal(m.pressure.value(), 1.0)
    assert_equal(m.tilt_x, -90.0)
    assert_equal(m.tilt_y, 90.0)
    assert_equal(m.twist, 90.0)
    assert_equal(m.contact_size.value()[0], 0.0)
    assert_equal(m.contact_size.value()[1], 12.5)
    assert_equal(m.tangential_pressure.value(), -1.0)
    assert_true(m.eraser)
    assert_true(m.barrel)

    # Non-finite and negative-zero values normalize cleanly.
    var dirty = PointerMetrics(
        Optional[Float32](Float32(0.0) / Float32(0.0)),
        Float32(1.0) / Float32(0.0),
        -0.0,
        -1.0 / Float32(0.0),
        Optional[SIMD[DType.float32, 2]](SIMD[DType.float32, 2](0.0 / 0.0, 4.0)),
        Optional[Float32](1.0 / Float32(0.0)),
        False,
        False,
    )
    var clean = metrics_sanitized(dirty)
    assert_false(Bool(clean.pressure))
    assert_equal(clean.tilt_x, 0.0)
    assert_equal(clean.tilt_y, 0.0)
    assert_equal(clean.twist, 0.0)
    assert_false(Bool(clean.contact_size))
    assert_false(Bool(clean.tangential_pressure))
    assert_true(metrics_is_empty(clean))

    # Primitive sanitizers.
    assert_equal(sanitize_pressure(-0.2).value(), 0.0)
    assert_false(Bool(sanitize_pressure(1.0 / Float32(0.0))))
    assert_equal(sanitize_tilt(0.0 / Float32(0.0)), 0.0)
    assert_equal(sanitize_twist(0.0), 0.0)
    assert_equal(sanitize_twist(360.0), 0.0)
    assert_equal(sanitize_twist(-45.0), 315.0)
    assert_equal(sanitize_twist(-1e-10), 0.0)
    assert_true(sanitize_twist(-1e-6) < 360.0)
    assert_false(Bool(sanitize_contact_size(4.0, 1.0 / Float32(0.0))))
    assert_equal(sanitize_tangential_pressure(1.5).value(), 1.0)
    assert_false(Bool(sanitize_tangential_pressure(0.0 / Float32(0.0))))

    # Scale divisor guards zero/NaN and scales positive values.
    var sized = metrics_with_contact_size(metrics_new(), 24.0, 12.0)
    assert_equal(metrics_div_contact_size(sized, 2.0).contact_size.value()[0], 12.0)
    assert_equal(metrics_div_contact_size(sized, 2.0).contact_size.value()[1], 6.0)
    assert_equal(metrics_div_contact_size(sized, 0.0).contact_size.value()[0], 24.0)
    assert_equal(metrics_div_contact_size(sized, 0.0 / Float32(0.0)).contact_size.value()[0], 24.0)


def test_altitude_azimuth_converts_to_w3c_tilt_degrees() raises:
    var t = altitude_azimuth_to_tilt(pi / 2.0, 0.0)
    assert_true(approx(t[0], 0.0) and approx(t[1], 0.0))
    t = altitude_azimuth_to_tilt(pi / 3.0, 0.0)
    assert_true(approx(t[0], 30.0) and approx(t[1], 0.0))
    t = altitude_azimuth_to_tilt(pi / 3.0, pi / 2.0)
    assert_true(approx(t[0], 0.0) and approx(t[1], 30.0))
    t = altitude_azimuth_to_tilt(pi / 3.0, pi)
    assert_true(approx(t[0], -30.0) and approx(t[1], 0.0))
    t = altitude_azimuth_to_tilt(0.0, 0.0)
    assert_true(approx(t[0], 90.0) and approx(t[1], 0.0))
    t = altitude_azimuth_to_tilt(0.0, pi / 4.0)
    assert_true(approx(t[0], 90.0) and approx(t[1], 90.0))
    var nan_in = altitude_azimuth_to_tilt(0.0 / Float32(0.0), 0.0)
    assert_equal(nan_in[0], 0.0)
    assert_equal(nan_in[1], 0.0)
    var inf_in = altitude_azimuth_to_tilt(pi / 3.0, 1.0 / Float32(0.0))
    assert_equal(inf_in[0], 0.0)
    assert_equal(inf_in[1], 0.0)


def test_android_tilt_orientation_converts_to_w3c_tilt_degrees() raises:
    var t = android_tilt_orientation_to_tilt(0.0, 0.0)
    assert_true(approx(t[0], 0.0) and approx(t[1], 0.0))
    t = android_tilt_orientation_to_tilt(pi / 6.0, pi / 2.0)
    assert_true(approx(t[0], 30.0) and approx(t[1], 0.0))
    t = android_tilt_orientation_to_tilt(pi / 6.0, 0.0)
    assert_true(approx(t[0], 0.0) and approx(t[1], -30.0))
    t = android_tilt_orientation_to_tilt(pi / 6.0, pi)
    assert_true(approx(t[0], 0.0) and approx(t[1], 30.0))
    t = android_tilt_orientation_to_tilt(pi / 6.0, -pi / 2.0)
    assert_true(approx(t[0], -30.0) and approx(t[1], 0.0))
    var nan_in = android_tilt_orientation_to_tilt(0.0 / Float32(0.0), 0.0)
    assert_equal(nan_in[0], 0.0)
    assert_equal(nan_in[1], 0.0)


def test_with_touch_preserves_pen_and_with_mouse_resets_to_mouse() raises:
    var pen_metrics = metrics_with_tilt(metrics_with_pressure(metrics_new(), 0.6), 15.0, -10.0)
    var ev = default_event()
    ev.telemetry = PointerTelemetry(PointerKind.Pen, UInt64(9), Optional[PointerMetrics](pen_metrics))

    var still_pen = pointer_event_with_touch(ev, False)
    assert_true(pointer_event_kind(still_pen) == PointerKind.Pen)
    assert_equal(pointer_event_id(still_pen), UInt64(9))
    assert_true(pointer_event_metrics(still_pen).value().pressure.value() == 0.6)
    assert_false(pointer_event_touch(still_pen))

    var as_mouse = pointer_event_with_mouse(still_pen)
    assert_true(pointer_event_kind(as_mouse) == PointerKind.Mouse)
    assert_equal(pointer_event_id(as_mouse), UInt64(0))
    assert_false(Bool(pointer_event_metrics(as_mouse)))

    # Mouse telemetry always strips metrics on sanitize.
    var stripped = telemetry_sanitized(PointerTelemetry(PointerKind.Mouse, UInt64(1), Optional[PointerMetrics](pen_metrics)))
    assert_true(stripped.kind == PointerKind.Mouse)
    assert_equal(stripped.id, UInt64(1))
    assert_false(Bool(stripped.metrics))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
