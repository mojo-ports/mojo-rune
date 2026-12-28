# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/celt/rate.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 6716 4.3.3 CELT per-band bit allocation and pulse-cache lookup.

Deviations: the Rust `InterpInput` struct is passed as separate arguments. Integers are `Int`
(upstream `i32`); `fine_priority` values are `Int` 0/1 (upstream `u8`).
"""

from rune_audio.opus.range import RangeDecoder
from rune_audio.opus.celt.tables import (
    BITALLOC_SIZE,
    LOG_MAX_PSEUDO,
    MAX_FINE_BITS,
    FINE_OFFSET,
    tbl_band_allocation,
    tbl_cache_bits,
    tbl_cache_caps,
    tbl_cache_index,
    tbl_e_bands,
    tbl_log2_frac_table,
    tbl_log_n,
)

comptime NB_EBANDS_RATE: Int = 21
comptime BITRES_RATE: Int = 3
comptime ALLOC_STEPS: Int = 6


def get_pulses(i: Int) -> Int:
    """Maps a pseudo-pulse index (`0..=40`) to the PVQ pulse count `K`."""
    if i < 8:
        return i
    return (8 + (i & 7)) << ((i >> 3) - 1)


def cache_at(band: Int, lm: Int, idx: Int) -> Int:
    """`pulse_cache_row(band, lm)[idx]` (a negative row offset selects `CACHE_BITS[0]` only)."""
    var row_idx = (lm + 1) * NB_EBANDS_RATE + band
    var offset = tbl_cache_index()[row_idx]
    if offset < 0:
        if idx == 0:
            return Int(tbl_cache_bits()[0])
        return 0
    return Int(tbl_cache_bits()[offset + idx])


def bits2pulses(band: Int, lm: Int, bits: Int) -> Int:
    """Nearest cached pseudo-pulse index for `bits` (1/8-bit units)."""
    var lo = 0
    var hi = cache_at(band, lm, 0)
    var target = bits - 1
    for _ in range(LOG_MAX_PSEUDO):
        var mid = (lo + hi + 1) >> 1
        if cache_at(band, lm, mid) >= target:
            hi = mid
        else:
            lo = mid
    var lo_bits: Int
    if lo == 0:
        lo_bits = -1
    else:
        lo_bits = cache_at(band, lm, lo)
    if target - lo_bits <= cache_at(band, lm, hi) - target:
        return lo
    return hi


def pulses2bits(band: Int, lm: Int, pulses: Int) -> Int:
    if pulses == 0:
        return 0
    return cache_at(band, lm, pulses) + 1


def init_caps(mut cap: List[Int], lm: Int, channels: Int):
    var eb = tbl_e_bands()
    var cc = tbl_cache_caps()
    var base = NB_EBANDS_RATE * (2 * lm + channels - 1)
    for i in range(NB_EBANDS_RATE):
        var n = (eb[i + 1] - eb[i]) << lm
        cap[i] = ((Int(cc[base + i]) + 64) * channels * n) >> 2


struct AllocationResult(Copyable, Movable):
    var coded_bands: Int
    var intensity: Int
    var dual_stereo: Bool
    var balance: Int

    def __init__(out self, coded_bands: Int, intensity: Int, dual_stereo: Bool, balance: Int):
        self.coded_bands = coded_bands
        self.intensity = intensity
        self.dual_stereo = dual_stereo
        self.balance = balance


def clt_compute_allocation(
    start: Int,
    end: Int,
    offsets: List[Int],
    cap: List[Int],
    alloc_trim: Int,
    total_in: Int,
    mut pulses: List[Int],
    mut ebits: List[Int],
    mut fine_priority: List[Int],
    channels: Int,
    lm: Int,
    mut rd: RangeDecoder,
) -> AllocationResult:
    """RFC 6716 4.3.3 per-band PVQ and fine-energy allocation (`clt_compute_allocation`)."""
    var eb = tbl_e_bands()
    var ba = tbl_band_allocation()
    var l2f = tbl_log2_frac_table()
    var total = total_in
    if total < 0:
        total = 0
    var skip_start = start
    var one_bit = 1 << BITRES_RATE
    var skip_rsv = 0
    if total >= one_bit:
        skip_rsv = one_bit
    total -= skip_rsv
    var intensity_rsv = 0
    var dual_stereo_rsv = 0
    if channels == 2:
        intensity_rsv = l2f[end - start]
        if intensity_rsv > total:
            intensity_rsv = 0
        else:
            total -= intensity_rsv
            dual_stereo_rsv = 0
            if total >= one_bit:
                dual_stereo_rsv = one_bit
            total -= dual_stereo_rsv

    var bits1 = List[Int]()
    var bits2 = List[Int]()
    var thresh = List[Int]()
    var trim_offset = List[Int]()
    for _ in range(NB_EBANDS_RATE):
        bits1.append(0)
        bits2.append(0)
        thresh.append(0)
        trim_offset.append(0)

    for j in range(start, end):
        var width0 = eb[j + 1] - eb[j]
        var t1 = channels << BITRES_RATE
        var t2 = ((3 * width0) << lm) << BITRES_RATE
        thresh[j] = t1 if t1 > (t2 >> 4) else (t2 >> 4)
        var trim = (channels * width0 * (alloc_trim - 5 - lm) * (end - j - 1) * (1 << (lm + BITRES_RATE))) >> 6
        if (width0 << lm) == 1:
            trim -= channels << BITRES_RATE
        trim_offset[j] = trim

    var lo = 1
    var hi = BITALLOC_SIZE - 1
    while lo <= hi:
        var mid = (lo + hi) >> 1
        var row = mid * NB_EBANDS_RATE
        var done = False
        var psum = 0
        var j = end - 1
        while j >= start:
            var width0 = eb[j + 1] - eb[j]
            var bitsj = ((channels * width0 * ba[row + j]) << lm) >> 2
            if bitsj > 0:
                bitsj = bitsj + trim_offset[j]
                if bitsj < 0:
                    bitsj = 0
            bitsj += offsets[j]
            if bitsj >= thresh[j] or done:
                done = True
                psum += bitsj if bitsj < cap[j] else cap[j]
            elif bitsj >= (channels << BITRES_RATE):
                psum += channels << BITRES_RATE
            j -= 1
        if psum > total:
            hi = mid - 1
        else:
            lo = mid + 1

    var hi_row = lo
    var lo_row = lo - 1
    for j in range(start, end):
        var width0 = eb[j + 1] - eb[j]
        var bits1j = ((channels * width0 * ba[lo_row * NB_EBANDS_RATE + j]) << lm) >> 2
        var bits2j: Int
        if hi_row >= BITALLOC_SIZE:
            bits2j = cap[j]
        else:
            bits2j = ((channels * width0 * ba[hi_row * NB_EBANDS_RATE + j]) << lm) >> 2
        if bits1j > 0:
            bits1j = bits1j + trim_offset[j]
            if bits1j < 0:
                bits1j = 0
        if bits2j > 0:
            bits2j = bits2j + trim_offset[j]
            if bits2j < 0:
                bits2j = 0
        if lo_row > 0:
            bits1j += offsets[j]
        bits2j += offsets[j]
        if offsets[j] > 0:
            skip_start = j
        bits1[j] = bits1j
        var b2 = bits2j - bits1j
        if b2 < 0:
            b2 = 0
        bits2[j] = b2

    return interp_bits2pulses(
        start,
        end,
        skip_start,
        bits1,
        bits2,
        thresh,
        cap,
        total,
        skip_rsv,
        intensity_rsv,
        dual_stereo_rsv,
        channels,
        lm,
        pulses,
        ebits,
        fine_priority,
        rd,
    )


def interp_bits2pulses(
    start: Int,
    end: Int,
    skip_start: Int,
    bits1: List[Int],
    bits2: List[Int],
    thresh: List[Int],
    cap: List[Int],
    total_in: Int,
    skip_rsv: Int,
    intensity_rsv_in: Int,
    dual_stereo_rsv_in: Int,
    channels: Int,
    lm: Int,
    mut bits: List[Int],
    mut ebits: List[Int],
    mut fine_priority: List[Int],
    mut rd: RangeDecoder,
) -> AllocationResult:
    var eb = tbl_e_bands()
    var l2f = tbl_log2_frac_table()
    var log_n = tbl_log_n()
    var stereo_shift = 0
    if channels > 1:
        stereo_shift = 1
    var alloc_floor = channels << BITRES_RATE
    var one_bit = 1 << BITRES_RATE
    var log_m = lm << BITRES_RATE
    var lo = 0
    var hi = 1 << ALLOC_STEPS
    for _ in range(ALLOC_STEPS):
        var mid = (lo + hi) >> 1
        var psum = 0
        var done = False
        var j = end - 1
        while j >= start:
            var tmp = bits1[j] + ((mid * bits2[j]) >> ALLOC_STEPS)
            if tmp >= thresh[j] or done:
                done = True
                psum += tmp if tmp < cap[j] else cap[j]
            elif tmp >= alloc_floor:
                psum += alloc_floor
            j -= 1
        if psum > total_in:
            hi = mid
        else:
            lo = mid

    var psum = 0
    var done = False
    var jj = end - 1
    while jj >= start:
        var tmp = bits1[jj] + ((lo * bits2[jj]) >> ALLOC_STEPS)
        if tmp < thresh[jj] and not done:
            if tmp >= alloc_floor:
                tmp = alloc_floor
            else:
                tmp = 0
        else:
            done = True
        if tmp > cap[jj]:
            tmp = cap[jj]
        bits[jj] = tmp
        psum += tmp
        jj -= 1

    var total = total_in
    var intensity_rsv = intensity_rsv_in
    var dual_stereo_rsv = dual_stereo_rsv_in
    var coded_bands = end
    while True:
        var j = coded_bands - 1
        if j <= skip_start:
            total += skip_rsv
            break
        var span = eb[coded_bands] - eb[start]
        var left = total - psum
        var percoeff = tdiv(left, span)
        var rem_left = left - span * percoeff
        var rem = rem_left - (eb[j] - eb[start])
        if rem < 0:
            rem = 0
        var band_width = eb[coded_bands] - eb[j]
        var band_bits = bits[j] + percoeff * band_width + rem
        var need = thresh[j]
        if alloc_floor + one_bit > need:
            need = alloc_floor + one_bit
        if band_bits >= need:
            if rd.dec_bit_logp(1) != 0:
                break
            psum += one_bit
            band_bits -= one_bit
        psum -= bits[j] + intensity_rsv
        if intensity_rsv > 0:
            intensity_rsv = l2f[j - start]
        psum += intensity_rsv
        if band_bits >= alloc_floor:
            psum += alloc_floor
            bits[j] = alloc_floor
        else:
            bits[j] = 0
        coded_bands -= 1

    var intensity = 0
    if intensity_rsv > 0:
        intensity = start + Int(rd.dec_uint(UInt32(coded_bands + 1 - start)))
    if intensity <= start:
        total += dual_stereo_rsv
        dual_stereo_rsv = 0
    var dual_stereo = False
    if dual_stereo_rsv > 0:
        dual_stereo = rd.dec_bit_logp(1) != 0

    var span2 = eb[coded_bands] - eb[start]
    var left2 = total - psum
    var percoeff2 = tdiv(left2, span2)
    left2 -= span2 * percoeff2
    for j in range(start, coded_bands):
        bits[j] += percoeff2 * (eb[j + 1] - eb[j])
    for j in range(start, coded_bands):
        var tmp = eb[j + 1] - eb[j]
        if left2 < tmp:
            tmp = left2
        bits[j] += tmp
        left2 -= tmp

    var balance = 0
    for j in range(start, coded_bands):
        var n = (eb[j + 1] - eb[j]) << lm
        var bit = bits[j] + balance
        var excess: Int
        if n > 1:
            excess = bit - cap[j]
            if excess < 0:
                excess = 0
            bits[j] = bit - excess
            var extra_dof = 0
            if channels == 2 and n > 2 and (not dual_stereo) and j < intensity:
                extra_dof = 1
            var den = channels * n + extra_dof
            var nclogn = den * (log_n[j] + log_m)
            var offset = (nclogn >> 1) - den * FINE_OFFSET
            if n == 2:
                offset += (den << BITRES_RATE) >> 2
            if bits[j] + offset < ((den * 2) << BITRES_RATE):
                offset += nclogn >> 2
            elif bits[j] + offset < ((den * 3) << BITRES_RATE):
                offset += nclogn >> 3
            var ebv = bits[j] + offset + (den << (BITRES_RATE - 1))
            if ebv < 0:
                ebv = 0
            ebv = tdiv(ebv, den) >> BITRES_RATE
            if channels * ebv > (bits[j] >> BITRES_RATE):
                ebv = (bits[j] >> stereo_shift) >> BITRES_RATE
            if ebv > MAX_FINE_BITS:
                ebv = MAX_FINE_BITS
            ebits[j] = ebv
            fine_priority[j] = 1 if ebv * (den << BITRES_RATE) >= bits[j] + offset else 0
            bits[j] -= (channels * ebv) << BITRES_RATE
        else:
            var ex = bit - alloc_floor
            if ex < 0:
                ex = 0
            bits[j] = bit - ex
            ebits[j] = 0
            fine_priority[j] = 1
            excess = ex
        if excess > 0:
            var extra_fine = excess >> (stereo_shift + BITRES_RATE)
            var room = MAX_FINE_BITS - ebits[j]
            if extra_fine > room:
                extra_fine = room
            ebits[j] += extra_fine
            var extra_bits = (extra_fine * channels) << BITRES_RATE
            fine_priority[j] = 1 if extra_bits >= excess - balance else 0
            excess -= extra_bits
        balance = excess

    for j in range(coded_bands, end):
        var ebv2 = (bits[j] >> stereo_shift) >> BITRES_RATE
        ebits[j] = ebv2
        bits[j] = 0
        fine_priority[j] = 1 if ebv2 < 1 else 0

    return AllocationResult(coded_bands, intensity, dual_stereo, balance)


def tdiv(a: Int, b: Int) -> Int:
    """Rust integer `/` (truncates toward zero)."""
    var q = a // b
    if (a % b != 0) and ((a < 0) != (b < 0)):
        q += 1
    return q
