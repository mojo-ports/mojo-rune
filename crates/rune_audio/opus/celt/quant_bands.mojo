# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/celt/quant_bands.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 6716 4.3.2 CELT coarse, fine, and residual energy decoding.

Deviations: `old_e_bands` is a `List[Float32]` of `2 * NB_EBANDS` entries (channel `c` at `c * 21`).
"""

from rune_audio.opus.range import RangeDecoder
from rune_audio.opus.celt.tables import (
    BETA_INTRA,
    MAX_FINE_BITS,
    NB_EBANDS,
    tbl_beta_coef,
    tbl_e_prob_model,
    tbl_pred_coef,
    tbl_small_energy_icdf,
)


def unquant_coarse_energy(
    start: Int,
    end: Int,
    mut old_e_bands: List[Float32],
    intra: Bool,
    mut rd: RangeDecoder,
    channels: Int,
    lm: Int,
):
    """Decodes coarse log-energy values in `start..end` using Laplace coding and 2D AR prediction."""
    var pm = tbl_e_prob_model()
    var pm_base = (lm * 2 + (1 if intra else 0)) * 42
    var coef: Float32 = 0.0
    var beta: Float32 = BETA_INTRA
    if not intra:
        coef = tbl_pred_coef()[lm]
        beta = tbl_beta_coef()[lm]
    var small_icdf = tbl_small_energy_icdf()
    var budget = rd.storage() * 8
    var prev = List[Float32]()
    prev.append(0.0)
    prev.append(0.0)

    for i in range(start, end):
        for c in range(channels):
            var tell = rd.tell()
            var qi: Int
            if budget - tell >= 15:
                var pi = 2 * (i if i < 20 else 20)
                qi = rd.dec_laplace(Int(pm[pm_base + pi]) << 7, Int(pm[pm_base + pi + 1]) << 6)
            elif budget - tell >= 2:
                var raw = rd.dec_icdf(small_icdf, 2)
                qi = (raw >> 1) ^ -(raw & 1)
            elif budget - tell >= 1:
                qi = -rd.dec_bit_logp(1)
            else:
                qi = -1
            var q = Float32(qi)
            var idx = c * NB_EBANDS + i
            var old_e = old_e_bands[idx]
            if old_e < -9.0:
                old_e = -9.0
            old_e_bands[idx] = coef * old_e + prev[c] + q
            prev[c] = prev[c] + (q - beta * q)


def unquant_fine_energy(
    start: Int,
    end: Int,
    mut old_e_bands: List[Float32],
    fine_quant: List[Int],
    mut rd: RangeDecoder,
    channels: Int,
):
    """Decodes scalar fine-energy refinement bits for bands in `start..end`."""
    for i in range(start, end):
        var fq = fine_quant[i]
        if fq <= 0:
            continue
        var step = Float32(1 << (14 - fq)) * Float32(1.0 / 16384.0)
        for c in range(channels):
            var q2 = Float32(rd.dec_bits(fq))
            old_e_bands[c * NB_EBANDS + i] = old_e_bands[c * NB_EBANDS + i] + ((q2 + 0.5) * step - 0.5)


def unquant_energy_finalise(
    start: Int,
    end: Int,
    mut old_e_bands: List[Float32],
    fine_quant: List[Int],
    fine_priority: List[Int],
    bits_left_in: Int,
    mut rd: RangeDecoder,
    channels: Int,
):
    """Consumes any leftover whole bits after PVQ decoding to refine band energies by 1 bit/band."""
    var bits_left = bits_left_in
    for prio in range(2):
        for i in range(start, end):
            if bits_left < channels:
                break
            if fine_quant[i] >= MAX_FINE_BITS or fine_priority[i] != prio:
                continue
            var step = Float32(1 << (14 - fine_quant[i] - 1)) * Float32(1.0 / 16384.0)
            for c in range(channels):
                var q2 = Float32(rd.dec_bits(1))
                old_e_bands[c * NB_EBANDS + i] = old_e_bands[c * NB_EBANDS + i] + (q2 - 0.5) * step
                bits_left -= 1
