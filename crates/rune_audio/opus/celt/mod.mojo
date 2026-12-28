# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/celt/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 6716 §4.3 float-only Opus CELT decoder (CELT-only and Hybrid upper bands, mono and stereo).

Deviations from upstream `celt/mod.rs`:
- Errors are raised as `Error(<Rust CeltError variant name>)`.
- Fixed-size Rust arrays become `List` fields; `Box<[f32]>` becomes `List[Float32]`.
- `decode_frame` writes into `out_48k` from index 0 (upstream takes a `&mut [f32]`).
- `alloc_zeroed_box` / `try_reserve_exact` are replaced by `List` allocation (no `OutOfMemory`).
"""

from rune_audio.opus.range import BITRES, RangeDecoder
from rune_audio.opus.celt.bands import DecodeBandsParams, unquant_all_bands
from rune_audio.opus.celt.folding import anti_collapse, zeros_f
from rune_audio.opus.celt.mdct import MdctPlan
from rune_audio.opus.celt.plc import decode_lost_noise
from rune_audio.opus.celt.quant_bands import (
    unquant_coarse_energy,
    unquant_energy_finalise,
    unquant_fine_energy,
)
from rune_audio.opus.celt.rate import clt_compute_allocation, init_caps
from rune_audio.opus.celt.synth import (
    PostfilterState,
    apply_plc_energy_safety,
    celt_synthesis,
    comb_filter,
    decode_postfilter,
    deemphasis,
    shift_decode_mem,
    tf_decode,
)
from rune_audio.opus.celt.tables import (
    COMBFILTER_MINPERIOD,
    DECODE_BUFFER_SIZE,
    HYBRID_START_BAND,
    MAX_CHANNELS,
    MAX_FRAME_BYTES,
    MAX_FRAME_SIZE,
    MEM_STRIDE,
    NB_EBANDS,
    OVERLAP,
    SHORT_MDCT_SIZE,
    SPREAD_NORMAL,
    tbl_e_bands,
    tbl_spread_icdf,
    tbl_trim_icdf,
    norm_buf_len,
)

comptime SAMPLE_RATE_HZ_CELT: Int = 48000


def frame_size_to_lm(frame_size: Int) raises -> Int:
    if frame_size == 120:
        return 0
    if frame_size == 240:
        return 1
    if frame_size == 480:
        return 2
    if frame_size == 960:
        return 3
    raise Error("InvalidFrameSize")


def filled(n: Int, v: Float32) -> List[Float32]:
    var out = List[Float32](capacity=n)
    for _ in range(n):
        out.append(v)
    return out^


struct CeltDecoder(Copyable, Movable):
    """Stateful CELT decoder at 48 kHz for 1 or 2 channels."""

    var channels: Int
    var mdct: MdctPlan
    var rng: UInt32
    var had_error: Bool
    var loss_duration: Int
    var last_start_band: Int
    var last_end_band: Int
    var postfilter: PostfilterState
    var postfilter_old: PostfilterState
    var preemph_mem: List[Float32]
    var decode_mem: List[Float32]
    var norm_buf: List[Float32]
    var x_buf: List[Float32]
    var old_band_e: List[Float32]
    var old_log_e: List[Float32]
    var old_log_e2: List[Float32]
    var background_log_e: List[Float32]

    def __init__(out self, channels: Int) raises:
        if channels == 0 or channels > MAX_CHANNELS:
            raise Error("InvalidChannels")
        self.channels = channels
        self.mdct = MdctPlan()
        self.rng = 0
        self.had_error = False
        self.loss_duration = 0
        self.last_start_band = 0
        self.last_end_band = 0
        self.postfilter = PostfilterState()
        self.postfilter_old = PostfilterState()
        self.preemph_mem = filled(MAX_CHANNELS, 0.0)
        self.decode_mem = filled(MAX_CHANNELS * MEM_STRIDE, 0.0)
        self.norm_buf = filled(norm_buf_len(), 0.0)
        self.x_buf = filled(MAX_CHANNELS * MAX_FRAME_SIZE, 0.0)
        self.old_band_e = filled(2 * NB_EBANDS, 0.0)
        self.old_log_e = filled(2 * NB_EBANDS, -28.0)
        self.old_log_e2 = filled(2 * NB_EBANDS, -28.0)
        self.background_log_e = filled(2 * NB_EBANDS, 0.0)

    def channels_count(self) -> Int:
        return self.channels

    def last_range(self) -> UInt32:
        return self.rng

    def had_range_error(self) -> Bool:
        return self.had_error

    def reset(mut self):
        """Resets all prediction, postfilter, overlap, de-emphasis, and PLC state."""
        self.rng = 0
        self.had_error = False
        self.loss_duration = 0
        self.last_start_band = 0
        self.last_end_band = 0
        self.postfilter = PostfilterState()
        self.postfilter_old = PostfilterState()
        self.preemph_mem = filled(MAX_CHANNELS, 0.0)
        self.decode_mem = filled(MAX_CHANNELS * MEM_STRIDE, 0.0)
        self.norm_buf = filled(norm_buf_len(), 0.0)
        self.x_buf = filled(MAX_CHANNELS * MAX_FRAME_SIZE, 0.0)
        self.old_band_e = filled(2 * NB_EBANDS, 0.0)
        self.old_log_e = filled(2 * NB_EBANDS, -28.0)
        self.old_log_e2 = filled(2 * NB_EBANDS, -28.0)
        self.background_log_e = filled(2 * NB_EBANDS, 0.0)

    def decode_frame(
        mut self,
        mut rd: RangeDecoder,
        start_band: Int,
        end_band: Int,
        frame_size: Int,
        stereo: Bool,
        mut out_48k: List[Float32],
    ) raises -> Int:
        """Decodes one CELT frame (or the upper-band portion of a Hybrid frame) into `out_48k`."""
        var lm = frame_size_to_lm(frame_size)
        if (start_band != 0 and start_band != HYBRID_START_BAND) or start_band >= end_band or end_band > NB_EBANDS:
            raise Error("InvalidBandRange")
        var length = rd.storage()
        if length > MAX_FRAME_BYTES:
            raise Error("FrameTooLarge")
        if len(out_48k) < frame_size * self.channels:
            raise Error("OutputTooSmall")
        if length <= 1:
            return self.decode_plc(frame_size, out_48k)
        self.last_start_band = start_band
        self.last_end_band = end_band

        var c_coded = 2 if stereo else 1
        var c_out = self.channels
        var m = 1 << lm

        if c_coded == 1:
            for i in range(NB_EBANDS):
                var a = self.old_band_e[i]
                var b = self.old_band_e[NB_EBANDS + i]
                self.old_band_e[i] = a if a > b else b

        var total_bits = length * 8
        var tell = rd.tell()
        var silence = False
        if tell >= total_bits:
            silence = True
        elif tell == 1:
            silence = rd.dec_bit_logp(15) != 0

        var pf_next = PostfilterState()
        var is_transient = False

        if silence:
            # Advance tell() to total_bits without modifying rng (matching libopus celt_decoder.c).
            var skip = total_bits - rd.tell()
            while skip > 0:
                var chunk = skip if skip < 25 else 25
                _ = rd.dec_bits(chunk)
                skip -= chunk
            shift_decode_mem(self.decode_mem, c_out, frame_size)
            for k in range(c_coded * NB_EBANDS):
                self.old_band_e[k] = -28.0
            celt_synthesis(
                self.mdct,
                self.x_buf,
                self.decode_mem,
                self.old_band_e,
                start_band,
                end_band,
                c_coded,
                c_out,
                False,
                lm,
                True,
            )
        else:
            if start_band == 0 and tell + 16 <= total_bits:
                if rd.dec_bit_logp(1) != 0:
                    pf_next = decode_postfilter(rd, total_bits)
                tell = rd.tell()
            if lm > 0 and tell + 3 <= total_bits:
                is_transient = rd.dec_bit_logp(3) != 0
                tell = rd.tell()
            var intra_ener = False
            if tell + 3 <= total_bits:
                intra_ener = rd.dec_bit_logp(3) != 0
            if (not intra_ener) and self.loss_duration != 0:
                apply_plc_energy_safety(
                    self.old_band_e, self.old_log_e, self.old_log_e2, start_band, end_band, lm, self.loss_duration
                )

            unquant_coarse_energy(start_band, end_band, self.old_band_e, intra_ener, rd, c_coded, lm)

            var tf_res = List[Int]()
            for _ in range(NB_EBANDS):
                tf_res.append(0)
            tf_decode(start_band, end_band, is_transient, tf_res, lm, rd)

            tell = rd.tell()
            var spread = SPREAD_NORMAL
            if tell + 4 <= total_bits:
                spread = rd.dec_icdf(tbl_spread_icdf(), 5)

            var cap = List[Int]()
            for _ in range(NB_EBANDS):
                cap.append(0)
            init_caps(cap, lm, c_coded)

            var offsets = List[Int]()
            for _ in range(NB_EBANDS):
                offsets.append(0)
            var dynalloc_logp = 6
            var rem_total = total_bits << BITRES
            var tell_frac = rd.tell_frac()
            var e_bands = tbl_e_bands()
            for i in range(start_band, end_band):
                var width = (c_coded * (e_bands[i + 1] - e_bands[i])) << lm
                var q_hi = (6 << BITRES)
                if width > q_hi:
                    q_hi = width
                var quanta = width << BITRES
                if q_hi < quanta:
                    quanta = q_hi
                var loop_logp = dynalloc_logp
                var boost = 0
                while tell_frac + (loop_logp << BITRES) < rem_total and boost < cap[i]:
                    var flag = rd.dec_bit_logp(loop_logp)
                    tell_frac = rd.tell_frac()
                    if flag == 0:
                        break
                    boost += quanta
                    rem_total -= quanta
                    loop_logp = 1
                offsets[i] = boost
                if boost > 0:
                    dynalloc_logp = dynalloc_logp - 1
                    if dynalloc_logp < 2:
                        dynalloc_logp = 2

            var alloc_trim = 5
            if tell_frac + (6 << BITRES) <= rem_total:
                alloc_trim = rd.dec_icdf(tbl_trim_icdf(), 7)

            var bits = (total_bits << BITRES) - rd.tell_frac() - 1
            var anti_collapse_rsv = 0
            if is_transient and lm >= 2 and bits >= ((lm + 2) << BITRES):
                anti_collapse_rsv = 1 << BITRES
            bits -= anti_collapse_rsv

            var pulses = List[Int]()
            var fine_quant = List[Int]()
            var fine_priority = List[Int]()
            for _ in range(NB_EBANDS):
                pulses.append(0)
                fine_quant.append(0)
                fine_priority.append(0)
            var alloc = clt_compute_allocation(
                start_band,
                end_band,
                offsets,
                cap,
                alloc_trim,
                bits,
                pulses,
                fine_quant,
                fine_priority,
                c_coded,
                lm,
                rd,
            )

            unquant_fine_energy(start_band, end_band, self.old_band_e, fine_quant, rd, c_coded)

            shift_decode_mem(self.decode_mem, c_out, frame_size)

            var collapse_masks = List[UInt8]()
            for _ in range(2 * NB_EBANDS):
                collapse_masks.append(0)
            var band_params = DecodeBandsParams(
                start_band,
                end_band,
                pulses,
                is_transient,
                spread,
                alloc.dual_stereo,
                alloc.intensity,
                tf_res,
                (total_bits << BITRES) - anti_collapse_rsv,
                alloc.balance,
                lm,
                alloc.coded_bands,
                c_out == 1,
                c_coded,
            )
            unquant_all_bands(band_params, self.x_buf, self.norm_buf, collapse_masks, rd, self.rng)

            var anti_collapse_on = False
            if anti_collapse_rsv > 0:
                anti_collapse_on = rd.dec_bits(1) != 0

            unquant_energy_finalise(
                start_band,
                end_band,
                self.old_band_e,
                fine_quant,
                fine_priority,
                total_bits - rd.tell(),
                rd,
                c_coded,
            )

            if anti_collapse_on:
                var masks32 = List[UInt32]()
                for k in range(len(collapse_masks)):
                    masks32.append(UInt32(collapse_masks[k]))
                anti_collapse(
                    self.x_buf,
                    masks32,
                    lm,
                    c_coded,
                    frame_size,
                    start_band,
                    end_band,
                    self.old_band_e,
                    self.old_log_e,
                    self.old_log_e2,
                    pulses,
                    self.rng,
                )

            celt_synthesis(
                self.mdct,
                self.x_buf,
                self.decode_mem,
                self.old_band_e,
                start_band,
                end_band,
                c_coded,
                c_out,
                is_transient,
                lm,
                False,
            )

        if self.postfilter.period < COMBFILTER_MINPERIOD:
            self.postfilter.period = COMBFILTER_MINPERIOD
        if self.postfilter_old.period < COMBFILTER_MINPERIOD:
            self.postfilter_old.period = COMBFILTER_MINPERIOD
        var out_start = DECODE_BUFFER_SIZE - frame_size
        for c in range(c_out):
            var base = c * MEM_STRIDE
            comb_filter(self.decode_mem, base, out_start, SHORT_MDCT_SIZE, self.postfilter_old, self.postfilter)
            if lm != 0:
                comb_filter(
                    self.decode_mem,
                    base,
                    out_start + SHORT_MDCT_SIZE,
                    frame_size - SHORT_MDCT_SIZE,
                    self.postfilter,
                    pf_next,
                )
        self.postfilter_old = self.postfilter.copy()
        self.postfilter = pf_next.copy()
        if lm != 0:
            self.postfilter_old = self.postfilter.copy()

        if c_coded == 1:
            for k in range(NB_EBANDS):
                self.old_band_e[NB_EBANDS + k] = self.old_band_e[k]
        if not is_transient:
            self.old_log_e2 = self.old_log_e.copy()
            self.old_log_e = self.old_band_e.copy()
        else:
            for k in range(2 * NB_EBANDS):
                var src = self.old_band_e[k]
                if src < self.old_log_e[k]:
                    self.old_log_e[k] = src

        var bg_inc_i = self.loss_duration + m
        if bg_inc_i > 160:
            bg_inc_i = 160
        var max_bg_inc = Float32(bg_inc_i) * 0.001
        for k in range(2 * NB_EBANDS):
            var v = self.background_log_e[k] + max_bg_inc
            var cur = self.old_band_e[k]
            self.background_log_e[k] = v if v < cur else cur
        for c in range(2):
            var base = c * NB_EBANDS
            for i in range(start_band):
                self.old_band_e[base + i] = 0.0
                self.old_log_e[base + i] = -28.0
                self.old_log_e2[base + i] = -28.0
            for i in range(end_band, NB_EBANDS):
                self.old_band_e[base + i] = 0.0
                self.old_log_e[base + i] = -28.0
                self.old_log_e2[base + i] = -28.0

        self.rng = rd.range_value()
        deemphasis(self.decode_mem, self.preemph_mem, out_48k, frame_size, c_out)
        self.loss_duration = 0
        self.had_error = rd.has_error()
        if (not silence) and rd.tell() > total_bits:
            raise Error("BitReaderOverrun")
        return frame_size

    def decode_plc(mut self, frame_size: Int, mut out_48k: List[Float32]) raises -> Int:
        """Generates one concealed frame using decaying noise-based packet-loss concealment."""
        var lm = frame_size_to_lm(frame_size)
        if len(out_48k) < frame_size * self.channels:
            raise Error("OutputTooSmall")
        decode_lost_noise(
            self.mdct,
            self.decode_mem,
            self.old_band_e,
            self.background_log_e,
            self.rng,
            self.channels,
            self.last_start_band,
            self.last_end_band,
            lm,
            self.loss_duration,
        )
        deemphasis(self.decode_mem, self.preemph_mem, out_48k, frame_size, self.channels)
        var ld = self.loss_duration + (1 << lm)
        if ld > 10000:
            ld = 10000
        self.loss_duration = ld
        self.had_error = False
        return frame_size
