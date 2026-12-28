# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/macos/gestures.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure macOS gesture, swipe, and cursor-rect inset helpers (AppKit-free).

Ported: the resize-edge inset, the NSEvent phase bit constants, swipe-to-button mapping, the
window-style inset flags (taken as plain booleans instead of `NSWindowStyleMask`), the cursor-rect
action (taken as a plain rectangle instead of `NSRect`), and the synthetic-motion de-duplication
key (`f64` bit patterns). `NSEventPhase` takes the raw `UInt64` phase bits.
"""

from std.memory import bitcast
from std.math import isfinite
from rune_window.event import MouseButton


comptime MACOS_RESIZE_EDGE_INSET: Float64 = 4.0

comptime PHASE_NONE: UInt64 = 0
comptime PHASE_BEGAN: UInt64 = 1 << 0
comptime PHASE_STATIONARY: UInt64 = 1 << 1
comptime PHASE_CHANGED: UInt64 = 1 << 2
comptime PHASE_ENDED: UInt64 = 1 << 3
comptime PHASE_CANCELLED: UInt64 = 1 << 4
comptime PHASE_MAY_BEGIN: UInt64 = 1 << 5


enum CursorRectKind(Copyable, ImplicitlyCopyable, Equatable):
    case Invisible
    case Custom


struct CursorRect(Copyable, ImplicitlyCopyable, Equatable):
    """A rectangle in `RuneView`'s flipped local coordinates (plain-data stand-in for `NSRect`)."""
    var x: Float64
    var y: Float64
    var width: Float64
    var height: Float64

    def __init__(out self, x: Float64, y: Float64, width: Float64, height: Float64):
        self.x = x
        self.y = y
        self.width = width
        self.height = height


struct CursorRectAction(Copyable, ImplicitlyCopyable):
    var kind: CursorRectKind
    var rect: CursorRect

    def __init__(out self, kind: CursorRectKind, rect: CursorRect):
        self.kind = kind
        self.rect = rect


struct PositionKey(Copyable, ImplicitlyCopyable, Equatable):
    """Bit patterns of a physical position, so equal floats compare equal as keys."""
    var x_bits: UInt64
    var y_bits: UInt64

    def __init__(out self, x_bits: UInt64, y_bits: UInt64):
        self.x_bits = x_bits
        self.y_bits = y_bits

    def __eq__(self, other: Self) -> Bool:
        return self.x_bits == other.x_bits and self.y_bits == other.y_bits


def swipe_button(delta_x: Float64, delta_y: Float64, phase: UInt64) -> Optional[MouseButton]:
    """Maps a horizontal swipe to Back (positive x) or Forward; vertical or non-finite is None."""
    if phase != PHASE_NONE and phase != PHASE_ENDED:
        return None
    if not isfinite(delta_x) or not isfinite(delta_y) or abs(delta_x) <= abs(delta_y):
        return None
    if delta_x > 0.0:
        return MouseButton.Back()
    return MouseButton.Forward()


def cursor_rect_inset_flags(
    titled: Bool, resizable: Bool, fullscreen: Bool, full_size_content: Bool
) -> Tuple[Bool, Bool]:
    """(inset edges, inset top) for a window style; a resizable titled non-fullscreen frame insets."""
    var resizable_frame = titled and resizable and not fullscreen
    return (resizable_frame, resizable_frame and full_size_content)


def cursor_rect_action(
    visible: Bool,
    bounds: CursorRect,
    inset_edges: Bool,
    inset_top: Bool,
) -> Optional[CursorRectAction]:
    """Invisible covers `bounds`; a visible cursor is inset when `inset_edges` is set."""
    if not visible:
        return CursorRectAction(CursorRectKind.Invisible, bounds)
    var rect = bounds
    if inset_edges:
        var inset = MACOS_RESIZE_EDGE_INSET
        var top = inset if inset_top else 0.0
        var width = bounds.width - inset * 2.0
        var height = bounds.height - top - inset
        if not isfinite(width) or not isfinite(height) or width <= 0.0 or height <= 0.0:
            return None
        rect = CursorRect(bounds.x + inset, bounds.y + top, width, height)
    return CursorRectAction(CursorRectKind.Custom, rect)


def physical_position_key(x: Float64, y: Float64) -> PositionKey:
    return PositionKey(bitcast[DType.uint64](x), bitcast[DType.uint64](y))


def should_emit_synthetic_mouse_motion(
    has_last: Bool, last: PositionKey, x: Float64, y: Float64
) -> Bool:
    """True unless the last emitted location equals this position."""
    if not has_last:
        return True
    return not (last == physical_position_key(x, y))


# DEFERRED: mouse_moved_tracking_options needs rune_objc NSTrackingAreaOptions bit values (AppKit).
# DEFERRED: scroll_wheel_phase and gesture_phase map rune_objc NSEventPhase, an AppKit enum.
# DEFERRED: current_event_is_first_mouse, record_first_mouse and first_mouse_key read NSEvent/NSApplication
#           and a thread_local (Cell) that has no Mojo 1.3 port without globals.
