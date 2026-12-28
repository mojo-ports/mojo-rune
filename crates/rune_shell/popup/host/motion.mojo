# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/popup/host/motion.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Popup motion pacing state machine: per-popup animation and timed-wake pacing.

Deviations: upstream reads `crate::time::Instant`; here every time is a monotonic `Float64`
seconds value passed in by the caller (`now`), so no clock is owned here. The test-only
`PopupClock::Pinned` variant is not ported. `checked_add` overflow (`None`) cannot occur with
`Float64` seconds, so `record_after_frame` always produces `Waiting`. Rust `Duration` is
`Float64` seconds.
"""

comptime MOTION_FRAME_STEP_SECS: Float64 = 0.008


enum PopupMotionKind(Copyable, ImplicitlyCopyable, Equatable):
    """Tag of PopupMotionState (Idle, Running, Waiting)."""

    case Idle
    case Running
    case Waiting


@fieldwise_init
struct PopupMotionState(Copyable, ImplicitlyCopyable, Movable):
    """Explicit per-popup motion pacing state (no boolean animating flags).

    `last` is valid for Running and Waiting; `due` is valid for Waiting only.
    """

    var _kind: PopupMotionKind
    var _last: Float64
    var _due: Float64

    @staticmethod
    def idle() -> PopupMotionState:
        return PopupMotionState(PopupMotionKind.Idle, 0.0, 0.0)

    @staticmethod
    def running(last: Float64) -> PopupMotionState:
        return PopupMotionState(PopupMotionKind.Running, last, 0.0)

    @staticmethod
    def waiting(last: Float64, due: Float64) -> PopupMotionState:
        return PopupMotionState(PopupMotionKind.Waiting, last, due)

    def kind(self) -> PopupMotionKind:
        return self._kind

    def gap_for_frame(self, now: Float64) -> Float64:
        """Elapsed seconds since the previous frame, or 0.0 when waking from Idle."""
        if self._kind == PopupMotionKind.Idle:
            return 0.0
        return max(now - self._last, 0.0)

    def is_due(self, now: Float64) -> Bool:
        """True when the popup needs a motion or timed-wake frame at now."""
        if self._kind == PopupMotionKind.Idle:
            return False
        if self._kind == PopupMotionKind.Running:
            return now > self._last
        return now >= self._due

    def record_after_frame(
        mut self, now: Float64, animating: Bool, has_next_wake: Bool, next_wake: Float64
    ):
        """Updates pacing in place from the runtime's post-frame animating and next_wake reports at now."""
        if animating:
            self = PopupMotionState.running(now)
        elif has_next_wake:
            self = PopupMotionState.waiting(now, now + next_wake)
        else:
            self = PopupMotionState.idle()

    def next_delay(self, now: Float64, frame_pending: Bool) -> Optional[Float64]:
        """Seconds until the next motion or wake frame, or None when idle or paced by a pending frame callback."""
        if frame_pending:
            return None
        if self._kind == PopupMotionKind.Idle:
            return None
        if self._kind == PopupMotionKind.Running:
            return MOTION_FRAME_STEP_SECS
        return max(self._due - now, 0.0)
