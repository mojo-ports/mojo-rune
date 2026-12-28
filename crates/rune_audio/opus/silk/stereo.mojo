# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/silk/stereo.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 6716 4.2.7.2 stereo mid-side predictor decoding and MS-to-LR unmixing.

Deviation: the `mid` and `side` buffers are `List[Int32]` (i16 samples) indexed exactly as in Rust.
"""

from rune_audio.opus.range import RangeDecoder
from rune_audio.opus.silk.arith import rshift_round, sat16, smlabb, smlawb, smulbb, smulwb, tdiv32
from rune_audio.opus.silk.state import StereoState
from rune_audio.opus.silk.tables import (
    tbl_stereo_only_code_mid_icdf,
    tbl_stereo_pred_joint_icdf,
    tbl_stereo_pred_quant_q13,
    tbl_uniform3_icdf,
    tbl_uniform5_icdf,
)

comptime STEREO_INTERP_MS: Int = 8
comptime STEP_SCALE_Q16: Int32 = 6554


def decode_pred(mut rd: RangeDecoder, mut pred_q13: List[Int32]):
    """Decodes the two Q13 mid-side prediction weights into `pred_q13[0..2]`."""
    var joint = Int(rd.dec_icdf_span(tbl_stereo_pred_joint_icdf(), 0, 25, 8))
    var coarse = List[Int](capacity=2)
    coarse.append(joint // 5)
    coarse.append(joint % 5)
    var mid_fine = List[Int32](capacity=4)
    var u3 = tbl_uniform3_icdf()
    var u5 = tbl_uniform5_icdf()
    for _ in range(2):
        mid_fine.append(Int32(rd.dec_icdf_span(u3, 0, 3, 8)))
        mid_fine.append(Int32(rd.dec_icdf_span(u5, 0, 5, 8)))

    var quant = tbl_stereo_pred_quant_q13()
    for ch in range(2):
        var base_idx = 3 * coarse[ch] + Int(mid_fine[ch * 2])
        var low = Int32(quant[base_idx])
        var high = Int32(quant[base_idx + 1])
        var step = smulwb(high - low, STEP_SCALE_Q16)
        pred_q13[ch] = smlabb(low, step, 2 * mid_fine[ch * 2 + 1] + 1)
    pred_q13[0] = pred_q13[0] - pred_q13[1]


def decode_mid_only(mut rd: RangeDecoder) -> Bool:
    return rd.dec_icdf_span(tbl_stereo_only_code_mid_icdf(), 0, 2, 8) != 0


def predict_side(mid: List[Int32], cur_side: Int32, n: Int, p0: Int32, p1: Int32) -> Int32:
    var m0 = mid[n]
    var m1 = mid[n + 1]
    var m2 = mid[n + 2]
    var smooth_q11 = (m0 + m2 + (m1 << 1)) << 9
    var s = smlawb(cur_side << 8, smooth_q11, p0)
    s = smlawb(s, m1 << 11, p1)
    return sat16(rshift_round(s, 8))


def ms_to_lr(
    mut state: StereoState,
    mut mid: List[Int32],
    mut side: List[Int32],
    pred_q13: List[Int32],
    fs_khz: Int,
    frame_len: Int,
):
    """Converts mid/side buffers (frame at index 2..) in place into left (`mid`) and right (`side`)."""
    for i in range(2):
        mid[i] = state.s_mid[i]
        side[i] = state.s_side[i]
    for i in range(2):
        state.s_mid[i] = mid[frame_len + i]
        state.s_side[i] = side[frame_len + i]

    var interp_len = STEREO_INTERP_MS * fs_khz
    var denom_q16 = tdiv32(Int32(1) << 16, Int32(interp_len))
    var p0 = state.pred_prev_q13[0]
    var p1 = state.pred_prev_q13[1]
    var d0 = rshift_round(smulbb(pred_q13[0] - p0, denom_q16), 16)
    var d1 = rshift_round(smulbb(pred_q13[1] - p1, denom_q16), 16)

    for n in range(interp_len):
        p0 += d0
        p1 += d1
        side[n + 1] = predict_side(mid, side[n + 1], n, p0, p1)
    for n in range(interp_len, frame_len):
        side[n + 1] = predict_side(mid, side[n + 1], n, pred_q13[0], pred_q13[1])

    state.pred_prev_q13[0] = Int32(Int16(pred_q13[0]))
    state.pred_prev_q13[1] = Int32(Int16(pred_q13[1]))

    for n in range(frame_len):
        var m = mid[n + 1]
        var s = side[n + 1]
        mid[n + 1] = sat16(m + s)
        side[n + 1] = sat16(m - s)
