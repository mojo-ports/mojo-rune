# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/handlers/pointer.rs
# (PointerPress, PointerEvent, the PointerMetrics builders and sanitizers, the stylus tilt conversions,
# and the Drag pointer accessors). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Local pointer event record, press point, and pointer telemetry helpers, part 86.13 (partial).

`PointerKind`, `PointerMetrics` and `PointerTelemetry` come from `rune_el.shared_types_86_50`, and are not
redefined here. Upstream's `PointerMetrics` builder and `sanitized` methods are free functions in this file
(`metrics_with_pressure(m, p)` and so on), because Mojo cannot add methods to a struct from another module.

Not ported: the `El::on_pointer_move_local` family and the `Tx` accessors that consume `PointerEvent`, which
belong to the El and Tx parts. `sizes_stay_within_budget` in upstream pointer_tests.rs needs `El` and `Tx`.

`PointerEvent` carries `x, y, w, h` in the element's layout points and `window_x, window_y` in window points.
"""
from std.math import atan2, cos, floor, isfinite, pi, sin
from rune_el.shared_types_86_50 import (
    Drag,
    PointerKind,
    PointerMetrics,
    PointerTelemetry,
)

comptime F2 = SIMD[DType.float32, 2]
comptime RAD_TO_DEG: Float32 = 180.0 / pi


@fieldwise_init
struct PointerPress(Copyable, ImplicitlyCopyable):
    """A press position in window points, suitable for a context-menu anchor (`PointerPress` upstream)."""
    var x: Float32
    var y: Float32


@fieldwise_init
struct PointerEvent(Copyable, ImplicitlyCopyable):
    """Where the pointer is for a local pointer handler (`PointerEvent` upstream, `#[non_exhaustive]`)."""
    var x: Float32
    var y: Float32
    var w: Float32
    var h: Float32
    var window_x: Float32
    var window_y: Float32
    var pressing: Bool
    var telemetry: PointerTelemetry


def clean_zero(v: Float32) -> Float32:
    """Maps negative zero to positive zero (upstream `clean_zero`)."""
    if v == 0.0:
        return 0.0
    return v


def sanitize_pressure(v: Float32) -> Optional[Float32]:
    """Clamps a finite pressure to [0, 1]; `None` for non-finite input."""
    if not isfinite(v):
        return Optional[Float32]()
    return Optional[Float32](clean_zero(min(max(v, 0.0), 1.0)))


def sanitize_tilt(v: Float32) -> Float32:
    """Clamps a finite tilt in degrees to [-90, 90]; 0 for non-finite input."""
    if not isfinite(v):
        return 0.0
    return clean_zero(min(max(v, -90.0), 90.0))


def sanitize_twist(v: Float32) -> Float32:
    """Wraps a finite twist in degrees into [0, 360); 0 for non-finite input."""
    if not isfinite(v):
        return 0.0
    var wrapped = v - 360.0 * floor(v / 360.0)
    if not isfinite(wrapped) or wrapped >= 360.0 or wrapped == 0.0:
        return 0.0
    return wrapped


def sanitize_tangential_pressure(v: Float32) -> Optional[Float32]:
    """Clamps a finite tangential pressure to [-1, 1]; `None` for non-finite input."""
    if not isfinite(v):
        return Optional[Float32]()
    return Optional[Float32](clean_zero(min(max(v, -1.0), 1.0)))


def sanitize_contact_size(width: Float32, height: Float32) -> Optional[F2]:
    """Clamps a finite `[width, height]` to non-negative points; `None` if either axis is non-finite."""
    if not (isfinite(width) and isfinite(height)):
        return Optional[F2]()
    return Optional[F2](F2(clean_zero(max(width, 0.0)), clean_zero(max(height, 0.0))))


def metrics_new() -> PointerMetrics:
    """Empty metrics: no pressure, zero tilt and twist, no contact size, eraser and barrel clear."""
    return PointerMetrics(
        Optional[Float32](), 0.0, 0.0, 0.0, Optional[F2](), Optional[Float32](), False, False
    )


def metrics_with_pressure(m: PointerMetrics, pressure: Float32) -> PointerMetrics:
    var out = m
    out.pressure = sanitize_pressure(pressure)
    return out


def metrics_with_tilt(m: PointerMetrics, tilt_x: Float32, tilt_y: Float32) -> PointerMetrics:
    var out = m
    out.tilt_x = sanitize_tilt(tilt_x)
    out.tilt_y = sanitize_tilt(tilt_y)
    return out


def metrics_with_twist(m: PointerMetrics, twist: Float32) -> PointerMetrics:
    var out = m
    out.twist = sanitize_twist(twist)
    return out


def metrics_with_contact_size(m: PointerMetrics, width: Float32, height: Float32) -> PointerMetrics:
    var out = m
    out.contact_size = sanitize_contact_size(width, height)
    return out


def metrics_with_tangential_pressure(m: PointerMetrics, pressure: Float32) -> PointerMetrics:
    var out = m
    out.tangential_pressure = sanitize_tangential_pressure(pressure)
    return out


def metrics_with_eraser(m: PointerMetrics, eraser: Bool) -> PointerMetrics:
    var out = m
    out.eraser = eraser
    return out


def metrics_with_barrel(m: PointerMetrics, barrel: Bool) -> PointerMetrics:
    var out = m
    out.barrel = barrel
    return out


def metrics_sanitized(m: PointerMetrics) -> PointerMetrics:
    """Copy with every numeric field finite, normalized and clamped to the W3C ranges."""
    var pressure = Optional[Float32]()
    if m.pressure:
        pressure = sanitize_pressure(m.pressure.value())
    var contact = Optional[F2]()
    if m.contact_size:
        var cs = m.contact_size.value()
        contact = sanitize_contact_size(cs[0], cs[1])
    var tangential = Optional[Float32]()
    if m.tangential_pressure:
        tangential = sanitize_tangential_pressure(m.tangential_pressure.value())
    return PointerMetrics(
        pressure,
        sanitize_tilt(m.tilt_x),
        sanitize_tilt(m.tilt_y),
        sanitize_twist(m.twist),
        contact,
        tangential,
        m.eraser,
        m.barrel,
    )


def metrics_is_empty(m: PointerMetrics) -> Bool:
    """True when no telemetry axis or stylus flag is populated."""
    return (
        not m.pressure
        and m.tilt_x == 0.0
        and m.tilt_y == 0.0
        and m.twist == 0.0
        and not m.contact_size
        and not m.tangential_pressure
        and not m.eraser
        and not m.barrel
    )


def metrics_div_contact_size(m: PointerMetrics, divisor: Float32) -> PointerMetrics:
    """Divides `contact_size` by a positive finite divisor; other divisors leave it unchanged."""
    var out = m
    if isfinite(divisor) and divisor > 0.0 and m.contact_size:
        var cs = m.contact_size.value()
        out.contact_size = sanitize_contact_size(cs[0] / divisor, cs[1] / divisor)
    return out


def altitude_azimuth_to_tilt(altitude_rad: Float32, azimuth_rad: Float32) -> Tuple[Float32, Float32]:
    """W3C / UIKit stylus angles in radians to (tilt_x, tilt_y) in degrees. Non-finite input gives (0, 0)."""
    if not (isfinite(altitude_rad) and isfinite(azimuth_rad)):
        return (0.0, 0.0)
    var alt = min(max(altitude_rad, 0.0), pi / 2.0)
    var sin_alt = sin(alt)
    var cos_alt = cos(alt)
    var tilt_x = atan2(cos(azimuth_rad) * cos_alt, sin_alt) * RAD_TO_DEG
    var tilt_y = atan2(sin(azimuth_rad) * cos_alt, sin_alt) * RAD_TO_DEG
    return (sanitize_tilt(tilt_x), sanitize_tilt(tilt_y))


def android_tilt_orientation_to_tilt(tilt_rad: Float32, orientation_rad: Float32) -> Tuple[Float32, Float32]:
    """Android `MotionEvent` stylus angles in radians to W3C (tilt_x, tilt_y) in degrees. Non-finite gives (0, 0)."""
    if not (isfinite(tilt_rad) and isfinite(orientation_rad)):
        return (0.0, 0.0)
    var tilt = min(max(tilt_rad, 0.0), pi / 2.0)
    var sin_t = sin(tilt)
    var cos_t = cos(tilt)
    var tilt_x = atan2(sin(orientation_rad) * sin_t, cos_t) * RAD_TO_DEG
    var tilt_y = atan2(-cos(orientation_rad) * sin_t, cos_t) * RAD_TO_DEG
    return (sanitize_tilt(tilt_x), sanitize_tilt(tilt_y))


def telemetry_sanitized(t: PointerTelemetry) -> PointerTelemetry:
    """Mouse telemetry drops its metrics; touch and pen metrics are sanitized (`PointerTelemetry::sanitized`)."""
    var metrics = Optional[PointerMetrics]()
    if t.kind != PointerKind.Mouse and t.metrics:
        metrics = Optional[PointerMetrics](metrics_sanitized(t.metrics.value()))
    return PointerTelemetry(t.kind, t.id, metrics)


def pointer_event_window(ev: PointerEvent) -> PointerPress:
    """The event point in window points (the popup or context-menu anchor)."""
    return PointerPress(ev.window_x, ev.window_y)


def pointer_event_touch(ev: PointerEvent) -> Bool:
    """True only for direct finger touch input."""
    return ev.telemetry.kind == PointerKind.Touch


def pointer_event_kind(ev: PointerEvent) -> PointerKind:
    return ev.telemetry.kind


def pointer_event_id(ev: PointerEvent) -> UInt64:
    return ev.telemetry.id


def pointer_event_metrics(ev: PointerEvent) -> Optional[PointerMetrics]:
    return ev.telemetry.metrics


def pointer_event_with_touch(ev: PointerEvent, touch: Bool) -> PointerEvent:
    """Tags the event as touch (`True`) or non-touch (`False`), keeping Pen and its metrics when non-touch."""
    var out = ev
    if touch:
        out.telemetry.kind = PointerKind.Touch
    elif ev.telemetry.kind == PointerKind.Touch:
        out.telemetry = PointerTelemetry.mouse()
    return out


def pointer_event_with_mouse(ev: PointerEvent) -> PointerEvent:
    """Resets telemetry to the default mouse kind, for synthetic keyboard, accessibility and file-drop events."""
    var out = ev
    out.telemetry = PointerTelemetry.mouse()
    return out


def drag_pointer_kind(d: Drag) -> PointerKind:
    return d.telemetry.kind


def drag_pointer_id(d: Drag) -> UInt64:
    return d.telemetry.id


def drag_metrics(d: Drag) -> Optional[PointerMetrics]:
    return d.telemetry.metrics
