# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/shapes/num.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Single-pass SVG number and arc-flag cursor with the Rust f32 fast path.

The fast path (<= 15 significant digits, |exp10| <= 22, one f64 multiply or divide) is the same
arithmetic as Rust. Values it defers to the fallback are parsed with an f64 atof and rounded to
f32, which can differ from Rust's correctly rounded f32 parse only when the f64 value lies on an
f32 midpoint.
"""

from rune_svg.svg_bytes import parse_decimal

comptime MAX_FAST_SIG_DIGITS = 15
comptime F32_POW10_MAX = 10
comptime F64_POW10_MAX = 22
comptime F64_TO_F32_LOW_MASK: UInt64 = 0x1FFF_FFFF
comptime F64_TO_F32_HALF: UInt64 = 0x1000_0000
comptime MAX_EXP_BEFORE_MUL = 0x1000


def pow10_exact(i: Int) -> Float64:
    """Exact binary64 power of ten for 0 <= i <= 22 (5^22 < 2^53)."""
    var v: Float64 = 1.0
    for _ in range(i):
        v = v * 10.0
    return v


def scale_fast_f32(mantissa: UInt64, exp10: Int) -> Optional[Float32]:
    """Scales a nonzero <= 15-digit mantissa by 10^exp10 into f32, or None to defer."""
    if exp10 == 0:
        return Optional(Float32(Float64(mantissa)))
    var pow_idx = exp10 if exp10 > 0 else -exp10
    if mantissa < (UInt64(1) << 24) and pow_idx <= F32_POW10_MAX:
        var p = Float32(pow10_exact(pow_idx))
        if exp10 > 0:
            return Optional(Float32(Float64(mantissa)) * p)
        return Optional(Float32(Float64(mantissa)) / p)
    if pow_idx <= F64_POW10_MAX:
        var p = pow10_exact(pow_idx)
        var m = Float64(mantissa)
        var d = m * p if exp10 > 0 else m / p
        var bits = d.to_bits[DType.uint64]() & F64_TO_F32_LOW_MASK
        var diff = bits - F64_TO_F32_HALF if bits >= F64_TO_F32_HALF else F64_TO_F32_HALF - bits
        if diff > 1:
            return Optional(Float32(d))
    return None


struct NumCursor:
    var s: String
    var i: Int

    def __init__(out self, var s: String):
        self.s = s^
        self.i = 0

    def remaining(self) -> Int:
        return self.s.byte_length() - self.i

    def skip_sep(mut self):
        var b = self.s.as_bytes()
        while self.i < len(b) and (b[self.i] == 32 or b[self.i] == 9 or b[self.i] == 10 or b[self.i] == 12 or b[self.i] == 13 or b[self.i] == 44):
            self.i += 1

    def peek(self) -> Optional[UInt8]:
        var b = self.s.as_bytes()
        if self.i < len(b):
            return Optional(b[self.i])
        return None

    def bump(mut self) -> Optional[UInt8]:
        var c = self.peek()
        if c:
            self.i += 1
        return c

    def next_flag(mut self) -> Optional[Bool]:
        self.skip_sep()
        var c = self.peek()
        if not c:
            return None
        if c.value() == 48:
            self.i += 1
            return Optional(False)
        if c.value() == 49:
            self.i += 1
            return Optional(True)
        return None

    def next_f32(mut self) -> Optional[Float32]:
        self.skip_sep()
        var start = self.i
        var b = self.s.as_bytes()
        var n = len(b)
        var i = start
        if i >= n:
            return None
        var neg = b[i] == 45
        if neg or b[i] == 43:
            i += 1
        var mantissa: UInt64 = 0
        var sig = 0
        var int_len = 0
        var frac_len = 0
        # Integer digits.
        while i < n and 48 <= b[i] <= 57:
            var d = UInt64(b[i] - 48)
            if mantissa != 0 or d != 0:
                if sig < MAX_FAST_SIG_DIGITS:
                    mantissa = mantissa * 10 + d
                sig += 1
            i += 1
            int_len += 1
        if i < n and b[i] == 46:
            i += 1
            while i < n and 48 <= b[i] <= 57:
                var d = UInt64(b[i] - 48)
                if mantissa != 0 or d != 0:
                    if sig < MAX_FAST_SIG_DIGITS:
                        mantissa = mantissa * 10 + d
                    sig += 1
                i += 1
                frac_len += 1
        if int_len == 0 and frac_len == 0:
            return None
        var exp_val = 0
        var exp_neg = False
        var exp_overflow = False
        if i < n and (b[i] == 101 or b[i] == 69):
            var j = i + 1
            var e_neg = False
            if j < n and (b[j] == 45 or b[j] == 43):
                e_neg = b[j] == 45
                j += 1
            var dstart = j
            while j < n and 48 <= b[j] <= 57:
                if exp_val < MAX_EXP_BEFORE_MUL:
                    exp_val = exp_val * 10 + Int(b[j] - 48)
                else:
                    exp_overflow = True
                j += 1
            if j > dstart:
                i = j
                exp_neg = e_neg
        if mantissa == 0:
            self.i = i
            if neg:
                return Optional(Float32(-0.0))
            return Optional(Float32(0.0))
        if sig <= MAX_FAST_SIG_DIGITS and not exp_overflow:
            var signed_exp = -exp_val if exp_neg else exp_val
            var e = signed_exp - frac_len
            var mag = scale_fast_f32(mantissa, e)
            if mag:
                self.i = i
                return Optional(-mag.value() if neg else mag.value())
        var text = String(unsafe_from_utf8=b[start:i])
        var v = parse_decimal(text)
        if not v:
            return None
        var f = Float32(v.value())
        if not (f == f and abs(f) <= Float32(3.4028234663852886e38)):
            return None
        self.i = i
        return Optional(f)
