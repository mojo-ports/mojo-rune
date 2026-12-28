# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/container.rs (MP4 part)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""MP4/M4A probe and decode (container.rs `probe_mp4_info`, `inspect_mp4_codec`, `decode_mp4`,
`apply_mp4_trim`, `trim_frame_range`).

Codecs: AAC (`mp4a`, raw AAC-LC through `AacDecoder.from_asc`) and FLAC (`fLaC`, `dfLa` packets).
Opus (`Opus`): packets go through `OpusDecoder` (dOps head) and the header `pre_skip` is trimmed.
ALAC and other sample entries raise `UnsupportedFormat`.

Deviations from upstream `container.rs`:
- Output reservation (`try_reserve_bounded`, `max_samples_for`) is not modelled: Mojo lists grow on
  demand. The `max_bytes` budget checks are kept with the same arithmetic.
- `scale_ticks` uses signed `Int` arithmetic instead of `u128` (exact for realistic tick counts).
"""

from rune_audio.error import DecodeLimits, err_memory
from rune_audio.info import AudioInfo
from rune_audio.probe import AudioFormat
from rune_audio.mp4.boxes import CODEC_AAC, CODEC_FLAC, CODEC_OPUS
from rune_audio.mp4.mod import (
    Mp4AudioInfo,
    Mp4AudioReader,
    Mp4Sample,
    new_mp4_reader_with_max_bytes,
    probe_mp4,
)
from rune_audio.flac.mod import decode_flac_frame, parse_metadata_blocks
from rune_audio.aac.mod import AacDecoder, parse_asc, scratch_bytes
from rune_audio.opus.decoder import (
    is_skippable_opus_msg,
    opus_decoder_from_dops,
    opus_packet_frames,
    opus_scratch_bytes,
)

comptime OPUS_SAMPLE_RATE_HZ: Int = 48000


def map_mp4_err(e: Error, limits: DecodeLimits) -> Error:
    """`map_mp4_err`: Mp4Error names to AudioError; AudioError-shaped messages pass through."""
    var msg = String(e)
    if msg == "UnexpectedEof":
        return Error("UnexpectedEof")
    if msg == "InvalidSignature":
        return Error("InvalidSignature")
    if msg == "InvalidBox" or msg == "NestingTooDeep":
        return Error("InvalidChunk")
    if msg == "MissingBox" or msg == "NoAudioTrack":
        return Error("MissingData")
    if msg == "Unsupported":
        return Error("UnsupportedFormat")
    if msg == "LimitExceeded":
        return Error(
            "FramesExceeded { frames: "
            + String(limits.max_frames + 1)
            + ", max: "
            + String(limits.max_frames)
            + " }"
        )
    if msg == "OutOfMemory":
        return Error("OutOfMemory")
    return Error(msg)


@fieldwise_init
struct OpusHead(Copyable, ImplicitlyCopyable):
    var channels: Int
    var pre_skip: Int


def parse_dops(dops: List[UInt8]) raises -> OpusHead:
    """`parse_dops` (opus/decoder.rs): only channel mapping family 0 is supported."""
    if len(dops) < 11:
        raise Error("InvalidHeader")
    if Int(dops[0]) != 0:
        raise Error("UnsupportedFormat")
    var channels = Int(dops[1])
    var family = Int(dops[10])
    if channels == 0:
        raise Error("InvalidHeader")
    if family == 0:
        if channels > 2:
            raise Error("InvalidHeader")
    elif len(dops) < 13 + channels:
        raise Error("InvalidHeader")
    else:
        raise Error("UnsupportedFormat")
    return OpusHead(channels, (Int(dops[2]) << 8) | Int(dops[3]))


def inspect_mp4_codec(info: Mp4AudioInfo) raises -> Tuple[Int, Int, Int, Int]:
    """Returns (sample_rate, channels, bits_per_sample or -1, total_frames or -1)."""
    var kind = info.codec.kind
    if kind == CODEC_AAC:
        var cfg = parse_asc(info.codec.payload)
        return (cfg.sample_rate, cfg.channels, -1, -1)
    if kind == CODEC_OPUS:
        var head = parse_dops(info.codec.payload)
        return (OPUS_SAMPLE_RATE_HZ, head.channels, -1, -1)
    if kind == CODEC_FLAC:
        var parsed = parse_metadata_blocks(info.codec.payload, 0)
        var si = parsed[0]
        var total = si.total_samples if si.total_samples != 0 else -1
        return (si.sample_rate, si.channels, si.bits_per_sample, total)
    raise Error("UnsupportedFormat")


def probe_mp4_info(b: List[UInt8]) raises -> AudioInfo:
    """`probe_mp4_info`: container metadata with default limits."""
    var limits = DecodeLimits.default()
    var info: Mp4AudioInfo
    try:
        info = probe_mp4(b)
    except e:
        raise map_mp4_err(e, limits)
    var r = inspect_mp4_codec(info)
    return AudioInfo(AudioFormat.Mp4, r[0], r[1], r[2], r[3])


def is_skippable_aac_err(msg: String) -> Bool:
    return msg == "InvalidData" or msg == "UnexpectedEof"


def is_skippable_flac_packet_err(msg: String) -> Bool:
    return (
        msg == "InvalidData"
        or msg == "ChecksumMismatch"
        or msg == "InvalidHeader"
        or msg == "InvalidSignature"
        or msg == "UnexpectedEof"
    )


def scale_ticks(ticks: Int, sample_rate: Int, timescale: Int) -> Int:
    var num = ticks * sample_rate + timescale // 2
    return num // timescale


def trim_frame_range(
    mut out: List[Float32], channels: Int, start: Int, end: Int
) -> Tuple[Int, Int]:
    """Keeps frames `[start, end)` of the interleaved buffer; returns (leading, trailing) frames."""
    var total_frames = len(out) // channels
    if start >= end or end > total_frames:
        return (0, 0)
    var trailing = total_frames - end
    var kept = List[Float32]()
    for i in range(start * channels, end * channels):
        kept.append(out[i])
    out = kept^
    return (start, trailing)


def apply_mp4_trim(
    mut out: List[Float32], channels: Int, sample_rate: Int, info: Mp4AudioInfo
) -> Tuple[Int, Int]:
    """Applies `iTunSMPB` (preferred) or the `elst` media time and segment duration."""
    if channels == 0 or len(out) == 0:
        return (0, 0)
    var total_frames = len(out) // channels
    var trim = info.trim
    var has_range = False
    var rs = 0
    var re = 0
    if trim.has_itunsmpb():
        var delay = trim.encoder_delay
        var padding = trim.encoder_padding
        if trim.total_set and trim.total_samples > 0 and delay + trim.total_samples <= total_frames:
            has_range = True
            rs = delay
            re = delay + trim.total_samples
        elif delay + padding < total_frames:
            has_range = True
            rs = delay
            re = total_frames - padding
    elif trim.elst_set and trim.elst_media_time >= 0 and info.media_timescale > 0:
        var delay2 = scale_ticks(trim.elst_media_time, sample_rate, info.media_timescale)
        if delay2 < total_frames:
            var end = total_frames
            if trim.elst_segment_duration > 0 and info.movie_timescale > 0:
                var keep = scale_ticks(trim.elst_segment_duration, sample_rate, info.movie_timescale)
                if keep > 0:
                    end = min(delay2 + keep, total_frames)
            has_range = True
            rs = delay2
            re = end
    if not has_range:
        return (0, 0)
    return trim_frame_range(out, channels, rs, re)


def decode_mp4(
    b: List[UInt8],
    limits: DecodeLimits,
    apply_trim: Bool,
    skip_corrupt: Bool,
    mut out: List[Float32],
) raises -> Tuple[AudioInfo, Int, Int]:
    """`decode_mp4`: returns (info, leading_trim_frames, trailing_trim_frames)."""
    var probed: Mp4AudioInfo
    try:
        probed = probe_mp4(b)
    except e:
        raise map_mp4_err(e, limits)
    var pr = inspect_mp4_codec(probed)
    var probed_sr = pr[0]
    var probed_ch = pr[1]
    limits.validate_stream(probed_sr, probed_ch)
    var codec_scratch = 0
    if probed.codec.kind == CODEC_AAC:
        var expected = probed.sample_count * 1024
        _ = limits.checked_sample_count(expected, probed_ch)
        var aac_scratch = scratch_bytes(probed_ch)
        limits.check_bytes(aac_scratch)
        codec_scratch = aac_scratch
    elif probed.sample_count > limits.max_frames:
        raise Error(
            "FramesExceeded { frames: "
            + String(probed.sample_count)
            + ", max: "
            + String(limits.max_frames)
            + " }"
        )
    elif probed.codec.kind == CODEC_OPUS:
        var opus_head = parse_dops(probed.codec.payload)
        codec_scratch = opus_scratch_bytes(opus_head.channels)
        limits.check_bytes(codec_scratch)

    var rd: Tuple[Mp4AudioReader, Int]
    try:
        rd = new_mp4_reader_with_max_bytes(b, limits.max_bytes)
    except e:
        var msg = String(e)
        if msg.startswith("MemoryLimitExceeded"):
            raise e^
        raise map_mp4_err(e, limits)
    var reader = rd[0].copy()
    var table_bytes = rd[1]
    var overhead_bytes = codec_scratch + table_bytes
    limits.check_bytes(overhead_bytes)
    var mp4_info = reader.info.copy()
    out.clear()

    var sample_rate: Int
    var channels: Int
    var bits_per_sample: Int
    var opus_pre_skip = 0
    var kind = mp4_info.codec.kind
    if kind == CODEC_AAC:
        var dec = AacDecoder.from_asc(mp4_info.codec.payload)
        var ch = dec.channels()
        while True:
            var sample: Mp4Sample
            try:
                sample = reader.next_sample(b)
            except e:
                raise map_mp4_err(e, limits)
            if not sample.has:
                break
            var pkt = List[UInt8]()
            for i in range(sample.lo, sample.hi):
                pkt.append(b[i])
            limits.check_bytes((len(out) + 1024 * ch) * 4 + overhead_bytes)
            try:
                _ = dec.decode_frame(pkt, out)
            except e:
                if skip_corrupt and is_skippable_aac_err(String(e)):
                    pass
                else:
                    raise e^
        sample_rate = dec.sample_rate()
        channels = dec.channels()
        bits_per_sample = -1
    elif kind == CODEC_OPUS:
        var dec_o = opus_decoder_from_dops(mp4_info.codec.payload)
        var ch_o = dec_o.channels
        var decoded_frames = 0
        while True:
            var sample_o: Mp4Sample
            try:
                sample_o = reader.next_sample(b)
            except e:
                raise map_mp4_err(e, limits)
            if not sample_o.has:
                break
            var pkt_o = List[UInt8]()
            for i in range(sample_o.lo, sample_o.hi):
                pkt_o.append(b[i])
            var pkt_frames: Int
            try:
                pkt_frames = opus_packet_frames(pkt_o, dec_o.last_frame_size)
            except e:
                if skip_corrupt and is_skippable_opus_msg(String(e)):
                    continue
                raise e^
            var next_frames = decoded_frames + pkt_frames
            if next_frames > limits.max_frames:
                raise Error(
                    "FramesExceeded { frames: " + String(next_frames) + ", max: " + String(limits.max_frames) + " }"
                )
            limits.check_bytes((len(out) + pkt_frames * ch_o) * 4 + overhead_bytes)
            try:
                _ = dec_o.decode_packet(pkt_o, out)
                decoded_frames = next_frames
            except e:
                if skip_corrupt and is_skippable_opus_msg(String(e)):
                    pass
                else:
                    raise e^
        sample_rate = OPUS_SAMPLE_RATE_HZ
        channels = ch_o
        bits_per_sample = -1
        opus_pre_skip = dec_o.pre_skip
    elif kind == CODEC_FLAC:
        var parsed = parse_metadata_blocks(mp4_info.codec.payload, 0)
        var flac_info = parsed[0]
        var flac_limits = DecodeLimits(
            limits.max_frames,
            limits.max_channels,
            limits.max_sample_rate,
            max(0, limits.max_bytes - table_bytes),
        )
        while True:
            var sample2: Mp4Sample
            try:
                sample2 = reader.next_sample(b)
            except e:
                raise map_mp4_err(e, limits)
            if not sample2.has:
                break
            var pkt2 = List[UInt8]()
            for i in range(sample2.lo, sample2.hi):
                pkt2.append(b[i])
            try:
                _ = decode_flac_frame(pkt2, flac_info, flac_limits, out)
            except e:
                if skip_corrupt and is_skippable_flac_packet_err(String(e)):
                    pass
                else:
                    raise e^
        sample_rate = flac_info.sample_rate
        channels = flac_info.channels
        bits_per_sample = flac_info.bits_per_sample
    else:
        raise Error("UnsupportedFormat")

    var ch = channels
    var leading = 0
    var trailing = 0
    if apply_trim:
        if not mp4_info.trim.is_empty():
            var t = apply_mp4_trim(out, ch, sample_rate, mp4_info)
            leading = t[0]
            trailing = t[1]
        elif opus_pre_skip > 0:
            var t2 = trim_frame_range(out, ch, opus_pre_skip, len(out) // ch)
            leading = t2[0]
            trailing = t2[1]
    var info = AudioInfo(AudioFormat.Mp4, sample_rate, channels, bits_per_sample, len(out) // ch)
    return (info^, leading, trailing)
