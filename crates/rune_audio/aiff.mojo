# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/aiff.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""IFF `AIFF` and `AIFF-C` uncompressed PCM and IEEE 754 float decoder.

Supports `AIFF` and `AIFF-C` (`NONE`, `twos` big-endian, `sowt` little-endian) with signed
8/16/24/32-bit PCM, plus `fl32`/`FL32` 32-bit big-endian float. `SSND` may precede `COMM`, and
non-zero `SSND` offsets are honored.

Errors are raised as `Error(<Rust Debug text>)`.
"""

from std.memory import bitcast

from rune_audio.error import DecodeLimits
from rune_audio.info import AudioInfo, DecodedAudio
from rune_audio.probe import AudioFormat
from rune_audio.wav import sanitize_f32

comptime COMM_MIN_LEN: Int = 18
comptime AIFC_COMM_MIN_LEN: Int = 22
comptime SSND_HEADER_LEN: Int = 8


enum AiffEncoding(Copyable, ImplicitlyCopyable, Equatable):
    case PcmBe
    case PcmLe
    case IeeeFloatBe


@fieldwise_init
struct AiffInfo(Copyable):
    var encoding: AiffEncoding
    var channels: Int
    var sample_rate: Int
    var bits_per_sample: Int
    var is_aifc: Bool
    var compression: List[UInt8]  # four bytes, `NONE` for classic AIFF
    var total_frames: Int

    def to_audio_info(self) -> AudioInfo:
        return AudioInfo(
            AudioFormat.Aiff,
            self.sample_rate,
            self.channels,
            self.bits_per_sample,
            self.total_frames,
        )


@fieldwise_init
struct AiffComm(Copyable):
    var encoding: AiffEncoding
    var channels: Int
    var sample_rate: Int
    var bits_per_sample: Int
    var compression: List[UInt8]
    var total_frames: Int


@fieldwise_init
struct ParsedAiff(Copyable):
    var info: AiffInfo
    var data_start: Int  # absolute index into the input


def u16_be(b: List[UInt8], off: Int) -> Int:
    return (Int(b[off]) << 8) | Int(b[off + 1])


def u32_be(b: List[UInt8], off: Int) -> Int:
    return (
        (Int(b[off]) << 24)
        | (Int(b[off + 1]) << 16)
        | (Int(b[off + 2]) << 8)
        | Int(b[off + 3])
    )


def code_of(s: StaticString) -> Int:
    """Big-endian value of a four-character id."""
    var b = s.as_bytes()
    return (Int(b[0]) << 24) | (Int(b[1]) << 16) | (Int(b[2]) << 8) | Int(b[3])


def is_tag(b: List[UInt8], off: Int, s: StaticString) -> Bool:
    return u32_be(b, off) == code_of(s)


def parse_extended_f80(b: List[UInt8], off: Int) raises -> Int:
    """Decodes a big-endian 80-bit extended sample rate to the nearest `u32` (ties to even).

    Rejects negative values, zero, subnormals/unnormals, NaN, infinities, values < 1.0, and
    values that overflow `u32`.
    """
    var sign = (Int(b[off]) & 0x80) != 0
    var exp = ((Int(b[off]) & 0x7F) << 8) | Int(b[off + 1])
    var mant = UInt64(0)
    for i in range(8):
        mant = (mant << 8) | UInt64(b[off + 2 + i])
    if sign or exp == 0 or exp == 0x7FFF or (mant >> 63) == 0:
        raise Error("InvalidHeader")
    var unbiased = exp - 16383
    if unbiased < 0 or unbiased > 31:
        raise Error("InvalidHeader")
    var rshift = UInt64(63 - unbiased)
    var int_part = mant >> rshift
    var half = UInt64(1) << (rshift - 1)
    var rem = mant & ((UInt64(1) << rshift) - 1)
    var round_up = rem > half or (rem == half and (int_part & 1) == 1)
    var rate = int_part + (UInt64(1) if round_up else UInt64(0))
    if rate > 0xFFFF_FFFF:
        raise Error("InvalidHeader")
    if rate == 0:
        raise Error("InvalidHeader")
    return Int(rate)


def sample_i8(b: List[UInt8], off: Int) -> Float32:
    var raw = Int(b[off])
    if raw >= 128:
        raw -= 256
    return Float32(raw) * Float32(1.0 / 128.0)


def sample_i16_be(b: List[UInt8], off: Int) -> Float32:
    var raw = u16_be(b, off)
    if raw >= 0x8000:
        raw -= 0x10000
    return Float32(raw) * Float32(1.0 / 32768.0)


def sample_i24_be(b: List[UInt8], off: Int) -> Float32:
    var raw = (Int(b[off]) << 16) | (Int(b[off + 1]) << 8) | Int(b[off + 2])
    if raw >= 0x800000:
        raw -= 0x1000000
    return Float32(raw) * Float32(1.0 / 8388608.0)


def sample_i32_be(b: List[UInt8], off: Int) -> Float32:
    var raw = u32_be(b, off)
    if raw >= 0x80000000:
        raw -= 0x100000000
    return Float32(Float64(raw) * (1.0 / 2147483648.0))


def sample_f32_be(b: List[UInt8], off: Int) -> Float32:
    return sanitize_f32(bitcast[DType.float32](UInt32(u32_be(b, off))))


def parse_comm(b: List[UInt8], off: Int, size: Int, is_aifc: Bool) raises -> AiffComm:
    var min_len = AIFC_COMM_MIN_LEN if is_aifc else COMM_MIN_LEN
    if size < min_len:
        raise Error("InvalidHeader")
    var channels = u16_be(b, off)
    var total_frames = u32_be(b, off + 2)
    var bits = u16_be(b, off + 6)
    if channels == 0:
        raise Error("InvalidHeader")
    var sample_rate = parse_extended_f80(b, off + 8)

    var compression = List[UInt8]()
    var encoding: AiffEncoding
    if is_aifc:
        for i in range(4):
            compression.append(b[off + 18 + i])
        var t = u32_be(b, off + 18)
        if t == code_of("NONE") or t == code_of("twos"):
            encoding = AiffEncoding.PcmBe
        elif t == code_of("sowt"):
            encoding = AiffEncoding.PcmLe
        elif t == code_of("fl32") or t == code_of("FL32"):
            encoding = AiffEncoding.IeeeFloatBe
        else:
            raise Error("UnsupportedFormat")
    else:
        compression = List[UInt8]()
        for c in "NONE".as_bytes():
            compression.append(c)
        encoding = AiffEncoding.PcmBe

    var valid: Bool
    if encoding == AiffEncoding.IeeeFloatBe:
        valid = bits == 32
    else:
        valid = bits == 8 or bits == 16 or bits == 24 or bits == 32
    if not valid:
        raise Error("UnsupportedFormat")

    return AiffComm(encoding, channels, sample_rate, bits, compression^, total_frames)


def parse_container(b: List[UInt8]) raises -> ParsedAiff:
    var n = len(b)
    if n < 12:
        if n >= 4 and not is_tag(b, 0, "FORM"):
            raise Error("InvalidSignature")
        raise Error("UnexpectedEof")
    if not is_tag(b, 0, "FORM"):
        raise Error("InvalidSignature")
    var is_aifc: Bool
    if is_tag(b, 8, "AIFF"):
        is_aifc = False
    elif is_tag(b, 8, "AIFC"):
        is_aifc = True
    else:
        raise Error("InvalidSignature")
    var form_size = u32_be(b, 4)
    if form_size < 4:
        raise Error("InvalidChunk")
    var end = min(form_size + 8, n)

    var pos = 12
    var comm_found = False
    var comm = AiffComm(AiffEncoding.PcmBe, 0, 0, 0, List[UInt8](), 0)
    var ssnd_found = False
    var ssnd_start = 0
    var ssnd_end = 0
    while pos + 8 <= end:
        var id = u32_be(b, pos)
        var size = u32_be(b, pos + 4)
        var payload_start = pos + 8
        var avail = end - payload_start
        if size > avail:
            raise Error("UnexpectedEof")
        var payload_end = payload_start + size

        if id == code_of("COMM"):
            comm = parse_comm(b, payload_start, size, is_aifc)
            comm_found = True
        elif id == code_of("SSND"):
            # SSND payload: offset (u32), blockSize (u32), then sound data at `offset`.
            if size < SSND_HEADER_LEN:
                raise Error("InvalidChunk")
            var offset = u32_be(b, payload_start)
            if offset > size - SSND_HEADER_LEN:
                raise Error("InvalidChunk")
            ssnd_start = payload_start + SSND_HEADER_LEN + offset
            ssnd_end = payload_end
            ssnd_found = True
        if comm_found and ssnd_found:
            break
        # IFF-85 pads odd-length chunk payloads with one trailing byte excluded from `ckSize`.
        pos = payload_end + (size & 1)

    if not comm_found:
        raise Error("MissingData")
    var sound_start: Int
    var sound_len: Int
    if ssnd_found:
        sound_start = ssnd_start
        sound_len = ssnd_end - ssnd_start
    elif comm.total_frames == 0:
        sound_start = 0
        sound_len = 0
    else:
        raise Error("MissingData")

    var bytes_per_sample = comm.bits_per_sample // 8
    var required = comm.total_frames * comm.channels * bytes_per_sample
    if required > sound_len:
        raise Error("UnexpectedEof")

    var info = AiffInfo(
        comm.encoding,
        comm.channels,
        comm.sample_rate,
        comm.bits_per_sample,
        is_aifc,
        comm.compression.copy(),
        comm.total_frames,
    )
    return ParsedAiff(info^, sound_start)


def probe_aiff(b: List[UInt8]) raises -> AiffInfo:
    return parse_container(b).info.copy()


def decode_aiff_into(
    b: List[UInt8], limits: DecodeLimits, mut out: List[Float32]
) raises -> AiffInfo:
    var parsed = parse_container(b)
    var info = parsed.info.copy()
    limits.validate_stream(info.sample_rate, info.channels)
    var total_samples = limits.checked_sample_count(info.total_frames, info.channels)

    out.clear()
    out.reserve(total_samples)
    var enc = info.encoding
    var bits = info.bits_per_sample
    var width = bits // 8
    var count = info.total_frames * info.channels
    for i in range(count):
        var off = parsed.data_start + i * width
        var v: Float32
        if bits == 8:
            v = sample_i8(b, off)
        elif bits == 16:
            v = sample_i16_be(b, off) if enc != AiffEncoding.PcmLe else _i16_le(b, off)
        elif bits == 24:
            v = sample_i24_be(b, off) if enc != AiffEncoding.PcmLe else _i24_le(b, off)
        elif bits == 32:
            if enc == AiffEncoding.IeeeFloatBe:
                v = sample_f32_be(b, off)
            elif enc == AiffEncoding.PcmLe:
                v = _i32_le(b, off)
            else:
                v = sample_i32_be(b, off)
        else:
            raise Error("UnsupportedFormat")
        out.append(v)
    return info^


def _i16_le(b: List[UInt8], off: Int) -> Float32:
    var raw = Int(b[off]) | (Int(b[off + 1]) << 8)
    if raw >= 0x8000:
        raw -= 0x10000
    return Float32(raw) * Float32(1.0 / 32768.0)


def _i24_le(b: List[UInt8], off: Int) -> Float32:
    var raw = Int(b[off]) | (Int(b[off + 1]) << 8) | (Int(b[off + 2]) << 16)
    if raw >= 0x800000:
        raw -= 0x1000000
    return Float32(raw) * Float32(1.0 / 8388608.0)


def _i32_le(b: List[UInt8], off: Int) -> Float32:
    var raw = Int(b[off]) | (Int(b[off + 1]) << 8) | (Int(b[off + 2]) << 16) | (Int(b[off + 3]) << 24)
    if raw >= 0x80000000:
        raw -= 0x100000000
    return Float32(Float64(raw) * (1.0 / 2147483648.0))


def decode_aiff(b: List[UInt8]) raises -> DecodedAudio:
    return decode_aiff_with_limits(b, DecodeLimits.default())


def decode_aiff_with_limits(b: List[UInt8], limits: DecodeLimits) raises -> DecodedAudio:
    var samples = List[Float32]()
    var info = decode_aiff_into(b, limits, samples)
    return DecodedAudio(info.to_audio_info(), samples^)
