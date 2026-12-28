# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/silk/decode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 6716 4.2.7-4.2.8 SILK side-info decoding, parameter reconstruction, core synthesis and CNG.

Deviations: `decode_single_frame` returns its `frame_len` output samples as a new list (Rust writes
into a caller slice). Rust `i8`/`i16` table reads are widened to `Int32`.
"""

from rune_audio.opus.range import RangeDecoder
from rune_audio.opus.silk.arith import (
    CODING_CONDITIONAL,
    CODING_INDEPENDENT,
    KIND_LBRR,
    KIND_NORMAL,
    KIND_PACKET_LOST,
    LTP_ORDER,
    MAX_FRAME_LEN,
    MAX_LPC_ORDER,
    MAX_NB_SUBFR,
    MAX_SUBFRAME_LEN,
    TYPE_NO_VOICE_ACTIVITY,
    TYPE_VOICED,
    div32_varq,
    inverse32_varq,
    log2lin,
    lshift_sat32,
    move32,
    next_rand,
    rshift_round,
    sat16,
    shl,
    smlawb,
    smultt,
    smulwb,
    smulww,
    sqrt_approx,
    i16t,
    zeros32,
)
from rune_audio.opus.silk.nlsf_lpc import bwexpander, lpc_analysis_filter, nlsf_decode, nlsf_to_a, nlsf_unpack
from rune_audio.opus.silk.plc import plc_glue_frames, plc_process
from rune_audio.opus.silk.pulses import decode_pulses
from rune_audio.opus.silk.state import ChannelState, FrameControl
from rune_audio.opus.silk.tables import (
    lbrr_flags_icdf_ptr,
    ltp_gain_icdf_ptr,
    ltp_vq_ptr,
    tbl_delta_gain_icdf,
    tbl_gain_icdf,
    tbl_ltp_scales_q14,
    tbl_ltp_scale_icdf,
    tbl_nlsf_interp_factor_icdf,
    tbl_nlsf_ext_icdf,
    tbl_ltp_per_index_icdf,
    tbl_pitch_contour_10ms_icdf,
    tbl_pitch_contour_10ms_nb_icdf,
    tbl_pitch_contour_icdf,
    tbl_pitch_contour_nb_icdf,
    tbl_pitch_delta_icdf,
    tbl_pitch_lag_icdf,
    tbl_pitch_stage2,
    tbl_pitch_stage2_10ms,
    tbl_pitch_stage3,
    tbl_pitch_stage3_10ms,
    tbl_quant_offsets_q10,
    tbl_type_offset_no_vad_icdf,
    tbl_type_offset_vad_icdf,
    tbl_uniform4_icdf,
    tbl_uniform6_icdf,
    tbl_uniform8_icdf,
)

comptime NLSF_QUANT_MAX_AMPLITUDE: Int32 = 4
comptime N_LEVELS_QGAIN: Int32 = 64
comptime MAX_DELTA_GAIN_QUANT: Int32 = 36
comptime MIN_DELTA_GAIN_QUANT: Int32 = -4
comptime GAIN_OFFSET: Int32 = 2090
comptime GAIN_INV_SCALE_Q16: Int32 = 1907825
comptime MAX_LOG2_GAIN_Q7: Int32 = 3967
comptime BWE_AFTER_LOSS_Q16: Int32 = 63570
comptime QUANT_LEVEL_ADJUST_Q10: Int32 = 80
comptime LTP_TRANSITION_TAP_Q14: Int32 = 4096
comptime MIN_PITCH_LAG_MS: Int32 = 2
comptime MAX_PITCH_LAG_MS: Int32 = 18
comptime CNG_BUF_MASK_MAX: Int = 255
comptime CNG_GAIN_SMTH_Q16: Int32 = 4634
comptime CNG_GAIN_SMTH_THRESHOLD_Q16: Int32 = 46396
comptime CNG_NLSF_SMTH_Q16: Int32 = 16348


def sat_add32(a: Int32, b: Int32) -> Int32:
    var r = Int64(a) + Int64(b)
    if r > 2147483647:
        return 2147483647
    if r < -2147483648:
        return -2147483648
    return Int32(r)


def decode_single_frame(
    mut ch: ChannelState,
    mut rd: RangeDecoder,
    kind: Int,
    coding: Int,
) -> List[Int32]:
    """Decodes one 10 or 20 ms SILK frame for one channel; returns `ch.frame_len` samples."""
    var ctrl = FrameControl()
    var frame_len = ch.frame_len
    var frame_idx = ch.n_frames_decoded
    var out = zeros32(frame_len)

    var decode_payload = kind == KIND_NORMAL or (kind == KIND_LBRR and ch.lbrr_flags[frame_idx])

    if decode_payload:
        decode_indices(ch, rd, frame_idx, kind == KIND_LBRR, coding)
        var pulses = decode_pulses(rd, ch.indices.signal_type, ch.indices.quant_offset_type, frame_len)
        decode_parameters(ch, ctrl, coding)
        decode_core(ch, ctrl, out, pulses)
        plc_process(ch, ctrl, out, False)
        ch.loss_cnt = 0
        ch.prev_signal_type = ch.indices.signal_type
        ch.first_frame_after_reset = False
    else:
        plc_process(ch, ctrl, out, True)

    var mv_len = ch.ltp_mem_len - frame_len
    move32(ch.out_buf, frame_len, 0, mv_len)
    for i in range(frame_len):
        ch.out_buf[mv_len + i] = out[i]

    cng_process(ch, ctrl, out)
    plc_glue_frames(ch, out)

    ch.lag_prev = ctrl.pitch_l[ch.nb_subfr - 1]
    return out^


def decode_indices(
    mut ch: ChannelState,
    mut rd: RangeDecoder,
    frame_idx: Int,
    is_lbrr: Bool,
    coding: Int,
):
    """Decodes side-information entropy indices for frame `frame_idx` (RFC 6716 4.2.7)."""
    var type_offset: Int32
    if is_lbrr or ch.vad_flags[frame_idx]:
        type_offset = Int32(rd.dec_icdf_span(tbl_type_offset_vad_icdf(), 0, 4, 8)) + 2
    else:
        type_offset = Int32(rd.dec_icdf_span(tbl_type_offset_no_vad_icdf(), 0, 2, 8))
    ch.indices.signal_type = type_offset >> 1
    ch.indices.quant_offset_type = type_offset & 1

    if coding == CODING_CONDITIONAL:
        ch.indices.gains_indices[0] = Int32(rd.dec_icdf_span(tbl_delta_gain_icdf(), 0, 41, 8))
    else:
        var gain_tbl = tbl_gain_icdf()
        var st = Int(ch.indices.signal_type)
        var msb = Int32(rd.dec_icdf_span(gain_tbl, st * 8, st * 8 + 8, 8))
        var lsb = Int32(rd.dec_icdf_span(tbl_uniform8_icdf(), 0, 8, 8))
        ch.indices.gains_indices[0] = (msb << 3) + lsb
    var delta_gain = tbl_delta_gain_icdf()
    for i in range(1, ch.nb_subfr):
        ch.indices.gains_indices[i] = Int32(rd.dec_icdf_span(delta_gain, 0, 41, 8))

    var cb = ch.nlsf_cb()
    var voiced_row = Int(ch.indices.signal_type >> 1) * cb.n_vectors
    var cb1_idx = rd.dec_icdf_span(cb.cb1_icdf, voiced_row, len(cb.cb1_icdf), 8)
    ch.indices.nlsf_indices[0] = Int32(cb1_idx)

    var unpacked = nlsf_unpack(cb, cb1_idx)
    var ec_ix = unpacked[0].copy()
    var ext = tbl_nlsf_ext_icdf()
    for i in range(cb.order):
        var ix = Int32(rd.dec_icdf_span(cb.ec_icdf, ec_ix[i], len(cb.ec_icdf), 8))
        if ix == 0:
            ix -= Int32(rd.dec_icdf_span(ext, 0, 7, 8))
        elif ix == 2 * NLSF_QUANT_MAX_AMPLITUDE:
            ix += Int32(rd.dec_icdf_span(ext, 0, 7, 8))
        ch.indices.nlsf_indices[i + 1] = ix - NLSF_QUANT_MAX_AMPLITUDE

    if ch.nb_subfr == MAX_NB_SUBFR:
        ch.indices.nlsf_interp_coef_q2 = Int32(rd.dec_icdf_span(tbl_nlsf_interp_factor_icdf(), 0, 5, 8))
    else:
        ch.indices.nlsf_interp_coef_q2 = 4

    if ch.indices.signal_type == TYPE_VOICED:
        var decode_abs = True
        if coding == CODING_CONDITIONAL and ch.ec_prev_signal_type == TYPE_VOICED:
            var delta = Int32(rd.dec_icdf_span(tbl_pitch_delta_icdf(), 0, 21, 8))
            if delta > 0:
                ch.indices.lag_index = i16t(ch.ec_prev_lag_index + (delta - 9))
                decode_abs = False
        if decode_abs:
            var high = Int32(rd.dec_icdf_span(tbl_pitch_lag_icdf(), 0, 32, 8))
            var low: Int32
            if ch.fs_khz == 16:
                low = Int32(rd.dec_icdf_span(tbl_uniform8_icdf(), 0, 8, 8))
            elif ch.fs_khz == 12:
                low = Int32(rd.dec_icdf_span(tbl_uniform6_icdf(), 0, 6, 8))
            else:
                low = Int32(rd.dec_icdf_span(tbl_uniform4_icdf(), 0, 4, 8))
            ch.indices.lag_index = i16t(high * (Int32(ch.fs_khz) >> 1) + low)
        ch.ec_prev_lag_index = ch.indices.lag_index

        var contour_index: Int
        if ch.fs_khz == 8:
            if ch.nb_subfr == MAX_NB_SUBFR:
                contour_index = rd.dec_icdf_span(tbl_pitch_contour_nb_icdf(), 0, 11, 8)
            else:
                contour_index = rd.dec_icdf_span(tbl_pitch_contour_10ms_nb_icdf(), 0, 3, 8)
        else:
            if ch.nb_subfr == MAX_NB_SUBFR:
                contour_index = rd.dec_icdf_span(tbl_pitch_contour_icdf(), 0, 34, 8)
            else:
                contour_index = rd.dec_icdf_span(tbl_pitch_contour_10ms_icdf(), 0, 12, 8)
        ch.indices.contour_index = Int32(contour_index)

        var per_idx = rd.dec_icdf_span(tbl_ltp_per_index_icdf(), 0, 3, 8)
        ch.indices.per_index = Int32(per_idx)
        var ltp_icdf = ltp_gain_icdf_ptr(per_idx)
        for k in range(ch.nb_subfr):
            ch.indices.ltp_index[k] = Int32(rd.dec_icdf_span(ltp_icdf, 0, len(ltp_icdf), 8))

        if coding == CODING_INDEPENDENT:
            ch.indices.ltp_scale_index = Int32(rd.dec_icdf_span(tbl_ltp_scale_icdf(), 0, 3, 8))
        else:
            ch.indices.ltp_scale_index = 0

    ch.ec_prev_signal_type = ch.indices.signal_type
    ch.indices.seed = Int32(rd.dec_icdf_span(tbl_uniform4_icdf(), 0, 4, 8))


def gains_dequant(
    mut gains_q16: List[Int32],
    indices: List[Int32],
    mut prev_ind: Int32,
    conditional: Bool,
    nb_subfr: Int,
) -> Int32:
    """Dequantizes subframe gains; returns the updated `prev_ind` (`last_gain_index`)."""
    for k in range(nb_subfr):
        var prev = prev_ind
        if k == 0 and not conditional:
            prev = indices[k]
            if prev < prev_ind - 16:
                prev = prev_ind - 16
        else:
            var delta = indices[k] + MIN_DELTA_GAIN_QUANT
            var dbl_thresh = 2 * MAX_DELTA_GAIN_QUANT - N_LEVELS_QGAIN + prev
            if delta > dbl_thresh:
                prev += shl(delta, 1) - dbl_thresh
            else:
                prev += delta
        if prev < 0:
            prev = 0
        if prev > N_LEVELS_QGAIN - 1:
            prev = N_LEVELS_QGAIN - 1
        prev_ind = prev
        var log_q7 = smulwb(GAIN_INV_SCALE_Q16, prev) + GAIN_OFFSET
        if log_q7 > MAX_LOG2_GAIN_Q7:
            log_q7 = MAX_LOG2_GAIN_Q7
        gains_q16[k] = log2lin(log_q7)
    return prev_ind


def decode_pitch(lag_index: Int32, contour_index: Int32, mut pitch_l: List[Int32], fs_khz: Int, nb_subfr: Int):
    var min_lag = MIN_PITCH_LAG_MS * Int32(fs_khz)
    var max_lag = MAX_PITCH_LAG_MS * Int32(fs_khz)
    var base_lag = min_lag + lag_index
    var c_idx = Int(contour_index)
    var s2 = tbl_pitch_stage2()
    var s2_10 = tbl_pitch_stage2_10ms()
    var s3 = tbl_pitch_stage3()
    var s3_10 = tbl_pitch_stage3_10ms()
    for k in range(nb_subfr):
        var offset: Int
        if fs_khz == 8 and nb_subfr == MAX_NB_SUBFR:
            offset = s2[k * 11 + c_idx]
        elif fs_khz == 8:
            offset = s2_10[k * 3 + c_idx]
        elif nb_subfr == MAX_NB_SUBFR:
            offset = s3[k * 34 + c_idx]
        else:
            offset = s3_10[k * 12 + c_idx]
        var v = base_lag + Int32(offset)
        if v < min_lag:
            v = min_lag
        if v > max_lag:
            v = max_lag
        pitch_l[k] = v


def decode_parameters(mut ch: ChannelState, mut ctrl: FrameControl, coding: Int):
    ch.last_gain_index = gains_dequant(
        ctrl.gains_q16,
        ch.indices.gains_indices,
        ch.last_gain_index,
        coding == CODING_CONDITIONAL,
        ch.nb_subfr,
    )

    var cb = ch.nlsf_cb()
    var nlsf_q15 = nlsf_decode(ch.indices.nlsf_indices, cb)

    var order = ch.lpc_order
    var a1 = nlsf_to_a(nlsf_q15, order)
    for i in range(16):
        ctrl.pred_coef_q12[16 + i] = a1[i]

    if ch.first_frame_after_reset:
        ch.indices.nlsf_interp_coef_q2 = 4

    var interp_q2 = ch.indices.nlsf_interp_coef_q2
    if interp_q2 < 4:
        var nlsf0 = zeros32(16)
        for i in range(order):
            var prev = ch.prev_nlsf_q15[i]
            var diff = nlsf_q15[i] - prev
            nlsf0[i] = i16t(prev + ((interp_q2 * diff) >> 2))
        var a0 = nlsf_to_a(nlsf0, order)
        for i in range(16):
            ctrl.pred_coef_q12[i] = a0[i]
    else:
        for i in range(order):
            ctrl.pred_coef_q12[i] = ctrl.pred_coef_q12[16 + i]
    for i in range(order):
        ch.prev_nlsf_q15[i] = nlsf_q15[i]

    if ch.loss_cnt != 0:
        var row0 = sub32(ctrl.pred_coef_q12, 0, 16)
        var row1 = sub32(ctrl.pred_coef_q12, 16, 16)
        bwexpander(row0, order, BWE_AFTER_LOSS_Q16)
        bwexpander(row1, order, BWE_AFTER_LOSS_Q16)
        for i in range(16):
            ctrl.pred_coef_q12[i] = row0[i]
            ctrl.pred_coef_q12[16 + i] = row1[i]

    if ch.indices.signal_type == TYPE_VOICED:
        decode_pitch(ch.indices.lag_index, ch.indices.contour_index, ctrl.pitch_l, ch.fs_khz, ch.nb_subfr)
        var codebook = ltp_vq_ptr(Int(ch.indices.per_index))
        for k in range(ch.nb_subfr):
            var entry = Int(ch.indices.ltp_index[k])
            for i in range(LTP_ORDER):
                ctrl.ltp_coef_q14[k * LTP_ORDER + i] = i16t(Int32(codebook[entry * LTP_ORDER + i]) << 7)
        ctrl.ltp_scale_q14 = Int32(tbl_ltp_scales_q14()[Int(ch.indices.ltp_scale_index)])
    else:
        for k in range(ch.nb_subfr):
            ctrl.pitch_l[k] = 0
        for i in range(LTP_ORDER * ch.nb_subfr):
            ctrl.ltp_coef_q14[i] = 0
        ch.indices.per_index = 0
        ctrl.ltp_scale_q14 = 0


def sub32(src: List[Int32], off: Int, n: Int) -> List[Int32]:
    var out = List[Int32](capacity=n)
    for i in range(n):
        out.append(src[off + i])
    return out^


def decode_core(mut ch: ChannelState, mut ctrl: FrameControl, mut xq: List[Int32], pulses: List[Int32]):
    """Reconstructs the dithered excitation, LTP and LPC synthesis into `xq[0:frame_len]`."""
    var qot = tbl_quant_offsets_q10()
    var offset_q10 = Int32(qot[Int(ch.indices.signal_type >> 1) * 2 + Int(ch.indices.quant_offset_type)])
    var interp_active = ch.indices.nlsf_interp_coef_q2 < 4

    var rand_seed = ch.indices.seed
    for i in range(ch.frame_len):
        rand_seed = next_rand(rand_seed)
        var p = pulses[i]
        var v = shl(p, 14)
        if v > 0:
            v = v - (QUANT_LEVEL_ADJUST_Q10 << 4)
        elif v < 0:
            v = v + (QUANT_LEVEL_ADJUST_Q10 << 4)
        v = v + (offset_q10 << 4)
        if rand_seed < 0:
            v = -v
        ch.exc_q14[i] = v
        rand_seed = rand_seed + p

    var s_ltp = zeros32(MAX_FRAME_LEN)
    var s_ltp_q15 = zeros32(2 * MAX_FRAME_LEN)
    var res_q14 = zeros32(MAX_SUBFRAME_LEN)
    var s_lpc_q14 = zeros32(MAX_SUBFRAME_LEN + MAX_LPC_ORDER)
    for i in range(MAX_LPC_ORDER):
        s_lpc_q14[i] = ch.s_lpc_q14_buf[i]

    var order = ch.lpc_order
    var sf_len = ch.subfr_len
    var s_ltp_idx = ch.ltp_mem_len

    for k in range(ch.nb_subfr):
        var a_q12 = sub32(ctrl.pred_coef_q12, (k >> 1) * 16, 16)
        var b_off = k * LTP_ORDER
        var signal_type = ch.indices.signal_type

        var gain_q16 = ctrl.gains_q16[k]
        var gain_q10 = gain_q16 >> 6
        var inv_gain_q31 = inverse32_varq(gain_q16, 47)

        var gain_adj_q16 = Int32(1) << 16
        if gain_q16 != ch.prev_gain_q16:
            var adj = div32_varq(ch.prev_gain_q16, gain_q16, 16)
            for i in range(MAX_LPC_ORDER):
                s_lpc_q14[i] = smulww(adj, s_lpc_q14[i])
            gain_adj_q16 = adj
        ch.prev_gain_q16 = gain_q16

        # Smooth transition from voiced PLC back into an unvoiced decoded frame.
        if (
            ch.loss_cnt != 0
            and ch.prev_signal_type == TYPE_VOICED
            and ch.indices.signal_type != TYPE_VOICED
            and k < MAX_NB_SUBFR // 2
        ):
            for i in range(LTP_ORDER):
                ctrl.ltp_coef_q14[b_off + i] = 0
            ctrl.ltp_coef_q14[b_off + LTP_ORDER // 2] = LTP_TRANSITION_TAP_Q14
            signal_type = TYPE_VOICED
            ctrl.pitch_l[k] = ch.lag_prev

        var exc_off = k * sf_len
        var use_ltp = signal_type == TYPE_VOICED
        if use_ltp:
            var lag = Int(ctrl.pitch_l[k])
            if k == 0 or (k == 2 and interp_active):
                var start = ch.ltp_mem_len - lag - order - LTP_ORDER // 2
                if k == 2:
                    var copy_len = 2 * sf_len
                    for i in range(copy_len):
                        ch.out_buf[ch.ltp_mem_len + i] = xq[i]
                var ln = ch.ltp_mem_len - start
                var src_off = start + k * sf_len
                lpc_analysis_filter(s_ltp, start, ln, ch.out_buf, src_off, a_q12, order)
                if k == 0:
                    inv_gain_q31 = shl(smulwb(inv_gain_q31, ctrl.ltp_scale_q14), 2)
                for i in range(lag + LTP_ORDER // 2):
                    s_ltp_q15[s_ltp_idx - i - 1] = smulwb(inv_gain_q31, s_ltp[ch.ltp_mem_len - i - 1])
            elif gain_adj_q16 != (Int32(1) << 16):
                for i in range(lag + LTP_ORDER // 2):
                    var pos = s_ltp_idx - i - 1
                    s_ltp_q15[pos] = smulww(gain_adj_q16, s_ltp_q15[pos])

            var pred_off = s_ltp_idx - lag + LTP_ORDER // 2
            for i in range(sf_len):
                var ltp_q13: Int32 = 2
                for t in range(LTP_ORDER):
                    ltp_q13 = smlawb(ltp_q13, s_ltp_q15[pred_off - t], ctrl.ltp_coef_q14[b_off + t])
                pred_off += 1
                var res = ch.exc_q14[exc_off + i] + shl(ltp_q13, 1)
                res_q14[i] = res
                s_ltp_q15[s_ltp_idx] = shl(res, 1)
                s_ltp_idx += 1

        for i in range(sf_len):
            var residual: Int32
            if use_ltp:
                residual = res_q14[i]
            else:
                residual = ch.exc_q14[exc_off + i]
            var base = MAX_LPC_ORDER + i
            var pred_q10 = Int32(order) >> 1
            for j in range(order):
                pred_q10 = smlawb(pred_q10, s_lpc_q14[base - 1 - j], a_q12[j])
            var synth = residual + shl(pred_q10, 4)
            s_lpc_q14[base] = synth
            xq[exc_off + i] = sat16(rshift_round(smulww(synth, gain_q10), 8))

        move32(s_lpc_q14, sf_len, 0, MAX_LPC_ORDER)

    for i in range(MAX_LPC_ORDER):
        ch.s_lpc_q14_buf[i] = s_lpc_q14[i]


def cng_reset(mut ch: ChannelState):
    var step = Int32(32767) // Int32(ch.lpc_order + 1)
    var acc: Int32 = 0
    for i in range(ch.lpc_order):
        acc += step
        ch.cng.smth_nlsf_q15[i] = i16t(acc)
    ch.cng.smth_gain_q16 = 0
    ch.cng.rand_seed = 3176576


def cng_process(mut ch: ChannelState, ctrl: FrameControl, mut frame: List[Int32]):
    """Comfort noise generation (libopus `silk_CNG`), applied while concealing."""
    if ch.fs_khz != ch.cng.fs_khz:
        cng_reset(ch)
        ch.cng.fs_khz = ch.fs_khz

    var order = ch.lpc_order
    if ch.loss_cnt == 0 and ch.prev_signal_type == TYPE_NO_VOICE_ACTIVITY:
        for i in range(order):
            var cur = ch.cng.smth_nlsf_q15[i]
            var diff = ch.prev_nlsf_q15[i] - cur
            ch.cng.smth_nlsf_q15[i] = i16t(cur + smulwb(diff, CNG_NLSF_SMTH_Q16))
        var max_gain: Int32 = 0
        var best_sf = 0
        for i in range(ch.nb_subfr):
            if ctrl.gains_q16[i] > max_gain:
                max_gain = ctrl.gains_q16[i]
                best_sf = i
        var sf_len = ch.subfr_len
        move32(ch.cng.exc_buf_q14, 0, sf_len, (ch.nb_subfr - 1) * sf_len)
        for i in range(sf_len):
            ch.cng.exc_buf_q14[i] = ch.exc_q14[best_sf * sf_len + i]
        for i in range(ch.nb_subfr):
            ch.cng.smth_gain_q16 += smulwb(ctrl.gains_q16[i] - ch.cng.smth_gain_q16, CNG_GAIN_SMTH_Q16)
            if smulww(ch.cng.smth_gain_q16, CNG_GAIN_SMTH_THRESHOLD_Q16) > ctrl.gains_q16[i]:
                ch.cng.smth_gain_q16 = ctrl.gains_q16[i]

    if ch.loss_cnt != 0:
        # Subtract the active PLC noise level from the smoothed CNG gain and synthesize the signal.
        var plc_gain_q14 = smulww(ch.plc.rand_scale_q14, ch.plc.prev_gain_q16[1])
        var gain_q16: Int32
        if plc_gain_q14 >= (Int32(1) << 21) or ch.cng.smth_gain_q16 > (Int32(1) << 23):
            var plc_sq = smultt(plc_gain_q14, plc_gain_q14)
            var cng_sq = smultt(ch.cng.smth_gain_q16, ch.cng.smth_gain_q16)
            gain_q16 = shl(sqrt_approx(cng_sq - shl(plc_sq, 5)), 16)
        else:
            var plc_sq = smulww(plc_gain_q14, plc_gain_q14)
            var cng_sq = smulww(ch.cng.smth_gain_q16, ch.cng.smth_gain_q16)
            gain_q16 = shl(sqrt_approx(cng_sq - shl(plc_sq, 5)), 8)
        var gain_q10 = gain_q16 >> 6

        var ln = len(frame)
        var cng_sig_q14 = zeros32(MAX_FRAME_LEN + MAX_LPC_ORDER)
        var exc_mask = CNG_BUF_MASK_MAX
        while exc_mask > ln:
            exc_mask = exc_mask >> 1
        var seed = ch.cng.rand_seed
        for i in range(ln):
            seed = next_rand(seed)
            var idx = Int((seed >> 24) & Int32(exc_mask))
            cng_sig_q14[MAX_LPC_ORDER + i] = ch.cng.exc_buf_q14[idx]
        ch.cng.rand_seed = seed

        var a_q12 = nlsf_to_a(ch.cng.smth_nlsf_q15, order)

        for i in range(MAX_LPC_ORDER):
            cng_sig_q14[i] = ch.cng.synth_state[i]
        for i in range(ln):
            var base = MAX_LPC_ORDER + i
            var pred_q10 = Int32(order) >> 1
            for j in range(order):
                pred_q10 = smlawb(pred_q10, cng_sig_q14[base - 1 - j], a_q12[j])
            cng_sig_q14[base] = sat_add32(cng_sig_q14[base], lshift_sat32(pred_q10, 4))
            var sample = sat16(rshift_round(smulww(cng_sig_q14[base], gain_q10), 8))
            frame[i] = sat16(frame[i] + sample)
        for i in range(MAX_LPC_ORDER):
            ch.cng.synth_state[i] = cng_sig_q14[ln + i]
    else:
        for i in range(order):
            ch.cng.synth_state[i] = 0
