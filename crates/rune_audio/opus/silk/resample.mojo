# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/silk/resample.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Delay-compensated SILK-to-48 kHz IIR/FIR resampler (libopus `resampler_private_IIR_FIR`).

Deviations: Rust slices are (list, offset) pairs; `process` takes the input as (list, offset, length)
and writes `out[0:n_out]`. `i16` values are `Int32`, saturated with `sat16` where Rust does.
"""

from rune_audio.opus.silk.arith import OUTPUT_RATE_KHZ, rshift_round, sat16, smlabb, smlawb, smulbb, smulwb, zeros32

comptime FIR_ORDER: Int = 8
comptime MAX_BATCH_MS: Int = 10
comptime MAX_BATCH_IN: Int = 16 * MAX_BATCH_MS


def up2_hq_0() -> List[Int32]:
    return [1746, 14986, -26453]


def up2_hq_1() -> List[Int32]:
    return [6854, 25769, -9994]


def frac_fir_12() -> List[Int32]:
    """Flattened `FRAC_FIR_12[phase][tap]` (12 phases x 4 half-kernel taps, Q15)."""
    return [
        189, -600, 617, 30567,
        117, -159, -1070, 29704,
        52, 221, -2392, 28276,
        -4, 529, -3350, 26341,
        -48, 758, -3956, 23973,
        -80, 905, -4235, 21254,
        -99, 972, -4222, 18278,
        -107, 967, -3957, 15143,
        -103, 896, -3487, 11950,
        -91, 773, -2865, 8798,
        -71, 611, -2143, 5784,
        -46, 425, -1375, 2996,
    ]


struct Resampler(Copyable, Movable):
    """Per-channel rational IIR/FIR resampler from 8/12/16 kHz to 48 kHz."""

    var s_iir: List[Int32]
    var s_fir: List[Int32]
    var delay_buf: List[Int32]
    var fs_in_khz: Int
    var input_delay: Int
    var inv_ratio_q16: Int32

    def __init__(out self):
        self.s_iir = zeros32(6)
        self.s_fir = zeros32(FIR_ORDER)
        self.delay_buf = zeros32(16)
        self.fs_in_khz = 0
        self.input_delay = 0
        self.inv_ratio_q16 = 0

    def init(mut self, fs_in_khz: Int):
        """Resets filter memory and sets the delay and ratio for `fs_in_khz` (8, 12 or 16)."""
        self.s_iir = zeros32(6)
        self.s_fir = zeros32(FIR_ORDER)
        self.delay_buf = zeros32(16)
        self.fs_in_khz = fs_in_khz
        var delay = 7
        var ratio: Int32 = 43691
        if fs_in_khz == 8:
            delay = 0
            ratio = 21846
        elif fs_in_khz == 12:
            delay = 4
            ratio = 32768
        self.input_delay = delay
        self.inv_ratio_q16 = ratio

    def process(mut self, mut out: List[Int32], input: List[Int32], in_off: Int, in_len: Int):
        """Resamples `input[in_off:in_off+in_len]` to 48 kHz into `out` (48 samples for the delayed block,
        then `in_len - fs` tail samples at the rate ratio).
        """
        var fs_in = self.fs_in_khz
        var delay = self.input_delay
        var head = fs_in - delay
        var tail_len = in_len - fs_in
        for i in range(head):
            self.delay_buf[delay + i] = input[in_off + i]
        var delay_block = self.delay_buf.copy()
        _ = self.iir_fir(out, 0, delay_block, 0, fs_in)
        _ = self.iir_fir(out, OUTPUT_RATE_KHZ, input, in_off + head, tail_len)
        for i in range(delay):
            self.delay_buf[i] = input[in_off + in_len - delay + i]

    def iir_fir(mut self, mut out: List[Int32], out_base: Int, rem_list: List[Int32], rem_off: Int, rem_len: Int) -> Int:
        """Upsamples `rem_list[rem_off:+rem_len]` into `out[out_base:]`; returns the samples written."""
        var buf = zeros32(2 * MAX_BATCH_IN + FIR_ORDER)
        for i in range(FIR_ORDER):
            buf[i] = self.s_fir[i]
        var fir = frac_fir_12()
        var batch_size = self.fs_in_khz * MAX_BATCH_MS
        var out_off = 0
        var pos = 0
        var rem_left = rem_len
        while rem_left > 0:
            var n = rem_left
            if n > batch_size:
                n = batch_size
            up2_hq(self.s_iir, buf, FIR_ORDER, rem_list, rem_off + pos, n)
            var max_idx_q16 = Int32(n) << 17
            out_off += interp_fir(out, out_base + out_off, buf, max_idx_q16, self.inv_ratio_q16, fir)
            for i in range(FIR_ORDER):
                buf[i] = buf[2 * n + i]
            pos += n
            rem_left -= n
        for i in range(FIR_ORDER):
            self.s_fir[i] = buf[i]
        return out_off


def up2_hq(
    mut state: List[Int32],
    mut out: List[Int32],
    out_base: Int,
    input: List[Int32],
    in_off: Int,
    n: Int,
):
    """2x upsampling with two 3-section all-pass chains (Q10 state)."""
    var c0 = up2_hq_0()
    var c1 = up2_hq_1()
    for k in range(n):
        var in32 = input[in_off + k] << 10

        # Even output branch.
        var y0 = in32 - state[0]
        var x0 = smulwb(y0, c0[0])
        var o0 = state[0] + x0
        state[0] = in32 + x0

        var y1 = o0 - state[1]
        var x1 = smulwb(y1, c0[1])
        var o1 = state[1] + x1
        state[1] = o0 + x1

        var y2 = o1 - state[2]
        var x2 = smlawb(y2, y2, c0[2])
        var even = state[2] + x2
        state[2] = o1 + x2
        out[out_base + 2 * k] = sat16(rshift_round(even, 10))

        # Odd output branch.
        var y3 = in32 - state[3]
        var x3 = smulwb(y3, c1[0])
        var o3 = state[3] + x3
        state[3] = in32 + x3

        var y4 = o3 - state[4]
        var x4 = smulwb(y4, c1[1])
        var o4 = state[4] + x4
        state[4] = o3 + x4

        var y5 = o4 - state[5]
        var x5 = smlawb(y5, y5, c1[2])
        var odd = state[5] + x5
        state[5] = o4 + x5
        out[out_base + 2 * k + 1] = sat16(rshift_round(odd, 10))


def interp_fir(
    mut out: List[Int32],
    out_base: Int,
    buf: List[Int32],
    max_idx_q16: Int32,
    step_q16: Int32,
    fir: List[Int32],
) -> Int:
    var count = 0
    var idx_q16: Int32 = 0
    while idx_q16 < max_idx_q16:
        var phase = Int(smulwb(idx_q16 & 0xFFFF, 12))
        var b = Int(idx_q16 >> 16)
        var fw = phase * 4
        var rv = (11 - phase) * 4
        var acc = smulbb(buf[b], fir[fw])
        acc = smlabb(acc, buf[b + 1], fir[fw + 1])
        acc = smlabb(acc, buf[b + 2], fir[fw + 2])
        acc = smlabb(acc, buf[b + 3], fir[fw + 3])
        acc = smlabb(acc, buf[b + 4], fir[rv + 3])
        acc = smlabb(acc, buf[b + 5], fir[rv + 2])
        acc = smlabb(acc, buf[b + 6], fir[rv + 1])
        acc = smlabb(acc, buf[b + 7], fir[rv + 0])
        out[out_base + count] = sat16(rshift_round(acc, 15))
        count += 1
        idx_q16 += step_q16
    return count
