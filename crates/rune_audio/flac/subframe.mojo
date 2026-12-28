# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/flac/subframe.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 9639 FLAC subframe and Rice/Rice2 residual decoding.

Each subframe is decoded into its own `List[Int]` of `block_size` samples (the Rust code writes
into a slice of a shared scratch buffer; the values are the same).
"""

from rune_audio.flac.bits import BitReader, sample_bounds

comptime MAX_FOLDED_RESIDUAL: Int = 0xFFFF_FFFF


def decode_subframe(
    mut r: BitReader, block_size: Int, subframe_bps: Int
) raises -> List[Int]:
    """Decodes one subframe (`block_size` samples at `subframe_bps` bits, up to 33 for side
    channels)."""
    if block_size == 0 or subframe_bps == 0 or subframe_bps > 33:
        raise Error("InvalidData")
    var header = r.read_byte()
    # RFC 9639 9.2: leading zero bit padding is mandatory.
    if (header & 0x80) != 0:
        raise Error("InvalidData")
    var kind = (header >> 1) & 0x3F
    var wasted_bits = 0
    if (header & 0x01) != 0:
        if subframe_bps <= 1:
            raise Error("InvalidData")
        # k = zeros + 1 must leave at least 1 coded bit, so zeros <= subframe_bps - 2.
        wasted_bits = r.read_unary_bounded(subframe_bps - 2) + 1
    var bps = subframe_bps - wasted_bits
    var dst: List[Int]
    if kind == 0:
        var value = r.read_signed(bps)
        dst = List[Int]()
        for _ in range(block_size):
            dst.append(value)
    elif kind == 1:
        dst = List[Int]()
        for _ in range(block_size):
            dst.append(r.read_signed(bps))
    elif kind >= 8 and kind <= 12:
        dst = decode_fixed(r, block_size, kind - 8, bps)
    elif kind >= 32 and kind <= 63:
        dst = decode_lpc(r, block_size, kind - 31, bps)
    else:
        raise Error("InvalidData")
    if wasted_bits > 0:
        var mul = 1 << wasted_bits
        for i in range(block_size):
            dst[i] = dst[i] * mul
    return dst^


def checked_sample(res: Int, pred: Int, min_val: Int, max_val: Int) raises -> Int:
    var sample = res + pred
    if sample < min_val or sample > max_val:
        raise Error("InvalidData")
    return sample


def decode_fixed(
    mut r: BitReader, block_size: Int, order: Int, bps: Int
) raises -> List[Int]:
    if order > block_size:
        raise Error("InvalidData")
    var out = List[Int]()
    for _ in range(block_size):
        out.append(0)
    for i in range(order):
        out[i] = r.read_signed(bps)
    # |sample| <= 2^(bps-1) and FIXED |pred| <= (2^order - 1) * 2^(bps-1).
    var max_folded = 2 << (bps - 1 + order)
    if max_folded > MAX_FOLDED_RESIDUAL:
        max_folded = MAX_FOLDED_RESIDUAL
    var res = decode_residual(r, block_size, order, max_folded)
    for i in range(order, block_size):
        out[i] = res[i - order]
    var bounds = sample_bounds(bps)
    var min_val = bounds[0]
    var max_val = bounds[1]
    if order == 0:
        for i in range(block_size):
            if out[i] < min_val or out[i] > max_val:
                raise Error("InvalidData")
    elif order == 1:
        var s0 = out[0]
        for i in range(1, block_size):
            s0 = checked_sample(out[i], s0, min_val, max_val)
            out[i] = s0
    elif order == 2:
        var s1 = out[0]
        var s0 = out[1]
        for i in range(2, block_size):
            var sample = checked_sample(out[i], 2 * s0 - s1, min_val, max_val)
            s1 = s0
            s0 = sample
            out[i] = sample
    elif order == 3:
        var s2 = out[0]
        var s1 = out[1]
        var s0 = out[2]
        for i in range(3, block_size):
            var sample = checked_sample(out[i], 3 * s0 - 3 * s1 + s2, min_val, max_val)
            s2 = s1
            s1 = s0
            s0 = sample
            out[i] = sample
    elif order == 4:
        var s3 = out[0]
        var s2 = out[1]
        var s1 = out[2]
        var s0 = out[3]
        for i in range(4, block_size):
            var pred = 4 * s0 - 6 * s1 + 4 * s2 - s3
            var sample = checked_sample(out[i], pred, min_val, max_val)
            s3 = s2
            s2 = s1
            s1 = s0
            s0 = sample
            out[i] = sample
    else:
        raise Error("InvalidData")
    return out^


def decode_lpc(
    mut r: BitReader, block_size: Int, order: Int, bps: Int
) raises -> List[Int]:
    if order == 0 or order > 32 or order > block_size:
        raise Error("InvalidData")
    var out = List[Int]()
    for _ in range(block_size):
        out.append(0)
    for i in range(order):
        out[i] = r.read_signed(bps)
    var prec_raw = r.read_bits(4)
    if prec_raw == 15:
        raise Error("InvalidData")
    var precision = prec_raw + 1
    var shift = r.read_signed(5)
    if shift < 0:
        raise Error("InvalidData")
    # coeffs[k] is the k-th coefficient as read; it multiplies out[i - 1 - k].
    var coeffs = List[Int]()
    var coeff_abs_sum = 0
    for _ in range(order):
        var c = r.read_signed(precision)
        coeffs.append(c)
        coeff_abs_sum += (c if c >= 0 else -c)
    var half = 1 << (bps - 1)
    var max_pred = ((coeff_abs_sum * half) >> shift) + 1
    var max_folded = (half + max_pred) * 2
    if max_folded > MAX_FOLDED_RESIDUAL:
        max_folded = MAX_FOLDED_RESIDUAL
    var res = decode_residual(r, block_size, order, max_folded)
    for i in range(order, block_size):
        out[i] = res[i - order]
    var bounds = sample_bounds(bps)
    var min_val = bounds[0]
    var max_val = bounds[1]
    for i in range(order, block_size):
        # order <= 32, |coeff| <= 2^14, |sample| <= 2^32: the sum fits in Int64.
        var total = 0
        for k in range(order):
            total += coeffs[k] * out[i - 1 - k]
        out[i] = checked_sample(out[i], total >> shift, min_val, max_val)
    return out^


def decode_residual(
    mut r: BitReader, block_size: Int, predictor_order: Int, max_folded: Int
) raises -> List[Int]:
    """Residuals for a FIXED or LPC subframe: `block_size - predictor_order` values."""
    var method = r.read_bits(2)
    var param_bits: Int
    var escape_param: Int
    if method == 0:
        param_bits = 4
        escape_param = 0x0F
    elif method == 1:
        param_bits = 5
        escape_param = 0x1F
    else:
        raise Error("InvalidData")
    var partition_order = r.read_bits(4)
    var partitions = 1 << partition_order
    if block_size % partitions != 0:
        raise Error("InvalidData")
    var part_size = block_size // partitions
    if part_size < predictor_order:
        raise Error("InvalidData")
    var out = List[Int]()
    for partition in range(partitions):
        var count: Int
        if partition == 0:
            count = part_size - predictor_order
        else:
            count = part_size
        var param = r.read_bits(param_bits)
        if param == escape_param:
            var raw_bits = r.read_bits(5)
            if raw_bits == 0:
                for _ in range(count):
                    out.append(0)
            else:
                var needed_bits = count * raw_bits
                if r.remaining_bits() < needed_bits:
                    raise Error("UnexpectedEof")
                for _ in range(count):
                    out.append(r.read_signed(raw_bits))
        else:
            var part = r.read_rice_partition(param, max_folded, count)
            for v in part:
                out.append(v)
    return out^
