# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/handlers.rs (SwipeEdge, Phase, Drag),
# crates/rune-el/src/el/handlers/pointer.rs (PointerKind, PointerMetrics, PointerTelemetry) and
# crates/rune-el/src/el/scroll/drag_auto_scroll.rs (DragAutoScroll)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Handler value types of the rune-el import cycle, part 86.50.

Plain data only: `SwipeEdge`, `Phase`, `Drag` (the gesture record handed to `on_drag` handlers), `PointerKind`,
and the two pointer records `Drag` carries (`PointerMetrics`, `PointerTelemetry`, which upstream defines in
handlers/pointer.rs and which `Drag` needs to be complete), and `DragAutoScroll`, the edge auto-scroll curve.

Not ported here: the `Drag` accessor methods (`cancelled()`, `escaped()`, ...), `PointerEvent`, and the
`DragAutoScroll` use in `El::scroll_drag_auto_scroll`, which belong to the El builder parts.
Field names of `Drag` that clash with upstream accessor methods are kept as fields.

`Drag.data_xy`, `data_rect`, `velocity`, `window` are `SIMD` vectors (`[f32; 2]`, `[f32; 4]`), `screen` is
`Optional` of an int32 pair (`Option<(i32, i32)>`).
"""
from std.math import isfinite
from rune_core.keys import Mods

comptime F2 = SIMD[DType.float32, 2]
comptime F4 = SIMD[DType.float32, 4]
comptime DRAG_AUTO_SCROLL_DEFAULT_EDGE_ZONE: Float32 = 48.0
comptime DRAG_AUTO_SCROLL_DEFAULT_MAX_SPEED: Float32 = 900.0


enum SwipeEdge(Copyable, ImplicitlyCopyable, Equatable):
    """The window edge an `on_edge_drag` swipe starts from (`SwipeEdge` upstream)."""
    case Left
    case Right
    case Top
    case Bottom

    def index(self) -> Int:
        """Position in `SwipeEdge::ALL` order: Left 0, Right 1, Top 2, Bottom 3."""
        if self == SwipeEdge.Left:
            return 0
        if self == SwipeEdge.Right:
            return 1
        if self == SwipeEdge.Top:
            return 2
        return 3


enum Phase(Copyable, ImplicitlyCopyable, Equatable):
    """Gesture phase of a `Drag` (`Phase` upstream)."""
    case Down
    case Move
    case Up


enum PointerKind(Copyable, ImplicitlyCopyable, Equatable):
    """Input device class that originated a pointer event or drag (`PointerKind` upstream; default `Mouse`)."""
    case Mouse
    case Touch
    case Pen


@fieldwise_init
struct PointerMetrics(Copyable, ImplicitlyCopyable):
    """W3C Pointer Events Level 3 telemetry (`PointerMetrics` upstream, `#[non_exhaustive]`)."""
    var pressure: Optional[Float32]
    var tilt_x: Float32
    var tilt_y: Float32
    var twist: Float32
    var contact_size: Optional[F2]
    var tangential_pressure: Optional[Float32]
    var eraser: Bool
    var barrel: Bool


@fieldwise_init
struct PointerTelemetry(Copyable, ImplicitlyCopyable):
    """Telemetry bundle shared by pointer events and drags (`PointerTelemetry` upstream, `#[doc(hidden)]`)."""
    var kind: PointerKind
    var id: UInt64
    var metrics: Optional[PointerMetrics]

    @staticmethod
    def mouse() -> PointerTelemetry:
        """Mouse input with no id and no hardware metrics (upstream `PointerTelemetry::mouse()`)."""
        return PointerTelemetry(PointerKind.Mouse, UInt64(0), Optional[PointerMetrics]())


@fieldwise_init
struct Drag(Copyable, ImplicitlyCopyable):
    """A pointer gesture on an element (`Drag` upstream). Coordinates are in the element's layout points."""
    var phase: Phase
    var x: Float32
    var y: Float32
    var w: Float32
    var h: Float32
    var start_x: Float32
    var start_y: Float32
    var dx: Float32
    var dy: Float32
    var data: Float32
    var data_xy: F2
    var data_rect: F4
    var clicks: UInt32
    var cancelled: Bool
    var escaped: Bool
    var rtl: Bool
    var touch: Bool
    var window: F2
    var screen: Optional[SIMD[DType.int32, 2]]
    var edge: Optional[SwipeEdge]
    var press_mods: Mods
    var velocity: F2
    var time: Float64
    var frame_id: UInt64
    var telemetry: PointerTelemetry


def clamp_non_neg_finite(v: Float32) -> Float32:
    """Finite values clamp below at 0; non-finite values become 0 (upstream `clamp_non_neg_finite`)."""
    if isfinite(v):
        return max(v, Float32(0.0))
    return Float32(0.0)


def default_max_zone_fraction() -> Float32:
    """`DragAutoScroll::DEFAULT_MAX_ZONE_FRACTION`, 1/3 in f32 arithmetic."""
    return Float32(1.0) / Float32(3.0)


def clamp_unit(v: Float32) -> Float32:
    return min(max(v, Float32(0.0)), Float32(1.0))


@fieldwise_init
struct DragAutoScroll(Copyable, ImplicitlyCopyable):
    """Edge auto-scroll configuration of a scroll viewport during an in-app drag (`DragAutoScroll` upstream).

    Builder methods (`edge_zone`, `max_speed`, ...) return a modified copy. Upstream's getters are named
    `*_points` / `*_value` here because the builders already own the plain names.
    """
    var _edge_zone: Float32
    var _max_speed: Float32
    var _min_speed: Float32
    var _max_zone_fraction: Float32
    var _on_pointer_drag: Bool

    @staticmethod
    def new(edge_zone: Float32, max_speed: Float32) -> DragAutoScroll:
        """`DragAutoScroll::new`: negative or non-finite values clamp to 0."""
        return DragAutoScroll(
            clamp_non_neg_finite(edge_zone),
            clamp_non_neg_finite(max_speed),
            Float32(0.0),
            default_max_zone_fraction(),
            False,
        )

    @staticmethod
    def default() -> DragAutoScroll:
        """Upstream `Default`: 48 pt edge zone, 900 pt/s max speed, 1/3 zone fraction, pointer-drag off."""
        return DragAutoScroll(
            DRAG_AUTO_SCROLL_DEFAULT_EDGE_ZONE,
            DRAG_AUTO_SCROLL_DEFAULT_MAX_SPEED,
            Float32(0.0),
            default_max_zone_fraction(),
            False,
        )

    @staticmethod
    def disabled() -> DragAutoScroll:
        """Auto-scroll off on the viewport (all four curve values 0)."""
        return DragAutoScroll(Float32(0.0), Float32(0.0), Float32(0.0), Float32(0.0), False)

    def edge_zone(self, points: Float32) -> DragAutoScroll:
        var out = self
        out._edge_zone = clamp_non_neg_finite(points)
        return out

    def max_speed(self, points_per_sec: Float32) -> DragAutoScroll:
        var out = self
        out._max_speed = clamp_non_neg_finite(points_per_sec)
        if out._min_speed > out._max_speed:
            out._min_speed = out._max_speed
        return out

    def min_speed(self, points_per_sec: Float32) -> DragAutoScroll:
        var out = self
        out._min_speed = min(clamp_non_neg_finite(points_per_sec), out._max_speed)
        return out

    def max_zone_fraction(self, fraction: Float32) -> DragAutoScroll:
        var out = self
        if isfinite(fraction):
            out._max_zone_fraction = min(max(fraction, Float32(0.0)), Float32(0.5))
        else:
            out._max_zone_fraction = Float32(0.0)
        return out

    def on_pointer_drag(self, enabled: Bool) -> DragAutoScroll:
        var out = self
        out._on_pointer_drag = enabled
        return out

    def is_enabled(self) -> Bool:
        return self._edge_zone > 0.0 and self._max_speed > 0.0 and self._max_zone_fraction > 0.0

    def allows_pointer_drag(self) -> Bool:
        return self._on_pointer_drag

    def edge_zone_points(self) -> Float32:
        return self._edge_zone

    def max_speed_points(self) -> Float32:
        return self._max_speed

    def min_speed_points(self) -> Float32:
        return self._min_speed

    def max_zone_fraction_value(self) -> Float32:
        return self._max_zone_fraction

    def speed(self, pointer: Float32, edge_start: Float32, edge_end: Float32) -> Float32:
        """Signed auto-scroll speed in points per second for `pointer` between `edge_start..edge_end`.

        Negative toward `edge_start`, positive toward `edge_end`, 0 when disabled, invalid, or in the center.
        """
        if not self.is_enabled() or not isfinite(pointer) or not isfinite(edge_start) or not isfinite(edge_end):
            return Float32(0.0)
        var extent = edge_end - edge_start
        if extent <= 0.0:
            return Float32(0.0)
        var zone = min(self._edge_zone, extent * self._max_zone_fraction)
        if zone <= 0.0:
            return Float32(0.0)
        var max_speed = self._max_speed
        var min_speed = min(max(self._min_speed, Float32(0.0)), max_speed)
        if pointer < edge_start + zone:
            var t = clamp_unit((edge_start + zone - pointer) / zone)
            return -(min_speed + (max_speed - min_speed) * t * t)
        if pointer > edge_end - zone:
            var t = clamp_unit((pointer - (edge_end - zone)) / zone)
            return min_speed + (max_speed - min_speed) * t * t
        return Float32(0.0)
