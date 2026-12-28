# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/aac/imdct.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AAC-LC IMDCT, window shapes and synthesis (ISO/IEC 14496-3 4.6.11).

The f64 math helpers (sin/cos, sqrt, cbrt) are the same hand-written approximations as the Rust
source, so table values match bit for bit. Windows and transforms follow the Rust op order.
"""

from std.memory import bitcast

comptime FRAME_SAMPLES: Int = 1024
comptime SHORT_SAMPLES: Int = 128
comptime SHORT_WIN_POINT0: Int = 448
comptime SHORT_WIN_POINT1: Int = 576

comptime WIN_ONLY_LONG: Int = 0
comptime WIN_LONG_START: Int = 1
comptime WIN_EIGHT_SHORT: Int = 2
comptime WIN_LONG_STOP: Int = 3

comptime SHAPE_SINE: Int = 0
comptime SHAPE_KBD: Int = 1

comptime PI_F64: Float64 = 3.141592653589793
comptime FRAC_PI_2_F64: Float64 = 1.5707963267948966
comptime TAU_F64: Float64 = 6.283185307179586
comptime SQRT_2_F64: Float64 = 1.4142135623730951


def _f64_from_bits(u: UInt64) -> Float64:
    return bitcast[DType.float64](u)


def _f64_bits(x: Float64) -> UInt64:
    return bitcast[DType.uint64](x)


def _pow2_bits(e: Int) -> Float64:
    """`f64::from_bits(((e + 1023) as u64) << 52)`, i.e. 2^e for e in the normal range."""
    return _f64_from_bits(UInt64(e + 1023) << 52)


def sin_cos_f64(x: Float64) -> Tuple[Float64, Float64]:
    var scaled = x / FRAC_PI_2_F64
    var quadrant: Int
    if scaled >= 0.0:
        quadrant = Int(scaled + 0.5)
    else:
        quadrant = Int(scaled - 0.5)
    var r = x - Float64(quadrant) * FRAC_PI_2_F64
    var r2 = r * r
    var s = r * (
        1.0
        + r2
        * (
            -1.0 / 6.0
            + r2
            * (
                1.0 / 120.0
                + r2
                * (
                    -1.0 / 5040.0
                    + r2
                    * (
                        1.0 / 362880.0
                        + r2 * (-1.0 / 39916800.0 + r2 * (1.0 / 6227020800.0 - r2 / 1307674368000.0))
                    )
                )
            )
        )
    )
    var c = 1.0 + r2 * (
        -0.5
        + r2
        * (
            1.0 / 24.0
            + r2
            * (
                -1.0 / 720.0
                + r2
                * (
                    1.0 / 40320.0
                    + r2
                    * (
                        -1.0 / 3628800.0
                        + r2 * (1.0 / 479001600.0 + r2 * (-1.0 / 87178291200.0 + r2 / 20922789888000.0))
                    )
                )
            )
        )
    )
    var q = quadrant % 4
    if q < 0:
        q += 4
    if q == 0:
        return (s, c)
    if q == 1:
        return (c, -s)
    if q == 2:
        return (-s, -c)
    return (-c, s)


def sqrt_f64(x: Float64) -> Float64:
    if x <= 0.0 or x != x:
        return 0.0
    if (x - x) != 0.0:
        return x
    var bits = _f64_bits(x)
    var xx = x
    var bias = 0
    if ((bits >> 52) & 0x7FF) == 0:
        xx = x * _f64_from_bits(0x4350_0000_0000_0000)
        bias = -27
        bits = _f64_bits(xx)
    var exp = Int((bits >> 52) & 0x7FF) - 1023
    var half_exp = exp // 2
    var y = _pow2_bits(half_exp)
    if exp % 2 != 0:
        y *= SQRT_2_F64
    for _ in range(6):
        y = 0.5 * (y + xx / y)
    if bias != 0:
        y *= _pow2_bits(bias)
    return y


def cbrt_f64(x: Float64) -> Float64:
    if x == 0.0 or (x - x) != 0.0:
        return x
    var neg = x < 0.0
    var a = -x if neg else x
    var bits = _f64_bits(a)
    var exp_bits = (bits >> 52) & 0x7FF
    var bias = 0
    if exp_bits < 512:
        a *= _f64_from_bits(0x5FD0_0000_0000_0000)
        bias = -170
        bits = _f64_bits(a)
    elif exp_bits > 1535:
        a *= _f64_from_bits(0x2010_0000_0000_0000)
        bias = 170
        bits = _f64_bits(a)
    var exp = Int((bits >> 52) & 0x7FF) - 1023
    var q = exp // 3
    var rm = exp % 3
    var r_mul: Float64
    if rm == 0:
        r_mul = 1.0
    elif rm == 1:
        r_mul = 1.2599210498948732
    else:
        r_mul = 1.5874010519681994
    var y = _pow2_bits(q) * r_mul
    for _ in range(5):
        var y3 = y * y * y
        y *= (y3 + 2.0 * a) / (2.0 * y3 + a)
    if bias != 0:
        y *= _pow2_bits(bias)
    return -y if neg else y


def pow43_f32(v: Int) -> Float32:
    if v == 0:
        return 0.0
    var xf = Float64(v)
    return Float32(xf * cbrt_f64(xf))


def exp2_quarter_f32(k: Int) -> Float32:
    var q = k // 4
    if q < -150:
        return 0.0
    if q > 127:
        return Float32(_f64_from_bits(0x7FF0_0000_0000_0000))
    var r = k % 4
    var quarter: Float64
    if r == 0:
        quarter = 1.0
    elif r == 1:
        quarter = 1.189207115002721
    elif r == 2:
        quarter = SQRT_2_F64
    else:
        quarter = 1.681792830507429
    return Float32(_pow2_bits(q) * quarter)


def _bessel_i0_sq(x: Float64) -> Float64:
    var val = 1.0
    var n = 63
    while n >= 1:
        val = val * (x / Float64(n * n)) + 1.0
        n -= 1
    return val


def build_sine_half(n: Int) -> List[Float32]:
    var win = List[Float32]()
    var step = PI_F64 / Float64(2 * n)
    for i in range(n):
        var s = sin_cos_f64((Float64(i) + 0.5) * step)[0]
        win.append(Float32(s))
    return win^


def build_kbd_half(n: Int, alpha: Float64) -> List[Float32]:
    var partial = List[Float64]()
    var ratio = alpha * PI_F64 / Float64(n)
    var alpha2 = ratio * ratio
    var sum = 0.0
    for i in range(n):
        sum += _bessel_i0_sq(Float64(i * (n - i)) * alpha2)
        partial.append(sum)
    sum += 1.0
    var win = List[Float32]()
    for p in partial:
        win.append(Float32(sqrt_f64(p / sum)))
    return win^


struct ImdctTables(Copyable):
    var n: Int
    var tw_re: List[Float64]
    var tw_im: List[Float64]
    var fft_re: List[Float64]
    var fft_im: List[Float64]
    var bitrev: List[Int]

    def __init__(out self, n: Int):
        self.n = n
        var n4 = n // 4
        var log_n4 = 0
        var t = n4
        while t > 1:
            t //= 2
            log_n4 += 1
        self.tw_re = List[Float64]()
        self.tw_im = List[Float64]()
        var scale = TAU_F64 / Float64(n)
        for k in range(n4):
            var sc = sin_cos_f64(scale * (Float64(k) + 0.125))
            self.tw_re.append(sc[1])
            self.tw_im.append(sc[0])
        var half_n4 = n4 // 2
        self.fft_re = List[Float64]()
        self.fft_im = List[Float64]()
        var fft_scale = TAU_F64 / Float64(n4)
        for k in range(half_n4):
            var sc = sin_cos_f64(fft_scale * Float64(k))
            self.fft_re.append(sc[1])
            self.fft_im.append(-sc[0])
        self.bitrev = List[Int]()
        for i in range(n4):
            var rev = 0
            var v = i
            for _ in range(log_n4):
                rev = (rev << 1) | (v & 1)
                v >>= 1
            self.bitrev.append(rev)


struct Imdct(Copyable):
    var tables: ImdctTables
    var buf_re: List[Float64]
    var buf_im: List[Float64]

    @staticmethod
    def build(n: Int) raises -> Imdct:
        """`Imdct::build`: validates the block length (16..=8192, power of two) before planning."""
        if n < 16 or n > 8192 or (n & (n - 1)) != 0:
            raise Error("InvalidData")
        return Imdct(n)

    def __init__(out self, n: Int):
        self.tables = ImdctTables(n)
        var n4 = n // 4
        self.buf_re = List[Float64]()
        self.buf_im = List[Float64]()
        for _ in range(n4):
            self.buf_re.append(0.0)
            self.buf_im.append(0.0)

    def transform(mut self, spectrum: List[Float32], mut out: List[Float32], scale: Float64):
        """IMDCT of `n/2` spectral values into `n` output samples (Rust `Imdct::transform`)."""
        var n = self.tables.n
        var n2 = n // 2
        var n4 = n // 4
        var n8 = n // 8
        var n34 = n - n4
        for k in range(n4):
            var xr = Float64(spectrum[2 * k])
            var xi = Float64(spectrum[n2 - 1 - 2 * k])
            var c = self.tables.tw_re[k]
            var s = self.tables.tw_im[k]
            var rev = self.tables.bitrev[k]
            self.buf_re[rev] = xr * c + xi * s
            self.buf_im[rev] = xi * c - xr * s
        var length = 2
        while length <= n4:
            var half = length // 2
            var step = n4 // length
            var base = 0
            while base < n4:
                var tw = 0
                for j in range(half):
                    var wr = self.tables.fft_re[tw]
                    var wi = self.tables.fft_im[tw]
                    tw += step
                    var u = base + j
                    var v = u + half
                    var vr = self.buf_re[v] * wr - self.buf_im[v] * wi
                    var vi = self.buf_re[v] * wi + self.buf_im[v] * wr
                    self.buf_re[v] = self.buf_re[u] - vr
                    self.buf_im[v] = self.buf_im[u] - vi
                    self.buf_re[u] += vr
                    self.buf_im[u] += vi
                base += length
            length *= 2
        for k in range(n8):
            var p0r = (self.buf_re[k] * self.tables.tw_re[k] + self.buf_im[k] * self.tables.tw_im[k]) * scale
            var p0i = (self.buf_im[k] * self.tables.tw_re[k] - self.buf_re[k] * self.tables.tw_im[k]) * scale
            var k1 = k + n8
            var p1r = (self.buf_re[k1] * self.tables.tw_re[k1] + self.buf_im[k1] * self.tables.tw_im[k1]) * scale
            var p1i = (self.buf_im[k1] * self.tables.tw_re[k1] - self.buf_re[k1] * self.tables.tw_im[k1]) * scale
            var j = 2 * k
            out[j] = Float32(p1r)
            out[n2 - 1 - j] = Float32(-p1r)
            out[n4 + j] = Float32(p0i)
            out[n4 - 1 - j] = Float32(-p0i)
            out[n2 + j] = Float32(p1i)
            out[n - 1 - j] = Float32(p1i)
            out[n34 + j] = Float32(-p0r)
            out[n34 - 1 - j] = Float32(-p0r)


def _sanitize(x: Float32) -> Float32:
    if (x - x) == 0.0:
        return x
    return 0.0


struct Dsp(Copyable):
    var sine_long: List[Float32]
    var sine_short: List[Float32]
    var kbd_long: List[Float32]
    var kbd_short: List[Float32]
    var imdct_long: Imdct
    var imdct_short: Imdct
    var pcm_long: List[Float32]
    var pcm_short: List[Float32]

    def __init__(out self):
        self.sine_long = build_sine_half(FRAME_SAMPLES)
        self.sine_short = build_sine_half(SHORT_SAMPLES)
        self.kbd_long = build_kbd_half(FRAME_SAMPLES, 4.0)
        self.kbd_short = build_kbd_half(SHORT_SAMPLES, 6.0)
        self.imdct_long = Imdct(2 * FRAME_SAMPLES)
        self.imdct_short = Imdct(2 * SHORT_SAMPLES)
        self.pcm_long = List[Float32]()
        for _ in range(2 * FRAME_SAMPLES):
            self.pcm_long.append(0.0)
        self.pcm_short = List[Float32]()
        for _ in range(9 * SHORT_SAMPLES):
            self.pcm_short.append(0.0)

    def synth(
        mut self,
        coeffs: List[Float32],
        mut delay: List[Float32],
        seq: Int,
        shape: Int,
        prev_shape: Int,
    ) -> List[Float32]:
        """One channel of overlap-add synthesis. Returns `FRAME_SAMPLES` PCM values in [-1, 1]."""
        var long_win = self.sine_long.copy() if shape == SHAPE_SINE else self.kbd_long.copy()
        var short_win = self.sine_short.copy() if shape == SHAPE_SINE else self.kbd_short.copy()
        var prev_long = self.sine_long.copy() if prev_shape == SHAPE_SINE else self.kbd_long.copy()
        var prev_short = self.sine_short.copy() if prev_shape == SHAPE_SINE else self.kbd_short.copy()
        var dst = List[Float32]()
        for _ in range(FRAME_SAMPLES):
            dst.append(0.0)
        if seq == WIN_EIGHT_SHORT:
            for i in range(9 * SHORT_SAMPLES):
                self.pcm_short[i] = 0.0
            for w in range(8):
                var spec = List[Float32]()
                for i in range(SHORT_SAMPLES):
                    spec.append(coeffs[w * SHORT_SAMPLES + i])
                var tmp = List[Float32]()
                for _ in range(2 * SHORT_SAMPLES):
                    tmp.append(0.0)
                self.imdct_short.transform(spec, tmp, 1.0 / 256.0)
                var base = w * SHORT_SAMPLES
                for i in range(SHORT_SAMPLES):
                    var left = short_win[i] if w > 0 else prev_short[i]
                    self.pcm_short[base + i] += tmp[i] * left
                    self.pcm_short[base + SHORT_SAMPLES + i] += tmp[SHORT_SAMPLES + i] * short_win[SHORT_SAMPLES - 1 - i]
        else:
            var out_long = List[Float32]()
            for _ in range(2 * FRAME_SAMPLES):
                out_long.append(0.0)
            self.imdct_long.transform(coeffs, out_long, 1.0 / 2048.0)
            for i in range(2 * FRAME_SAMPLES):
                self.pcm_long[i] = out_long[i]
        if seq == WIN_ONLY_LONG or seq == WIN_LONG_START:
            for i in range(FRAME_SAMPLES):
                dst[i] = _sanitize(delay[i] + self.pcm_long[i] * prev_long[i])
        elif seq == WIN_EIGHT_SHORT:
            for i in range(SHORT_WIN_POINT0):
                dst[i] = _sanitize(delay[i])
            for i in range(SHORT_WIN_POINT0, FRAME_SAMPLES):
                dst[i] = _sanitize(delay[i] + self.pcm_short[i - SHORT_WIN_POINT0])
        else:
            for i in range(SHORT_WIN_POINT0):
                dst[i] = _sanitize(delay[i])
            for i in range(SHORT_WIN_POINT0, SHORT_WIN_POINT1):
                dst[i] = _sanitize(delay[i] + self.pcm_long[i] * prev_short[i - SHORT_WIN_POINT0])
            for i in range(SHORT_WIN_POINT1, FRAME_SAMPLES):
                dst[i] = _sanitize(delay[i] + self.pcm_long[i])
        if seq == WIN_ONLY_LONG or seq == WIN_LONG_STOP:
            for i in range(FRAME_SAMPLES):
                delay[i] = _sanitize(self.pcm_long[FRAME_SAMPLES + i] * long_win[FRAME_SAMPLES - 1 - i])
        elif seq == WIN_EIGHT_SHORT:
            for i in range(SHORT_WIN_POINT1):
                delay[i] = _sanitize(self.pcm_short[SHORT_WIN_POINT1 + i])
            for i in range(SHORT_WIN_POINT1, FRAME_SAMPLES):
                delay[i] = 0.0
        else:
            for i in range(SHORT_WIN_POINT0):
                delay[i] = _sanitize(self.pcm_long[FRAME_SAMPLES + i])
            for i in range(SHORT_WIN_POINT0, SHORT_WIN_POINT1):
                var tail = SHORT_SAMPLES - 1 - (i - SHORT_WIN_POINT0)
                delay[i] = _sanitize(self.pcm_long[FRAME_SAMPLES + i] * short_win[tail])
            for i in range(SHORT_WIN_POINT1, FRAME_SAMPLES):
                delay[i] = 0.0
        return dst^
