# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/silk/math.rs (state)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""SILK decoder state structs (`SideInfo`, `FrameControl`, `StereoState`, `CngState`, `PlcState`,
`ChannelState`).

Deviations: fixed arrays are `List[Int32]` (`i16`/`i32`/`i8` fields are `Int32`; `usize` fields are
`Int`). `FrameControl.pred_coef_q12` is flattened: row `r` starts at `16 * r`. Field names follow Rust.
"""

from rune_audio.opus.silk.arith import (
    LTP_ORDER,
    MAX_FRAME_LEN,
    MAX_LPC_ORDER,
    MAX_NB_SUBFR,
    MAX_SUBFRAME_LEN,
    MAX_FRAMES_PER_PACKET,
    MIN_LPC_ORDER,
    TYPE_NO_VOICE_ACTIVITY,
    zeros32,
    zeros_bool,
)
from rune_audio.opus.silk.resample import Resampler
from rune_audio.opus.silk.tables import NlsfCodebook, nlsf_codebook

comptime LTP_MEM_MS_STATE: Int = 20
comptime SUBFRAME_MS_STATE: Int = 5


struct SideInfo(Copyable, Movable):
    var gains_indices: List[Int32]
    var ltp_index: List[Int32]
    var nlsf_indices: List[Int32]
    var lag_index: Int32
    var contour_index: Int32
    var signal_type: Int32
    var quant_offset_type: Int32
    var nlsf_interp_coef_q2: Int32
    var per_index: Int32
    var ltp_scale_index: Int32
    var seed: Int32

    def __init__(out self):
        self.gains_indices = zeros32(MAX_NB_SUBFR)
        self.ltp_index = zeros32(MAX_NB_SUBFR)
        self.nlsf_indices = zeros32(MAX_LPC_ORDER + 1)
        self.lag_index = 0
        self.contour_index = 0
        self.signal_type = TYPE_NO_VOICE_ACTIVITY
        self.quant_offset_type = 0
        self.nlsf_interp_coef_q2 = 0
        self.per_index = 0
        self.ltp_scale_index = 0
        self.seed = 0


struct FrameControl(Copyable, Movable):
    var pitch_l: List[Int32]
    var gains_q16: List[Int32]
    var pred_coef_q12: List[Int32]
    var ltp_coef_q14: List[Int32]
    var ltp_scale_q14: Int32

    def __init__(out self):
        self.pitch_l = zeros32(MAX_NB_SUBFR)
        self.gains_q16 = zeros32(MAX_NB_SUBFR)
        self.pred_coef_q12 = zeros32(2 * MAX_LPC_ORDER)
        self.ltp_coef_q14 = zeros32(LTP_ORDER * MAX_NB_SUBFR)
        self.ltp_scale_q14 = 0


struct StereoState(Copyable, Movable):
    var pred_prev_q13: List[Int32]
    var s_mid: List[Int32]
    var s_side: List[Int32]

    def __init__(out self):
        self.pred_prev_q13 = zeros32(2)
        self.s_mid = zeros32(2)
        self.s_side = zeros32(2)


struct CngState(Copyable, Movable):
    var exc_buf_q14: List[Int32]
    var smth_nlsf_q15: List[Int32]
    var synth_state: List[Int32]
    var smth_gain_q16: Int32
    var rand_seed: Int32
    var fs_khz: Int

    def __init__(out self):
        self.exc_buf_q14 = zeros32(MAX_FRAME_LEN)
        self.smth_nlsf_q15 = zeros32(MAX_LPC_ORDER)
        self.synth_state = zeros32(MAX_LPC_ORDER)
        self.smth_gain_q16 = 0
        self.rand_seed = 3176576
        self.fs_khz = 0


struct PlcState(Copyable, Movable):
    var pitch_l_q8: Int32
    var ltp_coef_q14: List[Int32]
    var prev_lpc_q12: List[Int32]
    var last_frame_lost: Bool
    var rand_seed: Int32
    var rand_scale_q14: Int32
    var conc_energy: Int32
    var conc_energy_shift: Int32
    var prev_ltp_scale_q14: Int32
    var prev_gain_q16: List[Int32]
    var fs_khz: Int
    var nb_subfr: Int
    var subfr_len: Int

    def __init__(out self):
        self.pitch_l_q8 = 0
        self.ltp_coef_q14 = zeros32(LTP_ORDER)
        self.prev_lpc_q12 = zeros32(MAX_LPC_ORDER)
        self.last_frame_lost = False
        self.rand_seed = 0
        self.rand_scale_q14 = 0
        self.conc_energy = 0
        self.conc_energy_shift = 0
        self.prev_ltp_scale_q14 = 0
        self.prev_gain_q16 = List[Int32]()
        self.prev_gain_q16.append(1 << 16)
        self.prev_gain_q16.append(1 << 16)
        self.fs_khz = 0
        self.nb_subfr = 2
        self.subfr_len = 20


struct ChannelState(Copyable, Movable):
    var prev_gain_q16: Int32
    var exc_q14: List[Int32]
    var s_lpc_q14_buf: List[Int32]
    var out_buf: List[Int32]
    var lag_prev: Int32
    var last_gain_index: Int32
    var fs_khz: Int
    var nb_subfr: Int
    var frame_len: Int
    var subfr_len: Int
    var ltp_mem_len: Int
    var lpc_order: Int
    var prev_nlsf_q15: List[Int32]
    var first_frame_after_reset: Bool
    var n_frames_decoded: Int
    var ec_prev_signal_type: Int32
    var ec_prev_lag_index: Int32
    var vad_flags: List[Bool]
    var lbrr_flag: Bool
    var lbrr_flags: List[Bool]
    var resampler: Resampler
    var indices: SideInfo
    var cng: CngState
    var loss_cnt: Int32
    var prev_signal_type: Int32
    var plc: PlcState

    def __init__(out self):
        self.prev_gain_q16 = 1 << 16
        self.exc_q14 = zeros32(MAX_FRAME_LEN)
        self.s_lpc_q14_buf = zeros32(MAX_LPC_ORDER)
        self.out_buf = zeros32(MAX_FRAME_LEN + 2 * MAX_SUBFRAME_LEN)
        self.lag_prev = 0
        self.last_gain_index = 0
        self.fs_khz = 0
        self.nb_subfr = 0
        self.frame_len = 0
        self.subfr_len = 0
        self.ltp_mem_len = 0
        self.lpc_order = 0
        self.prev_nlsf_q15 = zeros32(MAX_LPC_ORDER)
        self.first_frame_after_reset = True
        self.n_frames_decoded = 0
        self.ec_prev_signal_type = TYPE_NO_VOICE_ACTIVITY
        self.ec_prev_lag_index = 0
        self.vad_flags = zeros_bool(MAX_FRAMES_PER_PACKET)
        self.lbrr_flag = False
        self.lbrr_flags = zeros_bool(MAX_FRAMES_PER_PACKET)
        self.resampler = Resampler()
        self.indices = SideInfo()
        self.cng = CngState()
        self.loss_cnt = 0
        self.prev_signal_type = TYPE_NO_VOICE_ACTIVITY
        self.plc = PlcState()

    def configure_fs(mut self, fs_khz: Int):
        self.subfr_len = SUBFRAME_MS_STATE * fs_khz
        var new_frame_len = self.nb_subfr * self.subfr_len
        if self.fs_khz != fs_khz:
            self.resampler.init(fs_khz)
            self.ltp_mem_len = LTP_MEM_MS_STATE * fs_khz
            if fs_khz == 16:
                self.lpc_order = MAX_LPC_ORDER
            else:
                self.lpc_order = MIN_LPC_ORDER
            self.first_frame_after_reset = True
            self.lag_prev = 100
            self.last_gain_index = 10
            self.prev_signal_type = TYPE_NO_VOICE_ACTIVITY
            self.out_buf = zeros32(MAX_FRAME_LEN + 2 * MAX_SUBFRAME_LEN)
            self.s_lpc_q14_buf = zeros32(MAX_LPC_ORDER)
            self.fs_khz = fs_khz
        self.frame_len = new_frame_len

    def nlsf_cb(self) -> NlsfCodebook:
        return nlsf_codebook(self.fs_khz == 16)
