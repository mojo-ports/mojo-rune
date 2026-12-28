# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/runtime_pods.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure runtime PODs, constants and validators.

Upstream groups these in `pub mod` blocks; Mojo has no nested modules here, so each group is a
prefixed group of top-level names (CLOCK_, FRAME_, CARET_, TEXT_SCALE_, APP_, PACING_, REST_, FRAME_PROFILE_).
Durations are Float64 seconds.
"""

from std.math import isfinite


enum ClockChangeKind(Copyable, ImplicitlyCopyable, Equatable):
    """Kind of system wall-clock or time-zone change."""

    case TimeZoneChanged
    case SignificantTimeChange
    case SystemClockAdjusted


# frame_clock
comptime FRAME_RESUME_STEP: Float64 = 1.0 / 120.0
comptime FRAME_MAX_GAP: Float64 = 0.25


struct FrameStep(Copyable, ImplicitlyCopyable, Equatable):
    """Split animation-time delta for one presented frame."""

    var catch_up: Float64
    var dt: Float64

    def __init__(out self, catch_up: Float64, dt: Float64):
        self.catch_up = catch_up
        self.dt = dt

    def total(self) -> Float64:
        return self.catch_up + self.dt


def frame_split(gap: Float64, running: Bool) -> FrameStep:
    """Step for a frame `gap` seconds after the last; running motion gets the gap clamped to FRAME_MAX_GAP."""
    var total = _clamp(gap, 0.0, FRAME_MAX_GAP)
    var dt = total
    if dt > FRAME_RESUME_STEP:
        dt = FRAME_RESUME_STEP
    var catch_up = 0.0
    if running:
        catch_up = total - dt
    return FrameStep(catch_up, dt)


# caret_blink
comptime CARET_DEFAULT_BLINK_MS: Float64 = 500.0
comptime CARET_MIN_BLINK_MS: Float64 = 50.0
comptime CARET_MAX_BLINK_MS: Float64 = 60_000.0


struct CaretBlinkTiming(Copyable, ImplicitlyCopyable, Equatable):
    """System caret blink durations in seconds: visible (`on`) then hidden (`off`)."""

    var on: Float64
    var off: Float64

    def __init__(out self, on: Float64, off: Float64):
        self.on = on
        self.off = off

    @staticmethod
    def default() -> CaretBlinkTiming:
        return CaretBlinkTiming(CARET_DEFAULT_BLINK_MS / 1000.0, CARET_DEFAULT_BLINK_MS / 1000.0)

    @staticmethod
    def from_millis(on_ms: Float64, off_ms: Float64) -> Optional[CaretBlinkTiming]:
        """None when either side is non-positive or non-finite (steady caret); positive values are clamped."""
        if not isfinite(on_ms) or not isfinite(off_ms) or on_ms <= 0.0 or off_ms <= 0.0:
            return None
        return CaretBlinkTiming(
            _clamp(on_ms, CARET_MIN_BLINK_MS, CARET_MAX_BLINK_MS) / 1000.0,
            _clamp(off_ms, CARET_MIN_BLINK_MS, CARET_MAX_BLINK_MS) / 1000.0,
        )

    @staticmethod
    def from_secs(on: Float64, off: Float64) -> Optional[CaretBlinkTiming]:
        return CaretBlinkTiming.from_millis(on * 1000.0, off * 1000.0)

    def as_secs_pair(self) -> Tuple[Float64, Float64]:
        return (self.on, self.off)


# text_scale
comptime TEXT_SCALE_DEFAULT: Float32 = 1.0
comptime TEXT_SCALE_MIN: Float32 = 0.25
comptime TEXT_SCALE_MAX: Float32 = 5.0


def text_scale_sanitize(scale: Float32) -> Optional[Float32]:
    """Positive finite scale clamped into MIN..=MAX; None for zero, negative, NaN or infinite."""
    if not isfinite(scale) or scale <= 0.0:
        return None
    return _clamp32(scale, TEXT_SCALE_MIN, TEXT_SCALE_MAX)


# app
comptime APP_DEFAULT_TEST_ID_ATTRIBUTE: String = "data-testid"

# pacing: 16_667 microseconds
comptime PACING_TIMER_FRAME: Float64 = 0.016667

# rest: 2 seconds
comptime REST_AFTER_SECS: Float64 = 2.0


# frame_profile
enum FramePhase(Copyable, ImplicitlyCopyable, Equatable):
    """Frame phases timed by opt-in profiling. Order matches the indices of a PHASES-long array."""

    case View
    case Commit
    case Layout
    case Text
    case Paint
    case Apply


comptime FRAME_PROFILE_PHASES: Int = 6


struct ThreadCpuMark(Copyable, ImplicitlyCopyable, Equatable):
    """A raw reading of this thread's CPU clock (ns on macOS and other Unix)."""

    var raw_value: UInt64

    def __init__(out self, raw_value: UInt64):
        self.raw_value = raw_value

    def raw(self) -> UInt64:
        return self.raw_value

    def raw_delta(self, later: ThreadCpuMark) -> UInt64:
        """Units elapsed from self to later, saturating at zero."""
        if later.raw_value > self.raw_value:
            return later.raw_value - self.raw_value
        return 0

    def delta_ns(self, later: ThreadCpuMark) -> Float64:
        """Nanoseconds of thread CPU from self to later (Unix: raw is already ns)."""
        return Float64(self.raw_delta(later))


def _clamp(x: Float64, lo: Float64, hi: Float64) -> Float64:
    if x < lo:
        return lo
    if x > hi:
        return hi
    return x


def _clamp32(x: Float32, lo: Float32, hi: Float32) -> Float32:
    if x < lo:
        return lo
    if x > hi:
        return hi
    return x
