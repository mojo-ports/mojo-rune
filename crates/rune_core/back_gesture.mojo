# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/back_gesture.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cross-platform predictive back gesture types (Android 14+ and headless back-gesture dispatch)."""

from std.math import isfinite


enum BackSwipeEdge(Copyable, ImplicitlyCopyable, Equatable):
    case Left
    case Right

    @staticmethod
    def from_android_edge(edge: Int32) -> BackSwipeEdge:
        """Decodes BackEvent.EDGE_LEFT (0) / EDGE_RIGHT (1). Unknown values default to Left."""
        if edge == 1:
            return BackSwipeEdge.Right
        return BackSwipeEdge.Left


union BackGestureEvent(Copyable, ImplicitlyCopyable):
    """One phase of a predictive back gesture. Payloads are positional: touch_y, then edge."""

    case Started(Float32, BackSwipeEdge)
    case Progressed(Float32, Float32, BackSwipeEdge)
    case Cancelled()
    case Committed()


def _sanitize_touch_y(touch_y: Float32) -> Float32:
    if not isfinite(touch_y) or touch_y == 0.0:
        return 0.0
    return touch_y


def sanitized(ev: BackGestureEvent) -> Optional[BackGestureEvent]:
    """Validates an event before delivery: NaN progress is dropped (None), progress is clamped
    into 0..1 (-0.0 becomes 0.0), and non-finite or -0.0 touch_y becomes 0.0."""
    match ev:
        case BackGestureEvent.Started(touch_y, edge):
            return BackGestureEvent.Started(_sanitize_touch_y(touch_y), edge)
        case BackGestureEvent.Progressed(progress, touch_y, edge):
            if progress != progress:
                return None
            var clamped = progress
            if clamped < 0.0:
                clamped = 0.0
            elif clamped > 1.0:
                clamped = 1.0
            if clamped == 0.0:
                clamped = 0.0
            return BackGestureEvent.Progressed(clamped, _sanitize_touch_y(touch_y), edge)
        case BackGestureEvent.Cancelled():
            return BackGestureEvent.Cancelled()
        case BackGestureEvent.Committed():
            return BackGestureEvent.Committed()


def progress(ev: BackGestureEvent) -> Optional[Float32]:
    """Progress (0..1 after sanitizing) for Progressed, else None."""
    match ev:
        case BackGestureEvent.Progressed(p, _, _):
            return p
        case _:
            return None


def touch_y(ev: BackGestureEvent) -> Optional[Float32]:
    """Vertical touch position for Started and Progressed, else None."""
    match ev:
        case BackGestureEvent.Started(t, _):
            return t
        case BackGestureEvent.Progressed(_, t, _):
            return t
        case _:
            return None


def edge(ev: BackGestureEvent) -> Optional[BackSwipeEdge]:
    """Edge the swipe started from for Started and Progressed, else None."""
    match ev:
        case BackGestureEvent.Started(_, e):
            return e
        case BackGestureEvent.Progressed(_, _, e):
            return e
        case _:
            return None


def is_commit(ev: BackGestureEvent) -> Bool:
    match ev:
        case BackGestureEvent.Committed():
            return True
        case _:
            return False
