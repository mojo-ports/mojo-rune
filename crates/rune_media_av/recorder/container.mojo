# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/recorder/container.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure container framing for WAV (16-bit PCM) and WebM/EBML (`A_OPUS` + RFC 7845 `OpusHead`).

Only the in-memory half of the Rust file is ported: `WavFileWriter.create_memory` and
`WebmFileWriter.create_memory` (their `finalize` returns the finished bytes), the byte builders,
and `resample_interleaved` (Rust `#[cfg(test)]`, ported as a plain function).

Not ported (reason: platform file I/O): `OutputFile`, `TempGuard`, `create_unique_private_temp`,
`SinkWriter::File`, and the `create` / `create_with_privacy` constructors. They need `create_new`
sibling files, mode `0o600`, atomic rename and symlink semantics, which have no Mojo 1.3 std
equivalent. `AudioSink` is not ported (Rust trait object `Box<dyn AudioSink>`; Mojo 1.3 has no
trait objects). Rust `Result`/`Option` returns become `raises` (WAV length limit only) and
`List[UInt8]`, because the memory sink cannot fail or be absent. The `#[cfg]` attributes are
dropped: the whole module compiles on every target.

Deviations: Rust `Cursor<Vec<u8>>` becomes `MemSink` (a byte list plus a write position).
Rust `saturating_*` on `u16`/`u32`/`u64` is written as a wide `UInt64` computation clamped with
`min`. `to_be_bytes` and `to_le_bytes` are explicit byte loops. Float64 bits come from
`bitcast`. `Option<u64>` for `cluster_size_pos` becomes a `has_cluster` flag plus the value.
"""

from std.math import floor, isfinite, trunc
from std.memory import bitcast

from rune_media_av.recorder.error import RecorderError


comptime OPUS_SAMPLE_RATE: UInt32 = 48000
"""Standard Opus native clock rate (48 kHz) used for WebM/Opus streams."""
comptime OPUS_FRAME_SAMPLES: Int = 960
"""Opus 20 ms frame length at 48 kHz (960 samples per channel)."""
comptime OPUS_DEFAULT_PRE_SKIP: UInt16 = 312
"""Standard Opus encoder pre-skip (312 samples = 6.5 ms at 48 kHz)."""
comptime OPUS_SEEK_PREROLL_NS: UInt64 = 80_000_000
"""Standard Opus seek pre-roll (80 ms in nanoseconds, per the WebM Opus specification)."""
comptime WEBM_CLUSTER_MAX_SPAN_MS: UInt64 = 5000
"""Maximum cluster span before starting a fresh WebM Cluster (5 seconds)."""
comptime U32_MAX: UInt64 = 0xFFFFFFFF
comptime U16_MAX: UInt64 = 0xFFFF
comptime MAX_8_VINT: UInt64 = (UInt64(1) << UInt64(56)) - 2


# ---------------------------------------------------------------- byte helpers


def _ascii(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _ids(*vals: UInt8) -> List[UInt8]:
    var out = List[UInt8]()
    for v in vals:
        out.append(v)
    return out^


def _append_all(mut dst: List[UInt8], src: List[UInt8]):
    for i in range(len(src)):
        dst.append(src[i])


def _be_n(value: UInt64, n: Int) -> List[UInt8]:
    """The low `n` bytes of `value`, most significant first (Rust `to_be_bytes`, last n)."""
    var out = List[UInt8]()
    for i in range(n):
        var shift = UInt64(8 * (n - 1 - i))
        out.append(UInt8((value >> shift) & UInt64(0xFF)))
    return out^


def _le_n(value: UInt64, n: Int) -> List[UInt8]:
    """The low `n` bytes of `value`, least significant first (Rust `to_le_bytes`)."""
    var out = List[UInt8]()
    for i in range(n):
        var shift = UInt64(8 * i)
        out.append(UInt8((value >> shift) & UInt64(0xFF)))
    return out^


def _be_f64(value: Float64) -> List[UInt8]:
    return _be_n(UInt64(bitcast[DType.uint64](value)), 8)


def _unknown_size_8() -> List[UInt8]:
    """EBML unknown-size sentinel encoded in 8 bytes."""
    return _ids(0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF)


# ---------------------------------------------------------------- memory sink


@fieldwise_init
struct MemSink(Movable):
    """Rust `Cursor<Vec<u8>>`: writes overwrite at the position and extend past the end."""

    var buf: List[UInt8]
    var pos: Int

    def write_all(mut self, data: List[UInt8]):
        for i in range(len(data)):
            if self.pos < len(self.buf):
                self.buf[self.pos] = data[i]
            else:
                self.buf.append(data[i])
            self.pos += 1

    def seek_to(mut self, at: UInt64):
        """`SeekFrom::Start(at)`."""
        self.pos = Int(at)


# ---------------------------------------------------------------- WAV


def wav_header(sample_rate: UInt32, channels: UInt16, data_bytes: UInt32) -> List[UInt8]:
    """Builds a 44-byte canonical RIFF/WAVE header for 16-bit signed little-endian PCM."""
    var ch = max(channels, UInt16(1))
    var block_align = min(UInt64(ch) * 2, U16_MAX)
    var byte_rate = min(UInt64(sample_rate) * block_align, U32_MAX)
    var riff_size = min(UInt64(36) + UInt64(data_bytes), U32_MAX)
    var h = List[UInt8]()
    _append_all(h, _ascii("RIFF"))
    _append_all(h, _le_n(riff_size, 4))
    _append_all(h, _ascii("WAVEfmt "))
    _append_all(h, _le_n(16, 4))
    _append_all(h, _le_n(1, 2))  # PCM
    _append_all(h, _le_n(UInt64(ch), 2))
    _append_all(h, _le_n(UInt64(sample_rate), 4))
    _append_all(h, _le_n(byte_rate, 4))
    _append_all(h, _le_n(block_align, 2))
    _append_all(h, _le_n(16, 2))
    _append_all(h, _ascii("data"))
    _append_all(h, _le_n(UInt64(data_bytes), 4))
    return h^


def f32_to_i16(sample: Float32) -> Int16:
    """Converts one normalized sample (`-1.0..=1.0`) to 16-bit signed PCM. Non-finite is 0.
    Rounds half away from zero, as Rust `f32::round` does."""
    var clamped = Float32(0.0)
    if isfinite(sample):
        clamped = min(max(sample, Float32(-1.0)), Float32(1.0))
    var x = clamped * Float32(32767.0)
    var t = trunc(x)
    if abs(x - t) >= Float32(0.5):
        t = t + (Float32(1.0) if x > Float32(0.0) else Float32(-1.0))
    return Int16(Int(t))


@fieldwise_init
struct WavFileWriter(Movable):
    """Streaming 16-bit PCM WAV writer over an in-memory buffer. `finalize` patches the RIFF and
    `data` sizes. File-backed construction is not ported (see the module docstring)."""

    var sink: MemSink
    var sample_rate: UInt32
    var channels: UInt16
    var data_bytes: UInt64

    @staticmethod
    def create_memory(sample_rate: UInt32, channels: UInt16) -> WavFileWriter:
        """An in-memory WAV writer seeded with a 44-byte header."""
        var buf = wav_header(sample_rate, channels, 0)
        var sink = MemSink(buf^, 44)
        return WavFileWriter(sink^, sample_rate, max(channels, UInt16(1)), 0)

    def write_pcm(mut self, samples: List[Float32]) raises:
        if len(samples) == 0:
            return
        var added = UInt64(len(samples)) * 2
        if self.data_bytes + added > U32_MAX - 36:
            raise RecorderError.io("the recording is too long for a WAV file").to_error()
        var scratch = List[UInt8]()
        for i in range(len(samples)):
            var v = f32_to_i16(samples[i])
            _append_all(scratch, _le_n(UInt64(Int(v) & 0xFFFF), 2))
        self.sink.write_all(scratch)
        self.data_bytes += added

    def finalize(var self) -> List[UInt8]:
        """Rewrites the header with the final sizes and returns the whole file."""
        var data_u32: UInt32 = UInt32(U32_MAX - 36)
        if self.data_bytes <= U32_MAX:
            data_u32 = UInt32(self.data_bytes)
        self.sink.seek_to(0)
        self.sink.write_all(wav_header(self.sample_rate, self.channels, data_u32))
        return self.sink.buf.copy()


# ---------------------------------------------------------------- WebM / EBML


def opus_head(channels: UInt8, input_sample_rate: UInt32, pre_skip: UInt16) -> List[UInt8]:
    """Builds a 19-byte RFC 7845 `OpusHead` identification header for WebM `CodecPrivate`."""
    var h = _ascii("OpusHead")
    h.append(1)  # Version 1
    h.append(min(max(channels, UInt8(1)), UInt8(2)))
    _append_all(h, _le_n(UInt64(pre_skip), 2))
    _append_all(h, _le_n(UInt64(input_sample_rate), 4))
    _append_all(h, _le_n(0, 2))  # Output gain (0 dB)
    h.append(0)  # Channel mapping family 0
    return h^


def encode_vint(value: UInt64) -> List[UInt8]:
    """Encodes an EBML variable-length data size, avoiding the reserved all-ones unknown-size
    value at each width."""
    for width in range(1, 9):
        var data_bits = UInt64(7 * width)
        var max_val = (UInt64(1) << data_bits) - 2
        if value <= max_val:
            var encoded = (UInt64(1) << data_bits) | value
            var full = _be_n(encoded, 8)
            var out = List[UInt8]()
            for i in range(8 - width, 8):
                out.append(full[i])
            return out^
    return _unknown_size_8()


def encode_vint_fixed_8(value: UInt64) -> List[UInt8]:
    """Encodes `value` as a fixed 8-byte EBML VINT for patching container sizes in place."""
    if value > MAX_8_VINT:
        return _unknown_size_8()
    return _be_n((UInt64(1) << UInt64(56)) | value, 8)


def _push_ebml_element(mut out: List[UInt8], id: List[UInt8], payload: List[UInt8]):
    _append_all(out, id)
    _append_all(out, encode_vint(UInt64(len(payload))))
    _append_all(out, payload)


def _push_ebml_uint(mut out: List[UInt8], id: List[UInt8], value: UInt64):
    var full = _be_n(value, 8)
    var first = 7
    var found = False
    for i in range(8):
        if not found and full[i] != 0:
            first = i
            found = True
    var payload = List[UInt8]()
    for i in range(first, 8):
        payload.append(full[i])
    _push_ebml_element(out, id, payload)


def _push_ebml_f64(mut out: List[UInt8], id: List[UInt8], value: Float64):
    _push_ebml_element(out, id, _be_f64(value))


def _build_ebml_header() -> List[UInt8]:
    var body = List[UInt8]()
    _push_ebml_uint(body, _ids(0x42, 0x86), 1)  # EBMLVersion
    _push_ebml_uint(body, _ids(0x42, 0xF7), 1)  # EBMLReadVersion
    _push_ebml_uint(body, _ids(0x42, 0xF2), 4)  # EBMLMaxIDLength
    _push_ebml_uint(body, _ids(0x42, 0xF3), 8)  # EBMLMaxSizeLength
    _push_ebml_element(body, _ids(0x42, 0x82), _ascii("webm"))  # DocType
    _push_ebml_uint(body, _ids(0x42, 0x87), 4)  # DocTypeVersion
    _push_ebml_uint(body, _ids(0x42, 0x85), 2)  # DocTypeReadVersion
    var elem = List[UInt8]()
    _push_ebml_element(elem, _ids(0x1A, 0x45, 0xDF, 0xA3), body)
    return elem^


def _build_tracks_element(channels: UInt16, sample_rate: UInt32, pre_skip: UInt16) -> List[UInt8]:
    var channels_u8 = UInt8(min(max(channels, UInt16(1)), UInt16(2)))
    var codec_delay_ns = UInt64(pre_skip) * 1_000_000_000 // UInt64(OPUS_SAMPLE_RATE)
    var head = opus_head(channels_u8, sample_rate, pre_skip)

    var audio = List[UInt8]()
    _push_ebml_f64(audio, _ids(0xB5), Float64(OPUS_SAMPLE_RATE))  # SamplingFrequency
    _push_ebml_uint(audio, _ids(0x9F), UInt64(channels_u8))  # Channels

    var entry = List[UInt8]()
    _push_ebml_uint(entry, _ids(0xD7), 1)  # TrackNumber
    _push_ebml_uint(entry, _ids(0x73, 0xC5), 1)  # TrackUID
    _push_ebml_uint(entry, _ids(0x83), 2)  # TrackType: Audio
    _push_ebml_element(entry, _ids(0x86), _ascii("A_OPUS"))  # CodecID
    _push_ebml_element(entry, _ids(0x63, 0xA2), head)  # CodecPrivate (OpusHead)
    _push_ebml_uint(entry, _ids(0x56, 0xAA), codec_delay_ns)  # CodecDelay
    _push_ebml_uint(entry, _ids(0x56, 0xBB), OPUS_SEEK_PREROLL_NS)  # SeekPreRoll
    _push_ebml_element(entry, _ids(0xE1), audio)  # Audio

    var tracks_body = List[UInt8]()
    _push_ebml_element(tracks_body, _ids(0xAE), entry)  # TrackEntry

    var tracks = List[UInt8]()
    _push_ebml_element(tracks, _ids(0x16, 0x54, 0xAE, 0x6B), tracks_body)  # Tracks
    return tracks^


@fieldwise_init
struct WebmFileWriter(Movable):
    """WebM/EBML Opus writer over an in-memory buffer: EBML header, `Segment`, `Info` (with a
    patchable `Duration`), `Tracks` (`A_OPUS` + `OpusHead`), and 5-second `Cluster`s of keyframe
    `SimpleBlock`s. File-backed construction is not ported (see the module docstring)."""

    var sink: MemSink
    var segment_size_pos: UInt64
    var segment_data_start: UInt64
    var duration_value_pos: UInt64
    var has_cluster: Bool
    var cluster_size_pos: UInt64
    var cluster_data_start: UInt64
    var cluster_base_ms: UInt64
    var bytes_written: UInt64

    @staticmethod
    def create_memory(input_sample_rate: UInt32, channels: UInt16, pre_skip: UInt16) -> WebmFileWriter:
        """An in-memory WebM writer with the EBML header, `Segment`, `Info` and `Tracks` written."""
        var sink = MemSink(List[UInt8](), 0)
        var ebml = _build_ebml_header()
        sink.write_all(ebml)
        var cursor = UInt64(len(ebml))

        # Segment header with patchable 8-byte VINT size.
        sink.write_all(_ids(0x18, 0x53, 0x80, 0x67))
        cursor += 4
        var segment_size_pos = cursor
        sink.write_all(_unknown_size_8())
        cursor += 8
        var segment_data_start = cursor

        # Info element: TimestampScale = 1 ms, MuxingApp, WritingApp, patchable f64 Duration.
        var info_body = List[UInt8]()
        _push_ebml_uint(info_body, _ids(0x2A, 0xD7, 0xB1), 1_000_000)
        _push_ebml_element(info_body, _ids(0x4D, 0x80), _ascii("rune-media"))
        _push_ebml_element(info_body, _ids(0x57, 0x41), _ascii("rune-media"))
        _append_all(info_body, _ids(0x44, 0x89, 0x88))  # Duration ID (2B) + 8-byte VINT size
        var duration_rel_offset = UInt64(len(info_body))
        _append_all(info_body, _be_f64(0.0))

        var info_size = encode_vint(UInt64(len(info_body)))
        var duration_value_pos = cursor + 4 + UInt64(len(info_size)) + duration_rel_offset
        sink.write_all(_ids(0x15, 0x49, 0xA9, 0x66))
        sink.write_all(info_size)
        sink.write_all(info_body)
        cursor += 4 + UInt64(len(info_size)) + UInt64(len(info_body))

        var tracks = _build_tracks_element(channels, input_sample_rate, pre_skip)
        sink.write_all(tracks)
        cursor += UInt64(len(tracks))

        return WebmFileWriter(
            sink^,
            segment_size_pos,
            segment_data_start,
            duration_value_pos,
            False,
            0,
            0,
            0,
            cursor,
        )

    def write_packet(mut self, timestamp_ms: UInt64, packet: List[UInt8]):
        """Appends one encoded Opus packet at presentation timestamp `timestamp_ms`."""
        if len(packet) == 0:
            return
        var need_new_cluster = not self.has_cluster
        if self.has_cluster:
            need_new_cluster = (
                timestamp_ms < self.cluster_base_ms
                or timestamp_ms - self.cluster_base_ms >= WEBM_CLUSTER_MAX_SPAN_MS
            )
        if need_new_cluster:
            self.close_cluster()
            self.open_cluster(timestamp_ms)
        var rel = timestamp_ms - self.cluster_base_ms if timestamp_ms >= self.cluster_base_ms else UInt64(0)
        var rel_ms = rel if rel <= 32767 else UInt64(0)  # i16::try_from(..).unwrap_or(0)
        var block_len = UInt64(4 + len(packet))
        var buf = List[UInt8]()
        buf.append(0xA3)  # SimpleBlock
        _append_all(buf, encode_vint(block_len))
        buf.append(0x81)  # Track 1 (VINT)
        _append_all(buf, _be_n(rel_ms, 2))
        buf.append(0x80)  # Keyframe flag
        _append_all(buf, packet)
        self.sink.write_all(buf)
        self.bytes_written += UInt64(len(buf))

    def open_cluster(mut self, base_ms: UInt64):
        self.sink.write_all(_ids(0x1F, 0x43, 0xB6, 0x75))
        self.bytes_written += 4
        var size_pos = self.bytes_written
        self.sink.write_all(_unknown_size_8())
        self.bytes_written += 8
        var data_start = self.bytes_written

        var ts_elem = List[UInt8]()
        _push_ebml_uint(ts_elem, _ids(0xE7), base_ms)
        self.sink.write_all(ts_elem)
        self.bytes_written += UInt64(len(ts_elem))

        self.has_cluster = True
        self.cluster_size_pos = size_pos
        self.cluster_data_start = data_start
        self.cluster_base_ms = base_ms

    def close_cluster(mut self):
        if not self.has_cluster:
            return
        self.has_cluster = False
        var cluster_bytes = self.bytes_written - self.cluster_data_start if self.bytes_written >= self.cluster_data_start else UInt64(0)
        self.sink.seek_to(self.cluster_size_pos)
        self.sink.write_all(encode_vint_fixed_8(cluster_bytes))
        self.sink.seek_to(self.bytes_written)

    def finalize(var self, duration_ms: Float64) -> List[UInt8]:
        """Closes the active cluster, patches `Duration` and the `Segment` size, and returns the
        whole file."""
        self.close_cluster()
        var duration = duration_ms if (isfinite(duration_ms) and duration_ms >= 0.0) else Float64(0.0)
        self.sink.seek_to(self.duration_value_pos)
        self.sink.write_all(_be_f64(duration))

        var segment_bytes = self.bytes_written - self.segment_data_start if self.bytes_written >= self.segment_data_start else UInt64(0)
        self.sink.seek_to(self.segment_size_pos)
        self.sink.write_all(encode_vint_fixed_8(segment_bytes))
        return self.sink.buf.copy()


# ---------------------------------------------------------------- resampling


def resample_interleaved(
    input: List[Float32], channels: Int, src_rate: UInt32, dst_rate: UInt32
) -> List[Float32]:
    """Linearly resamples interleaved `f32` PCM from `src_rate` to `dst_rate`. Rust `#[cfg(test)]`."""
    var out = List[Float32]()
    if len(input) == 0 or channels == 0 or src_rate == 0 or dst_rate == 0:
        return out^
    var in_frames = len(input) // channels
    if in_frames == 0:
        return out^
    if src_rate == dst_rate:
        for i in range(in_frames * channels):
            out.append(input[i])
        return out^
    var out_frames = max(
        Int((UInt64(in_frames) * UInt64(dst_rate)) // UInt64(src_rate)), 1
    )
    var ratio = Float64(src_rate) / Float64(dst_rate)
    for out_idx in range(out_frames):
        var src_pos = Float64(out_idx) * ratio
        var idx0 = min(Int(floor(src_pos)), in_frames - 1)
        var idx1 = min(idx0 + 1, in_frames - 1)
        var frac = Float32(src_pos - Float64(idx0))
        for ch in range(channels):
            var s0 = input[idx0 * channels + ch]
            var s1 = input[idx1 * channels + ch]
            out.append(s0 + (s1 - s0) * frac)
    return out^
