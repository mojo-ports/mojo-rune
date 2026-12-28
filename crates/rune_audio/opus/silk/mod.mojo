# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/silk/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 6716 4.2 SILK decoder (NB/MB/WB, mono and mid-side stereo, PLC, CNG) with the 48 kHz resampler.

Deviations from upstream `silk/mod.rs`:
- Rust `&mut [f32]` output slices become `(List[Float32], base)` pairs; callers pass lists whose
  length already equals the requested size (upstream checks `out_48k.len()`).
- `decode_frame` / `decode_lbrr` / `decode_plc` return the samples per channel as `Int`; errors are
  raised as `Error(<Rust Debug name of SilkError>)`.
- `pcm_int` is two lists (`mid`, `side`) instead of a 2-element array of arrays.
"""

from rune_audio.opus.range import RangeDecoder
from rune_audio.opus.silk.arith import (
    KIND_LBRR,
    KIND_NORMAL,
    KIND_PACKET_LOST,
    CODING_CONDITIONAL,
    CODING_INDEPENDENT,
    CODING_INDEPENDENT_NO_LTP_SCALING,
    MAX_FRAME_LEN,
    OUTPUT_RATE_KHZ,
    SAMPLE_SCALE_F32,
    TYPE_NO_VOICE_ACTIVITY,
    zeros32,
    zeros_bool,
)
from rune_audio.opus.silk.decode import decode_indices, decode_single_frame
from rune_audio.opus.silk.pulses import decode_pulses
from rune_audio.opus.silk.state import ChannelState, StereoState
from rune_audio.opus.silk.stereo import decode_mid_only, decode_pred, ms_to_lr
from rune_audio.opus.silk.tables import lbrr_flags_icdf_ptr

comptime MAX_SUBPACKET_48K: Int = 20 * OUTPUT_RATE_KHZ


struct SilkFrameInfo(Copyable, Movable):
    var vad: Bool
    var lbrr: Bool

    def __init__(out self):
        self.vad = False
        self.lbrr = False


struct SilkDecoder(Copyable, Movable):
    """Stateful SILK decoder emitting interleaved 48 kHz `Float32` PCM."""

    var channels_api: Int
    var channels_internal: Int
    var initialized: Bool
    var prev_decode_only_mid: Bool
    var prev_pitch_lag: Int32
    var last_info: SilkFrameInfo
    var stereo: StereoState
    var cs0: ChannelState
    var cs1: ChannelState

    def __init__(out self, channels: Int):
        self.channels_api = channels
        self.channels_internal = 0
        self.initialized = False
        self.prev_decode_only_mid = False
        self.prev_pitch_lag = 0
        self.last_info = SilkFrameInfo()
        self.stereo = StereoState()
        self.cs0 = ChannelState()
        self.cs1 = ChannelState()

    def channels(self) -> Int:
        return self.channels_api

    def last_frame_info(self) -> SilkFrameInfo:
        return self.last_info.copy()

    def reset(mut self):
        self.channels_internal = 0
        self.initialized = False
        self.prev_decode_only_mid = False
        self.prev_pitch_lag = 0
        self.last_info = SilkFrameInfo()
        self.stereo = StereoState()
        self.cs0 = ChannelState()
        self.cs1 = ChannelState()

    def decode_frame(
        mut self,
        mut rd: RangeDecoder,
        bw: Int,
        frame_ms: Int,
        stereo: Bool,
        hybrid: Bool,
        mut out_48k: List[Float32],
    ) raises -> Int:
        """Decodes one Opus frame's SILK payload into `out_48k` (returns samples per channel)."""
        return self.decode_packet(rd, bw, frame_ms, stereo, hybrid, KIND_NORMAL, out_48k)

    def decode_lbrr(
        mut self,
        mut rd: RangeDecoder,
        bw: Int,
        frame_ms: Int,
        stereo: Bool,
        hybrid: Bool,
        mut out_48k: List[Float32],
    ) raises -> Int:
        return self.decode_packet(rd, bw, frame_ms, stereo, hybrid, KIND_LBRR, out_48k)

    def decode_plc(mut self, frame_ms: Int, mut out_48k: List[Float32]) raises -> Int:
        """Synthesizes a concealed frame with PLC and CNG (silence before the first decode)."""
        var v = validate_common(self.channels_api, frame_ms, out_48k)
        var n_frames = v[0]
        var nb_subfr = v[1]
        var samples_per_ch = v[2]
        var total = samples_per_ch * self.channels_api
        if not self.initialized:
            for i in range(total):
                out_48k[i] = 0.0
            self.last_info = SilkFrameInfo()
            return samples_per_ch

        var fs_khz = self.cs0.fs_khz
        var ch_int = self.channels_internal
        if ch_int < 1:
            ch_int = 1
        var dummy = RangeDecoder(List[UInt8]())
        self.run_subpackets(dummy, fs_khz, ch_int, n_frames, nb_subfr, KIND_PACKET_LOST, out_48k)
        self.last_info = SilkFrameInfo()
        return samples_per_ch

    def decode_packet(
        mut self,
        mut rd: RangeDecoder,
        bw: Int,
        frame_ms: Int,
        stereo: Bool,
        hybrid: Bool,
        kind: Int,
        mut out_48k: List[Float32],
    ) raises -> Int:
        var v = validate_common(self.channels_api, frame_ms, out_48k)
        var n_frames = v[0]
        var nb_subfr = v[1]
        var samples_per_ch = v[2]
        if hybrid and (bw != 2 or (frame_ms != 10 and frame_ms != 20)):
            raise Error("InvalidHybridConfig")
        if rd.storage() <= 1:
            return self.decode_plc(frame_ms, out_48k)

        var fs_khz = silk_bw_khz(bw)
        var ch_int = 1
        if stereo:
            ch_int = 2
        self.run_subpackets(rd, fs_khz, ch_int, n_frames, nb_subfr, kind, out_48k)
        self.initialized = True
        return samples_per_ch

    def run_subpackets(
        mut self,
        mut rd: RangeDecoder,
        fs_khz: Int,
        ch_int: Int,
        n_frames: Int,
        nb_subfr: Int,
        kind: Int,
        mut out_48k: List[Float32],
    ):
        self.cs0.n_frames_decoded = 0
        if ch_int == 2:
            self.cs1.n_frames_decoded = 0
        var offset_per_ch = 0
        for frame_slot in range(n_frames):
            var written = self.decode_step(
                rd, fs_khz, ch_int, n_frames, nb_subfr, kind, frame_slot == 0, out_48k, offset_per_ch * self.channels_api
            )
            offset_per_ch += written

    def decode_step(
        mut self,
        mut rd: RangeDecoder,
        fs_khz: Int,
        ch_int: Int,
        n_frames: Int,
        nb_subfr: Int,
        kind: Int,
        first_in_packet: Bool,
        mut out_48k: List[Float32],
        ob: Int,
    ) -> Int:
        var ch_api = self.channels_api
        var prev_ch_int = self.channels_internal
        var decode_only_mid = False
        var ms_pred_q13 = zeros32(2)

        if ch_int > prev_ch_int:
            self.cs1 = ChannelState()
        var stereo_to_mono = ch_int == 1 and prev_ch_int == 2 and fs_khz == self.cs0.fs_khz

        if first_in_packet:
            self.cs0.nb_subfr = nb_subfr
            self.cs0.configure_fs(fs_khz)
            if ch_int == 2:
                self.cs1.nb_subfr = nb_subfr
                self.cs1.configure_fs(fs_khz)

        if ch_api == 2 and ch_int == 2 and prev_ch_int <= 1:
            self.stereo.pred_prev_q13[0] = 0
            self.stereo.pred_prev_q13[1] = 0
            self.stereo.s_side[0] = 0
            self.stereo.s_side[1] = 0
            self.cs1.resampler = self.cs0.resampler.copy()
        self.channels_internal = ch_int

        if kind != KIND_PACKET_LOST and first_in_packet:
            self.parse_packet_flags(rd, ch_int, n_frames, kind, ms_pred_q13, decode_only_mid)

        var cur_idx = self.cs0.n_frames_decoded
        if ch_int == 2:
            var read_stereo = kind == KIND_NORMAL or (kind == KIND_LBRR and self.cs0.lbrr_flags[cur_idx])
            if read_stereo:
                decode_pred(rd, ms_pred_q13)
                var side_inactive = (kind == KIND_NORMAL and not self.cs1.vad_flags[cur_idx]) or (
                    kind == KIND_LBRR and not self.cs1.lbrr_flags[cur_idx]
                )
                decode_only_mid = side_inactive and decode_mid_only(rd)
            else:
                ms_pred_q13[0] = self.stereo.pred_prev_q13[0]
                ms_pred_q13[1] = self.stereo.pred_prev_q13[1]

        if ch_int == 2 and not decode_only_mid and self.prev_decode_only_mid:
            self.cs1.out_buf = zeros32(len(self.cs1.out_buf))
            self.cs1.s_lpc_q14_buf = zeros32(len(self.cs1.s_lpc_q14_buf))
            self.cs1.lag_prev = 100
            self.cs1.last_gain_index = 10
            self.cs1.prev_signal_type = TYPE_NO_VOICE_ACTIVITY
            self.cs1.first_frame_after_reset = True

        var has_side: Bool
        if kind == KIND_NORMAL:
            has_side = not decode_only_mid
        else:
            has_side = (not self.prev_decode_only_mid) or (
                ch_int == 2 and kind == KIND_LBRR and self.cs1.lbrr_flags[cur_idx]
            )

        var frame_len = self.cs0.frame_len
        var pcm0 = zeros32(MAX_FRAME_LEN + 2)
        var pcm1 = zeros32(MAX_FRAME_LEN + 2)
        for n in range(ch_int):
            var coding: Int
            if n == 0 or has_side:
                if cur_idx == 0:
                    coding = CODING_INDEPENDENT
                elif kind == KIND_LBRR:
                    var prev_lbrr: Bool
                    if n == 0:
                        prev_lbrr = self.cs0.lbrr_flags[cur_idx - 1]
                    else:
                        prev_lbrr = self.cs1.lbrr_flags[cur_idx - 1]
                    if prev_lbrr:
                        coding = CODING_CONDITIONAL
                    else:
                        coding = CODING_INDEPENDENT
                elif n > 0 and self.prev_decode_only_mid:
                    coding = CODING_INDEPENDENT_NO_LTP_SCALING
                else:
                    coding = CODING_CONDITIONAL
                var frame: List[Int32]
                if n == 0:
                    frame = decode_single_frame(self.cs0, rd, kind, coding)
                else:
                    frame = decode_single_frame(self.cs1, rd, kind, coding)
                for i in range(frame_len):
                    if n == 0:
                        pcm0[2 + i] = frame[i]
                    else:
                        pcm1[2 + i] = frame[i]
            else:
                for i in range(frame_len):
                    pcm1[2 + i] = 0
            if n == 0:
                self.cs0.n_frames_decoded += 1
            else:
                self.cs1.n_frames_decoded += 1

        if ch_api == 2 and ch_int == 2:
            ms_to_lr(self.stereo, pcm0, pcm1, ms_pred_q13, fs_khz, frame_len)
        else:
            for i in range(2):
                pcm0[i] = self.stereo.s_mid[i]
            for i in range(2):
                self.stereo.s_mid[i] = pcm0[frame_len + i]

        var n_out = frame_len * OUTPUT_RATE_KHZ // fs_khz
        var resampled = zeros32(MAX_SUBPACKET_48K)
        var active_out = ch_api
        if ch_int < active_out:
            active_out = ch_int
        for n in range(active_out):
            if n == 0:
                self.cs0.resampler.process(resampled, pcm0, 1, frame_len)
            else:
                self.cs1.resampler.process(resampled, pcm1, 1, frame_len)
            if ch_api == 2:
                for i in range(n_out):
                    out_48k[ob + n + 2 * i] = Float32(resampled[i]) * SAMPLE_SCALE_F32
            else:
                for i in range(n_out):
                    out_48k[ob + i] = Float32(resampled[i]) * SAMPLE_SCALE_F32

        if ch_api == 2 and ch_int == 1:
            if stereo_to_mono:
                self.cs1.resampler.process(resampled, pcm0, 1, frame_len)
                for i in range(n_out):
                    out_48k[ob + 1 + 2 * i] = Float32(resampled[i]) * SAMPLE_SCALE_F32
            else:
                for i in range(n_out):
                    out_48k[ob + 1 + 2 * i] = out_48k[ob + 2 * i]

        var ch0_prev_type = self.cs0.prev_signal_type
        if ch0_prev_type == 2:
            self.prev_pitch_lag = self.cs0.lag_prev * Int32(OUTPUT_RATE_KHZ // self.cs0.fs_khz)
        else:
            self.prev_pitch_lag = 0

        if kind == KIND_PACKET_LOST:
            self.cs0.last_gain_index = 10
            if ch_int == 2:
                self.cs1.last_gain_index = 10
        else:
            self.prev_decode_only_mid = decode_only_mid
        return n_out

    def parse_packet_flags(
        mut self,
        mut rd: RangeDecoder,
        ch_int: Int,
        n_frames: Int,
        kind: Int,
        mut ms_pred_q13: List[Int32],
        mut decode_only_mid: Bool,
    ):
        var any_vad = False
        var any_lbrr = False
        for n in range(ch_int):
            if n == 0:
                for f in range(n_frames):
                    self.cs0.vad_flags[f] = rd.dec_bit_logp(1) != 0
                    any_vad = any_vad or self.cs0.vad_flags[f]
                self.cs0.lbrr_flag = rd.dec_bit_logp(1) != 0
                any_lbrr = any_lbrr or self.cs0.lbrr_flag
            else:
                for f in range(n_frames):
                    self.cs1.vad_flags[f] = rd.dec_bit_logp(1) != 0
                    any_vad = any_vad or self.cs1.vad_flags[f]
                self.cs1.lbrr_flag = rd.dec_bit_logp(1) != 0
                any_lbrr = any_lbrr or self.cs1.lbrr_flag
        self.last_info = SilkFrameInfo()
        self.last_info.vad = any_vad
        self.last_info.lbrr = any_lbrr

        for n in range(ch_int):
            var lbrr_flag: Bool
            if n == 0:
                self.cs0.lbrr_flags = zeros_bool(len(self.cs0.lbrr_flags))
                lbrr_flag = self.cs0.lbrr_flag
            else:
                self.cs1.lbrr_flags = zeros_bool(len(self.cs1.lbrr_flags))
                lbrr_flag = self.cs1.lbrr_flag
            if lbrr_flag:
                if n_frames == 1:
                    if n == 0:
                        self.cs0.lbrr_flags[0] = True
                    else:
                        self.cs1.lbrr_flags[0] = True
                else:
                    var sym = rd.dec_icdf_span(lbrr_flags_icdf_ptr(n_frames), 0, n_frames, 8) + 1
                    for i in range(n_frames):
                        var flag = ((sym >> i) & 1) != 0
                        if n == 0:
                            self.cs0.lbrr_flags[i] = flag
                        else:
                            self.cs1.lbrr_flags[i] = flag

        if kind == KIND_NORMAL:
            for i in range(n_frames):
                for n in range(ch_int):
                    var has_lbrr: Bool
                    if n == 0:
                        has_lbrr = self.cs0.lbrr_flags[i]
                    else:
                        has_lbrr = self.cs1.lbrr_flags[i]
                    if has_lbrr:
                        if ch_int == 2 and n == 0:
                            decode_pred(rd, ms_pred_q13)
                            if not self.cs1.lbrr_flags[i]:
                                decode_only_mid = decode_mid_only(rd)
                        var prev_flag = False
                        if i > 0:
                            if n == 0:
                                prev_flag = self.cs0.lbrr_flags[i - 1]
                            else:
                                prev_flag = self.cs1.lbrr_flags[i - 1]
                        var coding = CODING_INDEPENDENT
                        if i > 0 and prev_flag:
                            coding = CODING_CONDITIONAL
                        if n == 0:
                            decode_indices(self.cs0, rd, i, True, coding)
                            _ = decode_pulses(rd, self.cs0.indices.signal_type, self.cs0.indices.quant_offset_type, self.cs0.frame_len)
                        else:
                            decode_indices(self.cs1, rd, i, True, coding)
                            _ = decode_pulses(rd, self.cs1.indices.signal_type, self.cs1.indices.quant_offset_type, self.cs1.frame_len)


def silk_bw_khz(bw: Int) -> Int:
    """`SilkBandwidth::sample_rate_khz` for the Opus bandwidth code (0 NB, 1 MB, 2 WB)."""
    if bw == 0:
        return 8
    if bw == 1:
        return 12
    return 16


def validate_common(channels_api: Int, frame_ms: Int, out_48k: List[Float32]) raises -> Tuple[Int, Int, Int]:
    """Returns (n_frames, nb_subfr, samples_per_ch) or raises the Rust `SilkError` name."""
    if channels_api != 1 and channels_api != 2:
        raise Error("InvalidChannels")
    var n_frames: Int
    var nb_subfr: Int
    if frame_ms == 10:
        n_frames = 1
        nb_subfr = 2
    elif frame_ms == 20:
        n_frames = 1
        nb_subfr = 4
    elif frame_ms == 40:
        n_frames = 2
        nb_subfr = 4
    elif frame_ms == 60:
        n_frames = 3
        nb_subfr = 4
    else:
        raise Error("InvalidFrameDuration")
    var samples_per_ch = frame_ms * OUTPUT_RATE_KHZ
    if len(out_48k) < samples_per_ch * channels_api:
        raise Error("BufferTooSmall")
    return (n_frames, nb_subfr, samples_per_ch)
