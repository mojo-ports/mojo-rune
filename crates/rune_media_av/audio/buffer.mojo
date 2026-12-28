# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/audio/buffer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded pre-gain PCM ring, rolling written-tail buffer for pause rewind, rewound front
queue, and post-buffer linear volume/mute scaling for `I16` and `F32` interleaved audio.

Deviations: Rust `std::time::Duration` arguments are total nanoseconds as `UInt64`. Rust
`ByteRing` slices become `List[UInt8]` with explicit lengths. `bytemuck::cast_slice` becomes
explicit little-endian byte packing (correct on every endian). The zero-allocation guarantee is
not preserved by the byte-wise copies here; capacities are still allocated once at construction.
The `#[cfg(test)] tail_frames` helper is ported as a plain method.
"""

from std.math import floor, isfinite
from std.memory import bitcast

from rune_media_av.audio.types import (
    AudioPushError,
    PUSH_ERR_FORMAT_MISMATCH,
    PUSH_ERR_FULL,
    PUSH_ERR_UNALIGNED,
    SampleFormat,
)


comptime DEFAULT_BUFFER_NANOS: UInt64 = 2_500_000_000
"""Default queued PCM duration (2.5 s) when the caller does not override `buffer_duration`."""
comptime MIN_BUFFER_NANOS: UInt64 = 100_000_000
"""Minimum buffer duration (100 ms)."""
comptime MAX_BUFFER_NANOS: UInt64 = 10_000_000_000
"""Maximum buffer duration (10 s)."""
comptime MAX_BUFFER_BYTES: Int = 16 * 1024 * 1024
"""Hard upper bound on queued PCM bytes (16 MiB)."""
comptime TAIL_NANOS: UInt64 = 500_000_000
"""Rolling written-tail retention (about 500 ms) used to rewind unheard device frames on pause."""
comptime MAX_TAIL_BYTES: Int = 2 * 1024 * 1024
"""Hard cap on the rolling tail and rewound front buffers (2 MiB each)."""


@fieldwise_init
struct PushResult(Copyable, ImplicitlyCopyable):
    """Outcome of a push: `accepted` units on success, or `error` with `error.kind` >= 0.
    Stands in for Rust `Result<usize, AudioPushError>` (Mojo 1.3 std has no `Result`)."""

    var accepted: Int
    var error: AudioPushError

    @staticmethod
    def success(accepted: Int) -> PushResult:
        return PushResult(accepted, AudioPushError(-1))

    @staticmethod
    def fail(kind: Int) -> PushResult:
        return PushResult(0, AudioPushError(kind))

    def is_ok(self) -> Bool:
        return self.error.kind < 0


def _clamp_int(x: Int, lo: Int, hi: Int) -> Int:
    if x < lo:
        return lo
    if x > hi:
        return hi
    return x


def bounded_capacity_frames(sample_rate: UInt32, frame_bytes: Int, duration_nanos: UInt64) -> Int:
    """Bounded ring capacity in whole frames for `sample_rate`, `frame_bytes`, and requested
    duration (nanoseconds, clamped to the min/max buffer duration)."""
    var clamped = duration_nanos
    if clamped < MIN_BUFFER_NANOS:
        clamped = MIN_BUFFER_NANOS
    if clamped > MAX_BUFFER_NANOS:
        clamped = MAX_BUFFER_NANOS
    var requested_frames = Int((UInt128(clamped) * UInt128(sample_rate)) // UInt128(1_000_000_000))
    var fb = frame_bytes if frame_bytes > 1 else 1
    var max_frames_by_bytes = MAX_BUFFER_BYTES // fb
    if max_frames_by_bytes < 1:
        max_frames_by_bytes = 1
    return _clamp_int(requested_frames, 1, max_frames_by_bytes)


def quantum_frames(sample_rate: UInt32) -> Int:
    """About 10 ms write quantum in frames so volume and mute edits take effect promptly."""
    return _clamp_int(Int(sample_rate) // 100, 64, 2048)


def _round_half_away(x: Float32) -> Float32:
    """Rust `f32::round`: halfway cases round away from zero."""
    if x >= 0.0:
        return floor(x + 0.5)
    return -floor(-x + 0.5)


struct ByteRing(Movable):
    """Fixed-capacity circular byte queue."""

    var data: List[UInt8]
    var head: Int
    var length: Int

    def __init__(out self, capacity_bytes: Int):
        self.data = List[UInt8](length=capacity_bytes, fill=UInt8(0))
        self.head = 0
        self.length = 0

    def capacity(self) -> Int:
        return len(self.data)

    def size(self) -> Int:
        return self.length

    def free(self) -> Int:
        return len(self.data) - self.length

    def clear(mut self):
        self.head = 0
        self.length = 0

    def push_back(mut self, src: List[UInt8], n: Int):
        """Appends the first `n` bytes of `src` (caller guarantees `n <= free()`)."""
        if n == 0:
            return
        var cap = len(self.data)
        var tail = (self.head + self.length) % cap
        for i in range(n):
            self.data[(tail + i) % cap] = src[i]
        self.length += n

    def push_rolling(mut self, src: List[UInt8], n: Int):
        """Appends the first `n` bytes of `src`, overwriting the oldest bytes when full."""
        var cap = len(self.data)
        if cap == 0 or n == 0:
            return
        if n >= cap:
            var start = n - cap
            for i in range(cap):
                self.data[i] = src[start + i]
            self.head = 0
            self.length = cap
            return
        var overflow = (self.length + n) - cap
        if overflow > 0:
            self.head = (self.head + overflow) % cap
            self.length -= overflow
        self.push_back(src, n)

    def push_front_clamped(mut self, src: List[UInt8], n_in: Int):
        """Prepends the first `n_in` bytes of `src` ahead of existing bytes. Keeps the newest
        bytes at the front if `n + size() > capacity()`."""
        var cap = len(self.data)
        if cap == 0 or n_in == 0:
            return
        var skip = 0
        var n = n_in
        if n > cap:
            skip = n - cap
            n = cap
        var keep_old = cap - n
        if self.length < keep_old:
            keep_old = self.length
        self.length = keep_old
        self.head = (self.head + cap - n) % cap
        for i in range(n):
            self.data[(self.head + i) % cap] = src[skip + i]
        self.length += n

    def peek_front(self, mut dst: List[UInt8], n_req: Int) -> Int:
        """Copies up to `n_req` bytes from the front into `dst` without consuming them."""
        var n = n_req
        if self.length < n:
            n = self.length
        if n == 0:
            return 0
        var cap = len(self.data)
        for i in range(n):
            dst[i] = self.data[(self.head + i) % cap]
        return n

    def copy_suffix(self, n: Int, mut dst: List[UInt8]):
        """Copies the last `n` bytes of the ring into `dst[:n]` (caller guarantees `n <= size()`)."""
        if n == 0:
            return
        var cap = len(self.data)
        var start = (self.head + self.length - n) % cap
        for i in range(n):
            dst[i] = self.data[(start + i) % cap]

    def consume_front(mut self, n_req: Int):
        var n = n_req
        if self.length < n:
            n = self.length
        if n == 0:
            return
        self.head = (self.head + n) % len(self.data)
        self.length -= n
        if self.length == 0:
            self.head = 0


def apply_gain_in_place(format: SampleFormat, mut pcm: List[UInt8], volume: Float32, muted: Bool):
    """Applies post-buffer linear `volume` (clamped `0.0..=1.0`) and `muted` in place.
    Full scale (`not muted and volume == 1.0`) leaves bytes untouched bit-for-bit."""
    var gain: Float32 = 0.0
    if not muted and isfinite(volume):
        gain = volume
        if gain < 0.0:
            gain = 0.0
        if gain > 1.0:
            gain = 1.0
    if gain == 0.0:
        for i in range(len(pcm)):
            pcm[i] = UInt8(0)
        return
    if gain == 1.0:
        return
    if format.code == 0:
        var i = 0
        while i + 2 <= len(pcm):
            var bits = UInt16(pcm[i]) | (UInt16(pcm[i + 1]) << 8)
            var sample = Float32(Int(bitcast[DType.int16](bits)))
            var scaled = _round_half_away(sample * gain)
            if scaled < -32768.0:
                scaled = -32768.0
            if scaled > 32767.0:
                scaled = 32767.0
            var out_bits = bitcast[DType.uint16](Int16(Int(scaled)))
            pcm[i] = UInt8(out_bits & 0xFF)
            pcm[i + 1] = UInt8((out_bits >> 8) & 0xFF)
            i += 2
    else:
        var i = 0
        while i + 4 <= len(pcm):
            var bits = (
                UInt32(pcm[i])
                | (UInt32(pcm[i + 1]) << 8)
                | (UInt32(pcm[i + 2]) << 16)
                | (UInt32(pcm[i + 3]) << 24)
            )
            var sample = bitcast[DType.float32](bits)
            var scaled: Float32 = 0.0
            if isfinite(sample):
                scaled = sample * gain
            var out_bits = bitcast[DType.uint32](scaled)
            pcm[i] = UInt8(out_bits & 0xFF)
            pcm[i + 1] = UInt8((out_bits >> 8) & 0xFF)
            pcm[i + 2] = UInt8((out_bits >> 16) & 0xFF)
            pcm[i + 3] = UInt8((out_bits >> 24) & 0xFF)
            i += 4


struct PcmBuffer(Movable):
    """Bounded PCM queue with rolling written tail, rewound front queue, and post-buffer
    scaling."""

    var format: SampleFormat
    var channels: Int
    var frame_bytes: Int
    var capacity_frames: Int
    var ring: ByteRing
    var tail: ByteRing
    var front: ByteRing
    var rewind_scratch: List[UInt8]

    def __init__(out self, format: SampleFormat, sample_rate: UInt32, channels: UInt16, capacity_frames: Int):
        var ch = Int(channels)
        var frame_bytes = format.bytes_per_sample() * ch
        var ring_bytes = capacity_frames * frame_bytes
        var tail_target_frames = Int((UInt128(TAIL_NANOS) * UInt128(sample_rate)) // UInt128(1_000_000_000))
        var tail_max_frames = MAX_TAIL_BYTES // (frame_bytes if frame_bytes > 1 else 1)
        if tail_max_frames < 1:
            tail_max_frames = 1
        var tail_upper = capacity_frames
        if tail_max_frames < tail_upper:
            tail_upper = tail_max_frames
        var tail_frames = 0
        if tail_upper > 0:
            tail_frames = _clamp_int(tail_target_frames, 1, tail_upper)
        var tail_bytes = tail_frames * frame_bytes
        self.format = format
        self.channels = ch
        self.frame_bytes = frame_bytes
        self.capacity_frames = capacity_frames
        self.ring = ByteRing(ring_bytes)
        self.tail = ByteRing(tail_bytes)
        self.front = ByteRing(tail_bytes)
        self.rewind_scratch = List[UInt8](length=tail_bytes, fill=UInt8(0))

    @staticmethod
    def empty(format: SampleFormat, channels: UInt16) -> PcmBuffer:
        """Zero-capacity buffer used in pull / render callback mode (no ring memory)."""
        var ch = Int(channels)
        var fb = format.bytes_per_sample() * ch
        if fb < 1:
            fb = 1
        var buf = PcmBuffer(format, UInt32(0), channels, 0)
        buf.frame_bytes = fb
        return buf^

    def queued_frames(self) -> Int:
        return (self.front.size() + self.ring.size()) // self.frame_bytes

    def free_frames(self) -> Int:
        var by_cap = self.capacity_frames - self.queued_frames()
        if by_cap < 0:
            by_cap = 0
        var by_ring = self.ring.free() // self.frame_bytes
        return by_cap if by_cap < by_ring else by_ring

    def free_bytes(self) -> Int:
        return self.free_frames() * self.frame_bytes

    def is_empty(self) -> Bool:
        return self.front.size() == 0 and self.ring.size() == 0

    def clear(mut self):
        """Discards all queued, rewound, and tail audio."""
        self.ring.clear()
        self.tail.clear()
        self.front.clear()

    def push_bytes(mut self, pcm: List[UInt8]) -> PushResult:
        """Pushes interleaved PCM bytes (must be frame-aligned). Returns bytes accepted."""
        if len(pcm) % self.frame_bytes != 0:
            return PushResult.fail(PUSH_ERR_UNALIGNED)
        if len(pcm) == 0:
            return PushResult.success(0)
        var free = self.free_frames()
        if free == 0:
            return PushResult.fail(PUSH_ERR_FULL)
        var frames = len(pcm) // self.frame_bytes
        if frames > free:
            frames = free
        var nbytes = frames * self.frame_bytes
        self.ring.push_back(pcm, nbytes)
        return PushResult.success(nbytes)

    def push_i16(mut self, samples: List[Int16]) -> PushResult:
        """Pushes interleaved `i16` samples. Returns frames accepted."""
        if self.format.code != 0:
            return PushResult.fail(PUSH_ERR_FORMAT_MISMATCH)
        if len(samples) % self.channels != 0:
            return PushResult.fail(PUSH_ERR_UNALIGNED)
        if len(samples) == 0:
            return PushResult.success(0)
        var free = self.free_frames()
        if free == 0:
            return PushResult.fail(PUSH_ERR_FULL)
        var frames = len(samples) // self.channels
        if frames > free:
            frames = free
        var count = frames * self.channels
        var bytes = List[UInt8](length=count * 2, fill=UInt8(0))
        for i in range(count):
            var bits = bitcast[DType.uint16](samples[i])
            bytes[2 * i] = UInt8(bits & 0xFF)
            bytes[2 * i + 1] = UInt8((bits >> 8) & 0xFF)
        self.ring.push_back(bytes, count * 2)
        return PushResult.success(frames)

    def push_f32(mut self, samples: List[Float32]) -> PushResult:
        """Pushes interleaved `f32` samples. Returns frames accepted."""
        if self.format.code != 1:
            return PushResult.fail(PUSH_ERR_FORMAT_MISMATCH)
        if len(samples) % self.channels != 0:
            return PushResult.fail(PUSH_ERR_UNALIGNED)
        if len(samples) == 0:
            return PushResult.success(0)
        var free = self.free_frames()
        if free == 0:
            return PushResult.fail(PUSH_ERR_FULL)
        var frames = len(samples) // self.channels
        if frames > free:
            frames = free
        var count = frames * self.channels
        var bytes = List[UInt8](length=count * 4, fill=UInt8(0))
        for i in range(count):
            var bits = bitcast[DType.uint32](samples[i])
            bytes[4 * i] = UInt8(bits & 0xFF)
            bytes[4 * i + 1] = UInt8((bits >> 8) & 0xFF)
            bytes[4 * i + 2] = UInt8((bits >> 16) & 0xFF)
            bytes[4 * i + 3] = UInt8((bits >> 24) & 0xFF)
        self.ring.push_back(bytes, count * 4)
        return PushResult.success(frames)

    def peek_scaled(self, max_frames: Int, volume: Float32, muted: Bool, mut out: List[UInt8]) -> Int:
        """Copies up to `max_frames` from `front` then `ring` into `out`, applying post-buffer
        `volume` and `muted` in place without consuming the bytes yet. Returns frames written.
        Pair with `commit_read` once the device accepts `accepted <= frames`."""
        var cap_frames = len(out) // self.frame_bytes
        if max_frames < cap_frames:
            cap_frames = max_frames
        var avail_frames = self.queued_frames()
        if cap_frames < avail_frames:
            avail_frames = cap_frames
        if avail_frames == 0:
            return 0
        var want_bytes = avail_frames * self.frame_bytes
        var staged = List[UInt8](length=want_bytes, fill=UInt8(0))
        var from_front = self.front.peek_front(staged, want_bytes)
        if from_front < want_bytes:
            var rest = List[UInt8](length=want_bytes - from_front, fill=UInt8(0))
            var from_ring = self.ring.peek_front(rest, want_bytes - from_front)
            for i in range(from_ring):
                staged[from_front + i] = rest[i]
        for i in range(want_bytes):
            out[i] = staged[i]
        apply_gain_in_place(self.format, out, volume, muted)
        return avail_frames

    def commit_read(mut self, accepted_frames: Int):
        """Moves `accepted_frames` previously peeked frames from `front`/`ring` into the rolling
        `tail` buffer."""
        var remaining = accepted_frames * self.frame_bytes
        var queued = self.front.size() + self.ring.size()
        if remaining > queued:
            remaining = queued
        var chunk_cap = len(self.rewind_scratch)
        if chunk_cap < 1:
            chunk_cap = 1
        while remaining > 0:
            var chunk = remaining if remaining < chunk_cap else chunk_cap
            if self.front.size() > 0:
                var n = self.front.peek_front(self.rewind_scratch, chunk)
                self.front.consume_front(n)
                self.tail.push_rolling(self.rewind_scratch, n)
                remaining -= n
            else:
                var n = self.ring.peek_front(self.rewind_scratch, chunk)
                self.ring.consume_front(n)
                self.tail.push_rolling(self.rewind_scratch, n)
                remaining -= n

    def rewind_tail(mut self, unheard_frames: UInt64) -> Int:
        """Rewinds the last `unheard_frames` written to the device from the rolling `tail` onto
        the front of the unread queue so resume replays them with current volume/mute. Returns
        the frames rewound (capped by the rolling tail's retention)."""
        var avail_frames = self.tail.size() // self.frame_bytes
        var max_front = self.front.capacity() // self.frame_bytes
        var count = Int(unheard_frames)
        if count > avail_frames:
            count = avail_frames
        if count > max_front:
            count = max_front
        if count == 0:
            self.tail.clear()
            return 0
        var nbytes = count * self.frame_bytes
        self.tail.copy_suffix(nbytes, self.rewind_scratch)
        self.front.push_front_clamped(self.rewind_scratch, nbytes)
        self.tail.clear()
        return count

    def tail_frames(self) -> Int:
        return self.tail.size() // self.frame_bytes

