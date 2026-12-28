# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/celt/plc.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Basic noise-based CELT packet-loss concealment (RFC 6716 / libopus `celt_decode_lost`)."""

from std.memory import bitcast

from rune_audio.opus.celt.cwrs_vq import renormalise_vector
from rune_audio.opus.celt.folding import zeros_f
from rune_audio.opus.celt.math import celt_lcg_rand
from rune_audio.opus.celt.mdct import MdctPlan
from rune_audio.opus.celt.synth import celt_synthesis
from rune_audio.opus.celt.tables import (
    DECODE_BUFFER_SIZE,
    MAX_FRAME_SIZE,
    MEM_STRIDE,
    NB_EBANDS,
    SHORT_MDCT_SIZE,
    tbl_e_bands,
)


def decode_lost_noise(
    mdct: MdctPlan,
    mut decode_mem: List[Float32],
    mut old_band_e: List[Float32],
    background_log_e: List[Float32],
    mut rng: UInt32,
    channels: Int,
    start: Int,
    end: Int,
    lm: Int,
    loss_duration: Int,
):
    """Synthesizes one concealed frame using decaying band-matched LCG comfort noise."""
    var e_bands = tbl_e_bands()
    var n = SHORT_MDCT_SIZE << lm
    for c in range(channels):
        var base = c * MEM_STRIDE
        for j in range(MEM_STRIDE - n):
            decode_mem[base + j] = decode_mem[base + n + j]

    var x = zeros_f(2 * MAX_FRAME_SIZE)
    if end <= start:
        celt_synthesis(mdct, x, decode_mem, old_band_e, 0, 0, channels, channels, False, lm, True)
        return

    var decay: Float32 = 1.5 if loss_duration == 0 else 0.5
    for c in range(channels):
        for i in range(start, end):
            var idx = c * NB_EBANDS + i
            var cand = old_band_e[idx] - decay
            old_band_e[idx] = background_log_e[idx] if background_log_e[idx] > cand else cand

    var seed = rng
    for c in range(channels):
        for i in range(start, end):
            var boffs = c * n + (e_bands[i] << lm)
            var blen = (e_bands[i + 1] - e_bands[i]) << lm
            for k in range(boffs, boffs + blen):
                seed = celt_lcg_rand(seed)
                var sv = Int32(bitcast[DType.int32](seed))
                x[k] = Float32(sv >> 20)
            renormalise_vector(x, boffs, blen, 1.0)
    rng = seed

    celt_synthesis(mdct, x, decode_mem, old_band_e, start, end, channels, channels, False, lm, False)
