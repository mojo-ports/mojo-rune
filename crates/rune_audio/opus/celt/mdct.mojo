# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/opus/celt/mdct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mixed-radix (2/3/5) Stockham FFT and the RFC 6716 4.3.5 CELT inverse MDCT.

Deviations: complex buffers are separate real and imaginary lists (`*_re`, `*_im`). The twiddle
tables are built once per decoder (upstream shares them through `std::sync::OnceLock` when the `std`
feature is on; the values are identical). `backward` takes explicit offsets for its input spectrum
and output.
"""

from rune_audio.opus.celt.math import TAU_F64, sin_cos_f64
from rune_audio.opus.celt.tables import tbl_window120
from rune_audio.opus.silk.arith import zeros32

comptime MAX_FFT: Int = 480
comptime MAX_FRAME_SIZE_M: Int = 960
comptime FULL_MDCT_N: Int = 1920
comptime OVERLAP_M: Int = 120
comptime TRIG_TOTAL: Int = 480 + 240 + 120 + 60


def trig_offset(shift: Int) -> Int:
    if shift == 0:
        return 0
    if shift == 1:
        return 480
    if shift == 2:
        return 720
    return 840


struct MdctPlan(Copyable, Movable):
    """Precomputed twiddle tables for the 480/240/120/60-point FFTs and the 1920/960/480/240 IMDCTs."""

    var fft_tw_re: List[Float32]
    var fft_tw_im: List[Float32]
    var trig_re: List[Float32]
    var trig_im: List[Float32]
    var c3: Float32
    var s3: Float32
    var c5a: Float32
    var s5a: Float32
    var c5b: Float32
    var s5b: Float32

    def __init__(out self):
        var fft_scale = TAU_F64 / Float64(MAX_FFT)
        self.fft_tw_re = List[Float32]()
        self.fft_tw_im = List[Float32]()
        for t in range(MAX_FFT):
            var sc = sin_cos_f64(fft_scale * Float64(t))
            self.fft_tw_re.append(Float32(sc[1]))
            self.fft_tw_im.append(Float32(-sc[0]))
        self.trig_re = List[Float32]()
        self.trig_im = List[Float32]()
        for shift in range(4):
            var n = FULL_MDCT_N >> shift
            var n4 = n >> 2
            var scale = TAU_F64 / Float64(n)
            for i in range(n4):
                var sc = sin_cos_f64(scale * (Float64(i) + 0.125))
                self.trig_re.append(Float32(sc[1]))
                self.trig_im.append(Float32(-sc[0]))
        var s3c3 = sin_cos_f64(TAU_F64 / 3.0)
        var s5a_c5a = sin_cos_f64(TAU_F64 / 5.0)
        var s5b_c5b = sin_cos_f64(2.0 * TAU_F64 / 5.0)
        self.c3 = Float32(s3c3[1])
        self.s3 = Float32(-s3c3[0])
        self.c5a = Float32(s5a_c5a[1])
        self.s5a = Float32(-s5a_c5a[0])
        self.c5b = Float32(s5b_c5b[1])
        self.s5b = Float32(-s5b_c5b[0])


def stockham_stage(
    t: MdctPlan,
    n: Int,
    m: Int,
    r: Int,
    src_re: List[Float32],
    src_im: List[Float32],
    mut dst_re: List[Float32],
    mut dst_im: List[Float32],
):
    var rm = r * m
    var q = n // rm
    var tw_step = MAX_FFT // rm
    if r == 2:
        for k in range(q):
            var ob = k * rm
            for j in range(m):
                var i0 = k * m + j
                var i1 = (k + q) * m + j
                var a0r = src_re[i0]
                var a0i = src_im[i0]
                var wr = t.fft_tw_re[j * tw_step]
                var wi = t.fft_tw_im[j * tw_step]
                var a1r = src_re[i1] * wr - src_im[i1] * wi
                var a1i = src_re[i1] * wi + src_im[i1] * wr
                dst_re[ob + j] = a0r + a1r
                dst_im[ob + j] = a0i + a1i
                dst_re[ob + j + m] = a0r - a1r
                dst_im[ob + j + m] = a0i - a1i
    elif r == 3:
        for k in range(q):
            var ob = k * rm
            for j in range(m):
                var jt = j * tw_step
                var i0 = k * m + j
                var i1 = (k + q) * m + j
                var i2 = (k + 2 * q) * m + j
                var a0r = src_re[i0]
                var a0i = src_im[i0]
                var w1r = t.fft_tw_re[jt]
                var w1i = t.fft_tw_im[jt]
                var a1r = src_re[i1] * w1r - src_im[i1] * w1i
                var a1i = src_re[i1] * w1i + src_im[i1] * w1r
                var w2r = t.fft_tw_re[2 * jt]
                var w2i = t.fft_tw_im[2 * jt]
                var a2r = src_re[i2] * w2r - src_im[i2] * w2i
                var a2i = src_re[i2] * w2i + src_im[i2] * w2r
                var tr = a1r + a2r
                var ti = a1i + a2i
                var ur = a0r + t.c3 * tr
                var ui = a0i + t.c3 * ti
                var vr = t.s3 * (a1r - a2r)
                var vi = t.s3 * (a1i - a2i)
                dst_re[ob + j] = a0r + tr
                dst_im[ob + j] = a0i + ti
                dst_re[ob + j + m] = ur - vi
                dst_im[ob + j + m] = ui + vr
                dst_re[ob + j + 2 * m] = ur + vi
                dst_im[ob + j + 2 * m] = ui - vr
    else:
        for k in range(q):
            var ob = k * rm
            for j in range(m):
                var jt = j * tw_step
                var i0 = k * m + j
                var i1 = (k + q) * m + j
                var i2 = (k + 2 * q) * m + j
                var i3 = (k + 3 * q) * m + j
                var i4 = (k + 4 * q) * m + j
                var a0r = src_re[i0]
                var a0i = src_im[i0]
                var w1r = t.fft_tw_re[jt]
                var w1i = t.fft_tw_im[jt]
                var a1r = src_re[i1] * w1r - src_im[i1] * w1i
                var a1i = src_re[i1] * w1i + src_im[i1] * w1r
                var w2r = t.fft_tw_re[2 * jt]
                var w2i = t.fft_tw_im[2 * jt]
                var a2r = src_re[i2] * w2r - src_im[i2] * w2i
                var a2i = src_re[i2] * w2i + src_im[i2] * w2r
                var w3r = t.fft_tw_re[3 * jt]
                var w3i = t.fft_tw_im[3 * jt]
                var a3r = src_re[i3] * w3r - src_im[i3] * w3i
                var a3i = src_re[i3] * w3i + src_im[i3] * w3r
                var w4r = t.fft_tw_re[4 * jt]
                var w4i = t.fft_tw_im[4 * jt]
                var a4r = src_re[i4] * w4r - src_im[i4] * w4i
                var a4i = src_re[i4] * w4i + src_im[i4] * w4r
                var t1r = a1r + a4r
                var t1i = a1i + a4i
                var t2r = a2r + a3r
                var t2i = a2i + a3i
                var t3r = a1r - a4r
                var t3i = a1i - a4i
                var t4r = a2r - a3r
                var t4i = a2i - a3i
                dst_re[ob + j] = a0r + t1r + t2r
                dst_im[ob + j] = a0i + t1i + t2i
                var u1r = a0r + t.c5a * t1r + t.c5b * t2r
                var u1i = a0i + t.c5a * t1i + t.c5b * t2i
                var u2r = a0r + t.c5b * t1r + t.c5a * t2r
                var u2i = a0i + t.c5b * t1i + t.c5a * t2i
                var v1r = t.s5a * t3r + t.s5b * t4r
                var v1i = t.s5a * t3i + t.s5b * t4i
                var v2r = t.s5b * t3r - t.s5a * t4r
                var v2i = t.s5b * t3i - t.s5a * t4i
                dst_re[ob + j + m] = u1r - v1i
                dst_im[ob + j + m] = u1i + v1r
                dst_re[ob + j + 4 * m] = u1r + v1i
                dst_im[ob + j + 4 * m] = u1i - v1r
                dst_re[ob + j + 2 * m] = u2r - v2i
                dst_im[ob + j + 2 * m] = u2i + v2r
                dst_re[ob + j + 3 * m] = u2r + v2i
                dst_im[ob + j + 3 * m] = u2i - v2r


def fft_cpx(
    t: MdctPlan,
    n: Int,
    mut a_re: List[Float32],
    mut a_im: List[Float32],
    mut b_re: List[Float32],
    mut b_im: List[Float32],
) -> Bool:
    """Runs the Stockham FFT on `a[..n]`; returns `True` when the result is in `b`."""
    var rem = n
    var m = 1
    var src_is_b = False
    while rem > 1:
        var r: Int
        if rem % 2 == 0:
            r = 2
        elif rem % 3 == 0:
            r = 3
        else:
            r = 5
        rem = rem // r
        if src_is_b:
            stockham_stage(t, n, m, r, b_re, b_im, a_re, a_im)
        else:
            stockham_stage(t, n, m, r, a_re, a_im, b_re, b_im)
        m *= r
        src_is_b = not src_is_b
    return src_is_b


def mdct_backward(
    t: MdctPlan,
    spec: List[Float32],
    spec_off: Int,
    mut out: List[Float32],
    out_off: Int,
    shift: Int,
    stride: Int,
):
    """CELT inverse MDCT of `N = 1920 >> shift` (libopus `clt_mdct_backward`), in-place TDAC overlap
    against `out[out_off : out_off + 120]`.
    """
    var n = FULL_MDCT_N >> shift
    var n2 = n >> 1
    var n4 = n >> 2
    var tb = trig_offset(shift)
    var a_re = zeros32_f(MAX_FFT)
    var a_im = zeros32_f(MAX_FFT)
    var b_re = zeros32_f(MAX_FFT)
    var b_im = zeros32_f(MAX_FFT)
    for i in range(n4):
        var t0 = t.trig_re[tb + i]
        var t1 = t.trig_im[tb + i]
        var x1 = spec[spec_off + (2 * i) * stride]
        var x2 = spec[spec_off + (n2 - 1 - 2 * i) * stride]
        var yr = x2 * t0 + x1 * t1
        var yi = x1 * t0 - x2 * t1
        # Swap real and imaginary parts so the forward DFT acts as an inverse DFT.
        a_re[i] = yi
        a_im[i] = yr
    var use_b = fft_cpx(t, n4, a_re, a_im, b_re, b_im)
    var base = OVERLAP_M // 2
    for i in range(n4):
        var cr: Float32
        var ci: Float32
        if use_b:
            cr = b_re[i]
            ci = b_im[i]
        else:
            cr = a_re[i]
            ci = a_im[i]
        var t0 = t.trig_re[tb + i]
        var t1 = t.trig_im[tb + i]
        var re = ci
        var im = cr
        out[out_off + base + 2 * i] = re * t0 + im * t1
        out[out_off + base + n2 - 1 - 2 * i] = re * t1 - im * t0
    var win = tbl_window120()
    for i in range(base):
        var w1 = win[i]
        var w2 = win[OVERLAP_M - 1 - i]
        var x1 = out[out_off + OVERLAP_M - 1 - i]
        var x2 = out[out_off + i]
        out[out_off + i] = w2 * x2 - w1 * x1
        out[out_off + OVERLAP_M - 1 - i] = w1 * x2 + w2 * x1


def zeros32_f(n: Int) -> List[Float32]:
    var out = List[Float32](capacity=n)
    for _ in range(n):
        out.append(0.0)
    return out^
