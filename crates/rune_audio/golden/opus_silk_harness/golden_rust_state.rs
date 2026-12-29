// Random ChannelState generator and printer. Included as `silk::rand` by build_rust.py.
// Mirrored draw for draw in silk_rand_state.mojo: same Lcg, same field order, same ranges.
// Every list is filled in index order. Each state dumps one line per field: `name v0 v1 ...`.
use super::math::*;
use super::resample::Resampler;
use super::RangeDecoder;
use crate::rng::Lcg;

fn i32s(g: &mut Lcg) -> i32 { g.range(-2147483648, 2147483647) as i32 }
fn i16s(g: &mut Lcg) -> i16 { g.range(-32768, 32767) as i16 }
fn i8s(g: &mut Lcg) -> i8 { g.range(-128, 127) as i8 }
fn u8s(g: &mut Lcg) -> u8 { g.range(0, 255) as u8 }
fn sz(g: &mut Lcg, lo: i64, hi: i64) -> usize { g.range(lo, hi) as usize }
fn bl(g: &mut Lcg) -> bool { g.range(0, 1) == 1 }

fn fill_i32(g: &mut Lcg, v: &mut [i32]) { for x in v.iter_mut() { *x = i32s(g); } }
fn fill_i16(g: &mut Lcg, v: &mut [i16]) { for x in v.iter_mut() { *x = i16s(g); } }
fn fill_i8(g: &mut Lcg, v: &mut [i8]) { for x in v.iter_mut() { *x = i8s(g); } }
fn fill_u8(g: &mut Lcg, v: &mut [u8]) { for x in v.iter_mut() { *x = u8s(g); } }
fn fill_bool(g: &mut Lcg, v: &mut [bool]) { for x in v.iter_mut() { *x = bl(g); } }

fn random_resampler(g: &mut Lcg, r: &mut Resampler) {
    fill_i32(g, &mut r.s_iir);
    fill_i16(g, &mut r.s_fir);
    fill_i16(g, &mut r.delay_buf);
    r.fs_in_khz = sz(g, 0, 16);
    r.input_delay = sz(g, 0, 16);
    r.inv_ratio_q16 = i32s(g);
}

fn random_side_info(g: &mut Lcg, s: &mut SideInfo) {
    fill_i8(g, &mut s.gains_indices);
    fill_u8(g, &mut s.ltp_index);
    fill_i8(g, &mut s.nlsf_indices);
    s.lag_index = i16s(g);
    s.contour_index = u8s(g);
    s.signal_type = u8s(g);
    s.quant_offset_type = u8s(g);
    s.nlsf_interp_coef_q2 = i8s(g);
    s.per_index = u8s(g);
    s.ltp_scale_index = u8s(g);
    s.seed = u8s(g);
}

fn random_cng(g: &mut Lcg, c: &mut CngState) {
    fill_i32(g, &mut c.exc_buf_q14);
    fill_i16(g, &mut c.smth_nlsf_q15);
    fill_i32(g, &mut c.synth_state);
    c.smth_gain_q16 = i32s(g);
    c.rand_seed = i32s(g);
    c.fs_khz = sz(g, 0, 16);
}

fn random_plc(g: &mut Lcg, p: &mut PlcState) {
    p.pitch_l_q8 = i32s(g);
    fill_i16(g, &mut p.ltp_coef_q14);
    fill_i16(g, &mut p.prev_lpc_q12);
    p.last_frame_lost = bl(g);
    p.rand_seed = i32s(g);
    p.rand_scale_q14 = i16s(g);
    p.conc_energy = i32s(g);
    p.conc_energy_shift = i32s(g);
    p.prev_ltp_scale_q14 = i16s(g);
    fill_i32(g, &mut p.prev_gain_q16);
    p.fs_khz = sz(g, 0, 16);
    p.nb_subfr = sz(g, 0, 4);
    p.subfr_len = sz(g, 0, 80);
}

pub fn random_channel_state(g: &mut Lcg) -> ChannelState {
    let mut c = ChannelState::new();
    c.prev_gain_q16 = i32s(g);
    fill_i32(g, &mut c.exc_q14);
    fill_i32(g, &mut c.s_lpc_q14_buf);
    fill_i16(g, &mut c.out_buf);
    c.lag_prev = i32s(g);
    c.last_gain_index = i8s(g);
    c.fs_khz = sz(g, 0, 16);
    c.nb_subfr = sz(g, 0, 4);
    c.frame_len = sz(g, 0, 320);
    c.subfr_len = sz(g, 0, 80);
    c.ltp_mem_len = sz(g, 0, 320);
    c.lpc_order = sz(g, 0, 16);
    fill_i16(g, &mut c.prev_nlsf_q15);
    c.first_frame_after_reset = bl(g);
    c.n_frames_decoded = sz(g, 0, 1000);
    c.ec_prev_signal_type = u8s(g);
    c.ec_prev_lag_index = i16s(g);
    fill_bool(g, &mut c.vad_flags);
    c.lbrr_flag = bl(g);
    fill_bool(g, &mut c.lbrr_flags);
    random_resampler(g, &mut c.resampler);
    random_side_info(g, &mut c.indices);
    random_cng(g, &mut c.cng);
    c.loss_cnt = i32s(g);
    c.prev_signal_type = u8s(g);
    random_plc(g, &mut c.plc);
    c
}

pub fn random_stereo_state(g: &mut Lcg) -> StereoState {
    let mut s = StereoState::default();
    fill_i16(g, &mut s.pred_prev_q13);
    fill_i16(g, &mut s.s_mid);
    fill_i16(g, &mut s.s_side);
    s
}

fn ls<T: Copy + Into<i64>>(o: &mut String, name: &str, v: &[T]) {
    o.push_str(name);
    for x in v { o.push(' '); o.push_str(&Into::<i64>::into(*x).to_string()); }
    o.push('\n');
}

fn lb(o: &mut String, name: &str, v: &[bool]) {
    o.push_str(name);
    for x in v { o.push_str(if *x { " 1" } else { " 0" }); }
    o.push('\n');
}

fn dump_resampler(o: &mut String, r: &Resampler) {
    ls(o, "resampler.s_iir", &r.s_iir);
    ls(o, "resampler.s_fir", &r.s_fir);
    ls(o, "resampler.delay_buf", &r.delay_buf);
    ls(o, "resampler.fs_in_khz", &[r.fs_in_khz as i64]);
    ls(o, "resampler.input_delay", &[r.input_delay as i64]);
    ls(o, "resampler.inv_ratio_q16", &[r.inv_ratio_q16]);
}

fn dump_side(o: &mut String, s: &SideInfo) {
    ls(o, "indices.gains_indices", &s.gains_indices);
    ls(o, "indices.ltp_index", &s.ltp_index);
    ls(o, "indices.nlsf_indices", &s.nlsf_indices);
    ls(o, "indices.lag_index", &[s.lag_index]);
    ls(o, "indices.contour_index", &[s.contour_index]);
    ls(o, "indices.signal_type", &[s.signal_type]);
    ls(o, "indices.quant_offset_type", &[s.quant_offset_type]);
    ls(o, "indices.nlsf_interp_coef_q2", &[s.nlsf_interp_coef_q2]);
    ls(o, "indices.per_index", &[s.per_index]);
    ls(o, "indices.ltp_scale_index", &[s.ltp_scale_index]);
    ls(o, "indices.seed", &[s.seed]);
}

fn dump_cng(o: &mut String, c: &CngState) {
    ls(o, "cng.exc_buf_q14", &c.exc_buf_q14);
    ls(o, "cng.smth_nlsf_q15", &c.smth_nlsf_q15);
    ls(o, "cng.synth_state", &c.synth_state);
    ls(o, "cng.smth_gain_q16", &[c.smth_gain_q16]);
    ls(o, "cng.rand_seed", &[c.rand_seed]);
    ls(o, "cng.fs_khz", &[c.fs_khz as i64]);
}

fn dump_plc(o: &mut String, p: &PlcState) {
    ls(o, "plc.pitch_l_q8", &[p.pitch_l_q8]);
    ls(o, "plc.ltp_coef_q14", &p.ltp_coef_q14);
    ls(o, "plc.prev_lpc_q12", &p.prev_lpc_q12);
    lb(o, "plc.last_frame_lost", &[p.last_frame_lost]);
    ls(o, "plc.rand_seed", &[p.rand_seed]);
    ls(o, "plc.rand_scale_q14", &[p.rand_scale_q14]);
    ls(o, "plc.conc_energy", &[p.conc_energy]);
    ls(o, "plc.conc_energy_shift", &[p.conc_energy_shift]);
    ls(o, "plc.prev_ltp_scale_q14", &[p.prev_ltp_scale_q14]);
    ls(o, "plc.prev_gain_q16", &p.prev_gain_q16);
    ls(o, "plc.fs_khz", &[p.fs_khz as i64]);
    ls(o, "plc.nb_subfr", &[p.nb_subfr as i64]);
    ls(o, "plc.subfr_len", &[p.subfr_len as i64]);
}

fn dump_channel(o: &mut String, c: &ChannelState) {
    ls(o, "prev_gain_q16", &[c.prev_gain_q16]);
    ls(o, "exc_q14", &c.exc_q14);
    ls(o, "s_lpc_q14_buf", &c.s_lpc_q14_buf);
    ls(o, "out_buf", &c.out_buf);
    ls(o, "lag_prev", &[c.lag_prev]);
    ls(o, "last_gain_index", &[c.last_gain_index]);
    ls(o, "fs_khz", &[c.fs_khz as i64]);
    ls(o, "nb_subfr", &[c.nb_subfr as i64]);
    ls(o, "frame_len", &[c.frame_len as i64]);
    ls(o, "subfr_len", &[c.subfr_len as i64]);
    ls(o, "ltp_mem_len", &[c.ltp_mem_len as i64]);
    ls(o, "lpc_order", &[c.lpc_order as i64]);
    ls(o, "prev_nlsf_q15", &c.prev_nlsf_q15);
    lb(o, "first_frame_after_reset", &[c.first_frame_after_reset]);
    ls(o, "n_frames_decoded", &[c.n_frames_decoded as i64]);
    ls(o, "ec_prev_signal_type", &[c.ec_prev_signal_type]);
    ls(o, "ec_prev_lag_index", &[c.ec_prev_lag_index]);
    lb(o, "vad_flags", &c.vad_flags);
    lb(o, "lbrr_flag", &[c.lbrr_flag]);
    lb(o, "lbrr_flags", &c.lbrr_flags);
    dump_resampler(o, &c.resampler);
    dump_side(o, &c.indices);
    dump_cng(o, &c.cng);
    ls(o, "loss_cnt", &[c.loss_cnt]);
    ls(o, "prev_signal_type", &[c.prev_signal_type]);
    dump_plc(o, &c.plc);
}

fn dump_stereo(o: &mut String, s: &StereoState) {
    ls(o, "stereo.pred_prev_q13", &s.pred_prev_q13);
    ls(o, "stereo.s_mid", &s.s_mid);
    ls(o, "stereo.s_side", &s.s_side);
}

pub fn run() {
    let mut g = Lcg(12345);
    for s in 0..2000 {
        let c = random_channel_state(&mut g);
        let st = random_stereo_state(&mut g);
        let mut o = String::new();
        o.push_str(&format!("state {}\n", s));
        dump_channel(&mut o, &c);
        dump_stereo(&mut o, &st);
        print!("{}", o);
    }
    // RangeDecoder smoke: decode_icdf over random bytes.
    let mut g2 = Lcg(99);
    let icdf: [u8; 5] = [200, 120, 60, 20, 0];
    for _ in 0..500 {
        let mut buf: Vec<u8> = Vec::new();
        for _ in 0..32 { buf.push(g2.range(0, 255) as u8); }
        let mut rd = RangeDecoder::new(&buf);
        let mut line = String::from("rd");
        for _ in 0..20 { line.push_str(&format!(" {}", rd.dec_icdf(&icdf, 8))); }
        println!("{}", line);
    }
}
