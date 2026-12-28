# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/celt/cwrs_vq.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 6716 4.3.4.2 CWRS pulse-vector decoding, PVQ spreading rotation and renormalization.

Deviations: Rust slices are (list, offset, length) triples where the Rust code slices; `u64` values
use Mojo `UInt64` with saturating add where Rust calls `saturating_add`.
"""

from rune_audio.opus.range import RangeDecoder
from rune_audio.opus.celt.math import sin_cos_f64, sqrt_f32
from rune_audio.opus.celt.tables import CELT_MAX_PULSES, EPSILON, SPREAD_NONE
from rune_audio.opus.silk.arith import zeros32

comptime FRAC_PI_2_CWRS: Float64 = 1.5707963267948966


def spread_factor(i: Int) -> Int:
    if i == 0:
        return 15
    if i == 1:
        return 10
    return 5


def sat_add_u64(a: UInt64, b: UInt64) -> UInt64:
    var s = a + b
    if s < a:
        return UInt64(0xFFFF_FFFF_FFFF_FFFF)
    return s


def unext(mut u: List[UInt64], start: Int, end: Int, ui0_in: UInt64):
    """`unext` over the slice `u[start:end]`."""
    var ui0 = ui0_in
    for j in range(start + 1, end):
        var ui1 = sat_add_u64(sat_add_u64(u[j], u[j - 1]), ui0)
        u[j - 1] = ui0
        ui0 = ui1
    if end > start:
        u[end - 1] = ui0


def uprev(mut u: List[UInt64], start: Int, end: Int, ui0_in: UInt64):
    var ui0 = ui0_in
    for j in range(start + 1, end):
        var ui1 = u[j] - u[j - 1] - ui0
        u[j - 1] = ui0
        ui0 = ui1
    if end > start:
        u[end - 1] = ui0


def ncwrs_urow(n: Int, k: Int, mut u: List[UInt64]) -> UInt64:
    """Row `n` of `U(n, 0..=k+1)`; returns `V(n, k) = U(n, k) + U(n, k + 1)`."""
    u[0] = 0
    for j in range(1, k + 2):
        u[j] = UInt64(2 * j - 1)
    for _ in range(2, n):
        unext(u, 1, k + 2, 1)
    return sat_add_u64(u[k], u[k + 1])


def cwrsi(n: Int, k_in: Int, idx_in: UInt64, mut y: List[Int32], mut u: List[UInt64]) -> Float32:
    """Unranks CWRS codeword `idx` into `y[0:n]`; returns `sum(y[j]^2)`."""
    var k = k_in
    var idx = idx_in
    var yy: Float32 = 0.0
    for j in range(n):
        var p = u[k + 1]
        var neg = idx >= p
        if neg:
            idx = idx - p
        var k0 = k
        while k > 0 and u[k] > idx:
            k -= 1
        var uk = u[k]
        if idx > uk:
            idx = idx - uk
        else:
            idx = 0
        var mag = Int32(k0 - k)
        var val: Int32 = -mag if neg else mag
        y[j] = val
        var vf = Float32(val)
        yy += vf * vf
        if j + 1 < n:
            uprev(u, 0, k + 2, 0)
    return yy


def decode_pulses(mut y: List[Int32], n: Int, k: Int, mut rd: RangeDecoder) -> Float32:
    """Decodes an `n`-dimensional CWRS vector with L1 norm `k` into `y[0:n]`; returns its squared norm."""
    var u = List[UInt64](capacity=CELT_MAX_PULSES + 2)
    for _ in range(CELT_MAX_PULSES + 2):
        u.append(0)
    if n < 2 or k == 0 or k > CELT_MAX_PULSES:
        for i in range(n):
            y[i] = 0
        return 0.0
    var count = ncwrs_urow(n, k, u)
    var cap = UInt64(0xFFFF_FFFF)
    var ft = UInt32(count if count < cap else cap)
    var idx = UInt64(rd.dec_uint(ft))
    return cwrsi(n, k, idx, y, u)


def exp_rotation1(mut x: List[Float32], x_off: Int, len_: Int, stride: Int, c: Float32, s: Float32):
    var lim = len_ - stride
    if lim < 0:
        lim = 0
    for i in range(lim):
        var x1 = x[x_off + i]
        var x2 = x[x_off + i + stride]
        x[x_off + i + stride] = c * x2 + s * x1
        x[x_off + i] = c * x1 - s * x2
    if len_ > 2 * stride:
        var i = len_ - 2 * stride - 1
        while i >= 0:
            var x1 = x[x_off + i]
            var x2 = x[x_off + i + stride]
            x[x_off + i + stride] = c * x2 + s * x1
            x[x_off + i] = c * x1 - s * x2
            i -= 1


def exp_rotation(mut x: List[Float32], x_off: Int, len_: Int, dir: Int, stride: Int, k: Int, spread: Int):
    """Spreading Givens rotation (`dir < 0` for decode, the inverse direction)."""
    if 2 * k >= len_ or spread == SPREAD_NONE or stride == 0:
        return
    var factor = spread_factor(spread - 1 if spread - 1 < 2 else 2)
    var gain = Float32(len_) / Float32(len_ + factor * k)
    var theta = 0.5 * gain * gain
    var sc = sin_cos_f64(FRAC_PI_2_CWRS * Float64(theta))
    var c = Float32(sc[1])
    var s = Float32(sc[0])
    var stride2 = 0
    if len_ >= 8 * stride:
        stride2 = 1
        while (stride2 * stride2 + stride2) * stride + (stride >> 2) < len_:
            stride2 += 1
    var sub_len = len_ // stride
    for ci in range(stride):
        var base = x_off + ci * sub_len
        if dir < 0:
            if stride2 > 0:
                exp_rotation1(x, base, sub_len, stride2, s, c)
            exp_rotation1(x, base, sub_len, 1, c, s)
        else:
            exp_rotation1(x, base, sub_len, 1, c, -s)
            if stride2 > 0:
                exp_rotation1(x, base, sub_len, stride2, s, -c)


def normalise_residual(iy: List[Int32], mut x: List[Float32], ryy: Float32, gain: Float32):
    var g = gain / sqrt_f32(ryy + EPSILON)
    for i in range(len(x)):
        x[i] = g * Float32(iy[i])


def extract_collapse_mask(iy: List[Int32], n: Int, blocks: Int) -> UInt32:
    if blocks <= 1:
        return 1
    var n0 = n // blocks
    var mask: UInt32 = 0
    for i in range(blocks):
        var acc: Int32 = 0
        for j in range(i * n0, (i + 1) * n0):
            acc = acc | iy[j]
        if acc != 0:
            mask = mask | (UInt32(1) << UInt32(i))
    return mask


def alg_unquant(
    mut x: List[Float32], k: Int, spread: Int, blocks: Int, mut rd: RangeDecoder, gain: Float32
) -> UInt32:
    """Decodes a PVQ sub-vector into `x` (len n), normalizes to `gain`, undoes spreading and returns
    the per-sub-block collapse mask.
    """
    var n = len(x)
    var iy = zeros32(n)
    var ryy = decode_pulses(iy, n, k, rd)
    normalise_residual(iy, x, ryy, gain)
    exp_rotation(x, 0, n, -1, blocks, k, spread)
    return extract_collapse_mask(iy, n, blocks)


def renormalise_vector(mut x: List[Float32], off: Int, n: Int, gain: Float32):
    """Scales `x[off:off+n]` in place so its L2 norm equals `gain` (with an `EPSILON` floor)."""
    var energy = EPSILON
    for i in range(n):
        var v = x[off + i]
        energy += v * v
    var g = gain / sqrt_f32(energy)
    for i in range(n):
        x[off + i] = x[off + i] * g
