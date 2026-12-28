# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/wav.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RIFF `WAVE` and EBU Tech 3306 `RF64` decoder.

Supports unsigned 8-bit and signed 16/24/32-bit little-endian PCM, 32/64-bit IEEE 754 float,
ITU-T G.711 A-law and mu-law, and `WAVE_FORMAT_EXTENSIBLE`. Unknown chunks are skipped with RIFF's
even-byte pad handling, and `data` may appear before `fmt `.

Errors are raised as `Error(<Rust Debug text>)`, e.g. `Error("UnexpectedEof")`.
Decoding is per sample in frame order (`out[f * channels + c]`), which matches the Rust tiled
paths for every stride and layout.
"""

from std.math import isfinite
from std.memory import bitcast

from rune_audio.error import DecodeLimits
from rune_audio.info import AudioInfo, DecodedAudio
from rune_audio.probe import AudioFormat

comptime WAVE_FORMAT_PCM: Int = 0x0001
comptime WAVE_FORMAT_IEEE_FLOAT: Int = 0x0003
comptime WAVE_FORMAT_ALAW: Int = 0x0006
comptime WAVE_FORMAT_MULAW: Int = 0x0007
comptime WAVE_FORMAT_EXTENSIBLE: Int = 0xFFFE

comptime RF64_SENTINEL: Int = 0xFFFF_FFFF
comptime DS64_HEADER_LEN: Int = 28
comptime DS64_ENTRY_LEN: Int = 12
comptime MAX_DS64_ENTRIES: Int = 65536


enum WavEncoding(Copyable, ImplicitlyCopyable, Equatable):
    case Pcm
    case IeeeFloat
    case Alaw
    case Mulaw


@fieldwise_init
struct WavInfo(Copyable, ImplicitlyCopyable):
    var encoding: WavEncoding
    var channels: Int
    var sample_rate: Int
    var bits_per_sample: Int
    var valid_bits_per_sample: Int
    var block_align: Int
    var channel_mask: Int
    var is_rf64: Bool
    var total_frames: Int

    def to_audio_info(self) -> AudioInfo:
        return AudioInfo(
            AudioFormat.Wav,
            self.sample_rate,
            self.channels,
            self.bits_per_sample,
            self.total_frames,
        )


@fieldwise_init
struct WavFmt(Copyable, ImplicitlyCopyable):
    var encoding: WavEncoding
    var channels: Int
    var sample_rate: Int
    var bits_per_sample: Int
    var valid_bits_per_sample: Int
    var block_align: Int
    var channel_mask: Int


@fieldwise_init
struct Ds64(Copyable):
    """`ds64` sizes plus the entry table. Rust's sequential/indexed lookup is equivalent to
    "first unconsumed entry with this id, in table order", which is what this implements."""

    var riff_size: UInt64
    var data_size: UInt64
    var data_size_available: Bool
    var ids: List[Int]
    var sizes: List[UInt64]
    var consumed: List[Bool]

    def take_chunk(mut self, id: Int, mut size: UInt64) -> Bool:
        for i in range(len(self.ids)):
            if not self.consumed[i] and self.ids[i] == id:
                self.consumed[i] = True
                size = self.sizes[i]
                return True
        return False


@fieldwise_init
struct ParsedWav(Copyable):
    var info: WavInfo
    var data_start: Int
    var data_len: Int


# ---------------------------------------------------------------- byte helpers


def u16_le(b: List[UInt8], off: Int) -> Int:
    return Int(b[off]) | (Int(b[off + 1]) << 8)


def u32_le(b: List[UInt8], off: Int) -> Int:
    return (
        Int(b[off])
        | (Int(b[off + 1]) << 8)
        | (Int(b[off + 2]) << 16)
        | (Int(b[off + 3]) << 24)
    )


def u64_le(b: List[UInt8], off: Int) -> UInt64:
    var v = UInt64(0)
    for i in range(8):
        v |= UInt64(b[off + i]) << UInt64(8 * i)
    return v


def code_of(s: StaticString) -> Int:
    """Little-endian value of a four-character chunk id."""
    var b = s.as_bytes()
    return Int(b[0]) | (Int(b[1]) << 8) | (Int(b[2]) << 16) | (Int(b[3]) << 24)


def is_tag(b: List[UInt8], off: Int, s: StaticString) -> Bool:
    return u32_le(b, off) == code_of(s)


def subformat_kind(b: List[UInt8], off: Int) -> Int:
    """Returns the KSDATAFORMAT_SUBTYPE kind (1, 3, 6, 7) for a GUID at `off`, or 0."""
    # Tail shared by all KSDATAFORMAT_SUBTYPE_* GUIDs: 00000000-0000-0010-8000-00aa00389b71.
    var tail: List[UInt8] = [0, 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xAA, 0, 0x38, 0x9B, 0x71]
    for i in range(1, 16):
        if b[off + i] != tail[i - 1]:
            return 0
    var kind = Int(b[off])
    if kind == 1 or kind == 3 or kind == 6 or kind == 7:
        return kind
    return 0


# ---------------------------------------------------------------- container parsing


def parse_ds64(b: List[UInt8], pos: Int, mut next_pos: Int) raises -> Ds64:
    if len(b) - pos < 8:
        raise Error("UnexpectedEof")
    if not is_tag(b, pos, "ds64"):
        raise Error("InvalidChunk")
    var size = u32_le(b, pos + 4)
    if size < DS64_HEADER_LEN:
        raise Error("InvalidChunk")
    var payload_start = pos + 8
    var payload_end = payload_start + size
    if payload_end > len(b):
        raise Error("UnexpectedEof")
    var riff_size = u64_le(b, payload_start)
    var data_size = u64_le(b, payload_start + 8)
    var table_len = u32_le(b, payload_start + 24)
    if table_len > MAX_DS64_ENTRIES:
        raise Error("InvalidChunk")
    var table_bytes = table_len * DS64_ENTRY_LEN
    if DS64_HEADER_LEN + table_bytes > size:
        raise Error("InvalidChunk")
    var ds = Ds64(riff_size, data_size, True, List[Int](), List[UInt64](), List[Bool]())
    var table_off = payload_start + DS64_HEADER_LEN
    for i in range(table_len):
        var off = table_off + i * DS64_ENTRY_LEN
        ds.ids.append(u32_le(b, off))
        ds.sizes.append(u64_le(b, off + 4))
        ds.consumed.append(False)
    next_pos = payload_end + (size & 1)
    return ds^


def parse_fmt(b: List[UInt8], off: Int, size: Int) raises -> WavFmt:
    if size < 16:
        raise Error("InvalidHeader")
    var tag = u16_le(b, off)
    var channels = u16_le(b, off + 2)
    var sample_rate = u32_le(b, off + 4)
    var block_align = u16_le(b, off + 12)
    var bits = u16_le(b, off + 14)

    var encoding: WavEncoding
    var valid = bits
    var mask = 0
    if tag == WAVE_FORMAT_PCM:
        encoding = WavEncoding.Pcm
    elif tag == WAVE_FORMAT_IEEE_FLOAT:
        encoding = WavEncoding.IeeeFloat
    elif tag == WAVE_FORMAT_ALAW:
        encoding = WavEncoding.Alaw
    elif tag == WAVE_FORMAT_MULAW:
        encoding = WavEncoding.Mulaw
    elif tag == WAVE_FORMAT_EXTENSIBLE:
        if size < 40:
            raise Error("InvalidHeader")
        var cb_size = u16_le(b, off + 16)
        if cb_size < 22:
            raise Error("InvalidHeader")
        var valid_raw = u16_le(b, off + 18)
        if valid_raw > bits:
            raise Error("InvalidHeader")
        valid = bits if valid_raw == 0 else valid_raw
        mask = u32_le(b, off + 20)
        var kind = subformat_kind(b, off + 24)
        if kind == 1:
            encoding = WavEncoding.Pcm
        elif kind == 3:
            encoding = WavEncoding.IeeeFloat
        elif kind == 6:
            encoding = WavEncoding.Alaw
        elif kind == 7:
            encoding = WavEncoding.Mulaw
        else:
            raise Error("UnsupportedFormat")
    else:
        raise Error("UnsupportedFormat")

    var supported: Bool
    if encoding == WavEncoding.Pcm:
        supported = bits == 8 or bits == 16 or bits == 24 or bits == 32
    elif encoding == WavEncoding.IeeeFloat:
        supported = bits == 32 or bits == 64
    else:
        supported = bits == 8
    if not supported:
        raise Error("UnsupportedFormat")

    return WavFmt(encoding, channels, sample_rate, bits, valid, block_align, mask)


def parse_container(b: List[UInt8], limits: DecodeLimits) raises -> ParsedWav:
    var n = len(b)
    if n < 12:
        if n >= 4 and not is_tag(b, 0, "RIFF") and not is_tag(b, 0, "RF64"):
            raise Error("InvalidSignature")
        raise Error("UnexpectedEof")
    var is_rf64: Bool
    if is_tag(b, 0, "RIFF"):
        is_rf64 = False
    elif is_tag(b, 0, "RF64"):
        is_rf64 = True
    else:
        raise Error("InvalidSignature")
    if not is_tag(b, 8, "WAVE"):
        raise Error("InvalidSignature")

    var header_size = u32_le(b, 4)
    var pos = 12
    var has_ds64 = False
    var ds64 = Ds64(UInt64(0), UInt64(0), False, List[Int](), List[UInt64](), List[Bool]())
    if is_rf64:
        var next_pos = pos
        ds64 = parse_ds64(b, pos, next_pos)
        pos = next_pos
        has_ds64 = True

    var container_size: UInt64
    if has_ds64 and header_size == RF64_SENTINEL:
        container_size = ds64.riff_size
    else:
        container_size = UInt64(header_size)
    var end: Int
    if container_size >= UInt64(n):
        end = n
    else:
        end = min(Int(container_size) + 8, n)

    var fmt_found = False
    var fmt = WavFmt(WavEncoding.Pcm, 0, 0, 0, 0, 0, 0)
    var data_found = False
    var data_start = 0
    var data_len = 0

    while pos + 8 <= end:
        var id = u32_le(b, pos)
        var raw_size = u32_le(b, pos + 4)
        var size: UInt64
        if raw_size == RF64_SENTINEL:
            if not has_ds64:
                raise Error("UnexpectedEof")
            if id == code_of("data"):
                if not ds64.data_size_available:
                    raise Error("InvalidChunk")
                ds64.data_size_available = False
                size = ds64.data_size
            else:
                size = UInt64(0)
                if not ds64.take_chunk(id, size):
                    raise Error("InvalidChunk")
        else:
            size = UInt64(raw_size)

        var payload_start = pos + 8
        var avail = UInt64(end - payload_start)
        if size > avail:
            raise Error("UnexpectedEof")
        var sz = Int(size)
        var payload_end = payload_start + sz

        if id == code_of("fmt "):
            fmt = parse_fmt(b, payload_start, sz)
            fmt_found = True
        elif id == code_of("data"):
            data_start = payload_start
            data_len = sz
            data_found = True
        if fmt_found and data_found:
            break
        # RIFF chunks are padded to an even byte boundary when their payload length is odd.
        pos = payload_end + (sz & 1)

    if not fmt_found:
        raise Error("MissingData")
    if not data_found:
        raise Error("MissingData")

    var bytes_per_sample = fmt.bits_per_sample // 8
    var min_align = bytes_per_sample * fmt.channels
    var stride = fmt.block_align
    if fmt.channels == 0 or fmt.sample_rate == 0 or stride == 0 or stride < min_align:
        raise Error("InvalidHeader")
    var total_frames = data_len // stride

    var info = WavInfo(
        fmt.encoding,
        fmt.channels,
        fmt.sample_rate,
        fmt.bits_per_sample,
        fmt.valid_bits_per_sample,
        fmt.block_align,
        fmt.channel_mask,
        is_rf64,
        total_frames,
    )
    return ParsedWav(info, data_start, data_len)


# ---------------------------------------------------------------- sample decoding


def decode_alaw(byte: UInt8) -> Int:
    """ITU-T G.711 A-law byte to signed 16-bit linear PCM (value as Int)."""
    var a = Int(byte ^ 0x55)
    var sign = a & 0x80
    var exponent = (a >> 4) & 0x07
    var sample = (a & 0x0F) << 4
    sample += 0x08 if exponent == 0 else 0x108
    if exponent > 1:
        sample <<= exponent - 1
    return sample if sign != 0 else -sample


def decode_mulaw(byte: UInt8) -> Int:
    """ITU-T G.711 mu-law byte to signed 16-bit linear PCM (value as Int)."""
    var u = Int(~byte)
    var sign = u & 0x80
    var exponent = (u >> 4) & 0x07
    var mantissa = u & 0x0F
    var sample = (((mantissa << 3) + 0x84) << exponent) - 0x84
    return -sample if sign != 0 else sample


def sanitize_f32(v: Float32) -> Float32:
    if not isfinite(v):
        return Float32(0.0)
    if v < Float32(-1.0):
        return Float32(-1.0)
    if v > Float32(1.0):
        return Float32(1.0)
    return v


def sanitize_f64(v: Float64) -> Float32:
    if not isfinite(v):
        return Float32(0.0)
    var c = v
    if c < -1.0:
        c = -1.0
    elif c > 1.0:
        c = 1.0
    return Float32(c)


def decode_one(b: List[UInt8], off: Int, enc: WavEncoding, bits: Int) -> Float32:
    """Decodes one sample whose encoding and width were validated by `parse_fmt`."""
    if enc == WavEncoding.Pcm:
        if bits == 8:
            return (Float32(Int(b[off])) - Float32(128.0)) * Float32(1.0 / 128.0)
        if bits == 16:
            var raw = u16_le(b, off)
            if raw >= 0x8000:
                raw -= 0x10000
            return Float32(raw) * Float32(1.0 / 32768.0)
        if bits == 24:
            var raw = Int(b[off]) | (Int(b[off + 1]) << 8) | (Int(b[off + 2]) << 16)
            if raw >= 0x800000:
                raw -= 0x1000000
            return Float32(raw) * Float32(1.0 / 8388608.0)
        # 32-bit: the Rust path computes in f64 and rounds once to f32.
        var raw32 = u32_le(b, off)
        if raw32 >= 0x80000000:
            raw32 -= 0x100000000
        return Float32(Float64(raw32) * (1.0 / 2147483648.0))
    if enc == WavEncoding.IeeeFloat:
        if bits == 32:
            var bits32 = UInt32(u32_le(b, off))
            return sanitize_f32(bitcast[DType.float32](bits32))
        var bits64 = u64_le(b, off)
        return sanitize_f64(bitcast[DType.float64](bits64))
    var sample = decode_alaw(b[off]) if enc == WavEncoding.Alaw else decode_mulaw(b[off])
    return Float32(sample) * Float32(1.0 / 32768.0)


def decode_wav_into(
    b: List[UInt8], limits: DecodeLimits, mut out: List[Float32]
) raises -> WavInfo:
    """Decodes a RIFF/WAVE or RF64/WAVE stream into `out`, clearing previous contents."""
    var parsed = parse_container(b, limits)
    var info = parsed.info
    limits.validate_stream(info.sample_rate, info.channels)
    var total_samples = limits.checked_sample_count(info.total_frames, info.channels)

    var width: Int
    if info.encoding == WavEncoding.Pcm:
        width = info.bits_per_sample // 8
    elif info.encoding == WavEncoding.IeeeFloat:
        width = info.bits_per_sample // 8
    else:
        width = 1

    out.clear()
    out.reserve(total_samples)
    var stride = info.block_align
    for f in range(info.total_frames):
        var base = parsed.data_start + f * stride
        for c in range(info.channels):
            out.append(decode_one(b, base + c * width, info.encoding, info.bits_per_sample))
    return info


def probe_wav(b: List[UInt8]) raises -> WavInfo:
    """Probes a RIFF/WAVE or RF64/WAVE stream without decoding sample data."""
    return parse_container(b, DecodeLimits.default()).info


def decode_wav(b: List[UInt8]) raises -> DecodedAudio:
    """Decodes with `DecodeLimits.default()`."""
    return decode_wav_with_limits(b, DecodeLimits.default())


def decode_wav_with_limits(b: List[UInt8], limits: DecodeLimits) raises -> DecodedAudio:
    var samples = List[Float32]()
    var info = decode_wav_into(b, limits, samples)
    return DecodedAudio(info.to_audio_info(), samples^)
