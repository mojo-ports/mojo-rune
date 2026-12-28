# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/silk/nlsf_lpc.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 6716 4.2.7.5 NLSF dequantization, stabilization, NLSF-to-LPC conversion and LPC filters.

Deviations: Rust slices become (list, offset) pairs where the Rust code slices into a larger array.
`NlsfCodebook` is `NlsfCodebook` from `silk/tables.mojo`; `i16` values are `Int32`.
"""

from rune_audio.opus.silk.arith import (
    MAX_LPC_ORDER,
    clz32,
    inverse32_varq,
    rshift_round,
    rshift_round64,
    sat16,
    shl,
    smlabb,
    smlawb,
    smmul,
    smulbb,
    smulww,
    sqrt_approx,
    i16t,
    tdiv32,
    wrap_abs32,
    zeros32,
)
from rune_audio.opus.silk.tables import NlsfCodebook, tbl_lsf_cos_tab_q12

comptime NLSF_W_Q: Int32 = 2
comptime NLSF_QUANT_MAX_AMPLITUDE: Int32 = 4
comptime NLSF_QUANT_LEVEL_ADJ_Q10: Int32 = 102
comptime MAX_STABILIZE_LOOPS: Int = 20
comptime POLY_QA: Int32 = 16
comptime INV_GAIN_QA: Int32 = 24
comptime A_LIMIT_Q24: Int32 = 16773022
comptime MIN_INV_PRED_GAIN_Q30: Int32 = 107374
comptime SC_BASE_Q16: Int32 = 65470
comptime MAX_LPC_SCALE_ITERS: Int = 10
comptime MAX_LPC_STABILIZE_ITERS: Int = 16


def ordering16() -> List[Int]:
    return [0, 15, 8, 7, 4, 11, 12, 3, 2, 13, 10, 5, 6, 9, 14, 1]


def ordering10() -> List[Int]:
    return [0, 9, 6, 3, 4, 5, 8, 1, 2, 7]


def sat_sub32(a: Int32, b: Int32) -> Int32:
    """Rust `i32::saturating_sub`."""
    var r = Int64(a) - Int64(b)
    if r > 2147483647:
        return 2147483647
    if r < -2147483648:
        return -2147483648
    return Int32(r)


def nlsf_unpack(cb: NlsfCodebook, cb1_index: Int) -> Tuple[List[Int], List[Int32]]:
    """Returns (ec_ix[16] (row offsets into cb.ec_icdf), pred_q8[16])."""
    var order = cb.order
    var stride = Int(2 * NLSF_QUANT_MAX_AMPLITUDE + 1)
    var ec_ix = List[Int]()
    var pred_q8 = zeros32(16)
    for _ in range(16):
        ec_ix.append(0)
    var sel_base = cb1_index * (order // 2)
    var i = 0
    while i < order:
        var entry = Int(cb.ec_sel[sel_base + i // 2])
        ec_ix[i] = ((entry >> 1) & 7) * stride
        pred_q8[i] = Int32(cb.pred_q8[i + (entry & 1) * (order - 1)])
        ec_ix[i + 1] = ((entry >> 5) & 7) * stride
        pred_q8[i + 1] = Int32(cb.pred_q8[i + ((entry >> 4) & 1) * (order - 1) + 1])
        i += 2
    return (ec_ix^, pred_q8^)


def nlsf_decode(nlsf_indices: List[Int32], cb: NlsfCodebook) -> List[Int32]:
    """Decodes and stabilizes a Q15 NLSF vector (`nlsf_q15[0:order]`, zero padded to 16)."""
    var order = cb.order
    var cb1_index = Int(nlsf_indices[0])
    var nlsf_q15 = zeros32(16)
    for i in range(order):
        nlsf_q15[i] = Int32(cb.cb1_nlsf_q8[cb1_index * order + i]) << 7

    var unpacked = nlsf_unpack(cb, cb1_index)
    var pred_q8 = unpacked[1].copy()

    var res_q10 = zeros32(16)
    residual_dequant(res_q10, nlsf_indices, 1, pred_q8, order, Int32(cb.quant_step_size_q16))

    var weights_qw = zeros32(16)
    laroia_weights(weights_qw, order, nlsf_q15)

    for i in range(order):
        var w_q9 = sqrt_approx(shl(weights_qw[i], 18 - NLSF_W_Q))
        if w_q9 < 1:
            w_q9 = 1
        var val = nlsf_q15[i] + tdiv32(shl(res_q10[i], 14), w_q9)
        if val < 0:
            val = 0
        if val > 32767:
            val = 32767
        nlsf_q15[i] = val

    var delta_min = List[Int32]()
    for v in cb.delta_min_q15:
        delta_min.append(Int32(v))
    nlsf_stabilize(nlsf_q15, order, delta_min)
    return nlsf_q15^


def residual_dequant(
    mut out: List[Int32],
    indices: List[Int32],
    idx_off: Int,
    pred_coef_q8: List[Int32],
    n: Int,
    quant_step_size_q16: Int32,
):
    var prev_q10: Int32 = 0
    var i = n - 1
    while i >= 0:
        var pred_q10 = smulbb(prev_q10, pred_coef_q8[i]) >> 8
        var val = shl(indices[idx_off + i], 10)
        if val > 0:
            val -= NLSF_QUANT_LEVEL_ADJ_Q10
        elif val < 0:
            val += NLSF_QUANT_LEVEL_ADJ_Q10
        prev_q10 = smlawb(pred_q10, val, quant_step_size_q16)
        out[i] = i16t(prev_q10)
        i -= 1


def laroia_weights(mut out: List[Int32], d: Int, nlsf_q15: List[Int32]):
    var num: Int32 = 1 << (15 + 2)
    var cap: Int32 = 32767
    var d0 = nlsf_q15[0]
    if d0 < 1:
        d0 = 1
    var diff0 = nlsf_q15[1] - nlsf_q15[0]
    if diff0 < 1:
        diff0 = 1
    var prev = tdiv32(num, diff0)
    out[0] = min(tdiv32(num, d0) + prev, cap)

    var k = 1
    while k < d - 1:
        var dk = nlsf_q15[k + 1] - nlsf_q15[k]
        if dk < 1:
            dk = 1
        var cur = tdiv32(num, dk)
        out[k] = min(cur + prev, cap)
        var dk2 = nlsf_q15[k + 2] - nlsf_q15[k + 1]
        if dk2 < 1:
            dk2 = 1
        prev = tdiv32(num, dk2)
        out[k + 1] = min(cur + prev, cap)
        k += 2

    var dl = (Int32(1) << 15) - nlsf_q15[d - 1]
    if dl < 1:
        dl = 1
    var last = tdiv32(num, dl)
    out[d - 1] = min(last + prev, cap)


def nlsf_stabilize(mut nlsf: List[Int32], n: Int, delta_min: List[Int32]):
    """Enforces minimum spacing `delta_min` between consecutive Q15 NLSFs (RFC 8251 section 7)."""
    for _ in range(MAX_STABILIZE_LOOPS):
        var min_diff = nlsf[0] - delta_min[0]
        var idx = 0
        for i in range(1, n):
            var diff = nlsf[i] - (nlsf[i - 1] + delta_min[i])
            if diff < min_diff:
                min_diff = diff
                idx = i
        var tail_diff = (Int32(1) << 15) - (nlsf[n - 1] + delta_min[n])
        if tail_diff < min_diff:
            min_diff = tail_diff
            idx = n
        if min_diff >= 0:
            return

        if idx == 0:
            nlsf[0] = delta_min[0]
        elif idx == n:
            nlsf[n - 1] = (Int32(1) << 15) - delta_min[n]
        else:
            var half_gap = delta_min[idx] >> 1
            var min_center = half_gap
            for j in range(idx):
                min_center += delta_min[j]
            var max_center = (Int32(1) << 15) - half_gap
            for j in range(idx + 1, n + 1):
                max_center -= delta_min[j]
            var mid = rshift_round(nlsf[idx - 1] + nlsf[idx], 1)
            var center = mid
            if center < min_center:
                center = min_center
            if center > max_center:
                center = max_center
            nlsf[idx - 1] = i16t(center - half_gap)
            nlsf[idx] = i16t(nlsf[idx - 1] + delta_min[idx])

    # Fallback when iterative separation does not converge (RFC 8251 section 7).
    # Insertion sort (Rust sort_unstable on i16).
    for i in range(1, n):
        var v = nlsf[i]
        var j = i - 1
        while j >= 0 and nlsf[j] > v:
            nlsf[j + 1] = nlsf[j]
            j -= 1
        nlsf[j + 1] = v
    if nlsf[0] < delta_min[0]:
        nlsf[0] = delta_min[0]
    for i in range(1, n):
        var floor = sat16(nlsf[i - 1] + delta_min[i])
        if nlsf[i] < floor:
            nlsf[i] = floor
    var top = (Int32(1) << 15) - delta_min[n]
    if nlsf[n - 1] > top:
        nlsf[n - 1] = top
    var i = n - 2
    while i >= 0:
        var ceil = nlsf[i + 1] - delta_min[i + 1]
        if nlsf[i] > ceil:
            nlsf[i] = ceil
        i -= 1


def bwexpander(mut ar: List[Int32], n: Int, chirp_in: Int32):
    """Progressive chirp bandwidth expansion on the Q12 coefficients `ar[0:n]` (i16 truncation)."""
    if n <= 0:
        return
    var chirp_q16 = chirp_in
    var chirp_m1 = chirp_q16 - (1 << 16)
    for i in range(n - 1):
        ar[i] = i16t(rshift_round(chirp_q16 * ar[i], 16))
        chirp_q16 += rshift_round(chirp_q16 * chirp_m1, 16)
    ar[n - 1] = i16t(rshift_round(chirp_q16 * ar[n - 1], 16))


def bwexpander_32(mut ar: List[Int32], n: Int, chirp_in: Int32):
    if n <= 0:
        return
    var chirp_q16 = chirp_in
    var chirp_m1 = chirp_q16 - (1 << 16)
    for i in range(n - 1):
        ar[i] = smulww(chirp_q16, ar[i])
        chirp_q16 += rshift_round(chirp_q16 * chirp_m1, 16)
    ar[n - 1] = smulww(chirp_q16, ar[n - 1])


def lpc_inverse_pred_gain(a_q12: List[Int32], order: Int) -> Int32:
    """Inverse prediction power gain in Q30 by step-down recursion; `0` if unstable (RFC 8251 6)."""
    # rows[cur * 16 + k]
    var rows = zeros32(32)
    var cur = order & 1
    var dc_resp: Int32 = 0
    for k in range(order):
        var a = a_q12[k]
        dc_resp += a
        rows[cur * 16 + k] = shl(a, INV_GAIN_QA - 12)
    if dc_resp >= 4096:
        return 0

    var inv_gain_q30: Int32 = 1 << 30
    var k = order - 1
    while k >= 1:
        var a_last = rows[cur * 16 + k]
        if a_last > A_LIMIT_Q24 or a_last < -A_LIMIT_Q24:
            return 0
        var rc_q31 = -shl(a_last, 31 - INV_GAIN_QA)
        var rc_mult1_q30 = (Int32(1) << 30) - smmul(rc_q31, rc_q31)
        var mult2_q = 32 - clz32(wrap_abs32(rc_mult1_q30))
        var rc_mult2 = inverse32_varq(rc_mult1_q30, mult2_q + 30)
        inv_gain_q30 = shl(smmul(inv_gain_q30, rc_mult1_q30), 2)

        var old = cur
        cur = k & 1
        for n in range(k):
            var cross64 = rshift_round64(Int64(rows[old * 16 + k - n - 1]) * Int64(rc_q31), 31)
            var cross = Int32(cross64)
            var tmp = sat_sub32(rows[old * 16 + n], cross)
            var scaled = rshift_round64(Int64(tmp) * Int64(rc_mult2), mult2_q)
            if scaled > 2147483647 or scaled < -2147483648:
                return 0
            rows[cur * 16 + n] = Int32(scaled)
        k -= 1

    var a0 = rows[cur * 16]
    if a0 > A_LIMIT_Q24 or a0 < -A_LIMIT_Q24:
        return 0
    var rc_q31 = -shl(a0, 31 - INV_GAIN_QA)
    var rc_mult1_q30 = (Int32(1) << 30) - smmul(rc_q31, rc_q31)
    return shl(smmul(inv_gain_q30, rc_mult1_q30), 2)


def find_poly(mut out: List[Int32], c_lsf: List[Int32], c_off: Int, half: Int):
    out[0] = shl(1, POLY_QA)
    out[1] = -c_lsf[c_off]
    for k in range(1, half):
        var ftmp = c_lsf[c_off + 2 * k]
        var prod_k = Int32(rshift_round64(Int64(ftmp) * Int64(out[k]), POLY_QA))
        out[k + 1] = shl(out[k - 1], 1) - prod_k
        for n in range(k, 1, -1):
            var prod = Int32(rshift_round64(Int64(ftmp) * Int64(out[n - 1]), POLY_QA))
            out[n] = out[n] + (out[n - 2] - prod)
        out[1] = out[1] - ftmp


def nlsf_to_a(nlsf: List[Int32], order: Int) -> List[Int32]:
    """Converts Q15 NLSFs (`nlsf[0:order]`) to stable Q12 LPC coefficients (16 entries)."""
    var ordering = ordering10()
    if order == 16:
        ordering = ordering16()
    var cos_tab = tbl_lsf_cos_tab_q12()
    var cos_lsf = zeros32(16)
    for k in range(order):
        var val = nlsf[k]
        if val < 0:
            val = 0
        var f_int = val >> 8
        if f_int > 127:
            f_int = 127
        var f_frac = val - (f_int << 8)
        var c0 = Int32(cos_tab[Int(f_int)])
        var delta = Int32(cos_tab[Int(f_int) + 1]) - c0
        cos_lsf[ordering[k]] = rshift_round(shl(c0, 8) + delta * f_frac, 20 - POLY_QA)

    var half = order // 2
    var p_poly = zeros32(9)
    var q_poly = zeros32(9)
    find_poly(p_poly, cos_lsf, 0, half)
    find_poly(q_poly, cos_lsf, 1, half)

    var a32 = zeros32(16)
    for k in range(half):
        var p_tmp = p_poly[k + 1] + p_poly[k]
        var q_tmp = q_poly[k + 1] - q_poly[k]
        a32[k] = (-q_tmp) - p_tmp
        a32[order - k - 1] = q_tmp - p_tmp

    var shift: Int32 = POLY_QA + 1 - 12
    var scaled_down = False
    for _ in range(MAX_LPC_SCALE_ITERS):
        var max_abs: Int32 = 0
        var max_idx = 0
        for k in range(order):
            var av = wrap_abs32(a32[k])
            if av > max_abs:
                max_abs = av
                max_idx = k
        var max_q12 = rshift_round(max_abs, shift)
        if max_q12 <= 32767:
            scaled_down = True
            break
        var capped = max_q12
        if capped > 163838:
            capped = 163838
        var denom = (capped * Int32(max_idx + 1)) >> 2
        if denom < 1:
            denom = 1
        var sc_q16 = SC_BASE_Q16 - tdiv32(shl(capped - 32767, 14), denom)
        bwexpander_32(a32, order, sc_q16)

    var a_q12 = zeros32(16)
    if scaled_down:
        for k in range(order):
            a_q12[k] = i16t(rshift_round(a32[k], shift))
    else:
        for k in range(order):
            a_q12[k] = sat16(rshift_round(a32[k], shift))
            a32[k] = shl(a_q12[k], shift)

    for it in range(MAX_LPC_STABILIZE_ITERS):
        if lpc_inverse_pred_gain(a_q12, order) >= MIN_INV_PRED_GAIN_Q30:
            break
        bwexpander_32(a32, order, 65536 - shl(2, Int32(it)))
        for k in range(order):
            a_q12[k] = i16t(rshift_round(a32[k], shift))
    return a_q12^


def lpc_analysis_filter(
    mut out: List[Int32],
    out_off: Int,
    out_len: Int,
    input: List[Int32],
    in_off: Int,
    b: List[Int32],
    order: Int,
):
    """Q12 LPC whitening filter on `out[out_off : out_off+out_len]` from `input[in_off ...]`.

    `out[ix] = input[ix] - sum(b[j] * input[ix - 1 - j])` for `ix >= order`; the first `order` outputs
    are zeroed (Rust `lpc_analysis_filter`).
    """
    for ix in range(order, out_len):
        var acc = smulbb(input[in_off + ix - 1], b[0])
        for j in range(1, order):
            acc = smlabb(acc, input[in_off + ix - 1 - j], b[j])
        var residual = shl(input[in_off + ix], 12) - acc
        out[out_off + ix] = sat16(rshift_round(residual, 12))
    for i in range(order):
        out[out_off + i] = 0
