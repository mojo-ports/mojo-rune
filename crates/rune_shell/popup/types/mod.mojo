# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/popup/types.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Value types for the popup host: anchor rectangles, anchor edges, gravity, constraint masks,
input serials, grab policy, parent reference and the shared limits.

Deviations: `PopupSpec` is ported in `rune_shell.popup.mod` because `PopupPlacement` imports these
types (Mojo has no import cycles). The `outcomes` submodule (`PopupHandle`, `PopupOutcome`,
`PopupFallbackReason`, `PopupDismissReason`, `PopupNotification`) is not ported here. Rust
`(f32, f32)` pairs are `SIMD[DType.float32, 2]`. `None` variants are `NoAnchor` / `NoGravity`
and `NoGrab`. `PopupParent` is a struct (root flag plus id) instead of a payload enum.
Constraint flags are `UInt32` constants that `PopupConstraintAdjustment.contains` / `set` take.
"""

from std.math import isinf, isnan


comptime MAX_POPUP_DEPTH: Int = 16
comptime MAX_POPUPS_PER_HOST: Int = 32
comptime MAX_NOTIFICATIONS_PER_HOST: Int = 256
comptime MAX_POPUP_SHADOW_INSETS: Float32 = 128.0
comptime F32_EPSILON: Float32 = 1.1920929e-07

comptime CONSTRAINT_NONE: UInt32 = 0
comptime CONSTRAINT_SLIDE_X: UInt32 = 1
comptime CONSTRAINT_SLIDE_Y: UInt32 = 2
comptime CONSTRAINT_FLIP_X: UInt32 = 4
comptime CONSTRAINT_FLIP_Y: UInt32 = 8
comptime CONSTRAINT_RESIZE_X: UInt32 = 16
comptime CONSTRAINT_RESIZE_Y: UInt32 = 32
comptime CONSTRAINT_DEFAULT: UInt32 = 1 | 2 | 4 | 8
comptime CONSTRAINT_ALL: UInt32 = 1 | 2 | 4 | 8 | 16 | 32


def finite(x: Float32) -> Bool:
    return not isnan(x) and not isinf(x)


def sanitize_shadow_insets(pts: Float32) -> Float32:
    """Non-finite or non-positive values clamp to 0.0; positive values clamp to MAX_POPUP_SHADOW_INSETS."""
    if finite(pts) and pts > 0.0:
        return min(pts, MAX_POPUP_SHADOW_INSETS)
    return 0.0


@fieldwise_init
struct PopupId(Copyable, ImplicitlyCopyable, Movable):
    """Opaque identifier for a popup opened through a PopupHost."""

    var _raw: UInt64

    def raw(self) -> UInt64:
        return self._raw


@fieldwise_init
struct PopupAnchorRect(Copyable, ImplicitlyCopyable, Movable):
    """Rectangle in parent-surface logical points (anchors, configured geometry, work areas)."""

    var _x: Float32
    var _y: Float32
    var _width: Float32
    var _height: Float32

    @staticmethod
    def from_point(x: Float32, y: Float32) -> PopupAnchorRect:
        return PopupAnchorRect(x, y, 0.0, 0.0)

    def to_array(self) -> SIMD[DType.float32, 4]:
        return SIMD[DType.float32, 4](self._x, self._y, self._width, self._height)

    def x(self) -> Float32:
        return self._x

    def y(self) -> Float32:
        return self._y

    def width(self) -> Float32:
        return self._width

    def height(self) -> Float32:
        return self._height

    def right(self) -> Float32:
        return self._x + self._width

    def bottom(self) -> Float32:
        return self._y + self._height

    def center_x(self) -> Float32:
        return self._x + self._width * 0.5

    def center_y(self) -> Float32:
        return self._y + self._height * 0.5

    def is_valid(self) -> Bool:
        """True when all coordinates are finite and neither width nor height is negative."""
        return (
            finite(self._x)
            and finite(self._y)
            and finite(self._width)
            and finite(self._height)
            and self._width >= 0.0
            and self._height >= 0.0
        )

    def is_non_empty(self) -> Bool:
        return self.is_valid() and self._width > 0.0 and self._height > 0.0

    def contains(self, px: Float32, py: Float32) -> Bool:
        if not self.is_valid() or not finite(px) or not finite(py):
            return False
        return px >= self._x and px <= self.right() and py >= self._y and py <= self.bottom()


enum AxisSide(Copyable, ImplicitlyCopyable, Equatable):
    """One-dimensional alignment: Start = Left/Top, End = Right/Bottom."""

    case Start
    case Center
    case End

    def flip(self) -> AxisSide:
        if self == AxisSide.Start:
            return AxisSide.End
        if self == AxisSide.End:
            return AxisSide.Start
        return AxisSide.Center


enum PopupAnchorEdge(Copyable, ImplicitlyCopyable, Equatable):
    """Anchor point or edge on the parent's PopupAnchorRect (mirrors xdg_positioner::anchor)."""

    case NoAnchor
    case Top
    case Bottom
    case Left
    case Right
    case TopLeft
    case BottomLeft
    case TopRight
    case BottomRight

    def axis_x(self) -> AxisSide:
        if self == PopupAnchorEdge.Left or self == PopupAnchorEdge.TopLeft or self == PopupAnchorEdge.BottomLeft:
            return AxisSide.Start
        if self == PopupAnchorEdge.Right or self == PopupAnchorEdge.TopRight or self == PopupAnchorEdge.BottomRight:
            return AxisSide.End
        return AxisSide.Center

    def axis_y(self) -> AxisSide:
        if self == PopupAnchorEdge.Top or self == PopupAnchorEdge.TopLeft or self == PopupAnchorEdge.TopRight:
            return AxisSide.Start
        if self == PopupAnchorEdge.Bottom or self == PopupAnchorEdge.BottomLeft or self == PopupAnchorEdge.BottomRight:
            return AxisSide.End
        return AxisSide.Center

    @staticmethod
    def from_axes(x: AxisSide, y: AxisSide) -> PopupAnchorEdge:
        if x == AxisSide.Center and y == AxisSide.Center:
            return PopupAnchorEdge.NoAnchor
        if x == AxisSide.Center and y == AxisSide.Start:
            return PopupAnchorEdge.Top
        if x == AxisSide.Center and y == AxisSide.End:
            return PopupAnchorEdge.Bottom
        if x == AxisSide.Start and y == AxisSide.Center:
            return PopupAnchorEdge.Left
        if x == AxisSide.End and y == AxisSide.Center:
            return PopupAnchorEdge.Right
        if x == AxisSide.Start and y == AxisSide.Start:
            return PopupAnchorEdge.TopLeft
        if x == AxisSide.Start and y == AxisSide.End:
            return PopupAnchorEdge.BottomLeft
        if x == AxisSide.End and y == AxisSide.Start:
            return PopupAnchorEdge.TopRight
        return PopupAnchorEdge.BottomRight

    def flip_x(self) -> PopupAnchorEdge:
        return PopupAnchorEdge.from_axes(self.axis_x().flip(), self.axis_y())

    def flip_y(self) -> PopupAnchorEdge:
        return PopupAnchorEdge.from_axes(self.axis_x(), self.axis_y().flip())


enum PopupGravity(Copyable, ImplicitlyCopyable, Equatable):
    """Direction a popup expands from its anchor (mirrors xdg_positioner::gravity)."""

    case NoGravity
    case Top
    case Bottom
    case Left
    case Right
    case TopLeft
    case BottomLeft
    case TopRight
    case BottomRight

    def axis_x(self) -> AxisSide:
        if self == PopupGravity.Left or self == PopupGravity.TopLeft or self == PopupGravity.BottomLeft:
            return AxisSide.Start
        if self == PopupGravity.Right or self == PopupGravity.TopRight or self == PopupGravity.BottomRight:
            return AxisSide.End
        return AxisSide.Center

    def axis_y(self) -> AxisSide:
        if self == PopupGravity.Top or self == PopupGravity.TopLeft or self == PopupGravity.TopRight:
            return AxisSide.Start
        if self == PopupGravity.Bottom or self == PopupGravity.BottomLeft or self == PopupGravity.BottomRight:
            return AxisSide.End
        return AxisSide.Center

    @staticmethod
    def from_axes(x: AxisSide, y: AxisSide) -> PopupGravity:
        if x == AxisSide.Center and y == AxisSide.Center:
            return PopupGravity.NoGravity
        if x == AxisSide.Center and y == AxisSide.Start:
            return PopupGravity.Top
        if x == AxisSide.Center and y == AxisSide.End:
            return PopupGravity.Bottom
        if x == AxisSide.Start and y == AxisSide.Center:
            return PopupGravity.Left
        if x == AxisSide.End and y == AxisSide.Center:
            return PopupGravity.Right
        if x == AxisSide.Start and y == AxisSide.Start:
            return PopupGravity.TopLeft
        if x == AxisSide.Start and y == AxisSide.End:
            return PopupGravity.BottomLeft
        if x == AxisSide.End and y == AxisSide.Start:
            return PopupGravity.TopRight
        return PopupGravity.BottomRight

    def flip_x(self) -> PopupGravity:
        return PopupGravity.from_axes(self.axis_x().flip(), self.axis_y())

    def flip_y(self) -> PopupGravity:
        return PopupGravity.from_axes(self.axis_x(), self.axis_y().flip())


@fieldwise_init
struct PopupConstraintAdjustment(Copyable, ImplicitlyCopyable, Movable):
    """Bitmask of xdg_positioner constraint adjustments (flip, then slide, then resize).

    Flags are the CONSTRAINT_* constants of this module.
    """

    var _bits: UInt32

    @staticmethod
    def default() -> PopupConstraintAdjustment:
        return PopupConstraintAdjustment(CONSTRAINT_DEFAULT)

    @staticmethod
    def none() -> PopupConstraintAdjustment:
        return PopupConstraintAdjustment(CONSTRAINT_NONE)

    @staticmethod
    def all() -> PopupConstraintAdjustment:
        return PopupConstraintAdjustment(CONSTRAINT_ALL)

    def bits(self) -> UInt32:
        return self._bits

    @staticmethod
    def from_bits_truncate(bits: UInt32) -> PopupConstraintAdjustment:
        return PopupConstraintAdjustment(bits & CONSTRAINT_ALL)

    def contains(self, flag: UInt32) -> Bool:
        return (self._bits & flag) == flag

    def is_empty(self) -> Bool:
        return self._bits == 0

    def set(self, flag: UInt32, enabled: Bool) -> PopupConstraintAdjustment:
        if enabled:
            return PopupConstraintAdjustment(self._bits | flag)
        return PopupConstraintAdjustment(self._bits & ~flag)

    def union_with(self, other: PopupConstraintAdjustment) -> PopupConstraintAdjustment:
        return PopupConstraintAdjustment(self._bits | other._bits)


enum PopupInputKind(Copyable, ImplicitlyCopyable, Equatable):
    case Pointer
    case Touch
    case Keyboard


@fieldwise_init
struct PopupSerial(Copyable, ImplicitlyCopyable, Movable):
    """Trigger input serial bound to a seat, the serial, the host focus generation and device kind."""

    var _seat: UInt32
    var _serial: UInt32
    var _generation: UInt64
    var _kind: PopupInputKind

    def seat(self) -> UInt32:
        return self._seat

    def serial(self) -> UInt32:
        return self._serial

    def generation(self) -> UInt64:
        return self._generation

    def kind(self) -> PopupInputKind:
        return self._kind


enum PopupGrabPolicy(Copyable, ImplicitlyCopyable, Equatable):
    """Seat-grab policy when opening a popup."""

    case NoGrab
    case PreferGrab
    case RequireGrab


@fieldwise_init
struct PopupParent(Copyable, ImplicitlyCopyable, Movable):
    """Parent that anchors a popup: the root window (_is_root True) or another popup (_popup)."""

    var _is_root: Bool
    var _popup: PopupId

    @staticmethod
    def root_window() -> PopupParent:
        return PopupParent(True, PopupId(0))

    @staticmethod
    def popup(id: PopupId) -> PopupParent:
        return PopupParent(False, id)

    def is_root(self) -> Bool:
        return self._is_root

    def popup_id(self) -> PopupId:
        """The parent popup id; meaningful only when is_root() is False."""
        return self._popup
