# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/toc.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Opus TOC byte and packet framing (RFC 6716 section 3).

Deviations from upstream `opus/toc.rs`:
- Frames are returned as (offset, length) pairs into the packet bytes instead of borrowed slices.
  `padding` is likewise (offset, length).
- Errors are returned as `Error` whose message is the upstream `OpusError` name; `OpusError`
  itself is not modelled as a separate type yet.
"""

comptime MAX_FRAMES_PER_PACKET: Int = 48
comptime MAX_PACKET_SAMPLES_48K: Int = 5760
comptime MAX_FRAME_BYTES: Int = 1275

# Bandwidth codes (OpusBandwidth) and frame size codes (OpusFrameSize) as in upstream `opus/mod.rs`.
comptime BW_NARROWBAND: Int = 0
comptime BW_MEDIUMBAND: Int = 1
comptime BW_WIDEBAND: Int = 2
comptime BW_SUPERWIDEBAND: Int = 3
comptime BW_FULLBAND: Int = 4

comptime MODE_SILK: Int = 0
comptime MODE_HYBRID: Int = 1
comptime MODE_CELT: Int = 2

comptime FS_MS2_5: Int = 0
comptime FS_MS5: Int = 1
comptime FS_MS10: Int = 2
comptime FS_MS20: Int = 3
comptime FS_MS40: Int = 4
comptime FS_MS60: Int = 5

comptime PACK_SINGLE: Int = 0
comptime PACK_TWO_EQUAL: Int = 1
comptime PACK_TWO_VARIABLE: Int = 2
comptime PACK_ARBITRARY: Int = 3


def frame_size_samples_48k(fs: Int) -> Int:
    """`OpusFrameSize::samples_48k`."""
    if fs == FS_MS2_5:
        return 120
    if fs == FS_MS5:
        return 240
    if fs == FS_MS10:
        return 480
    if fs == FS_MS20:
        return 960
    if fs == FS_MS40:
        return 1920
    return 2880


def bandwidth_effective_rate_hz(bw: Int) -> Int:
    """`OpusBandwidth::effective_sample_rate_hz`."""
    if bw == BW_NARROWBAND:
        return 8000
    if bw == BW_MEDIUMBAND:
        return 12000
    if bw == BW_WIDEBAND:
        return 16000
    if bw == BW_SUPERWIDEBAND:
        return 24000
    return 48000


def bandwidth_audio_hz(bw: Int) -> Int:
    """`OpusBandwidth::audio_bandwidth_hz`."""
    if bw == BW_NARROWBAND:
        return 4000
    if bw == BW_MEDIUMBAND:
        return 6000
    if bw == BW_WIDEBAND:
        return 8000
    if bw == BW_SUPERWIDEBAND:
        return 12000
    return 20000


def frame_size_duration_us(fs: Int) -> Int:
    """`OpusFrameSize::duration_us`."""
    return frame_size_samples_48k(fs) * 1000 // 48


def frame_size_samples_at(fs: Int, sample_rate_hz: Int) -> Int:
    """`OpusFrameSize::samples_at`."""
    return sample_rate_hz * frame_size_samples_48k(fs) // 48000


@fieldwise_init
struct Toc(Copyable, ImplicitlyCopyable):
    """Decoded TOC byte: `config` (0..31), mode, bandwidth, frame size, stereo flag and packing."""

    var config: Int
    var mode: Int
    var bandwidth: Int
    var frame_size: Int
    var stereo: Bool
    var packing: Int

    def channels(self) -> Int:
        return 2 if self.stereo else 1

    def to_byte(self) -> Int:
        var st = 4 if self.stereo else 0
        return ((self.config & 0x1F) << 3) | st | self.packing


def toc_parse(byte: Int) -> Toc:
    """`Toc::parse`."""
    var config = byte >> 3
    var mode: Int
    var bandwidth: Int
    var frame_size: Int
    if config <= 11:
        mode = MODE_SILK
        var bw_idx = config >> 2
        bandwidth = BW_NARROWBAND if bw_idx == 0 else (BW_MEDIUMBAND if bw_idx == 1 else BW_WIDEBAND)
        var fs_idx = config & 3
        frame_size = [FS_MS10, FS_MS20, FS_MS40, FS_MS60][fs_idx]
    elif config <= 15:
        mode = MODE_HYBRID
        bandwidth = BW_FULLBAND if ((config >> 1) & 1) == 1 else BW_SUPERWIDEBAND
        frame_size = FS_MS10 if (config & 1) == 0 else FS_MS20
    else:
        mode = MODE_CELT
        var bw_idx2 = (config >> 2) & 3
        bandwidth = [BW_NARROWBAND, BW_WIDEBAND, BW_SUPERWIDEBAND, BW_FULLBAND][bw_idx2]
        frame_size = [FS_MS2_5, FS_MS5, FS_MS10, FS_MS20][config & 3]
    var packing = byte & 3
    return Toc(config, mode, bandwidth, frame_size, (byte & 4) != 0, packing)


@fieldwise_init
struct OpusFrames(Copyable):
    """Result of `opus_packet_parse`: frame offsets/lengths into the packet, plus padding."""

    var toc: Toc
    var is_vbr: Bool
    var has_padding: Bool
    var pad_off: Int
    var pad_len: Int
    var frame_offs: List[Int]
    var frame_lens: List[Int]

    def frame_count(self) -> Int:
        return len(self.frame_offs)

    def total_samples_48k(self) -> Int:
        return len(self.frame_offs) * frame_size_samples_48k(self.toc.frame_size)


def _parse_frame_len(data: List[UInt8], pos: Int) raises -> Tuple[Int, Int]:
    """Returns (length, new_pos)."""
    if pos >= len(data):
        raise Error("TruncatedPacket")
    var first = Int(data[pos])
    if first < 252:
        return (first, pos + 1)
    if pos + 1 >= len(data):
        raise Error("TruncatedPacket")
    var second = Int(data[pos + 1])
    return (second * 4 + first, pos + 2)


def _parse_cbr(
    body_off: Int, body_len: Int, count: Int, mut offs: List[Int], mut lens: List[Int]
) raises:
    if body_len % count != 0:
        raise Error("InvalidFrameLength")
    var each = body_len // count
    if each > MAX_FRAME_BYTES:
        raise Error("FrameTooLarge")
    for i in range(count):
        offs.append(body_off + i * each)
        lens.append(each)


def _parse_vbr(
    data: List[UInt8], body_off: Int, body_len: Int, count: Int, mut offs: List[Int], mut lens: List[Int]
) raises:
    var sizes = List[Int]()
    var pos = body_off
    var end = body_off + body_len
    var total = 0
    for _ in range(count - 1):
        var res = _parse_frame_len(data, pos)
        var sz = res[0]
        pos = res[1]
        sizes.append(sz)
        total += sz
        if total > end - pos:
            raise Error("TruncatedPacket")
    var last = end - pos - total
    if last > MAX_FRAME_BYTES:
        raise Error("FrameTooLarge")
    sizes.append(last)
    var cur = pos
    for sz in sizes:
        offs.append(cur)
        lens.append(sz)
        cur += sz


def _parse_padding(data: List[UInt8], rest_off: Int) raises -> Tuple[Int, Int, Int]:
    """Returns (body_off, body_len, pad_off) with pad_len = end - pad_off. Upstream `parse_padding`."""
    var rest_len = len(data) - rest_off
    var head = 0
    var pad = 0
    while True:
        if head + pad >= rest_len:
            raise Error("TruncatedPacket")
        var byte = Int(data[rest_off + head])
        head += 1
        var extra = 254 if byte == 255 else byte
        if rest_len - head - pad < extra:
            raise Error("TruncatedPacket")
        pad += extra
        if byte != 255:
            break
    var split = rest_len - pad
    return (rest_off + head, split - head, rest_off + split)


def opus_packet_parse(data: List[UInt8]) raises -> OpusFrames:
    """`OpusPacket::parse`."""
    if len(data) == 0:
        raise Error("EmptyPacket")
    var toc = toc_parse(Int(data[0]))
    var offs = List[Int]()
    var lens = List[Int]()
    var is_vbr = False
    var has_padding = False
    var pad_off = len(data)
    var pad_len = 0
    var rest_off = 1
    var rest_len = len(data) - 1
    if toc.packing == PACK_SINGLE:
        _parse_cbr(rest_off, rest_len, 1, offs, lens)
    elif toc.packing == PACK_TWO_EQUAL:
        _parse_cbr(rest_off, rest_len, 2, offs, lens)
    elif toc.packing == PACK_TWO_VARIABLE:
        _parse_vbr(data, rest_off, rest_len, 2, offs, lens)
        is_vbr = True
    else:
        if rest_len < 1:
            raise Error("TruncatedPacket")
        var header = Int(data[rest_off])
        var after = rest_off + 1
        is_vbr = (header & 0x80) != 0
        has_padding = (header & 0x40) != 0
        var count = header & 0x3F
        if count == 0 or count > MAX_FRAMES_PER_PACKET:
            raise Error("InvalidFrameCount")
        if count * frame_size_samples_48k(toc.frame_size) > MAX_PACKET_SAMPLES_48K:
            raise Error("PacketTooLong")
        var body_off = after
        var body_len = len(data) - after
        if has_padding:
            var p = _parse_padding(data, after)
            body_off = p[0]
            body_len = p[1]
            pad_off = p[2]
            pad_len = len(data) - p[2]
        if is_vbr:
            _parse_vbr(data, body_off, body_len, count, offs, lens)
        else:
            _parse_cbr(body_off, body_len, count, offs, lens)
    if len(offs) == 0:
        raise Error("InvalidFrameCount")
    return OpusFrames(toc, is_vbr, has_padding, pad_off, pad_len, offs^, lens^)
