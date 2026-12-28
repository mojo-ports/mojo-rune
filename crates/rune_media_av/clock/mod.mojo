# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/clock/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Rational frame clock (`fps_num / fps_den`) with audio-slaved realtime playback and
deterministic integer-stepped seek barriers.

Deviations: Rust `ClockState` enum with named payloads is flattened into `FrameClock` fields plus
a `ClockMode` tag; the barrier is only read in `Stepped` mode and the realtime fields only in
`Realtime` mode, so the observable behaviour matches. Rust `ClockError` becomes `Error` with the
Rust `Display` text (see `wrong_mode_error`, `zero_sample_rate_error`, `time_overflow_error`).
Rust `Duration` arguments are total nanoseconds in `UInt128`.
"""

from rune_media_av.clock.barrier import (
    BarrierFailure,
    BarrierStatus,
    FrameBarrier,
    ReadinessKind,
    ReadinessToken,
    SeekReceipt,
    TokenResolution,
)
from rune_media_surface.clock.rational import (
    AudioPosition,
    FrameIndex,
    FrameRate,
    RationalTime,
    frames_to_duration,
)


enum ClockMode(Copyable, Equatable, ImplicitlyCopyable):
    """Operating mode of a `FrameClock`."""

    case Realtime
    case Stepped

    def to_string(self) -> String:
        """Rust `Display for ClockMode`."""
        match self:
            case ClockMode.Realtime:
                return "realtime"
            case ClockMode.Stepped:
                return "stepped"


def wrong_mode_error(expected: ClockMode, actual: ClockMode) -> Error:
    """Rust `ClockError::WrongMode` with its `Display` text."""
    return Error(
        "frame clock is in "
        + actual.to_string()
        + " mode, but operation requires "
        + expected.to_string()
        + " mode"
    )


def zero_sample_rate_error() -> Error:
    """Rust `ClockError::ZeroSampleRate`."""
    return Error("audio sample rate must be non-zero")


def time_overflow_error() -> Error:
    """Rust `ClockError::TimeOverflow`."""
    return Error("rational time arithmetic overflowed")


@fieldwise_init
struct RealtimeStep(Copyable, ImplicitlyCopyable):
    """Video frame selection produced by synchronizing a realtime `FrameClock` against the audio
    clock."""

    var frame: FrameIndex
    var presentation_time: RationalTime
    var audio_time: RationalTime
    var av_offset: RationalTime
    var dropped_frames: UInt64
    var total_dropped_frames: UInt64
    var frame_changed: Bool


def _sat_add_u64(a: UInt64, b: UInt64) -> UInt64:
    if a > 0xFFFFFFFFFFFFFFFF - b:
        return 0xFFFFFFFFFFFFFFFF
    return a + b


def _ge(a: RationalTime, b: RationalTime) -> Bool:
    return not (a < b)


struct FrameClock(Copyable, Movable):
    """Rational timeline frame clock supporting both audio-slaved realtime playback and
    deterministic integer-stepped seeking."""

    var _rate: FrameRate
    var _next_generation: UInt64
    var _mode: ClockMode
    # Realtime state (meaningful when `_mode == Realtime`).
    var _origin_frame: FrameIndex
    var _origin_audio: RationalTime
    var _last_frame: Optional[FrameIndex]
    var _last_audio: RationalTime
    var _total_dropped_frames: UInt64
    # Stepped state (meaningful when `_mode == Stepped`).
    var _barrier: FrameBarrier

    def __init__(
        out self,
        rate: FrameRate,
        next_generation: UInt64,
        mode: ClockMode,
        origin_frame: FrameIndex,
        origin_audio: RationalTime,
        last_audio: RationalTime,
        var barrier: FrameBarrier,
    ):
        self._rate = rate
        self._next_generation = next_generation
        self._mode = mode
        self._origin_frame = origin_frame
        self._origin_audio = origin_audio
        self._last_frame = None
        self._last_audio = last_audio
        self._total_dropped_frames = 0
        self._barrier = barrier^

    @staticmethod
    def realtime(rate: FrameRate) -> FrameClock:
        """New clock in `Realtime` mode anchored at frame 0 and audio time 0."""
        return FrameClock.realtime_anchored(rate, FrameIndex.ZERO, RationalTime.ZERO)

    @staticmethod
    def realtime_anchored(
        rate: FrameRate, origin_frame: FrameIndex, origin_audio: RationalTime
    ) -> FrameClock:
        """New clock in `Realtime` mode anchored at `origin_frame` when audio reads `origin_audio`."""
        return FrameClock(
            rate,
            UInt64(1),
            ClockMode.Realtime,
            origin_frame,
            origin_audio,
            origin_audio,
            FrameBarrier.new(FrameIndex.ZERO, RationalTime.ZERO, UInt64(0)),
        )

    @staticmethod
    def stepped(rate: FrameRate) -> FrameClock:
        """New clock in `Stepped` mode positioned at frame 0."""
        return FrameClock.stepped_at(rate, FrameIndex.ZERO)

    @staticmethod
    def stepped_at(rate: FrameRate, frame: FrameIndex) -> FrameClock:
        """New clock in `Stepped` mode positioned at `frame`."""
        var presentation_time = rate.frame_time(frame)
        return FrameClock(
            rate,
            UInt64(2),
            ClockMode.Stepped,
            FrameIndex.ZERO,
            RationalTime.ZERO,
            RationalTime.ZERO,
            FrameBarrier.new(frame, presentation_time, UInt64(1)),
        )

    def rate(self) -> FrameRate:
        """Exact rational frame rate of this clock."""
        return self._rate

    def mode(self) -> ClockMode:
        """Current operating mode."""
        return self._mode

    def current_frame(self) -> FrameIndex:
        """Current integer frame index."""
        if self._mode == ClockMode.Stepped:
            return self._barrier.frame()
        if self._last_frame:
            return self._last_frame.value()
        return self._origin_frame

    def presentation_time(self) -> RationalTime:
        """Exact rational presentation timestamp of `current_frame()`."""
        return self._rate.frame_time(self.current_frame())

    def total_dropped_frames(self) -> UInt64:
        """Cumulative video frames dropped while in `Realtime` mode (0 in stepped mode)."""
        if self._mode == ClockMode.Realtime:
            return self._total_dropped_frames
        return 0

    def enter_realtime(mut self, origin_frame: FrameIndex, origin_audio: RationalTime):
        """Switches to `Realtime`, anchoring `origin_frame` to `origin_audio` and resetting the
        dropped-frame counter."""
        self._mode = ClockMode.Realtime
        self._origin_frame = origin_frame
        self._origin_audio = origin_audio
        self._last_frame = None
        self._last_audio = origin_audio
        self._total_dropped_frames = 0

    def enter_realtime_from_current(mut self, origin_audio: RationalTime):
        """Switches to `Realtime` starting from `current_frame()` at `origin_audio`."""
        var frame = self.current_frame()
        self.enter_realtime(frame, origin_audio)

    def _alloc_generation(mut self) -> UInt64:
        var generation = self._next_generation
        if generation != 0xFFFFFFFFFFFFFFFF:
            self._next_generation = generation + 1
        return generation

    def enter_stepped(mut self, frame: FrameIndex) -> SeekReceipt:
        """Switches to `Stepped` at `frame`, creating a fresh `FrameBarrier` with a new
        monotonic generation."""
        var generation = self._alloc_generation()
        var presentation_time = self._rate.frame_time(frame)
        var barrier = FrameBarrier.new(frame, presentation_time, generation)
        var receipt = barrier.receipt()
        self._mode = ClockMode.Stepped
        self._barrier = barrier^
        return receipt

    def enter_stepped_at_current(mut self) -> SeekReceipt:
        """Switches to `Stepped` at `current_frame()`."""
        var frame = self.current_frame()
        return self.enter_stepped(frame)

    def set_rate(mut self, rate: FrameRate):
        """Updates the clock's `FrameRate` while preserving `current_frame()`.

        In `Stepped` mode this supersedes the active barrier with a fresh generation so frames
        decoded at the old rate cannot satisfy the new timestamp.
        """
        self._rate = rate
        var current = self.current_frame()
        if self._mode == ClockMode.Realtime:
            self._origin_frame = current
            self._origin_audio = self._last_audio
            self._last_frame = None
        else:
            var generation = self._alloc_generation()
            var presentation_time = rate.frame_time(current)
            self._barrier = FrameBarrier.new(current, presentation_time, generation)

    def sync_audio(mut self, audio_time: RationalTime) raises -> RealtimeStep:
        """Slaves video frame selection to an exact `RationalTime` audio clock reading.

        Computes `frame = origin_frame + floor((audio_time - origin_audio) * fps_num / fps_den)`.
        When the audio clock has advanced by more than one video frame since the previous sync,
        intermediate video frames are dropped instead of drifting audio.
        """
        if self._mode != ClockMode.Realtime:
            raise wrong_mode_error(ClockMode.Realtime, ClockMode.Stepped)
        var rate = self._rate
        var checked_audio = audio_time.checked_sub(self._origin_audio)
        if not checked_audio:
            raise time_overflow_error()
        var delta_audio = checked_audio.value()
        var delta_frames = rate.frame_at_time(delta_audio)
        var frame = self._origin_frame.saturating_add(delta_frames.get())
        var presentation_time = rate.frame_time(frame)
        var delta_frame_time = rate.frame_time(delta_frames)
        var checked_offset = delta_audio.checked_sub(delta_frame_time)
        if not checked_offset:
            raise time_overflow_error()
        var av_offset = checked_offset.value()

        var dropped_frames: UInt64 = 0
        var frame_changed = True
        if self._last_frame:
            var prev = self._last_frame.value()
            if frame.get() == prev.get():
                frame_changed = False
            elif frame.get() > prev.get():
                var span_minus_one = frame.diff(prev) - 1
                if span_minus_one > Int128(0xFFFFFFFFFFFFFFFF):
                    dropped_frames = 0xFFFFFFFFFFFFFFFF
                else:
                    dropped_frames = UInt64(span_minus_one)

        self._total_dropped_frames = _sat_add_u64(self._total_dropped_frames, dropped_frames)
        self._last_frame = frame
        self._last_audio = audio_time

        return RealtimeStep(
            frame,
            presentation_time,
            audio_time,
            av_offset,
            dropped_frames,
            self._total_dropped_frames,
            frame_changed,
        )

    def sync_audio_duration(mut self, audio_nanos: UInt128) raises -> RealtimeStep:
        """Slaves video frame selection to an audio playback Duration given in nanoseconds."""
        return self.sync_audio(RationalTime.from_duration(audio_nanos))

    def sync_audio_samples(mut self, samples: UInt64, sample_rate: UInt32) raises -> RealtimeStep:
        """Slaves video frame selection to an exact sample counter and sample rate
        (`samples / sample_rate` seconds), avoiding nanosecond rounding."""
        var time = RationalTime.from_audio_samples(samples, sample_rate)
        if not time:
            raise zero_sample_rate_error()
        return self.sync_audio(time.value())

    def sync_audio_position(mut self, pos: AudioPosition) raises -> RealtimeStep:
        """Slaves video frame selection directly to an `AudioPosition` snapshot."""
        return self.sync_audio(RationalTime.from_audio_position(pos))

    def _require_stepped(self) raises:
        if self._mode != ClockMode.Stepped:
            raise wrong_mode_error(ClockMode.Stepped, ClockMode.Realtime)

    def seek_frame(mut self, target: FrameIndex) raises -> SeekReceipt:
        """Seeks to an exact integer `target` frame in `Stepped` mode, superseding any previous
        barrier with a new monotonic generation."""
        self._require_stepped()
        var generation = self._alloc_generation()
        var presentation_time = self._rate.frame_time(target)
        var barrier = FrameBarrier.new(target, presentation_time, generation)
        var receipt = barrier.receipt()
        self._barrier = barrier^
        return receipt

    def step_by(mut self, delta: Int64) raises -> SeekReceipt:
        """Steps by a signed integer `delta` frames from `current_frame()` in `Stepped` mode
        (saturating on `i64` bounds)."""
        var target = self.current_frame().saturating_add(delta)
        return self.seek_frame(target)

    def step_next(mut self) raises -> SeekReceipt:
        """Steps forward by +1 frame in `Stepped` mode."""
        return self.step_by(1)

    def step_prev(mut self) raises -> SeekReceipt:
        """Steps backward by -1 frame in `Stepped` mode."""
        return self.step_by(-1)

    def barrier(self) -> Optional[FrameBarrier]:
        """Active `FrameBarrier` in `Stepped` mode, or None in realtime mode."""
        if self._mode == ClockMode.Stepped:
            return Optional(self._barrier.copy())
        return None

    def receipt(self) -> Optional[SeekReceipt]:
        """Active `SeekReceipt` in `Stepped` mode, or None in realtime mode."""
        if self._mode == ClockMode.Stepped:
            return Optional(self._barrier.receipt())
        return None

    def barrier_status(self) -> Optional[BarrierStatus]:
        """Current `BarrierStatus` in `Stepped` mode, or None in realtime mode."""
        if self._mode == ClockMode.Stepped:
            return Optional(self._barrier.status())
        return None

    def register_readiness(mut self, kind: ReadinessKind) raises -> ReadinessToken:
        """Registers a decoder, image, or font resource on the active stepped `FrameBarrier`."""
        self._require_stepped()
        return self._barrier.register(kind)

    def register_readiness_many(
        mut self, kinds: List[ReadinessKind]
    ) raises -> List[ReadinessToken]:
        """Registers multiple resources on the active stepped `FrameBarrier`."""
        self._require_stepped()
        return self._barrier.register_many(kinds)

    def mark_ready(mut self, token: ReadinessToken) raises -> TokenResolution:
        """Reports a `ReadinessToken` as ready on the active stepped `FrameBarrier`."""
        self._require_stepped()
        return self._barrier.mark_ready(token)

    def mark_failed(
        mut self, token: ReadinessToken, reason: String
    ) raises -> TokenResolution:
        """Reports a `ReadinessToken` as failed on the active stepped `FrameBarrier`."""
        self._require_stepped()
        return self._barrier.mark_failed(token, reason)

    def is_stepped_frame_ready(self) -> Bool:
        """True when the active stepped barrier is `Ready` (always False in realtime mode)."""
        if self._mode == ClockMode.Stepped:
            return self._barrier.is_ready()
        return False
