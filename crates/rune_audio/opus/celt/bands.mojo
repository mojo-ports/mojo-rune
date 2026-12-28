# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/celt/bands.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 6716 4.3.4 CELT residual band decoding, recursive partitioning, and folding.

Deviations from upstream `bands.rs`:
- Rust sub-slices (`&mut x[a..b]`) become local `List[Float32]` copies that the caller writes back;
  the disjoint `split_at_mut` halves are handled the same way. Optional slices (`Option<&[f32]>`,
  `Option<&mut [f32]>`) become a `List` plus a `Bool` flag.
- The range decoder is a separate `mut rd` argument (see `BandCtx` in folding.mojo).
- `x_all` is one list: x channel at offset 0, y channel at offset `frame_size`.
"""

from std.memory import bitcast

from rune_audio.opus.range import BITRES, RangeDecoder
from rune_audio.opus.celt.cwrs_vq import alg_unquant, renormalise_vector
from rune_audio.opus.celt.folding import (
    BandCtx,
    ONE_BIT,
    decode_theta,
    deinterleave_hadamard,
    haar1,
    interleave_hadamard,
    stereo_merge,
    zeros_f,
)
from rune_audio.opus.celt.math import celt_lcg_rand, sqrt_f32
from rune_audio.opus.celt.rate import bits2pulses, get_pulses, pulses2bits, tdiv, cache_at
from rune_audio.opus.celt.tables import (
    MAX_BAND_SIZE,
    NB_EBANDS,
    SHORT_MDCT_SIZE,
    SPREAD_AGGRESSIVE,
    tbl_e_bands,
)


def bit_interleave_table() -> List[UInt32]:
    return [0, 1, 1, 1, 2, 3, 3, 3, 2, 3, 3, 3, 2, 3, 3, 3]


def bit_deinterleave_table() -> List[UInt32]:
    return [
        0x00, 0x03, 0x0C, 0x0F, 0x30, 0x33, 0x3C, 0x3F, 0xC0, 0xC3, 0xCC, 0xCF, 0xF0, 0xF3, 0xFC, 0xFF,
    ]


def sub_list(src: List[Float32], a: Int, b: Int) -> List[Float32]:
    """Copy of `src[a..b]` (clipped to the list length)."""
    var out = List[Float32](capacity=b - a if b > a else 0)
    var hi = b
    if hi > len(src):
        hi = len(src)
    for i in range(a, hi):
        out.append(src[i])
    return out^


def write_back(mut dst: List[Float32], at: Int, src: List[Float32]):
    for i in range(len(src)):
        dst[at + i] = src[i]


def unquant_band_n1(
    mut ctx: BandCtx,
    mut rd: RangeDecoder,
    mut x: List[Float32],
    mut y: List[Float32],
    has_y: Bool,
    mut lbo: List[Float32],
    has_out: Bool,
) -> UInt32:
    var sign0: UInt32 = 0
    if ctx.remaining_bits >= ONE_BIT:
        sign0 = rd.dec_bits(1)
        ctx.remaining_bits -= ONE_BIT
    x[0] = -1.0 if sign0 != 0 else 1.0
    if has_y:
        var sign1: UInt32 = 0
        if ctx.remaining_bits >= ONE_BIT:
            sign1 = rd.dec_bits(1)
            ctx.remaining_bits -= ONE_BIT
        y[0] = -1.0 if sign1 != 0 else 1.0
    if has_out:
        lbo[0] = x[0]
    return 1


def unquant_partition(
    mut ctx: BandCtx,
    mut rd: RangeDecoder,
    mut x: List[Float32],
    b_in: Int,
    blocks_in: Int,
    lb: List[Float32],
    has_lb: Bool,
    lm_in: Int,
    gain: Float32,
    fill_in: UInt32,
) -> UInt32:
    var n = len(x)
    var b = b_in
    var blocks = blocks_in
    var lm = lm_in
    var fill = fill_in
    var blocks0 = blocks
    var max_idx = cache_at(ctx.band, lm, 0)
    var cache_max = cache_at(ctx.band, lm, max_idx)

    if lm != -1 and b > cache_max + 12 and n > 2:
        n = n >> 1
        lm -= 1
        if blocks == 1:
            fill = (fill & 1) | (fill << 1)
        blocks = (blocks + 1) >> 1

        var fill_v = fill
        var sctx = decode_theta(ctx, rd, n, b, blocks, blocks0, lm, False, fill_v)
        fill = fill_v
        var mid = Float32(1.0 / 32768.0) * Float32(sctx.imid)
        var side = Float32(1.0 / 32768.0) * Float32(sctx.iside)
        var delta = sctx.delta

        if blocks0 > 1 and (sctx.itheta & 0x3FFF) != 0:
            if sctx.itheta > 8192:
                delta -= delta >> (4 - lm)
            else:
                var v = delta + ((n << BITRES) >> (5 - lm))
                delta = 0 if 0 < v else v

        var mbits = 0
        if b > 0:
            mbits = tdiv(b - delta, 2)
            if mbits < 0:
                mbits = 0
            if mbits > b:
                mbits = b
        var sbits = b - mbits
        ctx.remaining_bits -= sctx.qalloc

        var x_lo = sub_list(x, 0, n)
        var x_hi = sub_list(x, n, len(x))
        var lb_lo = sub_list(lb, 0, n) if has_lb else List[Float32]()
        var lb_hi = sub_list(lb, n, 2 * n) if has_lb else List[Float32]()
        var shift_cm = blocks0 >> 1
        var rebalance_start = ctx.remaining_bits
        var cm: UInt32
        if mbits >= sbits:
            var cm0 = unquant_partition(ctx, rd, x_lo, mbits, blocks, lb_lo, has_lb, lm, gain * mid, fill)
            var rebalance = mbits - (rebalance_start - ctx.remaining_bits)
            if rebalance > 3 * ONE_BIT and sctx.itheta != 0:
                sbits += rebalance - 3 * ONE_BIT
            var cm1 = unquant_partition(
                ctx, rd, x_hi, sbits, blocks, lb_hi, has_lb, lm, gain * side, fill >> UInt32(blocks)
            )
            cm = cm0 | (cm1 << UInt32(shift_cm))
        else:
            var cm1 = unquant_partition(
                ctx, rd, x_hi, sbits, blocks, lb_hi, has_lb, lm, gain * side, fill >> UInt32(blocks)
            )
            var rebalance = sbits - (rebalance_start - ctx.remaining_bits)
            if rebalance > 3 * ONE_BIT and sctx.itheta != 16384:
                mbits += rebalance - 3 * ONE_BIT
            var cm0 = unquant_partition(ctx, rd, x_lo, mbits, blocks, lb_lo, has_lb, lm, gain * mid, fill)
            cm = (cm1 << UInt32(shift_cm)) | cm0
        write_back(x, 0, x_lo)
        write_back(x, n, x_hi)
        return cm
    else:
        var q = bits2pulses(ctx.band, lm, b)
        var curr_bits = pulses2bits(ctx.band, lm, q)
        ctx.remaining_bits -= curr_bits
        while ctx.remaining_bits < 0 and q > 0:
            ctx.remaining_bits += curr_bits
            q -= 1
            curr_bits = pulses2bits(ctx.band, lm, q)
            ctx.remaining_bits -= curr_bits
        if q != 0:
            var k = get_pulses(q)
            return alg_unquant(x, k, ctx.spread, blocks, rd, gain)
        var cm_mask = (UInt32(1) << UInt32(blocks)) - 1
        fill = fill & cm_mask
        if fill == 0:
            for i in range(n):
                x[i] = 0.0
            return 0
        var cm: UInt32
        if has_lb:
            var cnt = n
            if len(lb) < cnt:
                cnt = len(lb)
            for i in range(cnt):
                ctx.seed = celt_lcg_rand(ctx.seed)
                var jitter: Float32 = (1.0 / 256.0) if (ctx.seed & 0x8000) != 0 else (-1.0 / 256.0)
                x[i] = lb[i] + jitter
            cm = fill
        else:
            for i in range(n):
                ctx.seed = celt_lcg_rand(ctx.seed)
                var sv = Int32(bitcast[DType.int32](ctx.seed))
                x[i] = Float32(sv >> 20)
            cm = cm_mask
        renormalise_vector(x, 0, n, gain)
        return cm


def unquant_band(
    mut ctx: BandCtx,
    mut rd: RangeDecoder,
    mut x: List[Float32],
    b: Int,
    blocks_in: Int,
    lb_in: List[Float32],
    has_lb_in: Bool,
    lm: Int,
    mut lbo: List[Float32],
    has_out: Bool,
    gain: Float32,
    fill_in: UInt32,
) -> UInt32:
    var n = len(x)
    if n == 1:
        var dummy = List[Float32]()
        return unquant_band_n1(ctx, rd, x, dummy, False, lbo, has_out)

    var fill = fill_in
    var blocks = blocks_in
    var long_blocks = blocks == 1
    var n_b = n // blocks
    var tf_change = ctx.tf_change
    var recombine = 0
    if tf_change > 0:
        recombine = tf_change

    var il = bit_interleave_table()
    var dl = bit_deinterleave_table()
    var lb_buf = zeros_f(n)
    var has_lb = has_lb_in
    if has_lb:
        for i in range(n):
            lb_buf[i] = lb_in[i] if i < len(lb_in) else 0.0

    for k in range(recombine):
        if has_lb:
            haar1(lb_buf, n >> k, 1 << k)
        fill = il[Int(fill & 0xF)] | (il[Int((fill >> 4) & 0xF)] << 2)
    blocks = blocks >> recombine
    n_b = n_b << recombine

    var time_divide = 0
    while (n_b & 1) == 0 and tf_change < 0:
        if has_lb:
            haar1(lb_buf, n_b, blocks)
        fill = fill | (fill << UInt32(blocks))
        blocks = blocks << 1
        n_b = n_b >> 1
        time_divide += 1
        tf_change += 1
    var blocks0 = blocks
    var n_b0 = n_b

    if blocks0 > 1 and has_lb:
        deinterleave_hadamard(lb_buf, n_b >> recombine, blocks0 << recombine, long_blocks)

    var cm = unquant_partition(ctx, rd, x, b, blocks, lb_buf, has_lb, lm, gain, fill)

    if blocks0 > 1:
        interleave_hadamard(x, n_b >> recombine, blocks0 << recombine, long_blocks)
    n_b = n_b0
    blocks = blocks0
    for _ in range(time_divide):
        blocks = blocks >> 1
        n_b = n_b << 1
        cm = cm | (cm >> UInt32(blocks))
        haar1(x, n_b, blocks)
    for k in range(recombine):
        cm = dl[Int(cm & 0xF)]
        haar1(x, n >> k, 1 << k)
    blocks = blocks << recombine

    if has_out:
        var scale = sqrt_f32(Float32(n))
        for i in range(n):
            lbo[i] = scale * x[i]
    return cm & ((UInt32(1) << UInt32(blocks)) - 1)


def unquant_band_stereo(
    mut ctx: BandCtx,
    mut rd: RangeDecoder,
    mut x: List[Float32],
    mut y: List[Float32],
    b_in: Int,
    blocks: Int,
    lb: List[Float32],
    has_lb: Bool,
    lm: Int,
    mut lbo: List[Float32],
    has_out: Bool,
    fill_in: UInt32,
) -> UInt32:
    var n = len(x)
    if n == 1:
        return unquant_band_n1(ctx, rd, x, y, True, lbo, has_out)

    var b = b_in
    var orig_fill = fill_in
    var fill = fill_in
    var sctx = decode_theta(ctx, rd, n, b, blocks, blocks, lm, True, fill)
    var mid = Float32(1.0 / 32768.0) * Float32(sctx.imid)
    var side = Float32(1.0 / 32768.0) * Float32(sctx.iside)

    var cm: UInt32
    if n == 2:
        var sbits = 0
        if sctx.itheta != 0 and sctx.itheta != 16384:
            sbits = ONE_BIT
        var mbits = b - sbits
        var swap = sctx.itheta > 8192
        ctx.remaining_bits -= sctx.qalloc + sbits
        var sign_bit = 0
        if sbits != 0:
            sign_bit = Int(rd.dec_bits(1))
        var sign = Float32(1 - 2 * sign_bit)
        if swap:
            cm = unquant_band(ctx, rd, y, mbits, blocks, lb, has_lb, lm, lbo, has_out, 1.0, orig_fill)
            x[0] = -sign * y[1]
            x[1] = sign * y[0]
        else:
            cm = unquant_band(ctx, rd, x, mbits, blocks, lb, has_lb, lm, lbo, has_out, 1.0, orig_fill)
            y[0] = -sign * x[1]
            y[1] = sign * x[0]
        x[0] = x[0] * mid
        x[1] = x[1] * mid
        y[0] = y[0] * side
        y[1] = y[1] * side
        var t0 = x[0]
        x[0] = t0 - y[0]
        y[0] = t0 + y[0]
        var t1 = x[1]
        x[1] = t1 - y[1]
        y[1] = t1 + y[1]
    else:
        var mbits = 0
        if b > 0:
            mbits = tdiv(b - sctx.delta, 2)
            if mbits < 0:
                mbits = 0
            if mbits > b:
                mbits = b
        var sbits = b - mbits
        ctx.remaining_bits -= sctx.qalloc
        var rebalance_start = ctx.remaining_bits
        var dummy = List[Float32]()
        var dummy2 = List[Float32]()
        if mbits >= sbits:
            var cm0 = unquant_band(ctx, rd, x, mbits, blocks, lb, has_lb, lm, lbo, has_out, 1.0, fill)
            var rebalance = mbits - (rebalance_start - ctx.remaining_bits)
            if rebalance > 3 * ONE_BIT and sctx.itheta != 0:
                sbits += rebalance - 3 * ONE_BIT
            var cm1 = unquant_band(
                ctx, rd, y, sbits, blocks, dummy, False, lm, dummy2, False, side, fill >> UInt32(blocks)
            )
            cm = cm0 | cm1
        else:
            var cm0 = unquant_band(
                ctx, rd, y, sbits, blocks, dummy, False, lm, dummy2, False, side, fill >> UInt32(blocks)
            )
            var rebalance = sbits - (rebalance_start - ctx.remaining_bits)
            if rebalance > 3 * ONE_BIT and sctx.itheta != 16384:
                mbits += rebalance - 3 * ONE_BIT
            var cm1 = unquant_band(ctx, rd, x, mbits, blocks, lb, has_lb, lm, lbo, has_out, 1.0, fill)
            cm = cm0 | cm1

    if n != 2:
        stereo_merge(x, y, mid)
    if sctx.inv:
        for i in range(len(y)):
            y[i] = -y[i]
    return cm


def special_hybrid_folding(mut buf: List[Float32], norm_off: Int, norm2_off: Int,
                           start: Int, m: Int, dual_stereo: Bool):
    """Copies the folded tail for `norm` (and `norm2` when dual) inside one buffer."""
    var e = tbl_e_bands()
    var n1 = m * (e[start + 1] - e[start])
    var n2 = m * (e[start + 2] - e[start + 1])
    if n2 > n1:
        var src_start = 2 * n1 - n2
        for j in range(src_start, n1):
            buf[norm_off + n1 + (j - src_start)] = buf[norm_off + j]
        if dual_stereo:
            for j in range(src_start, n1):
                buf[norm2_off + n1 + (j - src_start)] = buf[norm2_off + j]


struct DecodeBandsParams(Copyable, Movable):
    """Parameters for `unquant_all_bands` (Rust `DecodeBandsParams`)."""

    var start: Int
    var end: Int
    var pulses: List[Int]
    var short_blocks: Bool
    var spread: Int
    var dual_stereo: Bool
    var intensity: Int
    var tf_res: List[Int]
    var total_bits: Int
    var balance: Int
    var lm: Int
    var coded_bands: Int
    var disable_inv: Bool
    var channels: Int

    def __init__(
        out self,
        start: Int,
        end: Int,
        pulses: List[Int],
        short_blocks: Bool,
        spread: Int,
        dual_stereo: Bool,
        intensity: Int,
        tf_res: List[Int],
        total_bits: Int,
        balance: Int,
        lm: Int,
        coded_bands: Int,
        disable_inv: Bool,
        channels: Int,
    ):
        self.start = start
        self.end = end
        self.pulses = pulses.copy()
        self.short_blocks = short_blocks
        self.spread = spread
        self.dual_stereo = dual_stereo
        self.intensity = intensity
        self.tf_res = tf_res.copy()
        self.total_bits = total_bits
        self.balance = balance
        self.lm = lm
        self.coded_bands = coded_bands
        self.disable_inv = disable_inv
        self.channels = channels


def unquant_all_bands(
    params: DecodeBandsParams,
    mut x_all: List[Float32],
    mut norm_buf: List[Float32],
    mut collapse_masks: List[UInt8],
    mut rd: RangeDecoder,
    mut seed: UInt32,
):
    """Decodes all normalized residual bands in `start..end` for mono or stereo CELT frames.

    `norm_buf` holds `norm` at offset 0 and `norm2` at offset `norm_stride`.
    `x_all` holds the x channel at offset 0 and the y channel at offset `frame_size`.
    """
    var e = tbl_e_bands()
    var m = 1 << params.lm
    var frame_size = m * SHORT_MDCT_SIZE
    var blocks = m if params.short_blocks else 1
    var norm_offset = m * e[params.start]
    var norm_stride = m * e[NB_EBANDS - 1] - norm_offset
    var c_coded = params.channels

    var dual_stereo = params.dual_stereo
    var balance = params.balance
    var lowband_offset = 0
    var update_lowband = True

    var ctx = BandCtx(seed, params.disable_inv)
    ctx.band = params.start
    ctx.intensity = params.intensity
    ctx.spread = params.spread
    ctx.tf_change = 0

    for i in range(params.start, params.end):
        ctx.band = i
        var last = i + 1 == params.end
        var lo = m * e[i]
        var hi = m * e[i + 1]
        var n = hi - lo
        var tell = rd.tell_frac()

        if i != params.start:
            balance -= tell
        var remaining_bits = params.total_bits - tell - 1
        ctx.remaining_bits = remaining_bits
        var b = 0
        if i < params.coded_bands:
            var divisor = 3
            if params.coded_bands - i < divisor:
                divisor = params.coded_bands - i
            var curr_balance = tdiv(balance, divisor)
            var v = params.pulses[i] + curr_balance
            if v > remaining_bits + 1:
                v = remaining_bits + 1
            if v < 0:
                v = 0
            if v > 16383:
                v = 16383
            b = v

        if (lo >= norm_offset + n or i == params.start + 1) and (update_lowband or lowband_offset == 0):
            lowband_offset = i
        if i == params.start + 1:
            special_hybrid_folding(norm_buf, 0, norm_stride, params.start, m, dual_stereo)

        var tf_change = params.tf_res[i]
        ctx.tf_change = tf_change

        var has_eff = False
        var eff = 0
        var x_cm: UInt32
        var y_cm: UInt32
        if lowband_offset != 0 and (params.spread != SPREAD_AGGRESSIVE or blocks > 1 or tf_change < 0):
            var v = m * e[lowband_offset] - (norm_offset + n)
            if v < 0:
                v = 0
            eff = v
            has_eff = True
            var fold_start = lowband_offset
            while fold_start > 0:
                fold_start -= 1
                if m * e[fold_start] <= eff + norm_offset:
                    break
            var fold_end = lowband_offset - 1
            while True:
                fold_end += 1
                if fold_end >= i or m * e[fold_end] >= eff + norm_offset + n:
                    break
            var x_acc: UInt32 = 0
            var y_acc: UInt32 = 0
            for fold_i in range(fold_start, fold_end):
                x_acc = x_acc | UInt32(collapse_masks[fold_i * c_coded])
                y_acc = y_acc | UInt32(collapse_masks[fold_i * c_coded + c_coded - 1])
            x_cm = x_acc
            y_cm = y_acc
        else:
            var full = (UInt32(1) << UInt32(blocks)) - 1
            x_cm = full
            y_cm = full

        if dual_stereo and i == params.intensity:
            dual_stereo = False
            var limit = lo - norm_offset
            for j in range(limit):
                norm_buf[j] = 0.5 * (norm_buf[j] + norm_buf[norm_stride + j])

        var lb1 = List[Float32]()
        var lb2 = List[Float32]()
        if has_eff:
            lb1 = sub_list(norm_buf, eff, eff + n)
            lb2 = sub_list(norm_buf, norm_stride + eff, norm_stride + eff + n)
        var out_off = lo - norm_offset
        var lm = params.lm

        if dual_stereo:
            var out1 = zeros_f(n)
            var out2 = zeros_f(n)
            var xl = sub_list(x_all, lo, hi)
            var yl = sub_list(x_all, frame_size + lo, frame_size + hi)
            x_cm = unquant_band(ctx, rd, xl, b // 2, blocks, lb1, has_eff, lm, out1, not last, 1.0, x_cm)
            y_cm = unquant_band(ctx, rd, yl, b // 2, blocks, lb2, has_eff, lm, out2, not last, 1.0, y_cm)
            write_back(x_all, lo, xl)
            write_back(x_all, frame_size + lo, yl)
            if not last:
                write_back(norm_buf, out_off, out1)
                write_back(norm_buf, norm_stride + out_off, out2)
        else:
            var out1 = zeros_f(n)
            var fill = x_cm | y_cm
            var xl = sub_list(x_all, lo, hi)
            if c_coded == 2:
                var yl = sub_list(x_all, frame_size + lo, frame_size + hi)
                x_cm = unquant_band_stereo(ctx, rd, xl, yl, b, blocks, lb1, has_eff, lm, out1, not last, fill)
                write_back(x_all, lo, xl)
                write_back(x_all, frame_size + lo, yl)
            else:
                x_cm = unquant_band(ctx, rd, xl, b, blocks, lb1, has_eff, lm, out1, not last, 1.0, fill)
                write_back(x_all, lo, xl)
            y_cm = x_cm
            if not last:
                write_back(norm_buf, out_off, out1)

        collapse_masks[i * c_coded] = UInt8(x_cm & UInt32(0xFF))
        collapse_masks[i * c_coded + c_coded - 1] = UInt8(y_cm & UInt32(0xFF))
        balance += params.pulses[i] + tell
        update_lowband = b > (n << BITRES)

    seed = ctx.seed
