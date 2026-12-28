# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/celt/synth.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CELT frame-header helpers (postfilter, TF resolution, post-loss energy guard), pitch comb
postfilter, IMDCT synthesis, and 0.85 de-emphasis.

Deviations: `decode_mem` is one flat list with channel `c` at `c * MEM_STRIDE`; functions that take a
Rust per-channel slice take the channel base offset explicitly.
"""

from std.math import isfinite

from rune_audio.opus.range import RangeDecoder
from rune_audio.opus.celt.folding import denormalise_bands, zeros_f
from rune_audio.opus.celt.mdct import MdctPlan, mdct_backward
from rune_audio.opus.celt.tables import (
    COMBFILTER_MAXPERIOD,
    COMBFILTER_MINPERIOD,
    DECODE_BUFFER_SIZE,
    INV_SIG_SCALE,
    MAX_FRAME_SIZE,
    MAX_LM,
    MEM_STRIDE,
    NB_EBANDS,
    OVERLAP,
    PREEMPH_COEF,
    SHORT_MDCT_SIZE,
    VERY_SMALL,
    tbl_comb_gains,
    tbl_tapset_icdf,
    tbl_tf_select_table,
    tbl_window120,
)


struct PostfilterState(Copyable, Movable):
    var period: Int
    var gain: Float32
    var tapset: Int

    def __init__(out self):
        self.period = 0
        self.gain = 0.0
        self.tapset = 0

    def __init__(out self, period: Int, gain: Float32, tapset: Int):
        self.period = period
        self.gain = gain
        self.tapset = tapset


def shift_decode_mem(mut decode_mem: List[Float32], channels: Int, n: Int):
    """Slides each channel's history left by `n` samples (`copy_within(n..MEM_STRIDE, 0)`)."""
    for c in range(channels):
        var base = c * MEM_STRIDE
        for j in range(MEM_STRIDE - n):
            decode_mem[base + j] = decode_mem[base + n + j]


def decode_postfilter(mut rd: RangeDecoder, total_bits: Int) -> PostfilterState:
    var octave = Int(rd.dec_uint(6))
    var pitch = (16 << octave) + Int(rd.dec_bits(4 + octave)) - 1
    if pitch < COMBFILTER_MINPERIOD:
        pitch = COMBFILTER_MINPERIOD
    if pitch > COMBFILTER_MAXPERIOD - 1:
        pitch = COMBFILTER_MAXPERIOD - 1
    var qg = Int(rd.dec_bits(3))
    var tapset = 0
    if rd.tell() + 2 <= total_bits:
        tapset = rd.dec_icdf(tbl_tapset_icdf(), 2)
        if tapset > 2:
            tapset = 2
    return PostfilterState(pitch, 0.09375 * Float32(qg + 1), tapset)


def apply_plc_energy_safety(
    mut old_band_e: List[Float32],
    old_log_e: List[Float32],
    old_log_e2: List[Float32],
    start: Int,
    end: Int,
    lm: Int,
    loss_duration: Int,
):
    var safety: Float32 = 0.0
    if lm == 0:
        safety = 1.5
    elif lm == 1:
        safety = 0.5
    var missing_i = loss_duration >> lm
    if missing_i > 10:
        missing_i = 10
    var missing = Float32(missing_i)
    for c in range(2):
        var base = c * NB_EBANDS
        for i in range(start, end):
            var idx = base + i
            var e0 = old_band_e[idx]
            var e1 = old_log_e[idx]
            var e2 = old_log_e2[idx]
            var updated: Float32
            if e0 < max(e1, e2):
                var slope = max(max(e1 - e0, 0.5 * (e2 - e0)), Float32(0.0))
                updated = max(e0 - (1.0 + missing) * slope, Float32(-20.0))
            else:
                updated = min(min(e0, e1), e2)
            old_band_e[idx] = updated - safety


def tf_decode(
    start: Int,
    end: Int,
    is_transient: Bool,
    mut tf_res: List[Int],
    lm: Int,
    mut rd: RangeDecoder,
):
    var budget = rd.storage() * 8
    var tell = rd.tell()
    var logp = 2 if is_transient else 4
    var tf_select_rsv = 0
    if lm > 0 and tell + logp + 1 <= budget:
        tf_select_rsv = 1
    budget -= tf_select_rsv
    var curr = 0
    var tf_changed = 0
    for i in range(start, end):
        if tell + logp <= budget:
            curr = curr ^ rd.dec_bit_logp(logp)
            tell = rd.tell()
            tf_changed = tf_changed | curr
        tf_res[i] = curr
        logp = 4 if is_transient else 5
    var tbl = tbl_tf_select_table()
    var row = lm * 8
    var base = 4 if is_transient else 0
    var tf_select = 0
    if tf_select_rsv != 0 and tbl[row + base + tf_changed] != tbl[row + base + 2 + tf_changed]:
        tf_select = rd.dec_bit_logp(1)
    for i in range(start, end):
        tf_res[i] = tbl[row + base + 2 * tf_select + tf_res[i]]


def comb_filter(
    mut mem: List[Float32],
    base: Int,
    start: Int,
    len_: Int,
    pf0: PostfilterState,
    pf1: PostfilterState,
):
    """Pitch comb postfilter over `mem[base + start .. base + start + len_]`."""
    if pf0.gain == 0.0 and pf1.gain == 0.0:
        return
    var t0 = pf0.period
    if t0 < COMBFILTER_MINPERIOD:
        t0 = COMBFILTER_MINPERIOD
    if t0 > COMBFILTER_MAXPERIOD - 1:
        t0 = COMBFILTER_MAXPERIOD - 1
    var t1 = pf1.period
    if t1 < COMBFILTER_MINPERIOD:
        t1 = COMBFILTER_MINPERIOD
    if t1 > COMBFILTER_MAXPERIOD - 1:
        t1 = COMBFILTER_MAXPERIOD - 1
    var gains = tbl_comb_gains()
    var g0 = [gains[pf0.tapset * 3 + 0], gains[pf0.tapset * 3 + 1], gains[pf0.tapset * 3 + 2]]
    var g1 = [gains[pf1.tapset * 3 + 0], gains[pf1.tapset * 3 + 1], gains[pf1.tapset * 3 + 2]]
    var g00 = pf0.gain * g0[0]
    var g01 = pf0.gain * g0[1]
    var g02 = pf0.gain * g0[2]
    var g10 = pf1.gain * g1[0]
    var g11 = pf1.gain * g1[1]
    var g12 = pf1.gain * g1[2]

    var overlap = 0
    if not (pf0.gain == pf1.gain and t0 == t1 and pf0.tapset == pf1.tapset):
        overlap = OVERLAP if OVERLAP < len_ else len_

    var win = tbl_window120()
    for i in range(overlap):
        var pos = base + start + i
        var w = win[i]
        var f = w * w
        var omf = 1.0 - f
        var p0 = pos - t0
        var p1 = pos - t1
        var s0 = omf * (g00 * mem[p0] + g01 * (mem[p0 + 1] + mem[p0 - 1]) + g02 * (mem[p0 + 2] + mem[p0 - 2]))
        var s1 = f * (g10 * mem[p1] + g11 * (mem[p1 + 1] + mem[p1 - 1]) + g12 * (mem[p1 + 2] + mem[p1 - 2]))
        mem[pos] = mem[pos] + (s0 + s1)
    if pf1.gain == 0.0:
        return
    for i in range(overlap, len_):
        var pos = base + start + i
        var p1 = pos - t1
        mem[pos] = mem[pos] + (g10 * mem[p1] + g11 * (mem[p1 + 1] + mem[p1 - 1]) + g12 * (mem[p1 + 2] + mem[p1 - 2]))


def celt_synthesis(
    mdct: MdctPlan,
    x_all: List[Float32],
    mut decode_mem: List[Float32],
    old_band_e: List[Float32],
    start: Int,
    end: Int,
    c_coded: Int,
    c_out: Int,
    is_transient: Bool,
    lm: Int,
    silence: Bool,
):
    var m = 1 << lm
    var n = m * SHORT_MDCT_SIZE
    var blocks = 1
    var nb = n
    var shift = MAX_LM - lm
    if is_transient:
        blocks = m
        nb = SHORT_MDCT_SIZE
        shift = MAX_LM
    var out_start = DECODE_BUFFER_SIZE - n
    var freq = zeros_f(MAX_FRAME_SIZE)

    if c_out == 2 and c_coded == 1:
        denormalise_bands(x_all, 0, freq, old_band_e, 0, start, end, m, silence)
        for c in range(2):
            var base = c * MEM_STRIDE + out_start
            for b in range(blocks):
                mdct_backward(mdct, freq, b, decode_mem, base + nb * b, shift, blocks)
    elif c_out == 1 and c_coded == 2:
        var freq2 = zeros_f(MAX_FRAME_SIZE)
        denormalise_bands(x_all, 0, freq, old_band_e, 0, start, end, m, silence)
        denormalise_bands(x_all, n, freq2, old_band_e, NB_EBANDS, start, end, m, silence)
        for a in range(n):
            freq[a] = 0.5 * (freq[a] + freq2[a])
        var base = out_start
        for b in range(blocks):
            mdct_backward(mdct, freq, b, decode_mem, base + nb * b, shift, blocks)
    else:
        for c in range(c_out):
            denormalise_bands(x_all, c * n, freq, old_band_e, c * NB_EBANDS, start, end, m, silence)
            var base = c * MEM_STRIDE + out_start
            for b in range(blocks):
                mdct_backward(mdct, freq, b, decode_mem, base + nb * b, shift, blocks)


def deemphasis(
    decode_mem: List[Float32],
    mut preemph_mem: List[Float32],
    mut out_48k: List[Float32],
    frame_size: Int,
    channels: Int,
):
    var out_start = DECODE_BUFFER_SIZE - frame_size
    for c in range(channels):
        var m = preemph_mem[c]
        var base = c * MEM_STRIDE + out_start
        for j in range(frame_size):
            var xv = decode_mem[base + j]
            var tmp = xv + VERY_SMALL + m
            m = PREEMPH_COEF * tmp
            var sample = tmp * INV_SIG_SCALE
            out_48k[j * channels + c] = sample if isfinite(sample) else Float32(0.0)
        preemph_mem[c] = m if isfinite(m) else Float32(0.0)
