# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/celt/folding.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CELT band helpers: denormalization, anti-collapse, stereo merge, Haar/Hadamard shuffles and
split-angle (`itheta`) decoding.

Deviations: Rust `BandCtx<'a, 'b>` holds `rd: &mut RangeDecoder`; here the range decoder is a separate
`mut rd` argument and `BandCtx` holds only the scalar fields. Integers are `Int` (upstream `i32`/
`usize`); `u32` where upstream uses `u32`.
"""

from rune_audio.opus.range import RangeDecoder
from rune_audio.opus.celt.math import (
    bitexact_cos,
    bitexact_log2tan,
    celt_lcg_rand,
    exp2_f32,
    frac_mul16,
    isqrt32,
    sqrt_f32,
)
from rune_audio.opus.celt.cwrs_vq import renormalise_vector
from rune_audio.opus.celt.tables import (
    MAX_BAND_SIZE,
    QTHETA_OFFSET,
    QTHETA_OFFSET_TWOPHASE,
    SHORT_MDCT_SIZE,
    tbl_e_bands,
    tbl_e_means,
    tbl_log_n,
)
from rune_audio.opus.silk.arith import zeros32

comptime BITRES_F: Int = 3
comptime ONE_BIT: Int = 1 << BITRES_F
comptime FRAC_1_SQRT_2_F32: Float32 = 0.70710677
comptime SQRT_2_F32: Float32 = 1.4142135


def ordery_table() -> List[Int]:
    return [1, 0, 3, 0, 2, 1, 7, 0, 4, 3, 6, 1, 5, 2, 15, 0, 8, 7, 12, 3, 11, 4, 14, 1, 9, 6, 13, 2, 10, 5]


def exp2_table8(i: Int) -> Int:
    var t = [16384, 17866, 19483, 21247, 23170, 25267, 27554, 30048]
    return t[i]


struct BandCtx(Copyable, Movable):
    var band: Int
    var intensity: Int
    var spread: Int
    var tf_change: Int
    var remaining_bits: Int
    var seed: UInt32
    var disable_inv: Bool

    def __init__(out self, seed: UInt32, disable_inv: Bool):
        self.band = 0
        self.intensity = 0
        self.spread = 0
        self.tf_change = 0
        self.remaining_bits = 0
        self.seed = seed
        self.disable_inv = disable_inv


struct SplitCtx(Copyable, Movable):
    var inv: Bool
    var imid: Int
    var iside: Int
    var delta: Int
    var itheta: Int
    var qalloc: Int

    def __init__(out self, inv: Bool, imid: Int, iside: Int, delta: Int, itheta: Int, qalloc: Int):
        self.inv = inv
        self.imid = imid
        self.iside = iside
        self.delta = delta
        self.itheta = itheta
        self.qalloc = qalloc


def denormalise_bands(
    x: List[Float32],
    x_off: Int,
    mut freq: List[Float32],
    band_log_e: List[Float32],
    be_off: Int,
    start: Int,
    end: Int,
    m: Int,
    silence: Bool,
):
    """Denormalizes unit-energy residual bands into `freq[0:m*120]` using `band_log_e + E_MEANS`."""
    var E_BANDS_TBL = tbl_e_bands()
    var E_MEANS_TBL = tbl_e_means()
    var n = m * SHORT_MDCT_SIZE
    if silence or start >= end:
        for i in range(n):
            freq[i] = 0.0
        return
    var lead = m * E_BANDS_TBL[start]
    for i in range(lead):
        freq[i] = 0.0
    for i in range(start, end):
        var lo = m * E_BANDS_TBL[i]
        var hi = m * E_BANDS_TBL[i + 1]
        var lg = band_log_e[be_off + i] + E_MEANS_TBL[i]
        if lg > 32.0:
            lg = 32.0
        var g = exp2_f32(lg)
        for idx in range(lo, hi):
            freq[idx] = x[x_off + idx] * g
    var bound = m * E_BANDS_TBL[end]
    for i in range(bound, n):
        freq[i] = 0.0


def anti_collapse(
    mut x_all: List[Float32],
    collapse_masks: List[UInt32],
    lm: Int,
    channels: Int,
    size: Int,
    start: Int,
    end: Int,
    log_e: List[Float32],
    prev1_log_e: List[Float32],
    prev2_log_e: List[Float32],
    pulses: List[Int],
    seed_in: UInt32,
):
    """Inserts deterministic LCG noise into collapsed short-block slots during transients."""
    var E_BANDS_TBL = tbl_e_bands()
    var seed = seed_in
    var sub_blocks = 1 << lm
    for i in range(start, end):
        var pulse_bits = pulses[i]
        var n0 = E_BANDS_TBL[i + 1] - E_BANDS_TBL[i]
        var depth = ((1 + pulse_bits) // n0) >> lm
        var thresh = 0.5 * exp2_f32(-0.125 * Float32(depth))
        var sqrt_1 = Float32(1.0) / sqrt_f32(Float32((n0 << lm)))
        for c in range(channels):
            var prev1 = prev1_log_e[c * 21 + i]
            var prev2 = prev2_log_e[c * 21 + i]
            if channels == 1:
                if prev1_log_e[21 + i] > prev1:
                    prev1 = prev1_log_e[21 + i]
                if prev2_log_e[21 + i] > prev2:
                    prev2 = prev2_log_e[21 + i]
            var mn = prev1
            if prev2 < mn:
                mn = prev2
            var e_diff = log_e[c * 21 + i] - mn
            if e_diff < 0.0:
                e_diff = 0.0
            var r = 2.0 * exp2_f32(-e_diff)
            if lm == 3:
                r = r * SQRT_2_F32
            var rv = r
            if thresh < rv:
                rv = thresh
            r = rv * sqrt_1
            var boffs = c * size + (E_BANDS_TBL[i] << lm)
            var mask = collapse_masks[i * channels + c]
            var renormalize = False
            for k in range(sub_blocks):
                if (mask & (UInt32(1) << UInt32(k))) == 0:
                    for j in range(n0):
                        seed = celt_lcg_rand(seed)
                        if (seed & 0x8000) != 0:
                            x_all[boffs + (j << lm) + k] = r
                        else:
                            x_all[boffs + (j << lm) + k] = -r
                    renormalize = True
            if renormalize:
                renormalise_vector(x_all, boffs, n0 << lm, 1.0)


def stereo_merge(mut x: List[Float32], mut y: List[Float32], mid: Float32):
    var n = len(x)
    var xp: Float32 = 0.0
    var side: Float32 = 0.0
    for i in range(n):
        xp += y[i] * x[i]
        side += y[i] * y[i]
    xp = xp * mid
    var el = mid * mid + side - 2.0 * xp
    var er = mid * mid + side + 2.0 * xp
    if er < 6e-4 or el < 6e-4:
        for i in range(n):
            y[i] = x[i]
        return
    var lgain = 1.0 / sqrt_f32(el)
    var rgain = 1.0 / sqrt_f32(er)
    for i in range(n):
        var l = mid * x[i]
        var r = y[i]
        x[i] = lgain * (l - r)
        y[i] = rgain * (l + r)


def deinterleave_hadamard(mut x: List[Float32], n0: Int, stride: Int, hadamard: Bool):
    var n = n0 * stride
    var tmp = zeros_f(MAX_BAND_SIZE)
    if hadamard:
        var ord_t = ordery_table()
        for i in range(stride):
            var dst_row = ord_t[stride - 2 + i] * n0
            for j in range(n0):
                tmp[dst_row + j] = x[j * stride + i]
    else:
        for i in range(stride):
            for j in range(n0):
                tmp[i * n0 + j] = x[j * stride + i]
    for i in range(n):
        x[i] = tmp[i]


def interleave_hadamard(mut x: List[Float32], n0: Int, stride: Int, hadamard: Bool):
    var n = n0 * stride
    var tmp = zeros_f(MAX_BAND_SIZE)
    if hadamard:
        var ord_t = ordery_table()
        for i in range(stride):
            var src_row = ord_t[stride - 2 + i] * n0
            for j in range(n0):
                tmp[j * stride + i] = x[src_row + j]
    else:
        for i in range(stride):
            for j in range(n0):
                tmp[j * stride + i] = x[i * n0 + j]
    for i in range(n):
        x[i] = tmp[i]


def haar1(mut x: List[Float32], n0: Int, stride: Int):
    var half = n0 >> 1
    for i in range(stride):
        for j in range(half):
            var idx0 = stride * (2 * j) + i
            var idx1 = stride * (2 * j + 1) + i
            var tmp1 = FRAC_1_SQRT_2_F32 * x[idx0]
            var tmp2 = FRAC_1_SQRT_2_F32 * x[idx1]
            x[idx0] = tmp1 + tmp2
            x[idx1] = tmp1 - tmp2


def compute_qn(n: Int, b: Int, offset: Int, pulse_cap: Int, stereo: Bool) -> Int:
    var n2 = 2 * n - 1
    if stereo and n == 2:
        n2 -= 1
    var qb = (b + n2 * offset) // n2
    var lim = b - pulse_cap - (4 << BITRES_F)
    if lim < qb:
        qb = lim
    if (8 << BITRES_F) < qb:
        qb = 8 << BITRES_F
    if qb < ((1 << BITRES_F) >> 1):
        return 1
    var qn = exp2_table8(qb & 7) >> (14 - (qb >> BITRES_F))
    return ((qn + 1) >> 1) << 1


def decode_theta(
    mut ctx: BandCtx,
    mut rd: RangeDecoder,
    n: Int,
    mut b: Int,
    blocks: Int,
    blocks0: Int,
    lm: Int,
    stereo: Bool,
    mut fill: UInt32,
) -> SplitCtx:
    """Decodes the PVQ split angle `itheta` and derives the mid/side gains and delta."""
    var LOG_N_TBL = tbl_log_n()
    var pulse_cap = LOG_N_TBL[ctx.band] + lm * ONE_BIT
    var offset_base = QTHETA_OFFSET
    if stereo and n == 2:
        offset_base = QTHETA_OFFSET_TWOPHASE
    var offset = (pulse_cap >> 1) - offset_base
    var qn = compute_qn(n, b, offset, pulse_cap, stereo)
    if stereo and ctx.band >= ctx.intensity:
        qn = 1
    var tell = rd.tell_frac()
    var itheta = 0
    var inv = False
    if qn != 1:
        var qn_u = UInt32(qn)
        if stereo and n > 2:
            var p0: UInt32 = 3
            var x0 = qn_u // 2
            var ft = p0 * (x0 + 1) + x0
            var fs = rd.decode(ft)
            var x: UInt32
            if fs < (x0 + 1) * p0:
                x = fs // p0
            else:
                x = x0 + 1 + (fs - (x0 + 1) * p0)
            var fl: UInt32
            if x <= x0:
                fl = p0 * x
            else:
                fl = (x - 1 - x0) + (x0 + 1) * p0
            var fh: UInt32
            if x <= x0:
                fh = p0 * (x + 1)
            else:
                fh = (x - x0) + (x0 + 1) * p0
            rd.update(fl, fh, ft)
            itheta = Int(x)
        elif blocks0 > 1 or stereo:
            itheta = Int(rd.dec_uint(qn_u + 1))
        else:
            var half = qn_u >> 1
            var ft = (half + 1) * (half + 1)
            var fm = rd.decode(ft)
            var fl: UInt32
            var fs: UInt32
            var it: UInt32
            if fm < ((half * (half + 1)) >> 1):
                it = (isqrt32(8 * fm + 1) - 1) >> 1
                fl = (it * (it + 1)) >> 1
                fs = it + 1
            else:
                it = (2 * (qn_u + 1) - isqrt32(8 * (ft - fm - 1) + 1)) >> 1
                var rem = qn_u + 1 - it
                fl = ft - ((rem * (rem + 1)) >> 1)
                fs = rem
            itheta = Int(it)
            rd.update(fl, fl + fs, ft)
        itheta = (itheta * 16384) // qn
    elif stereo:
        if b > 2 * ONE_BIT and ctx.remaining_bits > 2 * ONE_BIT:
            inv = rd.dec_bit_logp(2) != 0
        if ctx.disable_inv:
            inv = False
    var qalloc = rd.tell_frac() - tell
    b -= qalloc
    var imid: Int
    var iside: Int
    var delta: Int
    if itheta == 0:
        fill = fill & ((UInt32(1) << UInt32(blocks)) - 1)
        imid = 32767
        iside = 0
        delta = -16384
    elif itheta == 16384:
        fill = fill & (((UInt32(1) << UInt32(blocks)) - 1) << UInt32(blocks))
        imid = 0
        iside = 32767
        delta = 16384
    else:
        var im = bitexact_cos(Int32(itheta))
        var iss = bitexact_cos(Int32(16384 - itheta))
        var d = frac_mul16(Int32((n - 1) << 7), bitexact_log2tan(iss, im))
        imid = Int(im)
        iside = Int(iss)
        delta = Int(d)
    return SplitCtx(inv, imid, iside, delta, itheta, qalloc)


def zeros_f(n: Int) -> List[Float32]:
    var out = List[Float32](capacity=n)
    for _ in range(n):
        out.append(0.0)
    return out^
