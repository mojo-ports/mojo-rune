# Mojo side of the SILK harness (U1). Draw-for-draw mirror of golden_rust_state.rs: same Lcg, same
# field order, same ranges. random_channel_state(mut g) fills every field of ChannelState, its
# Resampler, SideInfo, CngState and PlcState. random_stereo_state(mut g) fills StereoState. U2 to U4
# import this file with -I crates/rune_audio/golden/opus_silk_harness. Run it directly to print the
# dump and the RangeDecoder smoke. Run: sh crates/rune_audio/golden/opus_silk_harness/run.sh
from rune_audio.opus.range import RangeDecoder
from rune_audio.opus.silk.resample import Resampler
from rune_audio.opus.silk.state import CngState, PlcState, SideInfo, ChannelState, StereoState


struct Lcg(Copyable, Movable):
    var s: Int

    def __init__(out self, seed: Int):
        self.s = seed

    def next(mut self) -> Int:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s

    def range(mut self, lo: Int, hi: Int) -> Int:
        return lo + self.next() % (hi - lo + 1)


def draw_i32(mut g: Lcg) -> Int32:
    return Int32(g.range(-2147483648, 2147483647))


def draw_i16(mut g: Lcg) -> Int32:
    return Int32(g.range(-32768, 32767))


def draw_i8(mut g: Lcg) -> Int32:
    return Int32(g.range(-128, 127))


def draw_u8(mut g: Lcg) -> Int32:
    return Int32(g.range(0, 255))


def draw_size(mut g: Lcg, lo: Int, hi: Int) -> Int:
    return g.range(lo, hi)


def draw_bool(mut g: Lcg) -> Bool:
    return g.range(0, 1) == 1


def fill_i32(mut g: Lcg, mut v: List[Int32]):
    for i in range(len(v)):
        v[i] = draw_i32(g)


def fill_i16(mut g: Lcg, mut v: List[Int32]):
    for i in range(len(v)):
        v[i] = draw_i16(g)


def fill_i8(mut g: Lcg, mut v: List[Int32]):
    for i in range(len(v)):
        v[i] = draw_i8(g)


def fill_u8(mut g: Lcg, mut v: List[Int32]):
    for i in range(len(v)):
        v[i] = draw_u8(g)


def fill_bool(mut g: Lcg, mut v: List[Bool]):
    for i in range(len(v)):
        v[i] = draw_bool(g)


def random_resampler(mut g: Lcg, mut r: Resampler):
    fill_i32(g, r.s_iir)
    fill_i16(g, r.s_fir)
    fill_i16(g, r.delay_buf)
    r.fs_in_khz = draw_size(g, 0, 16)
    r.input_delay = draw_size(g, 0, 16)
    r.inv_ratio_q16 = draw_i32(g)


def random_side_info(mut g: Lcg, mut s: SideInfo):
    fill_i8(g, s.gains_indices)
    fill_u8(g, s.ltp_index)
    fill_i8(g, s.nlsf_indices)
    s.lag_index = draw_i16(g)
    s.contour_index = draw_u8(g)
    s.signal_type = draw_u8(g)
    s.quant_offset_type = draw_u8(g)
    s.nlsf_interp_coef_q2 = draw_i8(g)
    s.per_index = draw_u8(g)
    s.ltp_scale_index = draw_u8(g)
    s.seed = draw_u8(g)


def random_cng(mut g: Lcg, mut c: CngState):
    fill_i32(g, c.exc_buf_q14)
    fill_i16(g, c.smth_nlsf_q15)
    fill_i32(g, c.synth_state)
    c.smth_gain_q16 = draw_i32(g)
    c.rand_seed = draw_i32(g)
    c.fs_khz = draw_size(g, 0, 16)


def random_plc(mut g: Lcg, mut p: PlcState):
    p.pitch_l_q8 = draw_i32(g)
    fill_i16(g, p.ltp_coef_q14)
    fill_i16(g, p.prev_lpc_q12)
    p.last_frame_lost = draw_bool(g)
    p.rand_seed = draw_i32(g)
    p.rand_scale_q14 = draw_i16(g)
    p.conc_energy = draw_i32(g)
    p.conc_energy_shift = draw_i32(g)
    p.prev_ltp_scale_q14 = draw_i16(g)
    fill_i32(g, p.prev_gain_q16)
    p.fs_khz = draw_size(g, 0, 16)
    p.nb_subfr = draw_size(g, 0, 4)
    p.subfr_len = draw_size(g, 0, 80)


def random_channel_state(mut g: Lcg) -> ChannelState:
    var c = ChannelState()
    c.prev_gain_q16 = draw_i32(g)
    fill_i32(g, c.exc_q14)
    fill_i32(g, c.s_lpc_q14_buf)
    fill_i16(g, c.out_buf)
    c.lag_prev = draw_i32(g)
    c.last_gain_index = draw_i8(g)
    c.fs_khz = draw_size(g, 0, 16)
    c.nb_subfr = draw_size(g, 0, 4)
    c.frame_len = draw_size(g, 0, 320)
    c.subfr_len = draw_size(g, 0, 80)
    c.ltp_mem_len = draw_size(g, 0, 320)
    c.lpc_order = draw_size(g, 0, 16)
    fill_i16(g, c.prev_nlsf_q15)
    c.first_frame_after_reset = draw_bool(g)
    c.n_frames_decoded = draw_size(g, 0, 1000)
    c.ec_prev_signal_type = draw_u8(g)
    c.ec_prev_lag_index = draw_i16(g)
    fill_bool(g, c.vad_flags)
    c.lbrr_flag = draw_bool(g)
    fill_bool(g, c.lbrr_flags)
    random_resampler(g, c.resampler)
    random_side_info(g, c.indices)
    random_cng(g, c.cng)
    c.loss_cnt = draw_i32(g)
    c.prev_signal_type = draw_u8(g)
    random_plc(g, c.plc)
    return c^


def random_stereo_state(mut g: Lcg) -> StereoState:
    var s = StereoState()
    fill_i16(g, s.pred_prev_q13)
    fill_i16(g, s.s_mid)
    fill_i16(g, s.s_side)
    return s^


def put_list(mut out: String, name: String, vals: List[Int32]):
    out += name
    for v in vals:
        out += " " + String(Int(v))
    out += "\n"


def put_bools(mut out: String, name: String, vals: List[Bool]):
    out += name
    for v in vals:
        out += " 1" if v else " 0"
    out += "\n"


def put_one(mut out: String, name: String, x: Int):
    out += name + " " + String(x) + "\n"


def put_one32(mut out: String, name: String, x: Int32):
    out += name + " " + String(Int(x)) + "\n"


def put_bool(mut out: String, name: String, x: Bool):
    out += name
    out += " 1\n" if x else " 0\n"


def dump_resampler(mut out: String, r: Resampler):
    put_list(out, "resampler.s_iir", r.s_iir)
    put_list(out, "resampler.s_fir", r.s_fir)
    put_list(out, "resampler.delay_buf", r.delay_buf)
    put_one(out, "resampler.fs_in_khz", r.fs_in_khz)
    put_one(out, "resampler.input_delay", r.input_delay)
    put_one32(out, "resampler.inv_ratio_q16", r.inv_ratio_q16)


def dump_side(mut out: String, s: SideInfo):
    put_list(out, "indices.gains_indices", s.gains_indices)
    put_list(out, "indices.ltp_index", s.ltp_index)
    put_list(out, "indices.nlsf_indices", s.nlsf_indices)
    put_one32(out, "indices.lag_index", s.lag_index)
    put_one32(out, "indices.contour_index", s.contour_index)
    put_one32(out, "indices.signal_type", s.signal_type)
    put_one32(out, "indices.quant_offset_type", s.quant_offset_type)
    put_one32(out, "indices.nlsf_interp_coef_q2", s.nlsf_interp_coef_q2)
    put_one32(out, "indices.per_index", s.per_index)
    put_one32(out, "indices.ltp_scale_index", s.ltp_scale_index)
    put_one32(out, "indices.seed", s.seed)


def dump_cng(mut out: String, c: CngState):
    put_list(out, "cng.exc_buf_q14", c.exc_buf_q14)
    put_list(out, "cng.smth_nlsf_q15", c.smth_nlsf_q15)
    put_list(out, "cng.synth_state", c.synth_state)
    put_one32(out, "cng.smth_gain_q16", c.smth_gain_q16)
    put_one32(out, "cng.rand_seed", c.rand_seed)
    put_one(out, "cng.fs_khz", c.fs_khz)


def dump_plc(mut out: String, p: PlcState):
    put_one32(out, "plc.pitch_l_q8", p.pitch_l_q8)
    put_list(out, "plc.ltp_coef_q14", p.ltp_coef_q14)
    put_list(out, "plc.prev_lpc_q12", p.prev_lpc_q12)
    put_bool(out, "plc.last_frame_lost", p.last_frame_lost)
    put_one32(out, "plc.rand_seed", p.rand_seed)
    put_one32(out, "plc.rand_scale_q14", p.rand_scale_q14)
    put_one32(out, "plc.conc_energy", p.conc_energy)
    put_one32(out, "plc.conc_energy_shift", p.conc_energy_shift)
    put_one32(out, "plc.prev_ltp_scale_q14", p.prev_ltp_scale_q14)
    put_list(out, "plc.prev_gain_q16", p.prev_gain_q16)
    put_one(out, "plc.fs_khz", p.fs_khz)
    put_one(out, "plc.nb_subfr", p.nb_subfr)
    put_one(out, "plc.subfr_len", p.subfr_len)


def dump_channel(mut out: String, c: ChannelState):
    put_one32(out, "prev_gain_q16", c.prev_gain_q16)
    put_list(out, "exc_q14", c.exc_q14)
    put_list(out, "s_lpc_q14_buf", c.s_lpc_q14_buf)
    put_list(out, "out_buf", c.out_buf)
    put_one32(out, "lag_prev", c.lag_prev)
    put_one32(out, "last_gain_index", c.last_gain_index)
    put_one(out, "fs_khz", c.fs_khz)
    put_one(out, "nb_subfr", c.nb_subfr)
    put_one(out, "frame_len", c.frame_len)
    put_one(out, "subfr_len", c.subfr_len)
    put_one(out, "ltp_mem_len", c.ltp_mem_len)
    put_one(out, "lpc_order", c.lpc_order)
    put_list(out, "prev_nlsf_q15", c.prev_nlsf_q15)
    put_bool(out, "first_frame_after_reset", c.first_frame_after_reset)
    put_one(out, "n_frames_decoded", c.n_frames_decoded)
    put_one32(out, "ec_prev_signal_type", c.ec_prev_signal_type)
    put_one32(out, "ec_prev_lag_index", c.ec_prev_lag_index)
    put_bools(out, "vad_flags", c.vad_flags)
    put_bool(out, "lbrr_flag", c.lbrr_flag)
    put_bools(out, "lbrr_flags", c.lbrr_flags)
    dump_resampler(out, c.resampler)
    dump_side(out, c.indices)
    dump_cng(out, c.cng)
    put_one32(out, "loss_cnt", c.loss_cnt)
    put_one32(out, "prev_signal_type", c.prev_signal_type)
    dump_plc(out, c.plc)


def dump_stereo(mut out: String, s: StereoState):
    put_list(out, "stereo.pred_prev_q13", s.pred_prev_q13)
    put_list(out, "stereo.s_mid", s.s_mid)
    put_list(out, "stereo.s_side", s.s_side)


def main():
    var g = Lcg(12345)
    for s in range(2000):
        var c = random_channel_state(g)
        var st = random_stereo_state(g)
        var out = String()
        out += "state " + String(s) + "\n"
        dump_channel(out, c)
        dump_stereo(out, st)
        print(out, end="")
    # RangeDecoder smoke: decode_icdf over random bytes.
    var g2 = Lcg(99)
    var icdf = List[UInt8]()
    icdf.append(200)
    icdf.append(120)
    icdf.append(60)
    icdf.append(20)
    icdf.append(0)
    for _ in range(500):
        var buf = List[UInt8]()
        for _ in range(32):
            buf.append(UInt8(g2.range(0, 255)))
        var rd = RangeDecoder(buf^)
        var line = String("rd")
        for _ in range(20):
            line += " " + String(rd.dec_icdf(icdf, 8))
        print(line)
