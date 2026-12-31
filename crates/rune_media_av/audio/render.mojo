# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/audio/render.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Real-time pull / render timing types and zero-allocation PCM encoding for `AudioOutput`.

Deviations: the Rust `AudioRenderCallback` alias (`Arc<dyn Fn(&mut [f32], AudioRenderInfo) -> usize>`)
is ported as `AudioRenderCallback`, a `rune_port_rt` `DynFn1Mut1` (type-erased, shareable through
`RcDynFn1Mut1`). Its arguments are reordered to `(AudioRenderInfo, mut List[Float32]) -> Int`
because `DynFn1Mut1` takes the `&mut` argument last. Rust `Duration` values are total nanoseconds in
`UInt128`. Rust `Option<Duration>` target latency is a `Bool` flag plus the nanosecond value. Rust
`usize` quantum sizes are `Int`.
"""

from std.math import floor, isfinite
from std.memory import bitcast

from rune_media_av.audio.buffer import quantum_frames
from rune_media_av.audio.machine.mod import sat_add
from rune_media_av.audio.types import SampleFormat
from rune_media_surface.clock.rational import frames_to_duration
from rune_port_rt.dyn_fn import DynFn1Mut1


comptime MIN_TARGET_LATENCY_NANOS: UInt128 = UInt128(2_000_000)
"""Minimum configurable device target latency (2 ms)."""
comptime MAX_TARGET_LATENCY_NANOS: UInt128 = UInt128(200_000_000)
"""Maximum configurable device target latency (200 ms)."""
comptime DEFAULT_PULL_TARGET_LATENCY_NANOS: UInt128 = UInt128(10_000_000)
"""Default device target latency in pull / render callback mode (10 ms)."""
comptime MIN_PULL_QUANTUM_FRAMES: Int = 32
"""Minimum pull-mode write quantum in frames."""
comptime MAX_PULL_QUANTUM_FRAMES: Int = 2048
"""Maximum pull-mode write quantum in frames."""

comptime AudioRenderCallback = DynFn1Mut1[AudioRenderInfo, List[Float32], Int]
"""Render callback `(info, mut samples) -> frames rendered`, the type-erased `Arc<dyn Fn>` alias."""


@fieldwise_init
struct AudioRenderInfo(Copyable, ImplicitlyCopyable, Equatable):
    """Timing and format context passed to a render callback for each output quantum.

    Use `frame_index` (or `timestamp`) to drive a clocked synthesizer: it advances only by frames
    confirmed accepted by the OS output buffer, so rejected or partial writes replay the uncommitted
    frames and device handoffs / pauses roll back cleanly to the heard frame count.
    """

    var frame_index: UInt64
    var sample_rate: UInt32
    var channels: UInt16
    var latency_frames: UInt64
    var last_accepted_frames: Int
    var discontinuity: Bool

    def timestamp(self) -> UInt128:
        """Stream timestamp corresponding to `frame_index`, in nanoseconds."""
        return frames_to_duration(self.frame_index, self.sample_rate)

    def latency(self) -> UInt128:
        """Estimated device latency in nanoseconds."""
        return frames_to_duration(self.latency_frames, self.sample_rate)

    def __eq__(self, other: AudioRenderInfo) -> Bool:
        return (
            self.frame_index == other.frame_index
            and self.sample_rate == other.sample_rate
            and self.channels == other.channels
            and self.latency_frames == other.latency_frames
            and self.last_accepted_frames == other.last_accepted_frames
            and self.discontinuity == other.discontinuity
        )


struct RenderState(Copyable, ImplicitlyCopyable):
    """Per-stream pull-mode timing cursor synchronized under the worker's `Inner` mutex.

    `drain_end` is the exact accepted-frame boundary recorded when a pull-mode stream enters
    Draining so a rollback across rebind or pause re-renders only the unheard tail up to
    `drain_end` before re-entering Draining.
    """

    var frame_index: UInt64
    var last_accepted_frames: Int
    var discontinuity: Bool
    var drain_end: Optional[UInt64]

    def __init__(out self):
        self.frame_index = 0
        self.last_accepted_frames = 0
        self.discontinuity = False
        self.drain_end = None

    def info(self, sample_rate: UInt32, channels: UInt16, latency_frames: UInt64) -> AudioRenderInfo:
        """Builds the `AudioRenderInfo` snapshot for the next callback invocation."""
        return AudioRenderInfo(
            self.frame_index,
            sample_rate,
            channels,
            latency_frames,
            self.last_accepted_frames,
            self.discontinuity,
        )

    def commit(mut self, accepted: Int):
        """Confirms that the OS output accepted `accepted` frames from the latest render call.
        When `accepted == 0`, preserves `frame_index` and any pending `discontinuity` flag."""
        self.last_accepted_frames = accepted
        if accepted > 0:
            self.frame_index = sat_add(self.frame_index, UInt64(accepted))
            self.discontinuity = False

    def mark_underrun(mut self):
        """Records a recoverable underrun before buffer acceptance: preserves `frame_index` so the
        failed quantum is retried, resets `last_accepted_frames`, and marks a discontinuity."""
        self.last_accepted_frames = 0
        self.discontinuity = True

    def rollback_to(mut self, heard: UInt64):
        """Rolls the render cursor back to `heard` (on pause or default output device handoff)."""
        self.frame_index = heard
        self.last_accepted_frames = 0
        self.discontinuity = True

    def set_drain_end(mut self, end: UInt64):
        """Records the stream-frame endpoint of a pull-mode drain if not already set."""
        if not self.drain_end:
            self.drain_end = end

    def remaining_before_drain(self) -> Optional[UInt64]:
        """Remaining frames allowed before a pull-mode drain endpoint is reached (`None` when no
        drain has been requested)."""
        if self.drain_end:
            var end = self.drain_end.value()
            return end - self.frame_index if end > self.frame_index else UInt64(0)
        return None

    def reset(mut self):
        """Resets the cursor back to frame `0` after an explicit flush."""
        self.frame_index = 0
        self.last_accepted_frames = 0
        self.discontinuity = False
        self.drain_end = None


def clamp_target_latency_nanos(nanos: UInt128) -> UInt128:
    """Clamps a requested target latency to `MIN_TARGET_LATENCY..=MAX_TARGET_LATENCY`."""
    if nanos < MIN_TARGET_LATENCY_NANOS:
        return MIN_TARGET_LATENCY_NANOS
    if nanos > MAX_TARGET_LATENCY_NANOS:
        return MAX_TARGET_LATENCY_NANOS
    return nanos


def _clamp_quantum(frames: UInt128) -> Int:
    if frames < UInt128(MIN_PULL_QUANTUM_FRAMES):
        return MIN_PULL_QUANTUM_FRAMES
    if frames > UInt128(MAX_PULL_QUANTUM_FRAMES):
        return MAX_PULL_QUANTUM_FRAMES
    return Int(frames)


def resolve_quantum_frames(
    sample_rate: UInt32, pull_mode: Bool, has_target: Bool, target_nanos: UInt128
) -> Int:
    """Computes the worker write quantum in frames for the active mode and optional target
    latency (`target_nanos` is only read when `has_target`)."""
    if has_target:
        var clamped = clamp_target_latency_nanos(target_nanos)
        # Target half the OS buffer duration per quantum so two quanta fit comfortably inside the
        # ring without starving on scheduling jitter.
        var half = clamped // UInt128(2)
        var quantum_nanos = half if half > UInt128(1_000_000) else UInt128(1_000_000)
        var frames = (quantum_nanos * UInt128(sample_rate)) // UInt128(1_000_000_000)
        return _clamp_quantum(frames)
    if pull_mode:
        var quantum_nanos = DEFAULT_PULL_TARGET_LATENCY_NANOS // UInt128(2)
        var frames = (quantum_nanos * UInt128(sample_rate)) // UInt128(1_000_000_000)
        return _clamp_quantum(frames)
    return quantum_frames(sample_rate)


def pull_idle_pace(sample_rate: UInt32, quantum_frames: Int) -> UInt128:
    """Short idle sleep in nanoseconds used in pull mode when the callback returns `0` frames while
    Playing, clamped to 2 ms..=10 ms."""
    var d = frames_to_duration(UInt64(quantum_frames), sample_rate)
    var lo = UInt128(2_000_000)
    var hi = UInt128(10_000_000)
    if d < lo:
        return lo
    if d > hi:
        return hi
    return d


def _round_half_away(x: Float32) -> Float32:
    """Rust `f32::round`: halfway cases round away from zero."""
    if x >= 0.0:
        return floor(x + 0.5)
    return -floor(-x + 0.5)


def encode_rendered_f32(
    format: SampleFormat,
    src: List[Float32],
    volume: Float32,
    muted: Bool,
    mut dst: List[UInt8],
):
    """Scales pre-gain interleaved `f32` samples by linear `volume` / `muted`, sanitizes
    non-finite values to `0.0`, and encodes them as little-endian bytes matching `format` into
    `dst`, writing at most `min(len(src), len(dst) / bytes_per_sample)` samples."""
    var gain: Float32 = 0.0
    if not muted and isfinite(volume):
        gain = volume
        if gain < 0.0:
            gain = 0.0
        if gain > 1.0:
            gain = 1.0
    var sample_bytes = format.bytes_per_sample()
    var count = min(len(src), len(dst) // sample_bytes)
    var byte_len = count * sample_bytes
    if gain == 0.0:
        for i in range(byte_len):
            dst[i] = UInt8(0)
        return
    if format.code == 1:
        for i in range(count):
            var sample = src[i]
            var scaled: Float32 = 0.0
            if isfinite(sample):
                scaled = sample * gain
            var bits = bitcast[DType.uint32](scaled)
            var o = i * 4
            dst[o] = UInt8(bits & 0xFF)
            dst[o + 1] = UInt8((bits >> 8) & 0xFF)
            dst[o + 2] = UInt8((bits >> 16) & 0xFF)
            dst[o + 3] = UInt8((bits >> 24) & 0xFF)
    else:
        for i in range(count):
            var sample = src[i]
            var unit: Float32 = 0.0
            if isfinite(sample):
                unit = sample * gain
                if unit < -1.0:
                    unit = -1.0
                if unit > 1.0:
                    unit = 1.0
            var q = _round_half_away(unit * 32767.0)
            if q < -32768.0:
                q = -32768.0
            if q > 32767.0:
                q = 32767.0
            var bits = bitcast[DType.uint16](Int16(Int(q)))
            var o = i * 2
            dst[o] = UInt8(bits & 0xFF)
            dst[o + 1] = UInt8((bits >> 8) & 0xFF)
