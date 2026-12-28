# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/flac.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Native RFC 9639 FLAC decoder.

Parses `fLaC` metadata (`STREAMINFO`, other blocks skipped), validates UTF-8 coded frame and
sample numbers, CRC-8 frame headers and CRC-16 frame footers, decodes CONSTANT, VERBATIM, FIXED
(orders 0..4) and LPC (orders 1..32) subframes with Rice/Rice2 residuals, applies stereo
decorrelation, and converts to interleaved f32 in [-1, 1].

Not ported yet: the Matroska/ISO BMFF wrappers. `decode_flac_frame` and `decode_flac_packets`
(raw frame payloads for Ogg-FLAC and ISO BMFF) are here; the `DecodedAudio` wrappers beyond
`decode_flac_with_limits` are not.
Errors are raised as `Error(<Rust Debug text of AudioError>)`.
"""

from rune_audio.error import DecodeLimits, err_memory
from rune_audio.info import AudioInfo, DecodedAudio
from rune_audio.probe import AudioFormat
from rune_audio.flac.bits import BitReader, crc8, crc16, sample_bounds
from rune_audio.flac.subframe import decode_subframe

comptime STREAMINFO_LEN: Int = 34
comptime MIN_BLOCK_SIZE: Int = 16
comptime MAX_FRAME_HEADER_SAMPLE_RATE: Int = 655_350
comptime MAX_INITIAL_PREALLOC_SAMPLES: Int = 65_536

# ChannelAssignment kinds.
comptime ASSIGN_INDEPENDENT: Int = 0
comptime ASSIGN_LEFT_SIDE: Int = 1
comptime ASSIGN_RIGHT_SIDE: Int = 2
comptime ASSIGN_MID_SIDE: Int = 3

# FrameCursor kinds.
comptime CURSOR_START: Int = 0
comptime CURSOR_FIXED: Int = 1
comptime CURSOR_VARIABLE: Int = 2


@fieldwise_init
struct FlacStreamInfo(Copyable, ImplicitlyCopyable):
    """Parsed `STREAMINFO`. `total_samples` is 0 when unknown; `md5` is not kept."""

    var min_block_size: Int
    var max_block_size: Int
    var min_frame_size: Int
    var max_frame_size: Int
    var sample_rate: Int
    var channels: Int
    var bits_per_sample: Int
    var total_samples: Int

    def to_audio_info(self) -> AudioInfo:
        var total = -1 if self.total_samples == 0 else self.total_samples
        return AudioInfo(
            AudioFormat.Flac,
            self.sample_rate,
            self.channels,
            self.bits_per_sample,
            total,
        )


@fieldwise_init
struct ChannelAssignment(Copyable, ImplicitlyCopyable):
    var kind: Int
    var independent_channels: Int

    def channels(self) -> Int:
        if self.kind == ASSIGN_INDEPENDENT:
            return self.independent_channels
        return 2

    def is_side_channel(self, channel: Int) -> Bool:
        if self.kind == ASSIGN_INDEPENDENT:
            return False
        if self.kind == ASSIGN_LEFT_SIDE or self.kind == ASSIGN_MID_SIDE:
            return channel == 1
        return channel == 0


@fieldwise_init
struct FrameHeader(Copyable, ImplicitlyCopyable):
    var variable_block_size: Bool
    var coded_number: Int
    var block_size: Int
    var sample_rate: Int
    var assignment: ChannelAssignment
    var bits_per_sample: Int


@fieldwise_init
struct FrameCursor(Copyable, ImplicitlyCopyable):
    var kind: Int
    var next: Int


def be_int(b: List[UInt8], off: Int, n: Int) -> Int:
    var v = 0
    for i in range(n):
        v = (v << 8) | Int(b[off + i])
    return v


def parse_stream_info(b: List[UInt8], start: Int, payload_len: Int) raises -> FlacStreamInfo:
    """Parses a 34-byte `STREAMINFO` payload starting at `b[start]`."""
    if payload_len != STREAMINFO_LEN:
        raise Error("InvalidHeader")
    var min_block_size = be_int(b, start, 2)
    var max_block_size = be_int(b, start + 2, 2)
    if min_block_size < MIN_BLOCK_SIZE or max_block_size < min_block_size:
        raise Error("InvalidHeader")
    var min_frame_size = be_int(b, start + 4, 3)
    var max_frame_size = be_int(b, start + 7, 3)
    var packed = be_int(b, start + 10, 8)
    var sample_rate = (packed >> 44) & 0xF_FFFF
    var channels = ((packed >> 41) & 0x07) + 1
    var bits_per_sample = ((packed >> 36) & 0x1F) + 1
    var total_samples = packed & 0x0F_FFFF_FFFF
    if sample_rate == 0:
        raise Error("InvalidHeader")
    if bits_per_sample < 4 or bits_per_sample > 32:
        raise Error("InvalidHeader")
    return FlacStreamInfo(
        min_block_size,
        max_block_size,
        min_frame_size,
        max_frame_size,
        sample_rate,
        channels,
        bits_per_sample,
        total_samples,
    )


def parse_metadata_blocks(
    b: List[UInt8], start: Int
) raises -> Tuple[FlacStreamInfo, Int]:
    """Parses metadata blocks from `b[start]` (after `fLaC`). Returns the info and the absolute
    offset just past the last metadata block."""
    var pos = start
    var stream_info = Optional[FlacStreamInfo]()
    while True:
        if len(b) - pos < 4:
            raise Error("UnexpectedEof")
        var head = Int(b[pos])
        var is_last = (head & 0x80) != 0
        var block_type = head & 0x7F
        if block_type == 127:
            raise Error("InvalidHeader")
        var length = be_int(b, pos + 1, 3)
        pos += 4
        var payload_end = pos + length
        if payload_end > len(b):
            raise Error("UnexpectedEof")
        var payload_start = pos
        pos = payload_end
        if not stream_info:
            if block_type == 0:
                stream_info = parse_stream_info(b, payload_start, length)
            else:
                raise Error("InvalidHeader")
        elif block_type == 0:
            raise Error("InvalidHeader")
        if is_last:
            break
    if not stream_info:
        raise Error("MissingData")
    return (stream_info.value(), pos)


def parse_headers(b: List[UInt8]) raises -> Tuple[FlacStreamInfo, Int]:
    """Returns the `STREAMINFO` and the byte offset where audio frames start."""
    if len(b) < 4:
        raise Error("UnexpectedEof")
    if not (b[0] == 0x66 and b[1] == 0x4C and b[2] == 0x61 and b[3] == 0x43):
        raise Error("InvalidSignature")
    return parse_metadata_blocks(b, 4)


def probe_flac(b: List[UInt8]) raises -> FlacStreamInfo:
    return parse_headers(b)[0]


def parse_frame_header(
    mut r: BitReader, frame_start: Int, info: FlacStreamInfo
) raises -> FrameHeader:
    var b0 = r.read_byte()
    var b1 = r.read_byte()
    # 14-bit sync 0x3FFE, then the reserved 0 bit and the blocking-strategy bit.
    if b0 != 0xFF or (b1 & 0xFE) != 0xF8:
        raise Error("InvalidHeader")
    var variable_block_size = (b1 & 0x01) != 0

    var b2 = r.read_byte()
    var b3 = r.read_byte()
    if (b3 & 0x01) != 0:
        raise Error("InvalidHeader")
    var block_code = b2 >> 4
    var rate_code = b2 & 0x0F
    var chan_code = b3 >> 4
    var bps_code = (b3 >> 1) & 0x07

    var assignment: ChannelAssignment
    if chan_code <= 7:
        assignment = ChannelAssignment(ASSIGN_INDEPENDENT, chan_code + 1)
    elif chan_code == 8:
        assignment = ChannelAssignment(ASSIGN_LEFT_SIDE, 0)
    elif chan_code == 9:
        assignment = ChannelAssignment(ASSIGN_RIGHT_SIDE, 0)
    elif chan_code == 10:
        assignment = ChannelAssignment(ASSIGN_MID_SIDE, 0)
    else:
        raise Error("InvalidHeader")

    var bits_per_sample: Int
    if bps_code == 0:
        bits_per_sample = info.bits_per_sample
    elif bps_code == 1:
        bits_per_sample = 8
    elif bps_code == 2:
        bits_per_sample = 12
    elif bps_code == 4:
        bits_per_sample = 16
    elif bps_code == 5:
        bits_per_sample = 20
    elif bps_code == 6:
        bits_per_sample = 24
    elif bps_code == 7:
        bits_per_sample = 32
    else:
        raise Error("InvalidHeader")

    var max_utf8 = 7 if variable_block_size else 6
    var coded_number = r.read_utf8(max_utf8)

    var block_size: Int
    if block_code == 1:
        block_size = 192
    elif block_code >= 2 and block_code <= 5:
        block_size = 576 << (block_code - 2)
    elif block_code == 6:
        block_size = r.read_byte() + 1
    elif block_code == 7:
        var raw = r.read_u16_be()
        # RFC 9639 9.1.1 forbids raw 65535 (block size 65536).
        if raw == 0xFFFF:
            raise Error("InvalidHeader")
        block_size = raw + 1
    elif block_code >= 8 and block_code <= 15:
        block_size = 256 << (block_code - 8)
    else:
        raise Error("InvalidHeader")

    var sample_rate: Int
    if rate_code == 0:
        sample_rate = info.sample_rate
    elif rate_code == 1:
        sample_rate = 88_200
    elif rate_code == 2:
        sample_rate = 176_400
    elif rate_code == 3:
        sample_rate = 192_000
    elif rate_code == 4:
        sample_rate = 8_000
    elif rate_code == 5:
        sample_rate = 16_000
    elif rate_code == 6:
        sample_rate = 22_050
    elif rate_code == 7:
        sample_rate = 24_000
    elif rate_code == 8:
        sample_rate = 32_000
    elif rate_code == 9:
        sample_rate = 44_100
    elif rate_code == 10:
        sample_rate = 48_000
    elif rate_code == 11:
        sample_rate = 96_000
    elif rate_code == 12:
        sample_rate = r.read_byte() * 1_000
    elif rate_code == 13:
        sample_rate = r.read_u16_be()
    elif rate_code == 14:
        sample_rate = r.read_u16_be() * 10
    else:
        raise Error("InvalidHeader")
    if sample_rate == 0 or (rate_code != 0 and sample_rate > MAX_FRAME_HEADER_SAMPLE_RATE):
        raise Error("InvalidHeader")

    var header_end = r.byte_pos()
    var expected_crc8 = r.read_byte()
    if crc8(r.data, frame_start, header_end) != expected_crc8:
        raise Error("ChecksumMismatch")

    return FrameHeader(
        variable_block_size,
        coded_number,
        block_size,
        sample_rate,
        assignment,
        bits_per_sample,
    )


def validate_frame_header(header: FrameHeader, info: FlacStreamInfo) raises:
    if (
        header.assignment.channels() != info.channels
        or header.sample_rate != info.sample_rate
        or header.block_size > info.max_block_size
    ):
        raise Error("InvalidHeader")


def advance_frame_cursor(cursor: FrameCursor, header: FrameHeader) raises -> FrameCursor:
    if cursor.kind == CURSOR_START and not header.variable_block_size and header.coded_number == 0:
        return FrameCursor(CURSOR_FIXED, 1)
    if cursor.kind == CURSOR_START and header.variable_block_size and header.coded_number == 0:
        return FrameCursor(CURSOR_VARIABLE, header.block_size)
    if (
        cursor.kind == CURSOR_FIXED
        and not header.variable_block_size
        and header.coded_number == cursor.next
    ):
        return FrameCursor(CURSOR_FIXED, cursor.next + 1)
    if (
        cursor.kind == CURSOR_VARIABLE
        and header.variable_block_size
        and header.coded_number == cursor.next
    ):
        return FrameCursor(CURSOR_VARIABLE, cursor.next + header.block_size)
    raise Error("InvalidHeader")


def decorrelate(
    assignment: ChannelAssignment,
    block_size: Int,
    bits_per_sample: Int,
    mut scratch: List[Int],
) raises:
    var bounds = sample_bounds(bits_per_sample)
    var min_val = bounds[0]
    var max_val = bounds[1]
    if assignment.kind == ASSIGN_LEFT_SIDE:
        for i in range(block_size):
            var r = scratch[i] - scratch[block_size + i]
            if r < min_val or r > max_val:
                raise Error("InvalidData")
            scratch[block_size + i] = r
    elif assignment.kind == ASSIGN_RIGHT_SIDE:
        for i in range(block_size):
            var left = scratch[i] + scratch[block_size + i]
            if left < min_val or left > max_val:
                raise Error("InvalidData")
            scratch[i] = left
    elif assignment.kind == ASSIGN_MID_SIDE:
        for i in range(block_size):
            var sv = scratch[block_size + i]
            var mv = 2 * scratch[i] + (sv & 1)
            var l = (mv + sv) >> 1
            var r = (mv - sv) >> 1
            if l < min_val or l > max_val or r < min_val or r > max_val:
                raise Error("InvalidData")
            scratch[i] = l
            scratch[block_size + i] = r


def interleave(
    scratch: List[Int], block_size: Int, channels: Int, bps: Int, mut out: List[Float32]
):
    """Converts planar `scratch` to interleaved f32 in [-1, 1] (f64 scale, then f32)."""
    var scale64 = 1.0 / Float64(1 << (bps - 1))
    for i in range(block_size):
        for ch in range(channels):
            var norm = Float32(Float64(scratch[ch * block_size + i]) * scale64)
            out.append(min(max(norm, Float32(-1.0)), Float32(1.0)))


def decode_frame_body(
    mut r: BitReader,
    frame_start: Int,
    info: FlacStreamInfo,
    header: FrameHeader,
    limits: DecodeLimits,
    decoded_frames: Int,
    expected_samples: Int,
    mut scratch_len: Int,
    single_packet: Bool,
    mut out: List[Float32],
) raises:
    var channels = info.channels
    var block_size = header.block_size
    var next_frames = decoded_frames + block_size
    if next_frames > limits.max_frames:
        raise Error(
            "FramesExceeded { frames: "
            + String(next_frames)
            + ", max: "
            + String(limits.max_frames)
            + " }"
        )
    var frame_samples = block_size * channels
    var next_total_samples = len(out) + frame_samples
    var scratch_samples = scratch_len if scratch_len > frame_samples else frame_samples
    var scratch_bytes = scratch_samples * 8
    var out_bytes = next_total_samples * 4
    limits.check_bytes(out_bytes + scratch_bytes)

    var scratch = List[Int]()
    for _ in range(frame_samples):
        scratch.append(0)
    for ch in range(channels):
        var extra_bit = 1 if header.assignment.is_side_channel(ch) else 0
        var subframe_bps = header.bits_per_sample + extra_bit
        var chan = decode_subframe(r, block_size, subframe_bps)
        for i in range(block_size):
            scratch[ch * block_size + i] = chan[i]

    r.align_to_byte_zero()
    var body_end = r.byte_pos()
    var expected_crc16 = r.read_u16_be()
    if crc16(r.data, frame_start, body_end) != expected_crc16:
        raise Error("ChecksumMismatch")
    if single_packet:
        if not r.is_at_end():
            raise Error("InvalidData")
    elif not r.is_at_end() and block_size < info.min_block_size:
        # RFC 9639 8.2: only the final frame may be shorter than min_block_size.
        raise Error("InvalidHeader")

    decorrelate(header.assignment, block_size, header.bits_per_sample, scratch)

    var max_out = (limits.max_bytes - scratch_bytes) // 4 if limits.max_bytes > scratch_bytes else 0
    if expected_samples >= 0 and expected_samples < max_out:
        max_out = expected_samples
    if len(out) + frame_samples > max_out:
        raise err_memory((len(out) + frame_samples) * 4, max_out * 4)

    interleave(scratch, block_size, channels, header.bits_per_sample, out)
    scratch_len = scratch_samples


def decode_flac_into(
    b: List[UInt8], limits: DecodeLimits, mut out: List[Float32]
) raises -> FlacStreamInfo:
    """Decodes a native FLAC stream into `out` (cleared first)."""
    var parsed = parse_headers(b)
    var info = parsed[0]
    var data_start = parsed[1]
    limits.validate_stream(info.sample_rate, info.channels)

    out.clear()
    var expected_samples = -1
    if info.total_samples > 0:
        expected_samples = limits.checked_sample_count(info.total_samples, info.channels)

    var reader = BitReader(b.copy(), data_start)
    var scratch_len = 0
    var decoded_frames = 0
    var cursor = FrameCursor(CURSOR_START, 0)

    while not reader.is_at_end():
        var frame_start = reader.byte_pos()
        var header = parse_frame_header(reader, frame_start, info)
        validate_frame_header(header, info)
        var next_cursor = advance_frame_cursor(cursor, header)
        var next_frames = decoded_frames + header.block_size
        _ = limits.checked_sample_count(next_frames, info.channels)
        if info.total_samples > 0 and next_frames > info.total_samples:
            raise Error("InvalidData")
        decode_frame_body(
            reader,
            frame_start,
            info,
            header,
            limits,
            decoded_frames,
            expected_samples,
            scratch_len,
            False,
            out,
        )
        decoded_frames = next_frames
        cursor = next_cursor

    if info.total_samples > 0 and decoded_frames != info.total_samples:
        raise Error("UnexpectedEof")
    return info


def decode_flac_frame_with_offset(
    frame: List[UInt8],
    info: FlacStreamInfo,
    limits: DecodeLimits,
    raw_frames_decoded: Int,
    mut out: List[Float32],
) raises -> Int:
    """Decodes one raw frame payload, checking `raw_frames_decoded + block_size` against
    `max_frames` independently of samples removed from `out`. Returns the block size."""
    limits.validate_stream(info.sample_rate, info.channels)
    var channels = info.channels
    if len(out) % channels != 0:
        raise Error("InvalidData")
    if len(frame) == 0:
        raise Error("UnexpectedEof")
    var reader = BitReader(frame.copy(), 0)
    var header = parse_frame_header(reader, 0, info)
    validate_frame_header(header, info)
    var scratch_len = 0
    decode_frame_body(
        reader,
        0,
        info,
        header,
        limits,
        raw_frames_decoded,
        -1,
        scratch_len,
        True,
        out,
    )
    return header.block_size


def decode_flac_frame(
    frame: List[UInt8], info: FlacStreamInfo, limits: DecodeLimits, mut out: List[Float32]
) raises -> Int:
    """Decodes one raw RFC 9639 frame payload (Ogg-FLAC, Matroska `A_FLAC`, ISO BMFF `fLaC`) and
    appends interleaved f32 samples to `out`. Returns the PCM frames per channel appended."""
    limits.validate_stream(info.sample_rate, info.channels)
    var channels = info.channels
    if len(out) % channels != 0:
        raise Error("InvalidData")
    var decoded_frames = len(out) // channels
    return decode_flac_frame_with_offset(frame, info, limits, decoded_frames, out)


def decode_flac_packets(
    packets: List[List[UInt8]], info: FlacStreamInfo, limits: DecodeLimits, mut out: List[Float32]
) raises -> Int:
    """Decodes a sequence of raw frame payloads into `out` (cleared first). Returns the total PCM
    frames per channel."""
    limits.validate_stream(info.sample_rate, info.channels)
    out.clear()
    var total = 0
    for packet in packets:
        var frames = decode_flac_frame(packet, info, limits, out)
        total += frames
    return total


def decode_flac_with_limits(b: List[UInt8], limits: DecodeLimits) raises -> DecodedAudio:
    var samples = List[Float32]()
    var info = decode_flac_into(b, limits, samples)
    var channels = info.channels
    var audio_info = info.to_audio_info()
    audio_info.total_frames = len(samples) // channels
    return DecodedAudio(audio_info, samples^)


def decode_flac(b: List[UInt8]) raises -> DecodedAudio:
    return decode_flac_with_limits(b, DecodeLimits.default())
