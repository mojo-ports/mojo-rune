# Mojo driver for the SILK tables/math/resample/NLSF golden. Prints the same lines as the Rust printer
# (build_rust.py); diff the two outputs. Run: pixi run mojo run --Werror --fp-mode contract=off
#   -I crates -I port crates/rune_audio/golden/opus_silk_tables/golden_silk_tables.mojo
from rune_audio.opus.silk.arith import (
    clz32,
    clz_frac,
    lshift_sat32,
    next_rand,
    rshift_round,
    rshift_round64,
    sat16,
    shl,
    smlabb,
    smlaww,
    smlawb,
    smmul,
    smulbb,
    smultt,
    smulwb,
    smulww,
    div32_varq,
    inverse32_varq,
    log2lin,
    sqrt_approx,
    sum_sqr_shift,
    zeros32,
)
from rune_audio.opus.silk.nlsf_lpc import (
    bwexpander,
    bwexpander_32,
    find_poly,
    laroia_weights,
    lpc_analysis_filter,
    lpc_inverse_pred_gain,
    nlsf_decode,
    nlsf_stabilize,
    nlsf_to_a,
    nlsf_unpack,
)
from rune_audio.opus.silk.resample import Resampler
from rune_audio.opus.silk.tables import (
    NlsfCodebook,
    ltp_gain_icdf_ptr,
    ltp_vq_ptr,
    lbrr_flags_icdf_ptr,
    nlsf_codebook,
    tbl_gain_icdf,
    tbl_delta_gain_icdf,
    tbl_ltp_per_index_icdf,
    tbl_ltp_gain_icdf_0,
    tbl_ltp_gain_icdf_1,
    tbl_ltp_gain_icdf_2,
    tbl_ltp_vq_0,
    tbl_ltp_vq_1,
    tbl_ltp_vq_2,
    tbl_lsf_cos_tab_q12,
    tbl_stereo_pred_quant_q13,
    tbl_stereo_pred_joint_icdf,
    tbl_stereo_only_code_mid_icdf,
    tbl_lbrr_flags_2_icdf,
    tbl_lbrr_flags_3_icdf,
    tbl_lsb_icdf,
    tbl_ltp_scale_icdf,
    tbl_type_offset_vad_icdf,
    tbl_type_offset_no_vad_icdf,
    tbl_nlsf_interp_factor_icdf,
    tbl_quant_offsets_q10,
    tbl_ltp_scales_q14,
    tbl_uniform3_icdf,
    tbl_uniform4_icdf,
    tbl_uniform5_icdf,
    tbl_uniform6_icdf,
    tbl_uniform8_icdf,
    tbl_nlsf_ext_icdf,
    tbl_pitch_lag_icdf,
    tbl_pitch_delta_icdf,
    tbl_pitch_contour_icdf,
    tbl_pitch_contour_nb_icdf,
    tbl_pitch_contour_10ms_icdf,
    tbl_pitch_contour_10ms_nb_icdf,
    tbl_pitch_stage2_10ms,
    tbl_pitch_stage3_10ms,
    tbl_pitch_stage2,
    tbl_pitch_stage3,
    tbl_pulses_per_block_icdf,
    tbl_rate_levels_icdf,
    tbl_shell_code_table_0,
    tbl_shell_code_table_1,
    tbl_shell_code_table_2,
    tbl_shell_code_table_3,
    tbl_shell_code_offsets,
    tbl_sign_icdf,
    tbl_nlsf_cb1_nb_mb_q8,
    tbl_nlsf_cb1_icdf_nb_mb,
    tbl_nlsf_cb2_sel_nb_mb,
    tbl_nlsf_cb2_icdf_nb_mb,
    tbl_nlsf_pred_nb_mb_q8,
    tbl_nlsf_delta_min_nb_mb_q15,
    tbl_nlsf_cb1_wb_q8,
    tbl_nlsf_cb1_icdf_wb,
    tbl_nlsf_cb2_sel_wb,
    tbl_nlsf_cb2_icdf_wb,
    tbl_nlsf_pred_wb_q8,
    tbl_nlsf_delta_min_wb_q15,
)


struct Lcg(Copyable, Movable):
    var s: Int

    def __init__(out self, seed: Int):
        self.s = seed

    def next(mut self) -> Int:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s

    def range(mut self, lo: Int, hi: Int) -> Int:
        return lo + self.next() % (hi - lo + 1)

    def i32full(mut self) -> Int32:
        var v = (self.next() << 1) ^ self.next()
        var u = v & 0xFFFFFFFF
        if u >= 2147483648:
            u -= 4294967296
        return Int32(u)


def s32(x: Int32) -> String:
    return String(Int(x))


def join_i(v: List[Int]) -> String:
    var out = String("")
    for i in range(len(v)):
        if i > 0:
            out += " "
        out += String(v[i])
    return out


def join_u8(v: List[UInt8]) -> String:
    var out = String("")
    for i in range(len(v)):
        if i > 0:
            out += " "
        out += String(Int(v[i]))
    return out


def join_32(v: List[Int32], n: Int) -> String:
    var out = String("")
    for i in range(n):
        if i > 0:
            out += " "
        out += s32(v[i])
    return out


def emit_u8(name: String, v: List[UInt8]):
    print("tbl " + name + " " + String(len(v)) + " " + join_u8(v))


def emit_i(name: String, v: List[Int]):
    print("tbl " + name + " " + String(len(v)) + " " + join_i(v))


def emit_cb(tag: String, cb: NlsfCodebook):
    emit_i(tag + ".order", [cb.order])
    emit_i(tag + ".n_vectors", [cb.n_vectors])
    emit_i(tag + ".quant_step_size_q16", [cb.quant_step_size_q16])
    emit_u8(tag + ".cb1_nlsf_q8", cb.cb1_nlsf_q8)
    emit_u8(tag + ".cb1_icdf", cb.cb1_icdf)
    emit_u8(tag + ".pred_q8", cb.pred_q8)
    emit_u8(tag + ".ec_sel", cb.ec_sel)
    emit_u8(tag + ".ec_icdf", cb.ec_icdf)
    emit_i(tag + ".delta_min_q15", cb.delta_min_q15)


def tables_section():
    emit_i("LSF_COS_TAB_Q12", tbl_lsf_cos_tab_q12())
    emit_u8("GAIN_ICDF", tbl_gain_icdf())
    emit_u8("DELTA_GAIN_ICDF", tbl_delta_gain_icdf())
    emit_u8("LTP_PER_INDEX_ICDF", tbl_ltp_per_index_icdf())
    emit_u8("LTP_GAIN_ICDF_0", tbl_ltp_gain_icdf_0())
    emit_u8("LTP_GAIN_ICDF_1", tbl_ltp_gain_icdf_1())
    emit_u8("LTP_GAIN_ICDF_2", tbl_ltp_gain_icdf_2())
    for p in range(3):
        emit_u8("LTP_GAIN_ICDF_PTRS." + String(p), ltp_gain_icdf_ptr(p))
    emit_i("LTP_VQ_0", tbl_ltp_vq_0())
    emit_i("LTP_VQ_1", tbl_ltp_vq_1())
    emit_i("LTP_VQ_2", tbl_ltp_vq_2())
    for p in range(3):
        emit_i("LTP_VQ_PTRS_Q7." + String(p), ltp_vq_ptr(p))
    emit_i("STEREO_PRED_QUANT_Q13", tbl_stereo_pred_quant_q13())
    emit_u8("STEREO_PRED_JOINT_ICDF", tbl_stereo_pred_joint_icdf())
    emit_u8("STEREO_ONLY_CODE_MID_ICDF", tbl_stereo_only_code_mid_icdf())
    emit_u8("LBRR_FLAGS_2_ICDF", tbl_lbrr_flags_2_icdf())
    emit_u8("LBRR_FLAGS_3_ICDF", tbl_lbrr_flags_3_icdf())
    emit_u8("LBRR_FLAGS_ICDF_PTRS.0", lbrr_flags_icdf_ptr(2))
    emit_u8("LBRR_FLAGS_ICDF_PTRS.1", lbrr_flags_icdf_ptr(3))
    emit_u8("LSB_ICDF", tbl_lsb_icdf())
    emit_u8("LTP_SCALE_ICDF", tbl_ltp_scale_icdf())
    emit_u8("TYPE_OFFSET_VAD_ICDF", tbl_type_offset_vad_icdf())
    emit_u8("TYPE_OFFSET_NO_VAD_ICDF", tbl_type_offset_no_vad_icdf())
    emit_u8("NLSF_INTERP_FACTOR_ICDF", tbl_nlsf_interp_factor_icdf())
    emit_i("QUANT_OFFSETS_Q10", tbl_quant_offsets_q10())
    emit_i("LTP_SCALES_Q14", tbl_ltp_scales_q14())
    emit_u8("UNIFORM3_ICDF", tbl_uniform3_icdf())
    emit_u8("UNIFORM4_ICDF", tbl_uniform4_icdf())
    emit_u8("UNIFORM5_ICDF", tbl_uniform5_icdf())
    emit_u8("UNIFORM6_ICDF", tbl_uniform6_icdf())
    emit_u8("UNIFORM8_ICDF", tbl_uniform8_icdf())
    emit_u8("NLSF_EXT_ICDF", tbl_nlsf_ext_icdf())
    emit_u8("PITCH_LAG_ICDF", tbl_pitch_lag_icdf())
    emit_u8("PITCH_DELTA_ICDF", tbl_pitch_delta_icdf())
    emit_u8("PITCH_CONTOUR_ICDF", tbl_pitch_contour_icdf())
    emit_u8("PITCH_CONTOUR_NB_ICDF", tbl_pitch_contour_nb_icdf())
    emit_u8("PITCH_CONTOUR_10MS_ICDF", tbl_pitch_contour_10ms_icdf())
    emit_u8("PITCH_CONTOUR_10MS_NB_ICDF", tbl_pitch_contour_10ms_nb_icdf())
    emit_i("PITCH_STAGE2_10MS", tbl_pitch_stage2_10ms())
    emit_i("PITCH_STAGE3_10MS", tbl_pitch_stage3_10ms())
    emit_i("PITCH_STAGE2", tbl_pitch_stage2())
    emit_i("PITCH_STAGE3", tbl_pitch_stage3())
    emit_u8("PULSES_PER_BLOCK_ICDF", tbl_pulses_per_block_icdf())
    emit_u8("RATE_LEVELS_ICDF", tbl_rate_levels_icdf())
    emit_u8("SHELL_CODE_TABLE_0", tbl_shell_code_table_0())
    emit_u8("SHELL_CODE_TABLE_1", tbl_shell_code_table_1())
    emit_u8("SHELL_CODE_TABLE_2", tbl_shell_code_table_2())
    emit_u8("SHELL_CODE_TABLE_3", tbl_shell_code_table_3())
    emit_u8("SHELL_CODE_OFFSETS", tbl_shell_code_offsets())
    emit_u8("SIGN_ICDF", tbl_sign_icdf())
    emit_u8("NLSF_CB1_NB_MB_Q8", tbl_nlsf_cb1_nb_mb_q8())
    emit_u8("NLSF_CB1_ICDF_NB_MB", tbl_nlsf_cb1_icdf_nb_mb())
    emit_u8("NLSF_CB2_SEL_NB_MB", tbl_nlsf_cb2_sel_nb_mb())
    emit_u8("NLSF_CB2_ICDF_NB_MB", tbl_nlsf_cb2_icdf_nb_mb())
    emit_u8("NLSF_PRED_NB_MB_Q8", tbl_nlsf_pred_nb_mb_q8())
    emit_i("NLSF_DELTA_MIN_NB_MB_Q15", tbl_nlsf_delta_min_nb_mb_q15())
    emit_u8("NLSF_CB1_WB_Q8", tbl_nlsf_cb1_wb_q8())
    emit_u8("NLSF_CB1_ICDF_WB", tbl_nlsf_cb1_icdf_wb())
    emit_u8("NLSF_CB2_SEL_WB", tbl_nlsf_cb2_sel_wb())
    emit_u8("NLSF_CB2_ICDF_WB", tbl_nlsf_cb2_icdf_wb())
    emit_u8("NLSF_PRED_WB_Q8", tbl_nlsf_pred_wb_q8())
    emit_i("NLSF_DELTA_MIN_WB_Q15", tbl_nlsf_delta_min_wb_q15())
    emit_cb("NB_MB", nlsf_codebook(False))
    emit_cb("WB", nlsf_codebook(True))


def math_section():
    var g = Lcg(1)
    for _ in range(1000):
        var a = g.i32full()
        var b = g.i32full()
        var c = g.i32full()
        var s = Int32(g.range(0, 31))
        var q = Int32(g.range(1, 31))
        var a16 = Int32(g.range(-32768, 32767))
        var b16 = Int32(g.range(-32768, 32767))
        var hi = Int64(g.i32full())
        var lo = Int64(g.i32full())
        var a64 = (hi << 16) ^ lo
        print("clz32 " + s32(a) + " = " + s32(clz32(a)))
        var mf = clz_frac(a)
        print("clz_frac " + s32(a) + " = " + s32(mf[0]) + " " + s32(mf[1]))
        print("shl " + s32(a) + " " + s32(s) + " = " + s32(shl(a, s)))
        print("rshift_round " + s32(a) + " " + s32(s) + " = " + s32(rshift_round(a, s)))
        print("rshift_round64 " + String(Int(a64)) + " " + s32(s) + " = " + String(Int(rshift_round64(a64, s))))
        print("sat16 " + s32(a) + " = " + s32(sat16(a)))
        print("lshift_sat32 " + s32(a) + " " + s32(s) + " = " + s32(lshift_sat32(a, s)))
        print("smultt " + s32(a16) + " " + s32(b16) + " = " + s32(smultt(a, b)))
        print("smulbb " + s32(a) + " " + s32(b) + " = " + s32(smulbb(a, b)))
        print("smlabb " + s32(c) + " " + s32(a) + " " + s32(b) + " = " + s32(smlabb(c, a, b)))
        print("smulwb " + s32(a) + " " + s32(b) + " = " + s32(smulwb(a, b)))
        print("smlawb " + s32(c) + " " + s32(a) + " " + s32(b) + " = " + s32(smlawb(c, a, b)))
        print("smulww " + s32(a) + " " + s32(b) + " = " + s32(smulww(a, b)))
        print("smlaww " + s32(c) + " " + s32(a) + " " + s32(b) + " = " + s32(smlaww(c, a, b)))
        print("smmul " + s32(a) + " " + s32(b) + " = " + s32(smmul(a, b)))
        print("next_rand " + s32(a) + " = " + s32(next_rand(a)))
        print("inverse32_varq " + s32(b) + " " + s32(q) + " = " + s32(inverse32_varq(b, q)))
        print("div32_varq " + s32(a) + " " + s32(b) + " " + s32(q) + " = " + s32(div32_varq(a, b, q)))
        var pos = a & 0x7FFFFFFF
        print("sqrt_approx " + s32(pos) + " = " + s32(sqrt_approx(pos)))
        print("log2lin " + s32(a) + " = " + s32(log2lin(a)))
        var n = g.range(1, 64)
        var xs = zeros32(n)
        for i in range(n):
            xs[i] = Int32(g.range(-32768, 32767))
        var ss = sum_sqr_shift(xs, 0, n)
        print("sum_sqr_shift " + String(n) + " = " + s32(ss[0]) + " " + s32(ss[1]))


def resample_section():
    var g = Lcg(7)
    var rates = List[Int]()
    rates.append(8)
    rates.append(12)
    rates.append(16)
    for fs in rates:
        var r = Resampler()
        r.init(fs)
        print("resample init " + String(fs) + " delay " + String(r.input_delay) + " ratio " + s32(r.inv_ratio_q16))
        for blk in range(200):
            var ln = 20 * fs
            if blk % 2 == 0:
                ln = 10 * fs
            var input = zeros32(ln)
            for i in range(ln):
                input[i] = Int32(g.range(-32768, 32767))
            var out_len = 48 * ln // fs
            var out = zeros32(out_len)
            r.process(out, input, 0, ln)
            print("resample " + String(fs) + " " + String(ln) + " = " + join_32(out, out_len))


def nlsf_section():
    var g = Lcg(11)
    for it in range(1000):
        var wb = it % 2 == 1
        var cb = nlsf_codebook(wb)
        var order = cb.order
        var cb1 = g.range(0, cb.n_vectors - 1)
        var idx = zeros32(17)
        idx[0] = Int32(cb1)
        for i in range(1, order + 1):
            idx[i] = Int32(g.range(-4, 4))
        var q15 = nlsf_decode(idx, cb)
        var idx_txt = String("[")
        for i in range(order + 1):
            if i > 0:
                idx_txt += ", "
            idx_txt += s32(idx[i])
        idx_txt += "]"
        var wb_i = 0
        if wb:
            wb_i = 1
        print("nlsf_decode " + String(wb_i) + " " + String(order) + " " + idx_txt + " " + join_32(q15, 16))

        var un = nlsf_unpack(cb, cb1)
        print(
            "nlsf_unpack " + String(wb_i) + " " + String(cb1) + " ec " + join_i(un[0])
            + " pred " + join_32(un[1], 16)
        )

        var v = List[Int]()
        for _ in range(order):
            v.append(g.range(1, 32767))
        for i in range(1, order):
            var j = i
            while j > 0 and v[j - 1] > v[j]:
                var t = v[j]
                v[j] = v[j - 1]
                v[j - 1] = t
                j -= 1
        for i in range(1, order):
            if v[i] <= v[i - 1]:
                var nxt = v[i - 1] + 1
                if nxt > 32767:
                    nxt = 32767
                v[i] = nxt
        var nl = zeros32(16)
        for i in range(order):
            nl[i] = Int32(v[i])
        var a = nlsf_to_a(nl, order)
        print("nlsf_to_a " + String(wb_i) + " " + String(order) + " " + join_32(a, 16))
        print("lpc_inverse_pred_gain " + String(order) + " " + s32(lpc_inverse_pred_gain(a, order)))

        var chirp = g.range(0, 65536)
        var bw = a.copy()
        bwexpander(bw, order, Int32(chirp))
        print("bwexpander " + String(order) + " " + String(chirp) + " " + join_32(bw, 16))

        var bw32 = zeros32(16)
        for i in range(16):
            bw32[i] = a[i] * 3
        bwexpander_32(bw32, order, Int32(chirp))
        print("bwexpander_32 " + String(order) + " " + String(chirp) + " " + join_32(bw32, 16))

        var ilen = g.range(order, 80)
        var input = zeros32(ilen)
        for i in range(ilen):
            input[i] = Int32(g.range(-8000, 8000))
        var b = zeros32(16)
        for i in range(16):
            b[i] = Int32(g.range(-4000, 4000))
        var out = zeros32(ilen)
        lpc_analysis_filter(out, 0, ilen, input, 0, b, order)
        print("lpc_analysis_filter " + String(order) + " " + String(ilen) + " " + join_32(out, ilen))

        var lw = zeros32(16)
        laroia_weights(lw, order, nl)
        print("laroia_weights " + String(order) + " " + join_32(lw, order))

        var st = nl.copy()
        var dm = zeros32(len(cb.delta_min_q15))
        for i in range(len(cb.delta_min_q15)):
            dm[i] = Int32(cb.delta_min_q15[i])
        nlsf_stabilize(st, order, dm)
        print("nlsf_stabilize " + String(order) + " " + join_32(st, 16))

        var fp = zeros32(order + 2)
        var cl = zeros32(order + 1)
        for i in range(order + 1):
            cl[i] = Int32(g.range(-65536, 65536))
        find_poly(fp, cl, 0, order // 2)
        print("find_poly " + String(order) + " " + join_32(fp, order + 2))


def main():
    tables_section()
    math_section()
    resample_section()
    nlsf_section()
