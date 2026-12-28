# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/decoder.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 6716 Opus packet decoder combining SILK (0-8 kHz), CELT (0-20 kHz), and Hybrid modes.

Deviations from upstream `decoder.rs`:
- Rust slices of `pcm_buf` / `celt_buf` / `aux_buf` / `trans_buf` are whole `List[Float32]` fields
  written from index 0; where Rust takes a sub-slice at an offset, the offset is an explicit argument.
- `Option<OpusMode>` is `has_prev_mode: Bool` plus `prev_mode: Int` (`MODE_*` from toc.mojo).
- Errors are raised as `Error(<Rust AudioError / SilkError variant name>)`.
- `OpusDecoder::decode_packet*` append to `out` through a `mut out: List[Float32]` argument; on
  error `out` is truncated back to its original length.
"""

from std.math import isfinite

from rune_audio.opus.range import RangeDecoder
from rune_audio.opus.celt.math import exp2_f32
from rune_audio.opus.celt.mod import CeltDecoder
from rune_audio.opus.celt.tables import HYBRID_START_BAND, NB_EBANDS, tbl_window120
from rune_audio.opus.silk.mod import SilkDecoder
from rune_audio.opus.toc import (
    BW_MEDIUMBAND,
    BW_NARROWBAND,
    MODE_CELT,
    MODE_HYBRID,
    MODE_SILK,
    Toc,
    frame_size_samples_48k,
    opus_packet_parse,
)
from rune_audio.ogg.ident import OpusHead, parse_opus_head

comptime SAMPLE_RATE_HZ_DEC: Int = 48000
comptime F2_5: Int = 120
comptime F5: Int = 240
comptime F10: Int = 480
comptime F20: Int = 960
comptime MAX_FRAME_48K: Int = 2880
comptime DEFAULT_FRAME_48K: Int = F20
comptime LOG2_10: Float64 = 3.321928094887362


def filled_f32(n: Int) -> List[Float32]:
    var out = List[Float32](capacity=n)
    for _ in range(n):
        out.append(0.0)
    return out^


def sub_bytes(src: List[UInt8], a: Int, b: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=b - a)
    for i in range(a, b):
        out.append(src[i])
    return out^


def silk_bandwidth(bw: Int) -> Int:
    """Maps the TOC bandwidth to the SILK bandwidth code (0 NB, 1 MB, 2 WB)."""
    if bw == BW_NARROWBAND:
        return 0
    if bw == BW_MEDIUMBAND:
        return 1
    return 2


def celt_end_band(bw: Int) -> Int:
    if bw == BW_NARROWBAND:
        return 13
    if bw == BW_MEDIUMBAND or bw == 2:
        return 17
    if bw == 3:
        return 19
    return 21


def silk_plc_into(
    mut silk: SilkDecoder,
    mut aux: List[Float32],
    ch: Int,
    frame_samples: Int,
    mut dst: List[Float32],
) raises:
    if frame_samples >= F10:
        _ = silk.decode_plc(frame_samples // 48, dst)
    else:
        _ = silk.decode_plc(10, aux)
        for i in range(frame_samples * ch):
            dst[i] = aux[i]


def celt_plc_into(
    mut celt: CeltDecoder,
    mut tmp: List[Float32],
    ch: Int,
    frame_samples: Int,
    mut dst: List[Float32],
) raises:
    if frame_samples <= F20:
        _ = celt.decode_plc(frame_samples, dst)
        return
    var step = F20 * ch
    var off = 0
    while off < frame_samples * ch:
        _ = celt.decode_plc(F20, tmp)
        for k in range(step):
            dst[off + k] = tmp[k]
        off += step


def add_celt_plc(
    mut celt: CeltDecoder,
    mut celt_buf: List[Float32],
    ch: Int,
    frame_samples: Int,
    mut dst: List[Float32],
) raises:
    var off = 0
    var rem = frame_samples
    while rem > 0:
        var chunk = F20 if rem > F20 else rem
        var count = chunk * ch
        _ = celt.decode_plc(chunk, celt_buf)
        for k in range(count):
            dst[off + k] = dst[off + k] + celt_buf[k]
        off += count
        rem -= chunk


def smooth_fade_into(mut dst: List[Float32], dst_off: Int, fade_in: List[Float32], fi_off: Int, ch: Int):
    """Crossfades `dst` (fading out) into `fade_in` (fading in) over 120 samples."""
    var win = tbl_window120()
    for i in range(F2_5):
        var w = win[i]
        var f = w * w
        var omf = 1.0 - f
        for c in range(ch):
            var idx = i * ch + c
            dst[dst_off + idx] = omf * dst[dst_off + idx] + f * fade_in[fi_off + idx]


def smooth_fade_from(fade_out: List[Float32], fo_off: Int, mut dst: List[Float32], dst_off: Int, ch: Int):
    """Crossfades `fade_out` (fading out) into `dst` (fading in) over 120 samples."""
    var win = tbl_window120()
    for i in range(F2_5):
        var w = win[i]
        var f = w * w
        var omf = 1.0 - f
        for c in range(ch):
            var idx = i * ch + c
            dst[dst_off + idx] = omf * fade_out[fo_off + idx] + f * dst[dst_off + idx]


def append_pcm(
    src: List[Float32],
    n_src: Int,
    ch: Int,
    gain: Float32,
    skip_frames: Int,
    mut out: List[Float32],
) -> Tuple[Int, Int]:
    """Appends `src[..n_src]` (after dropping `skip_frames` frames) with gain; non-finite becomes 0."""
    var total_frames = n_src // ch
    var dropped = skip_frames if skip_frames < total_frames else total_frames
    for i in range(dropped * ch, total_frames * ch):
        var v = src[i] * gain
        if not isfinite(v):
            v = 0.0
        out.append(v)
    return (total_frames - dropped, dropped)


struct OpusDecoder(Copyable, Movable):
    """Stateful RFC 6716 Opus decoder for SILK, CELT and Hybrid at 48 kHz."""

    var channels: Int
    var pre_skip: Int
    var skip_remaining: Int
    var output_gain: Float32
    var silk: SilkDecoder
    var celt: CeltDecoder
    var has_prev_mode: Bool
    var prev_mode: Int
    var prev_redundancy: Bool
    var prev_frame_size: Int
    var last_frame_size: Int
    var pcm_buf: List[Float32]
    var celt_buf: List[Float32]
    var aux_buf: List[Float32]
    var trans_buf: List[Float32]

    def __init__(out self, sample_rate: Int, channels: Int) raises:
        if sample_rate != SAMPLE_RATE_HZ_DEC:
            raise Error("UnsupportedFormat")
        if channels == 0:
            raise Error("InvalidHeader")
        if channels > 2:
            raise Error("UnsupportedFormat")
        self.channels = channels
        self.pre_skip = 0
        self.skip_remaining = 0
        self.output_gain = 1.0
        self.silk = SilkDecoder(channels)
        self.celt = CeltDecoder(channels)
        self.has_prev_mode = False
        self.prev_mode = 0
        self.prev_redundancy = False
        self.prev_frame_size = 0
        self.last_frame_size = DEFAULT_FRAME_48K
        self.pcm_buf = filled_f32(MAX_FRAME_48K * channels)
        self.celt_buf = filled_f32(F20 * channels)
        self.aux_buf = filled_f32(F10 * channels)
        self.trans_buf = filled_f32(F5 * channels)

    def sample_rate(self) -> Int:
        return SAMPLE_RATE_HZ_DEC

    def set_pre_skip(mut self, pre_skip: Int):
        self.pre_skip = pre_skip
        self.skip_remaining = pre_skip

    def set_output_gain_db_q8(mut self, gain_q8: Int):
        """Sets the linear gain `10^(gain_q8 / (20 * 256))` from an RFC 7845 Q7.8 dB value."""
        if gain_q8 == 0:
            self.output_gain = 1.0
        else:
            var exp2_arg = Float32(Float64(gain_q8) * LOG2_10 / 5120.0)
            self.output_gain = exp2_f32(exp2_arg)

    def reset(mut self):
        self.silk.reset()
        self.celt.reset()
        self.has_prev_mode = False
        self.prev_mode = 0
        self.prev_redundancy = False
        self.prev_frame_size = 0
        self.last_frame_size = DEFAULT_FRAME_48K
        self.skip_remaining = self.pre_skip

    def decode_packet(mut self, packet: List[UInt8], mut out: List[Float32]) raises -> Int:
        """Decodes one packet (or PLC when empty) and appends interleaved 48 kHz samples."""
        var r = self.decode_packet_inner(packet, False, out)
        return r[0]

    def decode_packet_with_skip(mut self, packet: List[UInt8], mut out: List[Float32]) raises -> Tuple[Int, Int]:
        """As `decode_packet`, discarding up to `skip_remaining` leading frames."""
        return self.decode_packet_inner(packet, True, out)

    def decode_plc(mut self, frame_samples: Int, mut out: List[Float32]) raises -> Int:
        if not (frame_samples == F2_5 or frame_samples == F5 or frame_samples == F10 or frame_samples == F20
                or frame_samples == 1920 or frame_samples == MAX_FRAME_48K):
            raise Error("InvalidHeader")
        var ch = self.channels
        self.synthesize_plc(frame_samples)
        var r = append_pcm(self.pcm_buf, frame_samples * ch, ch, self.output_gain, 0, out)
        return r[0]

    def decode_packet_inner(
        mut self,
        packet: List[UInt8],
        apply_skip: Bool,
        mut out: List[Float32],
    ) raises -> Tuple[Int, Int]:
        var ch = self.channels
        if len(packet) == 0:
            var frames = self.last_frame_size
            var skip = self.skip_remaining if apply_skip else 0
            self.synthesize_plc(frames)
            var r = append_pcm(self.pcm_buf, frames * ch, ch, self.output_gain, skip, out)
            if apply_skip:
                self.skip_remaining -= r[1]
            return r

        var parsed = opus_packet_parse(packet)
        var initial_skip = self.skip_remaining if apply_skip else 0
        var frame_size = frame_size_samples_48k(parsed.toc.frame_size)
        var start_len = len(out)
        var remaining_skip = initial_skip
        var total_written = 0
        var total_skipped = 0

        for f in range(parsed.frame_count()):
            var frame = sub_bytes(packet, parsed.frame_offs[f], parsed.frame_offs[f] + parsed.frame_lens[f])
            try:
                self.decode_frame(parsed.toc, frame)
            except err:
                while len(out) > start_len:
                    _ = out.pop()
                raise err^
            var r = append_pcm(self.pcm_buf, frame_size * ch, ch, self.output_gain, remaining_skip, out)
            remaining_skip -= r[1]
            total_written += r[0]
            total_skipped += r[1]

        if apply_skip:
            self.skip_remaining = remaining_skip
        self.last_frame_size = frame_size
        return (total_written, total_skipped)

    def synthesize_plc(mut self, frame_samples: Int) raises:
        var ch = self.channels
        var total = frame_samples * ch
        if not self.has_prev_mode:
            for i in range(total):
                self.pcm_buf[i] = 0.0
            return
        var prev = self.prev_mode
        var plc_mode = prev
        if self.prev_redundancy and frame_samples <= F20:
            plc_mode = MODE_CELT
        if plc_mode == MODE_SILK:
            silk_plc_into(self.silk, self.aux_buf, ch, frame_samples, self.pcm_buf)
        elif plc_mode == MODE_CELT:
            celt_plc_into(self.celt, self.celt_buf, ch, frame_samples, self.pcm_buf)
        else:
            silk_plc_into(self.silk, self.aux_buf, ch, frame_samples, self.pcm_buf)
            add_celt_plc(self.celt, self.celt_buf, ch, frame_samples, self.pcm_buf)

    def decode_frame(mut self, toc: Toc, frame: List[UInt8]) raises:
        var ch = self.channels
        var frame_size = frame_size_samples_48k(toc.frame_size)
        if len(frame) <= 1:
            self.synthesize_plc(frame_size)
            return

        var total = frame_size * ch
        var mode = toc.mode
        var length = len(frame)
        var rd = RangeDecoder(frame.copy())
        var transition = False
        if self.has_prev_mode:
            var prev = self.prev_mode
            if (mode == MODE_CELT and prev != MODE_CELT and not self.prev_redundancy) or (
                mode != MODE_CELT and prev == MODE_CELT
            ):
                transition = True
        var trans_len = F5 if F5 < frame_size else frame_size

        if transition and mode == MODE_CELT:
            silk_plc_into(self.silk, self.aux_buf, ch, trans_len, self.trans_buf)
            if self.prev_mode == MODE_HYBRID:
                add_celt_plc(self.celt, self.celt_buf, ch, trans_len, self.trans_buf)

        var redundancy = False
        var celt_to_silk = False
        var redundancy_bytes = 0

        if mode != MODE_CELT:
            if self.has_prev_mode and self.prev_mode == MODE_CELT:
                # RFC 6716 4.5.2: reset SILK predictor and resampler state after CELT.
                self.silk.reset()
            var bw = silk_bandwidth(toc.bandwidth)
            var frame_ms = frame_size // 48
            var hybrid = mode == MODE_HYBRID
            _ = self.silk.decode_frame(rd, bw, frame_ms, toc.stereo, hybrid, self.pcm_buf)
            # RFC 6716 4.5.1: optional 5 ms redundant CELT frame at the tail of the packet.
            var total_bits = length * 8
            var extra = 20 if hybrid else 0
            if rd.tell() + 17 + extra <= total_bits:
                if hybrid:
                    redundancy = rd.dec_bit_logp(12) != 0
                else:
                    redundancy = True
                if redundancy:
                    celt_to_silk = rd.dec_bit_logp(1) != 0
                    var red_bytes: Int
                    if hybrid:
                        red_bytes = Int(rd.dec_uint(256)) + 2
                    else:
                        var t = rd.tell()
                        if t < 0:
                            t = 0
                        var used = (t + 7) >> 3
                        red_bytes = length - used
                        if red_bytes < 0:
                            red_bytes = 0
                    if red_bytes > length:
                        raise Error("InvalidData")
                    var new_len = length - red_bytes
                    if new_len * 8 < rd.tell():
                        raise Error("InvalidData")
                    length = new_len
                    redundancy_bytes = red_bytes
                    rd.shrink_storage(red_bytes)

        var start_band = 0 if mode == MODE_CELT else HYBRID_START_BAND
        if redundancy:
            transition = False
        if transition and mode != MODE_CELT:
            _ = self.celt.decode_plc(trans_len, self.trans_buf)

        var end_band = celt_end_band(toc.bandwidth)
        if redundancy and celt_to_silk:
            var red_rd = RangeDecoder(sub_bytes(frame, length, length + redundancy_bytes))
            _ = self.celt.decode_frame(red_rd, 0, end_band, F5, toc.stereo, self.aux_buf)
            self.celt.reset()

        if mode != MODE_SILK:
            if self.has_prev_mode and mode != self.prev_mode and not self.prev_redundancy:
                self.celt.reset()
            if mode == MODE_HYBRID:
                _ = self.celt.decode_frame(rd, start_band, end_band, frame_size, toc.stereo, self.celt_buf)
                for k in range(total):
                    self.pcm_buf[k] = self.pcm_buf[k] + self.celt_buf[k]
            else:
                _ = self.celt.decode_frame(rd, 0, end_band, frame_size, toc.stereo, self.pcm_buf)
        elif self.has_prev_mode and self.prev_mode == MODE_HYBRID and not (
            redundancy and celt_to_silk and self.prev_frame_size == F5
        ):
            # Drain CELT's 2.5 ms overlap-add tail when stepping down from Hybrid to SILK.
            var sil = List[UInt8]()
            sil.append(255)
            sil.append(255)
            var sil_rd = RangeDecoder(sil^)
            _ = self.celt.decode_frame(sil_rd, 0, NB_EBANDS, F2_5, toc.stereo, self.celt_buf)
            for k in range(F2_5 * ch):
                self.pcm_buf[k] = self.pcm_buf[k] + self.celt_buf[k]

        if redundancy and not celt_to_silk:
            self.celt.reset()
            var red_rd = RangeDecoder(sub_bytes(frame, length, length + redundancy_bytes))
            _ = self.celt.decode_frame(red_rd, 0, end_band, F5, toc.stereo, self.aux_buf)
            var tail = (frame_size - F2_5) * ch
            smooth_fade_into(self.pcm_buf, tail, self.aux_buf, F2_5 * ch, ch)
        if redundancy and celt_to_silk:
            for k in range(F2_5 * ch):
                self.pcm_buf[k] = self.aux_buf[k]
            smooth_fade_from(self.aux_buf, F2_5 * ch, self.pcm_buf, F2_5 * ch, ch)
        if transition:
            if frame_size >= F5:
                for k in range(F2_5 * ch):
                    self.pcm_buf[k] = self.trans_buf[k]
                smooth_fade_from(self.trans_buf, F2_5 * ch, self.pcm_buf, F2_5 * ch, ch)
            else:
                smooth_fade_from(self.trans_buf, 0, self.pcm_buf, 0, ch)

        self.has_prev_mode = True
        self.prev_mode = mode
        self.prev_redundancy = redundancy and not celt_to_silk
        self.prev_frame_size = frame_size


def opus_scratch_bytes(channels: Int) -> Int:
    """`OpusDecoder::scratch_bytes`: CELT heap (MDCT tables, buffers) plus the Opus frame buffers."""
    return 42464 + 18240 * channels


def is_skippable_opus_msg(msg: String) -> Bool:
    return (
        msg == "InvalidData"
        or msg == "UnexpectedEof"
        or msg == "EmptyPacket"
        or msg == "TruncatedPacket"
        or msg == "InvalidFrameCount"
        or msg == "InvalidFrameLength"
        or msg == "FrameTooLarge"
        or msg == "PacketTooLong"
    )


def opus_packet_frames(data: List[UInt8], last_frame_size: Int) raises -> Int:
    if len(data) == 0:
        return last_frame_size
    return opus_packet_parse(data).total_samples_48k()


def parse_dops(dops: List[UInt8]) raises -> OpusHead:
    """Parses an ISO BMFF `dOps` `OpusSpecificBox` payload (version byte first, big-endian fields)."""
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
    var pre_skip = (Int(dops[2]) << 8) | Int(dops[3])
    var rate = (Int(dops[4]) << 24) | (Int(dops[5]) << 16) | (Int(dops[6]) << 8) | Int(dops[7])
    var gain = (Int(dops[8]) << 8) | Int(dops[9])
    if gain >= 32768:
        gain -= 65536
    return OpusHead(1, channels, pre_skip, rate, gain, family)


def opus_decoder_from_head(head: OpusHead) raises -> OpusDecoder:
    """Creates a decoder from an RFC 7845 `OpusHead` (channel mapping family 0 only)."""
    if head.channels == 0:
        raise Error("InvalidHeader")
    if head.channel_mapping_family != 0 or head.channels > 2:
        raise Error("UnsupportedFormat")
    var dec = OpusDecoder(SAMPLE_RATE_HZ_DEC, head.channels)
    dec.pre_skip = head.pre_skip
    dec.skip_remaining = head.pre_skip
    dec.set_output_gain_db_q8(head.output_gain)
    return dec^


def opus_decoder_from_opus_head(head: List[UInt8]) raises -> OpusDecoder:
    return opus_decoder_from_head(parse_opus_head(head))


def opus_decoder_from_dops(dops: List[UInt8]) raises -> OpusDecoder:
    return opus_decoder_from_head(parse_dops(dops))
