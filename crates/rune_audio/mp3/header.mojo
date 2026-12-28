# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/mp3/header.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""ID3v2/ID3v1 tag skipping, MPEG-1/2/2.5 Layer III frame header parsing, sync scanning,
`Xing` / `Info` / LAME / `VBRI` metadata detection, and Layer III side-information parsing.

Errors are raised as `Error(<Mp3Error name>)`.
"""

from rune_audio.mp3.bits import BitReader
from rune_audio.mp3.types import (
    BlockKind,
    ChannelKind,
    ChannelMode,
    FrameData,
    GranuleChannel,
    MpegVersion,
    sfb_long,
)

comptime HEADER_LEN: Int = 4
comptime LAYER3_DECODER_DELAY: Int = 529
comptime ID3V2_HEADER_LEN: Int = 10
comptime ID3V2_FOOTER_LEN: Int = 10
comptime ID3V1_LEN: Int = 128
comptime SYNC_MASK: Int = 0xFFE0_0000
comptime VBRI_OFFSET: Int = 36
comptime VBRI_MIN_LEN: Int = 26
comptime LAME_MIN_LEN: Int = 24
comptime LAME_FULL_LEN: Int = 36


def bitrate_mpeg1_l3(idx: Int) -> Int:
    var t = [0, 32000, 40000, 48000, 56000, 64000, 80000, 96000, 112000, 128000, 160000, 192000, 224000, 256000, 320000]
    return t[idx]


def bitrate_mpeg2_l3(idx: Int) -> Int:
    var t = [0, 8000, 16000, 24000, 32000, 40000, 48000, 56000, 64000, 80000, 96000, 112000, 128000, 144000, 160000]
    return t[idx]


@fieldwise_init
struct FrameHeader(Copyable, ImplicitlyCopyable):
    var version: MpegVersion
    var bitrate: Int
    var sample_rate: Int
    var sample_rate_idx: Int
    var channel_mode: ChannelMode
    var has_crc: Bool
    var frame_len: Int

    def is_mpeg1(self) -> Bool:
        return self.version == MpegVersion.Mpeg1

    def is_mpeg2p5(self) -> Bool:
        return self.version == MpegVersion.Mpeg2p5

    def channels(self) -> Int:
        return self.channel_mode.count()

    def channel_count(self) -> Int:
        return self.channel_mode.count()

    def granules(self) -> Int:
        if self.version == MpegVersion.Mpeg1:
            return 2
        return 1

    def samples_per_frame(self) -> Int:
        if self.version == MpegVersion.Mpeg1:
            return 1152
        return 576

    def crc_len(self) -> Int:
        if self.has_crc:
            return 2
        return 0

    def side_info_len(self) -> Int:
        var mono = self.channel_mode.kind == ChannelKind.Mono
        if self.version == MpegVersion.Mpeg1:
            return 17 if mono else 32
        return 9 if mono else 17

    def is_intensity_stereo(self) -> Bool:
        return self.channel_mode.kind == ChannelKind.JointStereo and self.channel_mode.intensity

    def matches_stream(self, version: MpegVersion, sample_rate: Int, channels: Int) -> Bool:
        return self.version == version and self.sample_rate == sample_rate and self.channels() == channels


def read_u32_be(b: List[UInt8], off: Int) -> Int:
    return (
        (Int(b[off]) << 24)
        | (Int(b[off + 1]) << 16)
        | (Int(b[off + 2]) << 8)
        | Int(b[off + 3])
    )


def _sub(b: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(start, end):
        out.append(b[i])
    return out^


def strip_id3_tags(b: List[UInt8]) raises -> List[UInt8]:
    """Strips leading ID3v2 tags and a trailing ID3v1 tag; returns the audio bytes."""
    var start = 0
    while len(b) - start >= 3 and b[start] == 0x49 and b[start + 1] == 0x44 and b[start + 2] == 0x33:
        if len(b) - start < ID3V2_HEADER_LEN:
            raise Error("UnexpectedEof")
        var major = Int(b[start + 3])
        var minor = Int(b[start + 4])
        var flags = Int(b[start + 5])
        if major < 2 or major > 4 or minor == 0xFF:
            raise Error("InvalidHeader")
        var s0 = Int(b[start + 6])
        var s1 = Int(b[start + 7])
        var s2 = Int(b[start + 8])
        var s3 = Int(b[start + 9])
        if ((s0 | s1 | s2 | s3) & 0x80) != 0:
            raise Error("InvalidHeader")
        var payload = (s0 << 21) | (s1 << 14) | (s2 << 7) | s3
        var footer = ID3V2_FOOTER_LEN if (major == 4 and (flags & 0x10) != 0) else 0
        var total = ID3V2_HEADER_LEN + payload + footer
        var nxt = start + total
        if nxt > len(b):
            raise Error("UnexpectedEof")
        start = nxt
    var end = len(b)
    if end - start >= ID3V1_LEN and b[end - ID3V1_LEN] == 0x54 and b[end - ID3V1_LEN + 1] == 0x41 and b[end - ID3V1_LEN + 2] == 0x47:
        end -= ID3V1_LEN
    return _sub(b, start, end)


def _bit_set(word: Int, mask: Int) -> Bool:
    return (word & mask) != 0


def parse_frame_header(word: Int) raises -> FrameHeader:
    if (word & SYNC_MASK) != SYNC_MASK:
        raise Error("InvalidHeader")
    var vbits = (word >> 19) & 0x3
    var version: MpegVersion
    if vbits == 0:
        version = MpegVersion.Mpeg2p5
    elif vbits == 2:
        version = MpegVersion.Mpeg2
    elif vbits == 3:
        version = MpegVersion.Mpeg1
    else:
        raise Error("InvalidHeader")

    var layer_bits = (word >> 17) & 0x3
    if layer_bits == 0:
        raise Error("InvalidHeader")

    var br_idx = (word >> 12) & 0xF
    var sr_bits = (word >> 10) & 0x3
    if br_idx == 15 or sr_bits == 3:
        raise Error("InvalidHeader")
    if layer_bits != 1 or br_idx == 0:
        raise Error("UnsupportedFormat")

    var has_crc = (word & 0x0001_0000) == 0
    var bitrate = bitrate_mpeg1_l3(br_idx) if version == MpegVersion.Mpeg1 else bitrate_mpeg2_l3(br_idx)

    var sample_rate: Int
    var sample_rate_idx: Int
    if version == MpegVersion.Mpeg1:
        if sr_bits == 0:
            sample_rate = 44100
            sample_rate_idx = 0
        elif sr_bits == 1:
            sample_rate = 48000
            sample_rate_idx = 1
        else:
            sample_rate = 32000
            sample_rate_idx = 2
    elif version == MpegVersion.Mpeg2:
        if sr_bits == 0:
            sample_rate = 22050
            sample_rate_idx = 3
        elif sr_bits == 1:
            sample_rate = 24000
            sample_rate_idx = 4
        else:
            sample_rate = 16000
            sample_rate_idx = 5
    else:
        if sr_bits == 0:
            sample_rate = 11025
            sample_rate_idx = 6
        elif sr_bits == 1:
            sample_rate = 12000
            sample_rate_idx = 7
        else:
            sample_rate = 8000
            sample_rate_idx = 8

    var has_padding = (word & 0x0200) != 0
    var cm = (word >> 6) & 0x3
    var channel_mode: ChannelMode
    if cm == 0:
        channel_mode = ChannelMode(ChannelKind.Stereo, False, False)
    elif cm == 1:
        channel_mode = ChannelMode(
            ChannelKind.JointStereo, _bit_set(word, 0x20), _bit_set(word, 0x10)
        )
    elif cm == 2:
        channel_mode = ChannelMode(ChannelKind.DualChannel, False, False)
    else:
        channel_mode = ChannelMode(ChannelKind.Mono, False, False)

    var factor = 144 if version == MpegVersion.Mpeg1 else 72
    var frame_len = (factor * bitrate) // sample_rate + (1 if has_padding else 0)
    var hdr = FrameHeader(
        version, bitrate, sample_rate, sample_rate_idx, channel_mode, has_crc, frame_len
    )
    if frame_len < HEADER_LEN + hdr.crc_len() + hdr.side_info_len():
        raise Error("InvalidHeader")
    return hdr^


@fieldwise_init
struct FrameAt(Copyable):
    var pos: Int
    var hdr: FrameHeader


def _try_header(word: Int, dflt: FrameHeader) -> Tuple[Bool, FrameHeader]:
    """`parse_frame_header` as an Option: `(True, hdr)` or `(False, dflt)`."""
    try:
        return (True, parse_frame_header(word))
    except:
        return (False, dflt.copy())


def find_first_frame(data: List[UInt8]) raises -> FrameAt:
    """First valid Layer III frame, preferring one followed by a compatible second sync."""
    if len(data) < HEADER_LEN:
        raise Error("UnexpectedEof")
    var last = len(data) - HEADER_LEN
    var has_fallback = False
    var fallback = FrameAt(0, FrameHeader(MpegVersion.Mpeg1, 0, 0, 0, ChannelMode(ChannelKind.Stereo, False, False), False, 0))
    var saw_unsupported = False
    var saw_truncated = False
    for pos in range(last + 1):
        if data[pos] != 0xFF or (Int(data[pos + 1]) & 0xE0) != 0xE0:
            continue
        var parsed_ok = True
        var hdr = FrameHeader(MpegVersion.Mpeg1, 0, 0, 0, ChannelMode(ChannelKind.Stereo, False, False), False, 0)
        try:
            hdr = parse_frame_header(read_u32_be(data, pos))
        except e:
            parsed_ok = False
            if String(e) == "UnsupportedFormat":
                saw_unsupported = True
        if not parsed_ok:
            continue
        var end = pos + hdr.frame_len
        if end > len(data):
            if pos == 0 or not has_fallback:
                saw_truncated = True
            continue
        if end == len(data):
            return FrameAt(pos, hdr)
        if len(data) - end >= HEADER_LEN:
            var nxt = _try_header(read_u32_be(data, end), hdr)
            if nxt[0] and nxt[1].matches_stream(hdr.version, hdr.sample_rate, hdr.channels()):
                return FrameAt(pos, hdr)
        if not has_fallback:
            fallback = FrameAt(pos, hdr)
            has_fallback = True
    if has_fallback:
        return fallback.copy()
    if saw_unsupported:
        raise Error("UnsupportedFormat")
    if saw_truncated:
        raise Error("UnexpectedEof")
    raise Error("InvalidHeader")


@fieldwise_init
struct NextFrame(Copyable):
    """`kind`: 0 = Found (pos, hdr), 1 = Truncated, 2 = EndOfStream."""

    var kind: Int
    var pos: Int
    var hdr: FrameHeader


def find_next_frame(
    data: List[UInt8], start: Int, version: MpegVersion, sample_rate: Int, channels: Int
) -> NextFrame:
    var dummy = FrameHeader(MpegVersion.Mpeg1, 0, 0, 0, ChannelMode(ChannelKind.Stereo, False, False), False, 0)
    if len(data) - start < HEADER_LEN:
        return NextFrame(2, 0, dummy)
    var last = len(data) - HEADER_LEN
    for pos in range(start, last + 1):
        if data[pos] != 0xFF or (Int(data[pos + 1]) & 0xE0) != 0xE0:
            continue
        var got = _try_header(read_u32_be(data, pos), dummy)
        var hdr = got[1].copy()
        if got[0] and hdr.matches_stream(version, sample_rate, channels):
            if pos + hdr.frame_len > len(data):
                if pos == start:
                    return NextFrame(1, 0, dummy)
                continue
            return NextFrame(0, pos, hdr)
    return NextFrame(2, 0, dummy)


def crc16_ibm(b: List[UInt8], end: Int) -> Int:
    var crc = 0
    for i in range(end):
        crc ^= Int(b[i])
        for _ in range(8):
            if (crc & 1) != 0:
                crc = (crc >> 1) ^ 0xA001
            else:
                crc = crc >> 1
    return crc


@fieldwise_init
struct Mp3Gapless(Copyable, ImplicitlyCopyable):
    var encoder_delay: Int
    var encoder_padding: Int
    var has_total: Bool
    var total_frames: Int
    var decoder_delay: Int

    def effective_delay(self) -> Int:
        return self.encoder_delay + self.decoder_delay

    def effective_padding(self) -> Int:
        var v = self.encoder_padding - self.decoder_delay
        return v if v > 0 else 0

    def trimmed_frames(self) -> Optional[Int]:
        """Frames left after trimming leading delay and trailing padding, when the total is known."""
        if not self.has_total:
            return None
        var v = self.total_frames - self.effective_delay() - self.effective_padding()
        return v if v > 0 else 0


def default_gapless() -> Mp3Gapless:
    return Mp3Gapless(0, 0, False, 0, LAYER3_DECODER_DELAY)


def _starts_at(b: List[UInt8], off: Int, s: StaticString) -> Bool:
    var t = s.as_bytes()
    for i in range(len(t)):
        if b[off + i] != t[i]:
            return False
    return True


def _all_zero(b: List[UInt8], start: Int, end: Int) -> Bool:
    for i in range(start, end):
        if b[i] != 0:
            return False
    return True


def parse_xing_info(frame: List[UInt8], header: FrameHeader) -> Optional[Mp3Gapless]:
    var si_start = HEADER_LEN + header.crc_len()
    var offset = HEADER_LEN + header.side_info_len()
    if len(frame) < offset + 8:
        return Optional[Mp3Gapless]()
    if not (_starts_at(frame, offset, "Xing") or _starts_at(frame, offset, "Info")):
        return Optional[Mp3Gapless]()
    if not _all_zero(frame, si_start, offset):
        return Optional[Mp3Gapless]()
    var flags = read_u32_be(frame, offset + 4)
    var pos = offset + 8
    var has_n = False
    var n = 0
    if (flags & 0x1) != 0:
        if len(frame) < pos + 4:
            return Optional[Mp3Gapless]()
        n = read_u32_be(frame, pos)
        has_n = True
        pos += 4
    if (flags & 0x2) != 0:
        pos += 4
    if (flags & 0x4) != 0:
        pos += 100
    if (flags & 0x8) != 0:
        pos += 4
    if pos > len(frame):
        return Optional[Mp3Gapless]()
    var encoder_delay = 0
    var encoder_padding = 0
    if len(frame) - pos >= LAME_MIN_LEN:
        var is_lame = _starts_at(frame, pos, "LAME")
        var known = is_lame or _starts_at(frame, pos, "Lavf") or _starts_at(frame, pos, "Lavc")
        var crc_ok = True
        if len(frame) - pos >= LAME_FULL_LEN and (header.has_crc or is_lame):
            var stored = (Int(frame[pos + 34]) << 8) | Int(frame[pos + 35])
            crc_ok = crc16_ibm(frame, pos + 34) == stored
        if known and crc_ok:
            var trim = (Int(frame[pos + 21]) << 16) | (Int(frame[pos + 22]) << 8) | Int(frame[pos + 23])
            encoder_delay = (trim >> 12) & 0x0FFF
            encoder_padding = trim & 0x0FFF
    var total = n * header.samples_per_frame() if has_n else 0
    return Optional[Mp3Gapless](Mp3Gapless(encoder_delay, encoder_padding, has_n, total, LAYER3_DECODER_DELAY))


def parse_vbri(frame: List[UInt8], header: FrameHeader) -> Optional[Mp3Gapless]:
    if len(frame) < VBRI_OFFSET + VBRI_MIN_LEN:
        return Optional[Mp3Gapless]()
    if not _starts_at(frame, VBRI_OFFSET, "VBRI"):
        return Optional[Mp3Gapless]()
    if not _all_zero(frame, HEADER_LEN + header.crc_len(), VBRI_OFFSET):
        return Optional[Mp3Gapless]()
    var version = (Int(frame[VBRI_OFFSET + 4]) << 8) | Int(frame[VBRI_OFFSET + 5])
    if version != 1:
        return Optional[Mp3Gapless]()
    var num_frames = read_u32_be(frame, VBRI_OFFSET + 14)
    return Optional[Mp3Gapless](
        Mp3Gapless(0, 0, True, num_frames * header.samples_per_frame(), LAYER3_DECODER_DELAY)
    )


def parse_info_tag(frame: List[UInt8], header: FrameHeader) -> Optional[Mp3Gapless]:
    var x = parse_xing_info(frame, header)
    if x:
        return x
    return parse_vbri(frame, header)


def read_side_info(side: List[UInt8], header: FrameHeader, mut frame: FrameData) raises:
    var bs = BitReader(side.copy(), 0, len(side) * 8)
    var n_ch = header.channel_count()
    if header.is_mpeg1():
        frame.main_data_begin = bs.read_bits(9)
        bs.skip_bits(5 if n_ch == 1 else 3)
        for ch in range(n_ch):
            for band in range(4):
                frame.scfsi[ch * 4 + band] = bs.read_bit()
    else:
        frame.main_data_begin = bs.read_bits(8)
        bs.skip_bits(1 if n_ch == 1 else 2)
    for gr in range(header.granules()):
        for ch in range(n_ch):
            read_granule_channel_side_info(bs, frame.granules[gr].channels[ch], header)


def read_granule_channel_side_info(
    mut bs: BitReader, mut ch: GranuleChannel, header: FrameHeader
) raises:
    ch.part2_3_length = bs.read_bits(12)
    ch.big_values = bs.read_bits(9)
    if ch.big_values > 288:
        raise Error("InvalidData")
    ch.global_gain = bs.read_bits(8)
    ch.scalefac_compress = bs.read_bits(4 if header.is_mpeg1() else 9)
    if bs.read_bit():
        var bt = bs.read_bits(2)
        var is_mixed = bs.read_bit()
        if bt == 1:
            ch.block_type = BlockKind.Start
        elif bt == 2:
            ch.block_type = BlockKind.ShortMixed if is_mixed else BlockKind.Short
        elif bt == 3:
            ch.block_type = BlockKind.End
        else:
            raise Error("InvalidData")
        ch.table_select[0] = bs.read_bits(5)
        ch.table_select[1] = bs.read_bits(5)
        ch.subblock_gain[0] = bs.read_bits(3)
        ch.subblock_gain[1] = bs.read_bits(3)
        ch.subblock_gain[2] = bs.read_bits(3)
        if header.is_mpeg2p5():
            var count = 6 if (ch.block_type == BlockKind.Short or ch.block_type == BlockKind.ShortMixed) else 8
            ch.region1_start = sfb_long(header.sample_rate_idx, count)
        elif header.is_mpeg1() or bt == 2:
            ch.region1_start = 36
        else:
            ch.region1_start = 54
        ch.region2_start = 576
    else:
        ch.block_type = BlockKind.Long
        ch.table_select[0] = bs.read_bits(5)
        ch.table_select[1] = bs.read_bits(5)
        ch.table_select[2] = bs.read_bits(5)
        var r0 = bs.read_bits(4) + 1
        var r01 = bs.read_bits(3) + r0 + 1
        ch.region1_start = sfb_long(header.sample_rate_idx, r0)
        if r01 <= 22:
            ch.region2_start = sfb_long(header.sample_rate_idx, r01)
        else:
            ch.region2_start = 576
    if header.is_mpeg1():
        ch.preflag = bs.read_bit()
    else:
        ch.preflag = False
    ch.scalefac_scale = bs.read_bit()
    ch.count1_table_select = 1 if bs.read_bit() else 0
