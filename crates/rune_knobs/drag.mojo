# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-knobs/src/drag.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Drag state machine and window-margin clamping for the floating knobs panel header.

The Rust `DragInner` wraps this state in `rune::Live` and a `Mutex`; the port keeps the pure
state machine (`step_panel_drag`) and the clamp maths. Single-threaded, so no lock."""
from std.math import isfinite, sqrt

comptime PANEL_PAD: Float32 = 10.0
comptime MARGIN: Float32 = 12.0
comptime HEAD_H: Float32 = 22.0
comptime HEAD_PAD_BOTTOM: Float32 = 4.0
comptime HEADER_STRIP_H: Float32 = PANEL_PAD + HEAD_H + HEAD_PAD_BOTTOM
comptime DRAG_SLOP: Float32 = 4.0


@fieldwise_init
struct Vec2(Copyable, ImplicitlyCopyable, Equatable):
    var x: Float32
    var y: Float32


@fieldwise_init
struct OptVec(Copyable, ImplicitlyCopyable):
    """`Option<[f32; 2]>`: `has` says whether `v` is set."""
    var has: Bool
    var v: Vec2


@fieldwise_init
struct Bounds(Copyable, ImplicitlyCopyable):
    """`Option<((layer_w, layer_h), (panel_w, panel_h))>`, flattened: `has` gates the rest."""
    var has: Bool
    var layer_w: Float32
    var layer_h: Float32
    var panel_w: Float32
    var panel_h: Float32


@fieldwise_init
struct PendingDrag(Copyable, ImplicitlyCopyable):
    var anchor: Vec2
    var before: Vec2
    var uncommitted: Bool


@fieldwise_init
struct DraggingDrag(Copyable, ImplicitlyCopyable):
    var anchor: Vec2
    var before: Vec2
    var current: Vec2


union PanelDrag(Copyable):
    """Explicit drag phase for the floating panel header."""

    case Idle(OptVec)
    case Pending(PendingDrag)
    case Dragging(DraggingDrag)


@fieldwise_init
struct DownEvent(Copyable, ImplicitlyCopyable):
    var fallback_clamped: Vec2
    var fallback_before: Vec2
    var bounds: Bounds
    var menu_open: Bool


@fieldwise_init
struct MoveEvent(Copyable, ImplicitlyCopyable):
    var dx: Float32
    var dy: Float32
    var pin: Vec2
    var bounds: Bounds


@fieldwise_init
struct UpEvent(Copyable, ImplicitlyCopyable):
    var dx: Float32
    var dy: Float32
    var bounds: Bounds
    var cancelled: Bool


union PanelDragEvent(Copyable):
    case Down(DownEvent)
    case Move(MoveEvent)
    case Up(UpEvent)


union PanelDragStep(Copyable):
    """Effect requested by `step_panel_drag`."""

    case LiveOnly(OptVec)
    case Promote(Vec2)
    case Commit(Vec2)


def _clean(v: Float32) -> Float32:
    if isfinite(v) and v != 0.0:
        return v
    return 0.0


def sanitize_offset(offset: Vec2) -> Vec2:
    return Vec2(_clean(offset.x), _clean(offset.y))


def clamp_panel_offset(offset: Vec2, layer_w: Float32, layer_h: Float32, panel_w: Float32, panel_h: Float32) -> Vec2:
    """Clamps the panel's shift from its default top-right dock so it stays inside `MARGIN` when it fits."""
    var d = sanitize_offset(offset)
    var lw = max(layer_w, 0.0) if isfinite(layer_w) else Float32(0.0)
    var lh = max(layer_h, 0.0) if isfinite(layer_h) else Float32(0.0)
    var pw = max(panel_w, 0.0) if isfinite(panel_w) else Float32(0.0)
    var ph = max(panel_h, 0.0) if isfinite(panel_h) else Float32(0.0)
    if lw <= 0.0 or lh <= 0.0 or pw <= 0.0 or ph <= 0.0:
        return d
    var default_x = lw - MARGIN - pw
    var x: Float32
    if lw >= pw + 2.0 * MARGIN:
        x = min(max(default_x + d.x, MARGIN), default_x)
    else:
        x = max(lw - pw, 0.0) * 0.5
    var default_y = MARGIN
    var y: Float32
    if lh >= ph + 2.0 * MARGIN:
        y = min(max(default_y + d.y, MARGIN), lh - MARGIN - ph)
    else:
        y = min(max(lh - HEADER_STRIP_H, 0.0), MARGIN)
    return sanitize_offset(Vec2(x - default_x, y - default_y))


def clamp_to_bounds(offset: Vec2, bounds: Bounds) -> Vec2:
    if bounds.has:
        return clamp_panel_offset(offset, bounds.layer_w, bounds.layer_h, bounds.panel_w, bounds.panel_h)
    return sanitize_offset(offset)


def _moved_offset(anchor: Vec2, dx: Float32, dy: Float32, bounds: Bounds) -> Vec2:
    return clamp_to_bounds(Vec2(anchor.x + dx, anchor.y + dy), bounds)


def _delta_from_pin(current: Vec2, pin: Vec2) -> Vec2:
    var p = sanitize_offset(pin)
    return sanitize_offset(Vec2(current.x - p.x, current.y - p.y))


def step_panel_drag(mut state: PanelDrag, event: PanelDragEvent) -> PanelDragStep:
    """Advances the header drag by one event; returns the effect the caller applies."""
    var cur = state.copy()
    match event:
        case PanelDragEvent.Down(e):
            var anchor: Vec2
            var before: Vec2
            var uncommitted: Bool
            var was_dragging: Bool
            match cur:
                case PanelDrag.Idle(stored):
                    if stored.has:
                        anchor = clamp_to_bounds(stored.v, e.bounds)
                        before = sanitize_offset(stored.v)
                        uncommitted = True
                    else:
                        anchor = sanitize_offset(e.fallback_clamped)
                        before = sanitize_offset(e.fallback_before)
                        uncommitted = False
                    was_dragging = False
                case PanelDrag.Pending(p):
                    anchor = p.anchor
                    before = p.before
                    uncommitted = p.uncommitted
                    was_dragging = False
                case PanelDrag.Dragging(d):
                    anchor = sanitize_offset(e.fallback_clamped)
                    before = d.before
                    uncommitted = False
                    was_dragging = True
            state = PanelDrag.Pending(PendingDrag(anchor, before, uncommitted))
            if e.menu_open or was_dragging:
                return PanelDragStep.Promote(Vec2(0.0, 0.0))
            return PanelDragStep.LiveOnly(OptVec(True, Vec2(0.0, 0.0)))
        case PanelDragEvent.Move(e):
            if not isfinite(e.dx) or not isfinite(e.dy):
                return PanelDragStep.LiveOnly(OptVec(False, Vec2(0.0, 0.0)))
            match cur:
                case PanelDrag.Idle(_):
                    return PanelDragStep.LiveOnly(OptVec(False, Vec2(0.0, 0.0)))
                case PanelDrag.Pending(p):
                    if sqrt(e.dx * e.dx + e.dy * e.dy) <= DRAG_SLOP:
                        return PanelDragStep.LiveOnly(OptVec(False, Vec2(0.0, 0.0)))
                    var current = _moved_offset(p.anchor, e.dx, e.dy, e.bounds)
                    state = PanelDrag.Dragging(DraggingDrag(p.anchor, p.before, current))
                    return PanelDragStep.Promote(_delta_from_pin(current, e.pin))
                case PanelDrag.Dragging(d):
                    var current = _moved_offset(d.anchor, e.dx, e.dy, e.bounds)
                    state = PanelDrag.Dragging(DraggingDrag(d.anchor, d.before, current))
                    return PanelDragStep.LiveOnly(OptVec(True, _delta_from_pin(current, e.pin)))
        case PanelDragEvent.Up(e):
            match cur:
                case PanelDrag.Idle(_):
                    return PanelDragStep.LiveOnly(OptVec(False, Vec2(0.0, 0.0)))
                case PanelDrag.Pending(p):
                    state = PanelDrag.Idle(OptVec(p.uncommitted, p.before))
                    return PanelDragStep.LiveOnly(OptVec(True, Vec2(0.0, 0.0)))
                case PanelDrag.Dragging(d):
                    var commit: Vec2
                    if e.cancelled:
                        commit = d.before
                    elif isfinite(e.dx) and isfinite(e.dy):
                        commit = _moved_offset(d.anchor, e.dx, e.dy, e.bounds)
                    else:
                        commit = d.current
                    state = PanelDrag.Idle(OptVec(True, commit))
                    return PanelDragStep.Commit(commit)
