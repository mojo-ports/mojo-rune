# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-host/src/window/spec/display.rs
# (re-exports the resize types from crates/rune-el/src/window/resize.rs)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Display geometry, resize edges and anchors, window placement, open-as state, and process run
options. The pure parts only.

Deviations from Rust:
- Pixel sizes and positions are `Int` (a u32 size fits), scales are `Float64`.
- `Rect` values are `SIMD[DType.float32, 4]` (top-down `[x, y, w, h]`) or
  `SIMD[DType.float64, 4]` where the platform API gives f64 (AppKit rectangles).
- `OpenAs` is a struct with a kind and a `maximized` flag (no payload enums in Mojo 1.3).
- Deferred to the platform and overlay parts (their callers are not ported): `PlaceRequest`
  (needs `DisplayTarget` and `OverlayPlacement` from overlay/display_id.rs and overlay/options.rs),
  `resize_direction` (winit), the `Display` platform calls (`work_area`, `wide_color`,
  `safe_area`, `auxiliary_top_left_area`, `auxiliary_top_right_area`, which read the OS), and
  the `DisplayId`/`NativeDisplayId` identity on `Display`."""

from std.math import floor, isfinite


enum ResizeEdge(Copyable, ImplicitlyCopyable, Equatable):
    case North
    case South
    case East
    case West
    case NorthEast
    case NorthWest
    case SouthEast
    case SouthWest


enum ResizeAnchor(Copyable, ImplicitlyCopyable, Equatable):
    # Which edge or corner stays fixed when Rune resizes a window. Defaults to TopLeft.

    case TopLeft
    case Top
    case TopRight
    case Left
    case Center
    case Right
    case BottomLeft
    case Bottom
    case BottomRight

    def pins_right(self) -> Bool:
        return self == ResizeAnchor.TopRight or self == ResizeAnchor.Right or self == ResizeAnchor.BottomRight

    def centers_x(self) -> Bool:
        return self == ResizeAnchor.Top or self == ResizeAnchor.Center or self == ResizeAnchor.Bottom

    def pins_bottom(self) -> Bool:
        return self == ResizeAnchor.BottomLeft or self == ResizeAnchor.Bottom or self == ResizeAnchor.BottomRight

    def centers_y(self) -> Bool:
        return self == ResizeAnchor.Left or self == ResizeAnchor.Center or self == ResizeAnchor.Right

    def vertical_fraction(self) -> Float32:
        if self.pins_bottom():
            return 1.0
        if self.centers_y():
            return 0.5
        return 0.0


struct RunOptions(Copyable, ImplicitlyCopyable, Defaultable):
    """Process-level settings applied once, before constructing the native event loop."""

    # macOS: no Dock icon/default menu and no activation at launch. Ignored elsewhere.
    var accessory: Bool

    def __init__(out self):
        self.accessory = False


def _round_half_away(x: Float64) -> Float64:
    """Rust's `f64::round`: halves round away from zero."""
    if x >= 0.0:
        return floor(x + 0.5)
    return -floor(-x + 0.5)


struct Display(Copyable, ImplicitlyCopyable, Equatable):
    """A display in desktop physical-pixel coordinates (origins may be negative)."""

    var position: Tuple[Int, Int]
    var size: Tuple[Int, Int]
    var scale: Float64
    var primary: Bool

    def __init__(out self, position: Tuple[Int, Int], size: Tuple[Int, Int], scale: Float64, primary: Bool):
        self.position = position
        self.size = size
        self.scale = scale
        self.primary = primary

    def __eq__(self, other: Display) -> Bool:
        return (
            self.position == other.position
            and self.size == other.size
            and self.scale == other.scale
            and self.primary == other.primary
        )


def native_bounds_for(
    is_wayland: Bool, position: Tuple[Int, Int], size: Tuple[Int, Int], scale: Float64
) -> SIMD[DType.float64, 4]:
    """`(x, y, width, height)` in the native global top-left space. Wayland sizes are logical, so
    they divide by the scale; other platforms keep the size as it is."""
    var divisor = scale if is_wayland else 1.0
    return SIMD[DType.float64, 4](
        Float64(position[0]),
        Float64(position[1]),
        Float64(size[0]) / divisor,
        Float64(size[1]) / divisor,
    )


def macos_visible_frame_to_work_area(
    primary_height: Float64, visible_frame: SIMD[DType.float64, 4], scale: Float64
) -> Tuple[Tuple[Int, Int], Tuple[Int, Int]]:
    """Converts an AppKit bottom-up `NSScreen.visibleFrame` rectangle (global points, relative to
    the primary screen's bottom-left with height `primary_height`) into top-down physical pixels
    `((x, y), (w, h))`."""
    var s = scale if (scale > 0.0 and isfinite(scale)) else 1.0
    var vx = visible_frame[0]
    var vy = visible_frame[1]
    var vw = max(visible_frame[2], 0.0)
    var vh = max(visible_frame[3], 0.0)
    var top_y = primary_height - vy - vh
    var x = Int(_round_half_away(vx * s))
    var y = Int(_round_half_away(top_y * s))
    var w = Int(_round_half_away(vw * s))
    var h = Int(_round_half_away(vh * s))
    return ((x, y), (w, h))


def macos_safe_area_insets(top: Float64, left: Float64, bottom: Float64, right: Float64) -> SIMD[DType.float32, 4]:
    """Sanitizes AppKit `NSEdgeInsets` (top, left, bottom, right) in logical points into
    `[top, right, bottom, left]` order. Non-finite values become 0."""

    def clean(v: Float64) -> Float32:
        if isfinite(v):
            return Float32(max(v, 0.0))
        return 0.0

    return SIMD[DType.float32, 4](clean(top), clean(right), clean(bottom), clean(left))


def macos_appkit_rect_to_top_down_points(primary_height: Float64, rect: SIMD[DType.float64, 4]) -> Optional[SIMD[DType.float64, 4]]:
    """Converts an AppKit bottom-up `NSScreen` rectangle into top-down global logical points.
    Returns None for empty or non-finite rectangles (such as `NSZeroRect`)."""
    var x = rect[0]
    var y = rect[1]
    var w = rect[2]
    var h = rect[3]
    if not isfinite(primary_height) or not isfinite(x) or not isfinite(y):
        return None
    if not (w > 0.0 and isfinite(w)) or not (h > 0.0 and isfinite(h)):
        return None
    return Optional[SIMD[DType.float64, 4]](SIMD[DType.float64, 4](x, primary_height - y - h, w, h))


struct WindowPlacement(Copyable, ImplicitlyCopyable, Defaultable):
    """A window's place on the desktop, in physical pixels: what to save to reopen it there."""

    # The frame's top-left, the space `WindowOptions::position` takes.
    var position: Tuple[Int, Int]
    # The content's top-left.
    var content_position: Tuple[Int, Int]
    # The content's size, the space `WindowOptions::physical_size` takes.
    var content_size: Tuple[Int, Int]
    # Physical pixels per point on the window's display.
    var scale: Float64
    var maximized: Bool
    var minimized: Bool
    var full_screen: Bool
    # While maximized or minimized, the frame restoring it returns to (Windows only).
    var restore: Optional[Tuple[Tuple[Int, Int], Tuple[Int, Int]]]
    # The display the window is on: its position and size.
    var display: Optional[Tuple[Tuple[Int, Int], Tuple[Int, Int]]]
    # The usable work area of that display (falls back to `display` where unexposed).
    var work_area: Optional[Tuple[Tuple[Int, Int], Tuple[Int, Int]]]

    def __init__(out self):
        self.position = (0, 0)
        self.content_position = (0, 0)
        self.content_size = (0, 0)
        self.scale = 0.0
        self.maximized = False
        self.minimized = False
        self.full_screen = False
        self.restore = None
        self.display = None
        self.work_area = None


enum OpenAsKind(Copyable, ImplicitlyCopyable, Equatable):
    # Normal: a frame. Maximized: maximized. FullScreen: full screen (see `maximized` on OpenAs).

    case Normal
    case Maximized
    case FullScreen


struct OpenAs(Copyable, ImplicitlyCopyable, Defaultable, Equatable):
    """How a window opens or reopens (`App::maximized`, `App::full_screen`, and state captured
    before hiding). `maximized` is read only for `FullScreen`: leaving full screen returns to
    the frame, maximized or not."""

    var kind: OpenAsKind
    var maximized: Bool

    def __init__(out self):
        self.kind = OpenAsKind.Normal
        self.maximized = False

    def __init__(out self, kind: OpenAsKind, maximized: Bool):
        self.kind = kind
        self.maximized = maximized

    def set_maximized(self, on: Bool) -> OpenAs:
        if self.kind == OpenAsKind.FullScreen:
            return OpenAs(OpenAsKind.FullScreen, on)
        if on:
            return OpenAs(OpenAsKind.Maximized, False)
        return OpenAs(OpenAsKind.Normal, False)

    def set_full_screen(self, on: Bool) -> OpenAs:
        if self.kind == OpenAsKind.FullScreen:
            if on:
                return self
            return OpenAs(OpenAsKind.Maximized, False) if self.maximized else OpenAs(OpenAsKind.Normal, False)
        if self.kind == OpenAsKind.Normal and on:
            return OpenAs(OpenAsKind.FullScreen, False)
        if self.kind == OpenAsKind.Maximized and on:
            return OpenAs(OpenAsKind.FullScreen, True)
        return self

    def maximizes(self) -> Bool:
        return self.kind == OpenAsKind.Maximized or (self.kind == OpenAsKind.FullScreen and self.maximized)

    def full_screens(self) -> Bool:
        return self.kind == OpenAsKind.FullScreen
