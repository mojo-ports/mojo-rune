// Printer for silk tables (included inside silk::tables::golden by the generated main.rs).
trait Flat {
    fn flat(&self, o: &mut Vec<i64>);
}
impl Flat for u8 { fn flat(&self, o: &mut Vec<i64>) { o.push(*self as i64); } }
impl Flat for i8 { fn flat(&self, o: &mut Vec<i64>) { o.push(*self as i64); } }
impl Flat for i16 { fn flat(&self, o: &mut Vec<i64>) { o.push(*self as i64); } }
impl<T: Flat, const N: usize> Flat for [T; N] {
    fn flat(&self, o: &mut Vec<i64>) { for x in self.iter() { x.flat(o); } }
}
impl<T: Flat> Flat for [T] {
    fn flat(&self, o: &mut Vec<i64>) { for x in self.iter() { x.flat(o); } }
}
impl<T: Flat + ?Sized> Flat for &T {
    fn flat(&self, o: &mut Vec<i64>) { (**self).flat(o); }
}

fn emit<T: Flat + ?Sized>(name: &str, t: &T) {
    let mut v = Vec::new();
    t.flat(&mut v);
    let s: Vec<String> = v.iter().map(|x| x.to_string()).collect();
    println!("tbl {} {} {}", name, v.len(), s.join(" "));
}

fn emit_cb(tag: &str, cb: &NlsfCodebook) {
    emit(&format!("{}.order", tag), &[cb.order as i16]);
    emit(&format!("{}.n_vectors", tag), &[cb.n_vectors as i16]);
    emit(&format!("{}.quant_step_size_q16", tag), &[cb.quant_step_size_q16]);
    emit(&format!("{}.cb1_nlsf_q8", tag), cb.cb1_nlsf_q8);
    emit(&format!("{}.cb1_icdf", tag), cb.cb1_icdf);
    emit(&format!("{}.pred_q8", tag), cb.pred_q8);
    emit(&format!("{}.ec_sel", tag), cb.ec_sel);
    emit(&format!("{}.ec_icdf", tag), cb.ec_icdf);
    emit(&format!("{}.delta_min_q15", tag), cb.delta_min_q15);
}

pub fn run() {
    emit("LSF_COS_TAB_Q12", &LSF_COS_TAB_Q12);
    emit("GAIN_ICDF", &GAIN_ICDF);
    emit("DELTA_GAIN_ICDF", &DELTA_GAIN_ICDF);
    emit("LTP_PER_INDEX_ICDF", &LTP_PER_INDEX_ICDF);
    emit("LTP_GAIN_ICDF_0", &LTP_GAIN_ICDF_0);
    emit("LTP_GAIN_ICDF_1", &LTP_GAIN_ICDF_1);
    emit("LTP_GAIN_ICDF_2", &LTP_GAIN_ICDF_2);
    for p in 0..3 { emit(&format!("LTP_GAIN_ICDF_PTRS.{}", p), LTP_GAIN_ICDF_PTRS[p]); }
    emit("LTP_VQ_0", &LTP_VQ_0);
    emit("LTP_VQ_1", &LTP_VQ_1);
    emit("LTP_VQ_2", &LTP_VQ_2);
    for p in 0..3 { emit(&format!("LTP_VQ_PTRS_Q7.{}", p), LTP_VQ_PTRS_Q7[p]); }
    emit("STEREO_PRED_QUANT_Q13", &STEREO_PRED_QUANT_Q13);
    emit("STEREO_PRED_JOINT_ICDF", &STEREO_PRED_JOINT_ICDF);
    emit("STEREO_ONLY_CODE_MID_ICDF", &STEREO_ONLY_CODE_MID_ICDF);
    emit("LBRR_FLAGS_2_ICDF", &LBRR_FLAGS_2_ICDF);
    emit("LBRR_FLAGS_3_ICDF", &LBRR_FLAGS_3_ICDF);
    for p in 0..2 { emit(&format!("LBRR_FLAGS_ICDF_PTRS.{}", p), LBRR_FLAGS_ICDF_PTRS[p]); }
    emit("LSB_ICDF", &LSB_ICDF);
    emit("LTP_SCALE_ICDF", &LTP_SCALE_ICDF);
    emit("TYPE_OFFSET_VAD_ICDF", &TYPE_OFFSET_VAD_ICDF);
    emit("TYPE_OFFSET_NO_VAD_ICDF", &TYPE_OFFSET_NO_VAD_ICDF);
    emit("NLSF_INTERP_FACTOR_ICDF", &NLSF_INTERP_FACTOR_ICDF);
    emit("QUANT_OFFSETS_Q10", &QUANT_OFFSETS_Q10);
    emit("LTP_SCALES_Q14", &LTP_SCALES_Q14);
    emit("UNIFORM3_ICDF", &UNIFORM3_ICDF);
    emit("UNIFORM4_ICDF", &UNIFORM4_ICDF);
    emit("UNIFORM5_ICDF", &UNIFORM5_ICDF);
    emit("UNIFORM6_ICDF", &UNIFORM6_ICDF);
    emit("UNIFORM8_ICDF", &UNIFORM8_ICDF);
    emit("NLSF_EXT_ICDF", &NLSF_EXT_ICDF);
    emit("PITCH_LAG_ICDF", &PITCH_LAG_ICDF);
    emit("PITCH_DELTA_ICDF", &PITCH_DELTA_ICDF);
    emit("PITCH_CONTOUR_ICDF", &PITCH_CONTOUR_ICDF);
    emit("PITCH_CONTOUR_NB_ICDF", &PITCH_CONTOUR_NB_ICDF);
    emit("PITCH_CONTOUR_10MS_ICDF", &PITCH_CONTOUR_10MS_ICDF);
    emit("PITCH_CONTOUR_10MS_NB_ICDF", &PITCH_CONTOUR_10MS_NB_ICDF);
    emit("PITCH_STAGE2_10MS", &PITCH_STAGE2_10MS);
    emit("PITCH_STAGE3_10MS", &PITCH_STAGE3_10MS);
    emit("PITCH_STAGE2", &PITCH_STAGE2);
    emit("PITCH_STAGE3", &PITCH_STAGE3);
    emit("PULSES_PER_BLOCK_ICDF", &PULSES_PER_BLOCK_ICDF);
    emit("RATE_LEVELS_ICDF", &RATE_LEVELS_ICDF);
    emit("SHELL_CODE_TABLE_0", &SHELL_CODE_TABLE_0);
    emit("SHELL_CODE_TABLE_1", &SHELL_CODE_TABLE_1);
    emit("SHELL_CODE_TABLE_2", &SHELL_CODE_TABLE_2);
    emit("SHELL_CODE_TABLE_3", &SHELL_CODE_TABLE_3);
    emit("SHELL_CODE_OFFSETS", &SHELL_CODE_OFFSETS);
    emit("SIGN_ICDF", &SIGN_ICDF);
    emit("NLSF_CB1_NB_MB_Q8", &NLSF_CB1_NB_MB_Q8);
    emit("NLSF_CB1_ICDF_NB_MB", &NLSF_CB1_ICDF_NB_MB);
    emit("NLSF_CB2_SEL_NB_MB", &NLSF_CB2_SEL_NB_MB);
    emit("NLSF_CB2_ICDF_NB_MB", &NLSF_CB2_ICDF_NB_MB);
    emit("NLSF_PRED_NB_MB_Q8", &NLSF_PRED_NB_MB_Q8);
    emit("NLSF_DELTA_MIN_NB_MB_Q15", &NLSF_DELTA_MIN_NB_MB_Q15);
    emit("NLSF_CB1_WB_Q8", &NLSF_CB1_WB_Q8);
    emit("NLSF_CB1_ICDF_WB", &NLSF_CB1_ICDF_WB);
    emit("NLSF_CB2_SEL_WB", &NLSF_CB2_SEL_WB);
    emit("NLSF_CB2_ICDF_WB", &NLSF_CB2_ICDF_WB);
    emit("NLSF_PRED_WB_Q8", &NLSF_PRED_WB_Q8);
    emit("NLSF_DELTA_MIN_WB_Q15", &NLSF_DELTA_MIN_WB_Q15);
    emit_cb("NB_MB", &NLSF_CB_NB_MB);
    emit_cb("WB", &NLSF_CB_WB);
}
