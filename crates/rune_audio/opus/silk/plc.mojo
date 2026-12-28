# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/silk/plc.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 6716 / libopus SILK packet loss concealment (PLC) and frame-boundary gluing.

Deviation: `frame` is a list holding exactly `frame_len` samples (Rust slices it by length).
"""

from rune_audio.opus.silk.arith import (
    LTP_ORDER,
    MAX_FRAME_LEN,
    MAX_LPC_ORDER,
    MAX_SUBFRAME_LEN,
    TYPE_VOICED,
    clz32,
    inverse32_varq,
    next_rand,
    rshift_round,
    sat16,
    shl,
    smlawb,
    smulbb,
    smulwb,
    smulww,
    sqrt_approx,
    sum_sqr_shift,
    i16t,
    tdiv32,
    zeros32,
)
from rune_audio.opus.silk.nlsf_lpc import bwexpander, lpc_analysis_filter, lpc_inverse_pred_gain
from rune_audio.opus.silk.state import ChannelState, FrameControl

comptime MAX_PITCH_LAG_MS: Int = 18
comptime RAND_BUF_SIZE: Int = 128
comptime RAND_BUF_MASK: Int32 = 127
comptime BWE_COEF_Q16: Int32 = 64881
comptime V_PITCH_GAIN_START_MIN_Q14: Int32 = 11469
comptime V_PITCH_GAIN_START_MAX_Q14: Int32 = 15565
comptime LOG2_INV_LPC_GAIN_HIGH_THRES: Int32 = 3
comptime LOG2_INV_LPC_GAIN_LOW_THRES: Int32 = 8
comptime PITCH_DRIFT_FAC_Q16: Int32 = 655


def plc_reset(mut ch: ChannelState):
    ch.plc.pitch_l_q8 = shl(Int32(ch.frame_len), 7)
    ch.plc.prev_gain_q16 = List[Int32]()
    ch.plc.prev_gain_q16.append(1 << 16)
    ch.plc.prev_gain_q16.append(1 << 16)
    ch.plc.subfr_len = 20
    ch.plc.nb_subfr = 2


def plc_process(mut ch: ChannelState, mut ctrl: FrameControl, mut frame: List[Int32], lost: Bool):
    if ch.fs_khz != ch.plc.fs_khz:
        plc_reset(ch)
        ch.plc.fs_khz = ch.fs_khz
    if lost:
        plc_conceal(ch, ctrl, frame)
        var c = ch.loss_cnt + 1
        if c < ch.loss_cnt:
            c = 2147483647
        ch.loss_cnt = c
    else:
        plc_update(ch, ctrl)


def plc_update(mut ch: ChannelState, ctrl: FrameControl):
    ch.prev_signal_type = ch.indices.signal_type
    if ch.indices.signal_type == TYPE_VOICED:
        var ltp_gain_q14: Int32 = 0
        var nb = ch.nb_subfr
        var last_pitch = ctrl.pitch_l[nb - 1]
        for j in range(nb):
            if Int32(j * ch.subfr_len) >= last_pitch:
                break
            var sf = nb - 1 - j
            var row = sf * LTP_ORDER
            var sum: Int32 = 0
            for i in range(LTP_ORDER):
                sum += ctrl.ltp_coef_q14[row + i]
            if sum > ltp_gain_q14:
                ltp_gain_q14 = sum
                for i in range(LTP_ORDER):
                    ch.plc.ltp_coef_q14[i] = ctrl.ltp_coef_q14[row + i]
                ch.plc.pitch_l_q8 = shl(ctrl.pitch_l[sf], 8)

        for i in range(LTP_ORDER):
            ch.plc.ltp_coef_q14[i] = 0
        ch.plc.ltp_coef_q14[LTP_ORDER // 2] = i16t(ltp_gain_q14)

        var denom = ltp_gain_q14
        if denom < 1:
            denom = 1
        if ltp_gain_q14 < V_PITCH_GAIN_START_MIN_Q14:
            # Widen before shifting (see upstream comment): 64-bit product, then truncate to i16.
            var scale_q10 = tdiv32(shl(V_PITCH_GAIN_START_MIN_Q14, 10), denom)
            for i in range(LTP_ORDER):
                var v = (Int64(ch.plc.ltp_coef_q14[i]) * Int64(scale_q10)) >> 10
                ch.plc.ltp_coef_q14[i] = i16t(Int32(v))
        elif ltp_gain_q14 > V_PITCH_GAIN_START_MAX_Q14:
            var scale_q14 = tdiv32(shl(V_PITCH_GAIN_START_MAX_Q14, 14), denom)
            for i in range(LTP_ORDER):
                var v = (Int64(ch.plc.ltp_coef_q14[i]) * Int64(scale_q14)) >> 14
                ch.plc.ltp_coef_q14[i] = i16t(Int32(v))
    else:
        ch.plc.pitch_l_q8 = shl(Int32(ch.fs_khz * MAX_PITCH_LAG_MS), 8)
        for i in range(LTP_ORDER):
            ch.plc.ltp_coef_q14[i] = 0

    var order = ch.lpc_order
    for i in range(order):
        ch.plc.prev_lpc_q12[i] = ctrl.pred_coef_q12[16 + i]
    ch.plc.prev_ltp_scale_q14 = i16t(ctrl.ltp_scale_q14)
    ch.plc.prev_gain_q16[0] = ctrl.gains_q16[ch.nb_subfr - 2]
    ch.plc.prev_gain_q16[1] = ctrl.gains_q16[ch.nb_subfr - 1]
    ch.plc.subfr_len = ch.subfr_len
    ch.plc.nb_subfr = ch.nb_subfr


def plc_conceal(mut ch: ChannelState, mut ctrl: FrameControl, mut frame: List[Int32]):
    var exc_buf = zeros32(2 * MAX_SUBFRAME_LEN)
    var s_ltp = zeros32(MAX_FRAME_LEN)
    var s_ltp_q14 = zeros32(2 * MAX_FRAME_LEN)
    var prev_gain_q10 = List[Int32]()
    prev_gain_q10.append(ch.plc.prev_gain_q16[0] >> 6)
    prev_gain_q10.append(ch.plc.prev_gain_q16[1] >> 6)

    if ch.first_frame_after_reset:
        for i in range(MAX_LPC_ORDER):
            ch.plc.prev_lpc_q12[i] = 0

    var plc_sf_len = ch.plc.subfr_len
    var plc_nb_sf = ch.plc.nb_subfr
    for k in range(2):
        var src_off = (k + plc_nb_sf - 2) * plc_sf_len
        var dst_off = k * plc_sf_len
        for i in range(plc_sf_len):
            exc_buf[dst_off + i] = sat16(smulww(ch.exc_q14[src_off + i], prev_gain_q10[k]) >> 8)

    var e1s1 = sum_sqr_shift(exc_buf, 0, plc_sf_len)
    var e2s2 = sum_sqr_shift(exc_buf, plc_sf_len, plc_sf_len)
    var e1 = e1s1[0]
    var s1 = e1s1[1]
    var e2 = e2s2[0]
    var s2 = e2s2[1]
    var sh2 = s2
    if sh2 > 31:
        sh2 = 31
    var sh1 = s1
    if sh1 > 31:
        sh1 = 31
    var rand_off: Int
    if (e1 >> sh2) < (e2 >> sh1):
        rand_off = (plc_nb_sf - 1) * plc_sf_len - RAND_BUF_SIZE
    else:
        rand_off = plc_nb_sf * plc_sf_len - RAND_BUF_SIZE
    if rand_off < 0:
        rand_off = 0

    var att_idx = 0
    if ch.loss_cnt >= 1:
        att_idx = 1
    var harm_att = List[Int32]()
    harm_att.append(32440)
    harm_att.append(31130)
    var harm_gain_q15 = harm_att[att_idx]
    var rand_gain_q15: Int32
    if ch.prev_signal_type == TYPE_VOICED:
        rand_gain_q15 = 31130 if att_idx == 0 else 26214
    else:
        rand_gain_q15 = 32440 if att_idx == 0 else 29491

    var order = ch.lpc_order
    bwexpander(ch.plc.prev_lpc_q12, order, BWE_COEF_Q16)
    var a_q12 = ch.plc.prev_lpc_q12.copy()

    var rand_scale_q14 = ch.plc.rand_scale_q14
    if ch.loss_cnt == 0:
        rand_scale_q14 = 1 << 14
        if ch.prev_signal_type == TYPE_VOICED:
            for i in range(LTP_ORDER):
                rand_scale_q14 = i16t(rand_scale_q14 - ch.plc.ltp_coef_q14[i])
            if rand_scale_q14 < 3277:
                rand_scale_q14 = 3277
            rand_scale_q14 = i16t(smulbb(rand_scale_q14, ch.plc.prev_ltp_scale_q14) >> 14)
        else:
            var inv_gain_q30 = lpc_inverse_pred_gain(a_q12, order)
            var lo = (Int32(1) << 30) >> LOG2_INV_LPC_GAIN_LOW_THRES
            var hi = (Int32(1) << 30) >> LOG2_INV_LPC_GAIN_HIGH_THRES
            var clamped = inv_gain_q30
            if clamped < lo:
                clamped = lo
            if clamped > hi:
                clamped = hi
            var down_q30 = shl(clamped, LOG2_INV_LPC_GAIN_HIGH_THRES)
            rand_gain_q15 = smulwb(down_q30, rand_gain_q15) >> 14

    var rand_seed = ch.plc.rand_seed
    var max_lag = ch.fs_khz * MAX_PITCH_LAG_MS
    var min_lag = ch.fs_khz * 2
    var lag = clamp_lag(rshift_round(ch.plc.pitch_l_q8, 8), min_lag, max_lag)
    var buf_idx = ch.ltp_mem_len

    var idx = ch.ltp_mem_len - lag - order - LTP_ORDER // 2
    var ln = ch.ltp_mem_len - idx
    lpc_analysis_filter(s_ltp, idx, ln, ch.out_buf, idx, a_q12, order)

    var inv_gain_q30 = inverse32_varq(ch.plc.prev_gain_q16[1], 46)
    var cap = Int32(2147483647) >> 1
    if inv_gain_q30 > cap:
        inv_gain_q30 = cap
    for i in range(idx + order, ch.ltp_mem_len):
        s_ltp_q14[i] = smulwb(inv_gain_q30, s_ltp[i])

    for _ in range(ch.nb_subfr):
        var pred_base = buf_idx - lag + LTP_ORDER // 2
        for i in range(ch.subfr_len):
            var off = pred_base + i
            var ltp_q12: Int32 = 2
            for t in range(LTP_ORDER):
                ltp_q12 = smlawb(ltp_q12, s_ltp_q14[off - t], ch.plc.ltp_coef_q14[t])
            rand_seed = next_rand(rand_seed)
            var ridx = Int((rand_seed >> 25) & RAND_BUF_MASK)
            var exc = smlawb(ltp_q12, ch.exc_q14[rand_off + ridx], rand_scale_q14)
            s_ltp_q14[buf_idx] = shl(exc, 2)
            buf_idx += 1

        for t in range(LTP_ORDER):
            ch.plc.ltp_coef_q14[t] = i16t((smulbb(harm_gain_q15, ch.plc.ltp_coef_q14[t])) >> 15)
        rand_scale_q14 = i16t(smulbb(rand_scale_q14, rand_gain_q15) >> 15)

        var pl = smlawb(ch.plc.pitch_l_q8, ch.plc.pitch_l_q8, PITCH_DRIFT_FAC_Q16)
        var cap_pl = shl(Int32(max_lag), 8)
        if pl > cap_pl:
            pl = cap_pl
        ch.plc.pitch_l_q8 = pl
        lag = clamp_lag(rshift_round(ch.plc.pitch_l_q8, 8), min_lag, max_lag)

    var lpc_off = ch.ltp_mem_len - MAX_LPC_ORDER
    for i in range(MAX_LPC_ORDER):
        s_ltp_q14[lpc_off + i] = ch.s_lpc_q14_buf[i]
    for i in range(len(frame)):
        var base = lpc_off + MAX_LPC_ORDER + i
        var pred_q10 = Int32(order) >> 1
        for j in range(order):
            pred_q10 = smlawb(pred_q10, s_ltp_q14[base - 1 - j], a_q12[j])
        s_ltp_q14[base] = s_ltp_q14[base] + shl(pred_q10, 4)
        frame[i] = sat16(rshift_round(smulww(s_ltp_q14[base], prev_gain_q10[1]), 8))
    var fl = ch.frame_len
    for i in range(MAX_LPC_ORDER):
        ch.s_lpc_q14_buf[i] = s_ltp_q14[lpc_off + fl + i]

    ch.plc.rand_seed = rand_seed
    ch.plc.rand_scale_q14 = rand_scale_q14
    for i in range(len(ctrl.pitch_l)):
        ctrl.pitch_l[i] = Int32(lag)


def clamp_lag(v: Int32, lo: Int, hi: Int) -> Int:
    var x = v
    if x < Int32(lo):
        x = Int32(lo)
    if x > Int32(hi):
        x = Int32(hi)
    return Int(x)


def plc_glue_frames(mut ch: ChannelState, mut frame: List[Int32]):
    """Fades the first good frame after a loss up from the concealed frame's energy level."""
    var n = len(frame)
    if ch.loss_cnt != 0:
        var es = sum_sqr_shift(frame, 0, n)
        ch.plc.conc_energy = es[0]
        ch.plc.conc_energy_shift = es[1]
        ch.plc.last_frame_lost = True
        return

    if ch.plc.last_frame_lost:
        var es = sum_sqr_shift(frame, 0, n)
        var energy = es[0]
        var shift = es[1]
        if shift > ch.plc.conc_energy_shift:
            var sh = shift - ch.plc.conc_energy_shift
            if sh > 31:
                sh = 31
            ch.plc.conc_energy = ch.plc.conc_energy >> sh
        elif shift < ch.plc.conc_energy_shift:
            var sh = ch.plc.conc_energy_shift - shift
            if sh > 31:
                sh = 31
            energy = energy >> sh
        if energy > ch.plc.conc_energy:
            var lz = clz32(ch.plc.conc_energy) - 1
            if lz < 0:
                lz = 0
            ch.plc.conc_energy = shl(ch.plc.conc_energy, lz)
            var esh = 24 - lz
            if esh < 0:
                esh = 0
            if esh > 31:
                esh = 31
            energy = energy >> esh
            var den = energy
            if den < 1:
                den = 1
            var frac_q24 = tdiv32(ch.plc.conc_energy, den)
            var gain_q16 = shl(sqrt_approx(frac_q24), 4)
            var slope_q16 = shl(tdiv32((Int32(1) << 16) - gain_q16, Int32(n)), 2)
            for i in range(n):
                frame[i] = i16t(smulwb(gain_q16, frame[i]))
                gain_q16 += slope_q16
                if gain_q16 > (Int32(1) << 16):
                    break
    ch.plc.last_frame_lost = False
