// SILK PLC, pulses, stereo and decode printer. Included as `silk::golden_rust_plc` by
// golden/opus_silk_harness/build_rust.py. Mirrored draw for draw in silk_plc.mojo.
// Output starts at the line `== opus_silk_plc`. Random states come from silk::rand (same Lcg).
use super::math::*;
use super::resample::Resampler;
use super::RangeDecoder;
use super::rand::{random_channel_state, random_stereo_state};
use super::plc::{plc_glue_frames, plc_process};
use super::pulses::decode_pulses;
use super::stereo::{decode_mid_only, decode_pred, ms_to_lr};
use super::decode::decode_single_frame;
use crate::rng::Lcg;

fn i32s(g: &mut Lcg) -> i32 { g.range(-2147483648, 2147483647) as i32 }
fn i16s(g: &mut Lcg) -> i16 { g.range(-32768, 32767) as i16 }
fn u8s(g: &mut Lcg) -> u8 { g.range(0, 255) as u8 }

fn fill_i16(g: &mut Lcg, v: &mut [i16]) { for x in v.iter_mut() { *x = i16s(g); } }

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

fn fill_bytes(g: &mut Lcg, n: usize) -> Vec<u8> {
    let mut v = vec![0u8; n];
    for x in v.iter_mut() { *x = u8s(g); }
    v
}

pub fn run() {
    println!("== opus_silk_plc");
    let mut g = Lcg(4242);
    for it in 0..300usize {
        let mut c = random_channel_state(&mut g);
        let mut st = random_stereo_state(&mut g);
        // Valid configuration: fs 8/12/16 kHz, 2 or 4 subframes, consistent sizes on both sides.
        let fs = 8 + 4 * g.range(0, 2) as usize;
        let nb = 2 + 2 * g.range(0, 1) as usize;
        let sf = 5 * fs;
        let fl = nb * sf;
        c.fs_khz = fs;
        c.nb_subfr = nb;
        c.subfr_len = sf;
        c.frame_len = fl;
        c.lpc_order = if fs == 8 { 10 } else { 16 };
        c.ltp_mem_len = 20 * fs;
        c.n_frames_decoded = g.range(0, 2) as usize;
        c.loss_cnt = g.range(0, 5) as i32;
        c.plc.fs_khz = fs;
        c.plc.nb_subfr = nb;
        c.plc.subfr_len = sf;
        let mut o = String::new();
        o.push_str(&format!("iter {} fs {} nb {} fl {}\n", it, fs, nb, fl));

        // PLC: conceal a lost frame or update from a good one, then glue.
        let lost = g.range(0, 1) == 1;
        let mut frame = vec![0i16; fl];
        fill_i16(&mut g, &mut frame);
        let mut ctrl = FrameControl::zeroed();
        plc_process(&mut c, &mut ctrl, &mut frame, lost);
        plc_glue_frames(&mut c, &mut frame);
        o.push_str(&format!("lost {}\n", if lost { 1 } else { 0 }));
        ls(&mut o, "plc.frame", &frame[..]);

        // Pulses, then stereo prediction and mid-only flag on the same range decoder.
        let buf1 = fill_bytes(&mut g, 64);
        let signal_type = g.range(0, 2) as u8;
        let qoff = g.range(0, 1) as u8;
        let mut rd = RangeDecoder::new(&buf1);
        let mut pulses = [0i32; MAX_FRAME_LEN];
        decode_pulses(&mut rd, &mut pulses, signal_type, qoff, fl);
        ls(&mut o, "pulses", &pulses[..fl]);
        let mut pred = [0i32; 2];
        decode_pred(&mut rd, &mut pred);
        ls(&mut o, "pred", &pred[..]);
        let mo = decode_mid_only(&mut rd);
        o.push_str(&format!("mid_only {}\n", if mo { 1 } else { 0 }));

        // Stereo unmixing on random mid/side buffers (2 lookahead samples in front).
        let mut mid = vec![0i16; fl + 2];
        let mut side = vec![0i16; fl + 2];
        fill_i16(&mut g, &mut mid);
        fill_i16(&mut g, &mut side);
        ms_to_lr(&mut st, &mut mid, &mut side, &pred, fs, fl);
        ls(&mut o, "ms.mid", &mid[..]);
        ls(&mut o, "ms.side", &side[..]);
        dump_stereo(&mut o, &st);

        // Full single-frame decode on a fresh range decoder.
        let buf2 = fill_bytes(&mut g, 64);
        let kind = match g.range(0, 2) {
            0 => DecodeKind::Normal,
            1 => DecodeKind::PacketLost,
            _ => DecodeKind::Lbrr,
        };
        let coding = match g.range(0, 2) {
            0 => CodingMode::Independent,
            1 => CodingMode::IndependentNoLtpScaling,
            _ => CodingMode::Conditional,
        };
        let mut rd2 = RangeDecoder::new(&buf2);
        let mut out = vec![0i16; fl];
        decode_single_frame(&mut c, &mut rd2, &mut out, kind, coding);
        ls(&mut o, "decode.out", &out[..]);
        dump_channel(&mut o, &c);
        print!("{}", o);
    }
}
