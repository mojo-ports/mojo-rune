# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/popup/placement.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Anchored popup placement compatible with xdg_positioner, and its deterministic solver.

Deviations: Rust `(f32, f32)` pairs are `SIMD[DType.float32, 2]`; `Option` fields are Mojo
`Optional`. Rust `const fn` constructors and builders are plain `def` (Mojo 1.3 has no const
evaluation for these). Builders take `var self` and return the updated value. Struct fields carry
a leading underscore because Mojo does not allow a field and a method to share a name. The
`round()` used for physical sizes is half-away-from-zero, like Rust `f32::round`, because Mojo's
`round` rounds half to even.
"""

from std.math import floor

from rune_shell.popup.types.mod import (
    AxisSide,
    CONSTRAINT_FLIP_X,
    CONSTRAINT_FLIP_Y,
    CONSTRAINT_RESIZE_X,
    CONSTRAINT_RESIZE_Y,
    CONSTRAINT_SLIDE_X,
    CONSTRAINT_SLIDE_Y,
    F32_EPSILON,
    PopupAnchorEdge,
    PopupAnchorRect,
    PopupConstraintAdjustment,
    PopupGravity,
    finite,
)


def sanitize_scale_factor(scale_factor: Float32) -> Float32:
    """Non-finite or non-positive scale factors fall back to 1.0."""
    if finite(scale_factor) and scale_factor > 0.0:
        return scale_factor
    return 1.0


def round_half_away(x: Float32) -> Float32:
    """Rust `f32::round`: nearest integer, halves away from zero."""
    if x < 0.0:
        return -round_half_away(-x)
    var f = floor(x)
    if x - f >= 0.5:
        return f + 1.0
    return f


@fieldwise_init
struct AxisInput(Copyable, Movable):
    var anchor_pos: Float32
    var anchor_len: Float32
    var size: Float32
    var min_size: Float32
    var anchor_side: AxisSide
    var gravity_side: AxisSide
    var offset: Float32
    var bounds_min: Float32
    var bounds_max: Float32
    var allow_flip: Bool
    var allow_slide: Bool
    var allow_resize: Bool


@fieldwise_init
struct AxisOutput(Copyable, Movable):
    var pos: Float32
    var size: Float32
    var flipped: Bool
    var slid: Bool
    var resized: Bool
    var constrained: Bool


@fieldwise_init
struct PopupPlacement(Copyable, ImplicitlyCopyable, Movable):
    """Anchored placement request modeled on Wayland's xdg_positioner.

    Construct with the static constructors (`below`, `above`, `right_of`, `left_of`, `at_point`)
    or `PopupPlacement(anchor_rect, size)`, then refine with the builder methods.
    """

    var _anchor_rect: PopupAnchorRect
    var _size: SIMD[DType.float32, 2]
    var _min_size: SIMD[DType.float32, 2]
    var _anchor: PopupAnchorEdge
    var _gravity: PopupGravity
    var _offset: SIMD[DType.float32, 2]
    var _gap: SIMD[DType.float32, 2]
    var _constraints: PopupConstraintAdjustment
    var _reactive: Bool
    var _parent_size: Optional[SIMD[DType.float32, 2]]
    var _parent_configure_serial: Optional[UInt32]

    def __init__(out self, anchor_rect: PopupAnchorRect, size: SIMD[DType.float32, 2]):
        """Default placement anchored at anchor_rect's bottom-left, expanding down-right."""
        self._anchor_rect = anchor_rect
        self._size = size
        self._min_size = SIMD[DType.float32, 2](1.0, 1.0)
        self._anchor = PopupAnchorEdge.BottomLeft
        self._gravity = PopupGravity.BottomRight
        self._offset = SIMD[DType.float32, 2](0.0, 0.0)
        self._gap = SIMD[DType.float32, 2](0.0, 0.0)
        self._constraints = PopupConstraintAdjustment.default()
        self._reactive = False
        self._parent_size = None
        self._parent_configure_serial = None

    @staticmethod
    def below(anchor_rect: PopupAnchorRect, size: SIMD[DType.float32, 2], gap: Float32) -> PopupPlacement:
        """Below anchor_rect (left-aligned) with vertical gap; flipped above keeps the same gap."""
        return PopupPlacement(anchor_rect, size).anchor(PopupAnchorEdge.BottomLeft).gravity(
            PopupGravity.BottomRight
        ).gap_xy(0.0, gap)

    @staticmethod
    def above(anchor_rect: PopupAnchorRect, size: SIMD[DType.float32, 2], gap: Float32) -> PopupPlacement:
        return PopupPlacement(anchor_rect, size).anchor(PopupAnchorEdge.TopLeft).gravity(
            PopupGravity.TopRight
        ).gap_xy(0.0, gap)

    @staticmethod
    def right_of(anchor_rect: PopupAnchorRect, size: SIMD[DType.float32, 2], gap: Float32) -> PopupPlacement:
        return PopupPlacement(anchor_rect, size).anchor(PopupAnchorEdge.TopRight).gravity(
            PopupGravity.BottomRight
        ).gap_xy(gap, 0.0)

    @staticmethod
    def left_of(anchor_rect: PopupAnchorRect, size: SIMD[DType.float32, 2], gap: Float32) -> PopupPlacement:
        return PopupPlacement(anchor_rect, size).anchor(PopupAnchorEdge.TopLeft).gravity(
            PopupGravity.BottomLeft
        ).gap_xy(gap, 0.0)

    @staticmethod
    def at_point(x: Float32, y: Float32, size: SIMD[DType.float32, 2]) -> PopupPlacement:
        """Expands down-right from logical point (x, y) (context menus)."""
        return PopupPlacement(PopupAnchorRect.from_point(x, y), size).anchor(
            PopupAnchorEdge.TopLeft
        ).gravity(PopupGravity.BottomRight)

    def anchor_rect(self) -> PopupAnchorRect:
        return self._anchor_rect

    def size(self) -> SIMD[DType.float32, 2]:
        return self._size

    def min_size(var self, width: Float32, height: Float32) -> PopupPlacement:
        self._min_size = SIMD[DType.float32, 2](width, height)
        return self^

    def get_min_size(self) -> SIMD[DType.float32, 2]:
        return self._min_size

    def anchor(var self, edge: PopupAnchorEdge) -> PopupPlacement:
        self._anchor = edge
        return self^

    def get_anchor(self) -> PopupAnchorEdge:
        return self._anchor

    def gravity(var self, gravity: PopupGravity) -> PopupPlacement:
        self._gravity = gravity
        return self^

    def get_gravity(self) -> PopupGravity:
        return self._gravity

    def offset(var self, x: Float32, y: Float32) -> PopupPlacement:
        self._offset = SIMD[DType.float32, 2](x, y)
        return self^

    def get_offset(self) -> SIMD[DType.float32, 2]:
        return self._offset

    def gap(var self, gap: Float32) -> PopupPlacement:
        """Symmetric separation along the outward-separating axis (anchor and gravity on the same non-center side)."""
        var ax = self._anchor.axis_x()
        var gx = self._gravity.axis_x()
        var ay = self._anchor.axis_y()
        var gy = self._gravity.axis_y()
        var sep_x = (ax == AxisSide.Start and gx == AxisSide.Start) or (ax == AxisSide.End and gx == AxisSide.End)
        var sep_y = (ay == AxisSide.Start and gy == AxisSide.Start) or (ay == AxisSide.End and gy == AxisSide.End)
        self._gap = SIMD[DType.float32, 2](gap if sep_x else 0.0, gap if sep_y else 0.0)
        return self^

    def gap_xy(var self, gap_x: Float32, gap_y: Float32) -> PopupPlacement:
        self._gap = SIMD[DType.float32, 2](gap_x, gap_y)
        return self^

    def get_gap(self) -> SIMD[DType.float32, 2]:
        return self._gap

    def constraints(var self, constraints: PopupConstraintAdjustment) -> PopupPlacement:
        self._constraints = constraints
        return self^

    def get_constraints(self) -> PopupConstraintAdjustment:
        return self._constraints

    def flip_x(var self, enabled: Bool) -> PopupPlacement:
        self._constraints = self._constraints.set(CONSTRAINT_FLIP_X, enabled)
        return self^

    def flip_y(var self, enabled: Bool) -> PopupPlacement:
        self._constraints = self._constraints.set(CONSTRAINT_FLIP_Y, enabled)
        return self^

    def slide_x(var self, enabled: Bool) -> PopupPlacement:
        self._constraints = self._constraints.set(CONSTRAINT_SLIDE_X, enabled)
        return self^

    def slide_y(var self, enabled: Bool) -> PopupPlacement:
        self._constraints = self._constraints.set(CONSTRAINT_SLIDE_Y, enabled)
        return self^

    def resize_x(var self, enabled: Bool) -> PopupPlacement:
        self._constraints = self._constraints.set(CONSTRAINT_RESIZE_X, enabled)
        return self^

    def resize_y(var self, enabled: Bool) -> PopupPlacement:
        self._constraints = self._constraints.set(CONSTRAINT_RESIZE_Y, enabled)
        return self^

    def reactive(var self, reactive: Bool) -> PopupPlacement:
        """Requests compositor repositioning when the parent moves or resizes (xdg_positioner.set_reactive)."""
        self._reactive = reactive
        return self^

    def is_reactive(self) -> Bool:
        return self._reactive

    def parent_size(var self, width: Float32, height: Float32) -> PopupPlacement:
        """Content-local parent logical size hint (xdg_positioner.set_parent_size, v3+)."""
        self._parent_size = SIMD[DType.float32, 2](width, height)
        return self^

    def get_parent_size(self) -> Optional[SIMD[DType.float32, 2]]:
        return self._parent_size

    def parent_configure_serial(var self, serial: UInt32) -> PopupPlacement:
        self._parent_configure_serial = serial
        return self^

    def get_parent_configure_serial(self) -> Optional[UInt32]:
        return self._parent_configure_serial

    def is_valid(self) -> Bool:
        """True when coordinates, sizes, offset, gap and parent size are finite and satisfy xdg_positioner rules."""
        var parent_ok = True
        if self._parent_size:
            var p = self._parent_size.value()
            parent_ok = finite(p[0]) and finite(p[1]) and p[0] > 0.0 and p[1] > 0.0
        return (
            self._anchor_rect.is_valid()
            and finite(self._size[0])
            and finite(self._size[1])
            and self._size[0] > 0.0
            and self._size[1] > 0.0
            and finite(self._min_size[0])
            and finite(self._min_size[1])
            and self._min_size[0] >= 0.0
            and self._min_size[1] >= 0.0
            and finite(self._offset[0])
            and finite(self._offset[1])
            and finite(self._gap[0])
            and finite(self._gap[1])
            and self._gap[0] >= 0.0
            and self._gap[1] >= 0.0
            and parent_ok
        )

    def effective_anchor_rect(self) -> PopupAnchorRect:
        """Returns the anchor rect inflated outward by gap, so a flip keeps the gap on the opposite side."""
        var gx: Float32 = self._gap[0] if (finite(self._gap[0]) and self._gap[0] > 0.0) else 0.0
        var gy: Float32 = self._gap[1] if (finite(self._gap[1]) and self._gap[1] > 0.0) else 0.0
        return PopupAnchorRect(
            self._anchor_rect.x() - gx,
            self._anchor_rect.y() - gy,
            self._anchor_rect.width() + gx * 2.0,
            self._anchor_rect.height() + gy * 2.0,
        )

    def resolve_in_bounds(self, usable_area: PopupAnchorRect, scale_factor: Float32) -> ResolvedPopupPlacement:
        """Resolves the placement in usable_area with xdg_positioner precedence: Flip, Slide, Resize."""
        var scale = sanitize_scale_factor(scale_factor)
        var eff = self.effective_anchor_rect()

        var x_res = resolve_axis(
            AxisInput(
                eff.x(),
                eff.width(),
                max(self._size[0], 1.0),
                max(self._min_size[0], 1.0),
                self._anchor.axis_x(),
                self._gravity.axis_x(),
                self._offset[0],
                usable_area.x(),
                usable_area.right(),
                self._constraints.contains(CONSTRAINT_FLIP_X),
                self._constraints.contains(CONSTRAINT_SLIDE_X),
                self._constraints.contains(CONSTRAINT_RESIZE_X),
            )
        )

        var y_res = resolve_axis(
            AxisInput(
                eff.y(),
                eff.height(),
                max(self._size[1], 1.0),
                max(self._min_size[1], 1.0),
                self._anchor.axis_y(),
                self._gravity.axis_y(),
                self._offset[1],
                usable_area.y(),
                usable_area.bottom(),
                self._constraints.contains(CONSTRAINT_FLIP_Y),
                self._constraints.contains(CONSTRAINT_SLIDE_Y),
                self._constraints.contains(CONSTRAINT_RESIZE_Y),
            )
        )

        var rect = PopupAnchorRect(x_res.pos, y_res.pos, x_res.size, y_res.size)
        var phys_w = max(round_half_away(rect.width() * scale), 1.0)
        var phys_h = max(round_half_away(rect.height() * scale), 1.0)

        return ResolvedPopupPlacement(
            rect,
            SIMD[DType.uint32, 2](UInt32(min(phys_w, 4294967040.0)), UInt32(min(phys_h, 4294967040.0))),
            scale,
            x_res.flipped,
            y_res.flipped,
            x_res.slid,
            y_res.slid,
            x_res.resized,
            y_res.resized,
            x_res.constrained or y_res.constrained,
        )


@fieldwise_init
struct ResolvedPopupPlacement(Copyable, ImplicitlyCopyable, Movable):
    """Output of PopupPlacement.resolve_in_bounds."""

    var _rect: PopupAnchorRect
    var _physical_size: SIMD[DType.uint32, 2]
    var _scale_factor: Float32
    var _flipped_x: Bool
    var _flipped_y: Bool
    var _slid_x: Bool
    var _slid_y: Bool
    var _resized_x: Bool
    var _resized_y: Bool
    var _constrained: Bool

    def rect(self) -> PopupAnchorRect:
        """Final logical popup rectangle relative to the parent window geometry."""
        return self._rect

    def physical_size(self) -> SIMD[DType.uint32, 2]:
        """Physical pixel size (width, height) rounded at scale_factor (>= 1)."""
        return self._physical_size

    def physical_rect(self) -> SIMD[DType.int32, 4]:
        """Physical pixel rectangle [x, y, width, height] rounded at scale_factor."""
        var px = Int32(round_half_away(self._rect.x() * self._scale_factor))
        var py = Int32(round_half_away(self._rect.y() * self._scale_factor))
        return SIMD[DType.int32, 4](
            px,
            py,
            Int32(min(self._physical_size[0], UInt32(Int32.max))),
            Int32(min(self._physical_size[1], UInt32(Int32.max))),
        )

    def scale_factor(self) -> Float32:
        return self._scale_factor

    def flipped_x(self) -> Bool:
        return self._flipped_x

    def flipped_y(self) -> Bool:
        return self._flipped_y

    def slid_x(self) -> Bool:
        return self._slid_x

    def slid_y(self) -> Bool:
        return self._slid_y

    def resized_x(self) -> Bool:
        return self._resized_x

    def resized_y(self) -> Bool:
        return self._resized_y

    def is_constrained(self) -> Bool:
        """True if the popup was still at least partly outside the usable area after all adjustments."""
        return self._constrained


def unadjusted_axis(
    anchor_pos: Float32,
    anchor_len: Float32,
    size: Float32,
    anchor_side: AxisSide,
    gravity_side: AxisSide,
    offset: Float32,
) -> Float32:
    var anchor_point: Float32
    if anchor_side == AxisSide.Start:
        anchor_point = anchor_pos
    elif anchor_side == AxisSide.Center:
        anchor_point = anchor_pos + anchor_len * 0.5
    else:
        anchor_point = anchor_pos + anchor_len
    var origin: Float32
    if gravity_side == AxisSide.Start:
        origin = anchor_point - size
    elif gravity_side == AxisSide.Center:
        origin = anchor_point - size * 0.5
    else:
        origin = anchor_point
    return origin + offset


def is_axis_constrained(pos: Float32, size: Float32, lo: Float32, hi: Float32) -> Bool:
    return pos < lo or (pos + size) > hi


def slide_positive(cur: Float32, size: Float32, lo: Float32, hi: Float32) -> Float32:
    if cur < lo and (cur + size) < hi:
        var need = lo - cur
        var room = hi - (cur + size)
        return cur + min(need, room)
    return cur


def slide_negative(cur: Float32, size: Float32, lo: Float32, hi: Float32) -> Float32:
    if (cur + size) > hi and cur > lo:
        var need = (cur + size) - hi
        var room = cur - lo
        return cur - min(need, room)
    return cur


def slide_axis(pos: Float32, size: Float32, lo: Float32, hi: Float32, gravity_side: AxisSide) -> Float32:
    """Slide in gravity order (xdg_positioner): gravity-start slides negative first, others positive first."""
    var p = pos
    if gravity_side == AxisSide.Start:
        p = slide_negative(p, size, lo, hi)
        p = slide_positive(p, size, lo, hi)
    else:
        p = slide_positive(p, size, lo, hi)
        p = slide_negative(p, size, lo, hi)
    return p


def resolve_axis(input: AxisInput) -> AxisOutput:
    var avail = max(input.bounds_max - input.bounds_min, 0.0)
    var pos = unadjusted_axis(
        input.anchor_pos,
        input.anchor_len,
        input.size,
        input.anchor_side,
        input.gravity_side,
        input.offset,
    )
    var size = input.size
    var flipped = False
    var slid = False
    var resized = False
    var active_gravity = input.gravity_side

    # 1) Flip: invert anchor and gravity; revert if the flipped placement is also constrained.
    if input.allow_flip and is_axis_constrained(pos, size, input.bounds_min, input.bounds_max):
        var flipped_anchor = input.anchor_side.flip()
        var flipped_gravity = input.gravity_side.flip()
        if flipped_anchor != input.anchor_side or flipped_gravity != input.gravity_side:
            var candidate = unadjusted_axis(
                input.anchor_pos,
                input.anchor_len,
                size,
                flipped_anchor,
                flipped_gravity,
                input.offset,
            )
            if not is_axis_constrained(candidate, size, input.bounds_min, input.bounds_max):
                pos = candidate
                active_gravity = flipped_gravity
                flipped = True

    # 2) Slide: move along the axis until unconstrained or blocked on both sides.
    if input.allow_slide and is_axis_constrained(pos, size, input.bounds_min, input.bounds_max):
        var candidate = slide_axis(pos, size, input.bounds_min, input.bounds_max, active_gravity)
        if abs(candidate - pos) > F32_EPSILON:
            pos = candidate
            slid = True

    # 3) Resize: clip to usable bounds while respecting min_size (capped by available space).
    if input.allow_resize and is_axis_constrained(pos, size, input.bounds_min, input.bounds_max):
        var floor_len: Float32 = 1.0
        if avail >= 1.0:
            floor_len = max(min(input.min_size, avail), 1.0)
        var clipped_start = max(pos, input.bounds_min)
        var clipped_end = min(pos + size, input.bounds_max)
        var clipped_len = max(clipped_end - clipped_start, floor_len)
        var new_pos = clipped_start
        if clipped_start + clipped_len > input.bounds_max and avail >= clipped_len:
            new_pos = input.bounds_max - clipped_len
        if abs(new_pos - pos) > F32_EPSILON or abs(clipped_len - size) > F32_EPSILON:
            pos = new_pos
            size = clipped_len
            resized = True

    var constrained = is_axis_constrained(pos, size, input.bounds_min, input.bounds_max)
    return AxisOutput(pos, size, flipped, slid, resized, constrained)
