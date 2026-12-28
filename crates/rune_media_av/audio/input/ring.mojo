# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/audio/input/ring.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded circular `Float32` PCM ring with drop-oldest backpressure, plus RMS/peak and
little-endian `f32` decode helpers.

Deviations: Rust `Box<[f32]>` is a `List[Float32]` sized once at construction. Rust slices are
`List[Float32]` arguments (or `List[UInt8]` for decode). The Rust `cfg_attr(dead_code)` markers
are dropped because Mojo has no dead-code lint on these helpers. The `record_dropped` method is
kept unconditionally.
"""

from std.math import isfinite, sqrt


comptime DEFAULT_INPUT_BUFFER_SAMPLES: Int = 24_000
"""Default input ring capacity in `Float32` samples (about 0.5 s mono at 48 kHz)."""
comptime MAX_INPUT_BUFFER_SAMPLES: Int = 1_048_576
"""Hard upper bound on input ring capacity in `Float32` samples (4 MiB)."""


def _ceil_div(a: Int, b: Int) -> Int:
    return (a + b - 1) // b


struct SampleRing(Movable):
    """Fixed-capacity circular buffer of interleaved `Float32` PCM samples."""

    var data: List[Float32]
    var head: Int
    var length: Int
    var channels: Int
    var dropped: UInt64

    def __init__(out self, requested_samples: Int, channels: UInt16):
        var ch = Int(channels) if channels > 0 else 1
        var max_aligned = (MAX_INPUT_BUFFER_SAMPLES // ch) * ch
        if max_aligned < ch:
            max_aligned = ch
        var requested_frames = _ceil_div(requested_samples, ch)
        if requested_frames < 1:
            requested_frames = 1
        var capacity = requested_frames * ch
        if capacity < ch:
            capacity = ch
        if capacity > max_aligned:
            capacity = max_aligned
        self.data = List[Float32](length=capacity, fill=Float32(0.0))
        self.head = 0
        self.length = 0
        self.channels = ch
        self.dropped = 0

    def capacity(self) -> Int:
        return len(self.data)

    def size(self) -> Int:
        return self.length

    def dropped_count(self) -> UInt64:
        return self.dropped

    def record_dropped(mut self, samples: UInt64) -> UInt64:
        self.dropped = self.dropped + samples
        return self.dropped

    def clear(mut self):
        self.head = 0
        self.length = 0

    def push_drop_oldest(mut self, samples: List[Float32]) -> UInt64:
        """Appends whole interleaved frames from `samples`, dropping the oldest buffered frames
        when capacity would be exceeded. Returns the number of samples dropped by this push."""
        var aligned_len = len(samples) - (len(samples) % self.channels)
        if aligned_len == 0:
            return 0
        var cap = len(self.data)

        if aligned_len >= cap:
            var overflow = self.length + (aligned_len - cap)
            var keep_start = aligned_len - cap
            for i in range(cap):
                self.data[i] = samples[keep_start + i]
            self.head = 0
            self.length = cap
            var dropped = UInt64(overflow)
            self.dropped = self.dropped + dropped
            return dropped

        var overflow = (self.length + aligned_len) - cap
        if overflow < 0:
            overflow = 0
        if overflow > 0:
            self.head = (self.head + overflow) % cap
            self.length -= overflow
            self.dropped = self.dropped + UInt64(overflow)

        var tail = (self.head + self.length) % cap
        for i in range(aligned_len):
            self.data[(tail + i) % cap] = samples[i]
        self.length += aligned_len
        return UInt64(overflow)

    def try_read(mut self, mut dst: List[Float32]) -> Int:
        """Pops up to `len(dst)` samples (rounded down to whole interleaved frames) without
        blocking. Returns the number of samples copied into `dst`."""
        var max_readable = len(dst) - (len(dst) % self.channels)
        var n = max_readable
        if self.length < n:
            n = self.length
        if n == 0:
            return 0
        var cap = len(self.data)
        for i in range(n):
            dst[i] = self.data[(self.head + i) % cap]
        self.head = (self.head + n) % cap
        self.length -= n
        if self.length == 0:
            self.head = 0
        return n


def chunk_rms_peak(samples: List[Float32]) -> Tuple[Float32, Float32]:
    """Linear `(rms, peak)` in `0.0..=1.0`, ignoring non-finite values so corrupt driver data
    cannot poison meters."""
    if len(samples) == 0:
        return (Float32(0.0), Float32(0.0))
    var sum_sq: Float64 = 0.0
    var peak: Float64 = 0.0
    for i in range(len(samples)):
        var sample = samples[i]
        var s: Float64 = 0.0
        if isfinite(sample):
            s = Float64(abs(sample))
        if s > peak:
            peak = s
        sum_sq += s * s
    var rms = sqrt(sum_sq / Float64(len(samples)))
    return (_clamp01(Float32(rms)), _clamp01(Float32(peak)))


def _clamp01(x: Float32) -> Float32:
    if x < 0.0:
        return Float32(0.0)
    if x > 1.0:
        return Float32(1.0)
    return x


def decode_f32_le_into(bytes: List[UInt8], mut out: List[Float32]):
    """Decodes little-endian `f32` PCM from `bytes` into `out` (cleared first), ignoring any
    trailing partial sample of fewer than 4 bytes."""
    from std.memory import bitcast

    out.clear()
    var count = len(bytes) // 4
    for i in range(count):
        var b = i * 4
        var bits = (
            UInt32(bytes[b])
            | (UInt32(bytes[b + 1]) << 8)
            | (UInt32(bytes[b + 2]) << 16)
            | (UInt32(bytes[b + 3]) << 24)
        )
        out.append(bitcast[DType.float32](bits))
