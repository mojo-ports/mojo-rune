# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/mp3/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""MPEG-1/2/2.5 Layer III (MP3) decoder with ID3v2/ID3v1 skipping and Xing / Info / LAME / VBRI
gapless metadata (including the 529-sample Layer III decoder delay).

Decoded PCM is interleaved f32, non-finite values sanitized to 0.0. Metadata frames are not
written to PCM. Errors are raised with the AudioError text the container would produce
(`UnexpectedEof`, `InvalidHeader`, `InvalidData`, `UnsupportedFormat`, `FramesExceeded { ... }`,
`MemoryLimitExceeded { ... }`), so `rune_audio.lib` can pass them through unchanged.

Not ported: `Mp3Decoder::decode_frame` (single-frame API; the container path is `decode_all_into`).
"""

from rune_audio.error import DEFAULT_MAX_CHANNELS, DEFAULT_MAX_SAMPLE_RATE, DecodeLimits
from rune_audio.mp3.bits import BitReader, BitReservoir
from rune_audio.mp3.header import (
    FrameHeader,
    HEADER_LEN,
    Mp3Gapless,
    default_gapless,
    find_first_frame,
    find_next_frame,
    parse_frame_header,
    parse_info_tag,
    read_side_info,
    read_u32_be,
    strip_id3_tags,
)
from rune_audio.mp3.huffman import read_huffman_samples
from rune_audio.mp3.requant_stereo import (
    process_stereo,
    read_scalefactors_mpeg1,
    read_scalefactors_mpeg2,
    requantize,
)
from rune_audio.mp3.synth import (
    Mp3Tables,
    PolyphaseState,
    antialias,
    build_tables,
    hybrid_synthesis,
    new_polyphase_state,
    polyphase_synthesis,
    reorder,
)
from rune_audio.mp3.types import (
    ChannelMode,
    FrameData,
    MpegVersion,
    new_frame_data,
)

comptime LAYER3_DECODER_DELAY: Int = 529


@fieldwise_init
struct Mp3Info(Copyable):
    var version: MpegVersion
    var sample_rate: Int
    var channels: Int
    var bitrate: Int
    var channel_mode: ChannelMode
    var has_total: Bool
    var total_frames: Int
    var gapless: Mp3Gapless


def _map_err(msg: String, limits: DecodeLimits) -> Error:
    """Maps Mp3Error names to AudioError texts (error.rs `map_mp3_err`)."""
    if msg == "FramesExceeded":
        return Error(
            "FramesExceeded { frames: " + String(limits.max_frames + 1) + ", max: " + String(limits.max_frames) + " }"
        )
    if msg == "MemoryLimitExceeded":
        return Error("MemoryLimitExceeded { needed: None, max: " + String(limits.max_bytes) + " }")
    return Error(msg)


def _is_finite(x: Float32) -> Bool:
    return x == x and (x - x) == 0.0


def _sanitize(x: Float32) -> Float32:
    if _is_finite(x):
        return x
    return Float32(0.0)


def _zeros_f(n: Int) -> List[Float32]:
    var out = List[Float32]()
    for _ in range(n):
        out.append(0.0)
    return out^


def _slice(b: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(start, end):
        out.append(b[i])
    return out^


def read_main_data(
    main_data: List[UInt8],
    header: FrameHeader,
    underflow_bits: Int,
    mut frame: FrameData,
    mut samples: List[List[Float32]],
) raises -> Int:
    var total_bits = len(main_data) * 8
    var part2_3_begin = 0
    var skipped = 0
    var n_gr = header.granules()
    var n_ch = header.channel_count()
    for gr in range(n_gr):
        for ch in range(n_ch):
            var p23 = frame.granules[gr].channels[ch].part2_3_length
            var si = gr * 2 + ch
            if skipped < underflow_bits:
                for k in range(576):
                    samples[si][k] = 0.0
                frame.granules[gr].channels[ch].rzero = 0
                skipped = skipped + p23
                if skipped > underflow_bits:
                    part2_3_begin = skipped - underflow_bits
                continue
            var p23_end = part2_3_begin + p23
            if p23_end > total_bits:
                raise Error("InvalidData")
            var bs = BitReader(main_data.copy(), part2_3_begin, p23_end)
            var part2_len: Int
            if header.is_mpeg1():
                part2_len = read_scalefactors_mpeg1(bs, gr, ch, frame)
            else:
                var is_ir = ch > 0 and header.is_intensity_stereo()
                part2_len = read_scalefactors_mpeg2(bs, is_ir, frame.granules[gr].channels[ch])
            if part2_len > p23:
                raise Error("InvalidData")
            var gch = frame.granules[gr].channels[ch].copy()
            var rzero = read_huffman_samples(bs, gch, p23 - part2_len, samples[si])
            frame.granules[gr].channels[ch].rzero = rzero
            part2_3_begin = p23_end
    return (part2_3_begin + 7) // 8


struct Mp3Decoder(Copyable):
    var max_frames: Int
    var max_bytes: Int
    var active: Bool
    var version: MpegVersion
    var sample_rate: Int
    var channels: Int
    var decoded_frames: Int
    var reservoir: BitReservoir
    var overlap: List[List[Float32]]
    var synth: List[PolyphaseState]
    var tabs: Mp3Tables

    def __init__(out self, limits: DecodeLimits):
        self.max_frames = limits.max_frames
        self.max_bytes = limits.max_bytes
        self.active = False
        self.version = MpegVersion.Mpeg1
        self.sample_rate = 0
        self.channels = 0
        self.decoded_frames = 0
        self.reservoir = BitReservoir()
        self.overlap = List[List[Float32]]()
        self.overlap.append(_zeros_f(576))
        self.overlap.append(_zeros_f(576))
        self.synth = List[PolyphaseState]()
        self.synth.append(new_polyphase_state())
        self.synth.append(new_polyphase_state())
        self.tabs = build_tables()

    def decode_audio_frame(
        mut self, frame_bytes: List[UInt8], header: FrameHeader, mut out: List[Float32]
    ) raises -> Int:
        var add_frames = header.samples_per_frame()
        var next_frames = self.decoded_frames + add_frames
        if next_frames > self.max_frames:
            raise Error("FramesExceeded")
        var add_samples = add_frames * header.channel_count()
        var max_samples = self.max_bytes // 4
        var next_samples = len(out) + add_samples
        if next_samples > max_samples:
            raise Error("MemoryLimitExceeded")

        var si_start = HEADER_LEN + header.crc_len()
        var si_end = si_start + header.side_info_len()
        var frame_data = new_frame_data()
        read_side_info(_slice(frame_bytes, si_start, si_end), header, frame_data)

        var next_res = self.reservoir.copy()
        var underflow = next_res.fill(_slice(frame_bytes, si_end, len(frame_bytes)), frame_data.main_data_begin)
        var samples = List[List[Float32]]()
        for _ in range(4):
            samples.append(_zeros_f(576))
        var consumed = read_main_data(
            next_res.as_slice(), header, underflow * 8, frame_data, samples
        )
        next_res.consume(consumed)

        var n_gr = header.granules()
        var n_ch = header.channel_count()
        for gr in range(n_gr):
            for ch in range(n_ch):
                var gch = frame_data.granules[gr].channels[ch].copy()
                requantize(header, gch, samples[gr * 2 + ch])
            if n_ch == 2:
                var g = frame_data.granules[gr].copy()
                var s0 = samples[gr * 2].copy()
                var s1 = samples[gr * 2 + 1].copy()
                process_stereo(header, g, s0, s1)
                frame_data.granules[gr] = g^
                samples[gr * 2] = s0^
                samples[gr * 2 + 1] = s1^

        # Commit point: every remaining step is infallible.
        self.reservoir = next_res^
        self.decoded_frames = next_frames
        self.active = True
        self.version = header.version
        self.sample_rate = header.sample_rate
        self.channels = header.channels()

        for gr in range(n_gr):
            var pcm0 = _zeros_f(576)
            var pcm1 = _zeros_f(576)
            for ch in range(n_ch):
                var gch = frame_data.granules[gr].channels[ch].copy()
                reorder(header, gch, samples[gr * 2 + ch])
                antialias(self.tabs, gch, samples[gr * 2 + ch])
                hybrid_synthesis(self.tabs, gch, self.overlap[ch], samples[gr * 2 + ch])
                if ch == 0:
                    polyphase_synthesis(self.tabs, self.synth[0], samples[gr * 2], pcm0)
                else:
                    polyphase_synthesis(self.tabs, self.synth[1], samples[gr * 2 + 1], pcm1)
            for i in range(576):
                out.append(_sanitize(pcm0[i]))
                if n_ch == 2:
                    out.append(_sanitize(pcm1[i]))
        return add_frames

    def reset(mut self):
        """Returns to the initial phase: the next frame may be an Info/Xing tag again."""
        self.active = False
        self.decoded_frames = 0
        self.reservoir = BitReservoir()
        self.overlap = List[List[Float32]]()
        self.overlap.append(_zeros_f(576))
        self.overlap.append(_zeros_f(576))
        self.synth = List[PolyphaseState]()
        self.synth.append(new_polyphase_state())
        self.synth.append(new_polyphase_state())

    def decode_frame(mut self, frame: List[UInt8], mut out: List[Float32]) raises -> Int:
        """Decodes one frame; an Info/Xing/VBRI tag in the initial phase returns 0 and sets the stream.

        After the stream is active, a frame whose version, rate or channel count differs raises
        `InvalidHeader`. Returns the samples per channel appended to `out`.
        """
        if len(frame) < HEADER_LEN:
            raise Error("UnexpectedEof")
        var header = parse_frame_header(read_u32_be(frame, 0))
        if len(frame) < header.frame_len:
            raise Error("UnexpectedEof")
        var frame_bytes = _slice(frame, 0, header.frame_len)
        if not self.active:
            if parse_info_tag(frame_bytes, header):
                self.active = True
                self.version = header.version
                self.sample_rate = header.sample_rate
                self.channels = header.channels()
                return 0
        else:
            if (
                header.version != self.version
                or header.sample_rate != self.sample_rate
                or header.channels() != self.channels
            ):
                raise Error("InvalidHeader")
        return self.decode_audio_frame(frame_bytes, header, out)

    def decode_all_into(mut self, bytes: List[UInt8], mut out: List[Float32]) raises -> Mp3Info:
        """Decodes a complete stream (`decode_mp3_into` with this decoder's limits)."""
        var limits = DecodeLimits(self.max_frames, DEFAULT_MAX_CHANNELS, DEFAULT_MAX_SAMPLE_RATE, self.max_bytes)
        return decode_all(bytes, limits, False, out)


def new_mp3_decoder() -> Mp3Decoder:
    """`Mp3Decoder::new()` with the default limits."""
    return Mp3Decoder(DecodeLimits.default())


def decode_all(
    bytes: List[UInt8], limits: DecodeLimits, skip_corrupt: Bool, mut out: List[Float32]
) raises -> Mp3Info:
    """Decodes a full MP3 byte string into `out`, replacing it only on success."""
    var staging = Mp3Decoder(limits)
    var pcm = List[Float32]()
    var data = strip_id3_tags(bytes)
    var first = find_first_frame(data)
    var first_pos = first.pos
    var first_hdr = first.hdr
    var first_slice = _slice(data, first_pos, first_pos + first_hdr.frame_len)

    var gapless = default_gapless()
    var pos = first_pos
    var info_hdr = first_hdr
    var tag = parse_info_tag(first_slice, first_hdr)
    if tag:
        gapless = tag.value().copy()
        pos = first_pos + first_hdr.frame_len

    var version = first_hdr.version
    var sample_rate = first_hdr.sample_rate
    var channels = first_hdr.channels()
    var saw_audio = False

    while True:
        var nf = find_next_frame(data, pos, version, sample_rate, channels)
        if nf.kind == 0:
            if not saw_audio:
                info_hdr = nf.hdr
                saw_audio = True
            var hdr = nf.hdr
            var sl = _slice(data, nf.pos, nf.pos + hdr.frame_len)
            try:
                _ = staging.decode_audio_frame(sl, hdr, pcm)
            except e:
                var msg = String(e)
                if skip_corrupt and (msg == "InvalidData" or msg == "UnexpectedEof"):
                    staging.reservoir.clear()
                else:
                    raise _map_err(msg, limits)
            pos = nf.pos + hdr.frame_len
        elif nf.kind == 1:
            raise Error("UnexpectedEof")
        else:
            break

    out = pcm^
    return Mp3Info(
        info_hdr.version,
        info_hdr.sample_rate,
        info_hdr.channels(),
        info_hdr.bitrate,
        info_hdr.channel_mode,
        True,
        staging.decoded_frames,
        gapless,
    )


def probe_mp3(bytes: List[UInt8]) raises -> Mp3Info:
    """Probes stream metadata without decoding audio frames."""
    var data = strip_id3_tags(bytes)
    var first = find_first_frame(data)
    var pos = first.pos
    var first_hdr = first.hdr
    var slice = _slice(data, pos, pos + first_hdr.frame_len)
    var gapless = default_gapless()
    var hdr = first_hdr
    var tag = parse_info_tag(slice, first_hdr)
    if tag:
        gapless = tag.value().copy()
        var nf = find_next_frame(
            data,
            pos + first_hdr.frame_len,
            first_hdr.version,
            first_hdr.sample_rate,
            first_hdr.channels(),
        )
        if nf.kind == 0:
            hdr = nf.hdr
    return Mp3Info(
        hdr.version,
        hdr.sample_rate,
        hdr.channels(),
        hdr.bitrate,
        hdr.channel_mode,
        gapless.has_total,
        gapless.total_frames,
        gapless,
    )


def decode_mp3_into(
    bytes: List[UInt8], limits: DecodeLimits, mut out: List[Float32]
) raises -> Mp3Info:
    return decode_all(bytes, limits, False, out)
