# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-libm/src/dd.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure IEEE-754 double-double arithmetic (~106 bits of significand precision).

Uses Knuth's error-free `TwoSum` and Dekker/Veltkamp splitting for `TwoProd` so the results do not
depend on hardware FMA. Build and run with `--fp-mode contract=off` so Mojo never fuses `a*b+c`.
"""
from std.memory import bitcast
from rune_libm.libm_tables import tbl

comptime SPLIT: Float64 = 134217729.0  # 2^27 + 1


@always_inline
def f64_from_bits(b: UInt64) -> Float64:
    return bitcast[DType.float64](b)


@always_inline
def f64_to_bits(x: Float64) -> UInt64:
    return bitcast[DType.uint64](x)


@always_inline
def f32_from_bits(b: UInt32) -> Float32:
    return bitcast[DType.float32](b)


@always_inline
def f32_to_bits(x: Float32) -> UInt32:
    return bitcast[DType.uint32](x)


@fieldwise_init
struct Dd(Copyable, ImplicitlyCopyable):
    """Unevaluated sum `hi + lo` with `|lo| <= 0.5 ulp(hi)`."""
    var hi: Float64
    var lo: Float64

    @staticmethod
    @always_inline
    def from_f64(hi: Float64) -> Dd:
        return Dd(hi, 0.0)

    @staticmethod
    @always_inline
    def from_bits(hi: UInt64, lo: UInt64) -> Dd:
        return Dd(f64_from_bits(hi), f64_from_bits(lo))

    @always_inline
    def neg(self) -> Dd:
        return Dd(-self.hi, -self.lo)

    @always_inline
    def to_f64(self) -> Float64:
        return self.hi + self.lo

    @always_inline
    def add(self, rhs: Dd) -> Dd:
        var s = two_sum(self.hi, rhs.hi)
        var t = two_sum(self.lo, rhs.lo)
        var v = quick_two_sum(s.hi, s.lo + t.hi)
        return quick_two_sum(v.hi, t.lo + v.lo)

    @always_inline
    def add_f64(self, rhs: Float64) -> Dd:
        var s = two_sum(self.hi, rhs)
        return quick_two_sum(s.hi, s.lo + self.lo)

    @always_inline
    def sub(self, rhs: Dd) -> Dd:
        return self.add(rhs.neg())

    @always_inline
    def mul(self, rhs: Dd) -> Dd:
        var p = two_prod(self.hi, rhs.hi)
        var err = p.lo + (self.hi * rhs.lo + self.lo * rhs.hi)
        return quick_two_sum(p.hi, err)

    @always_inline
    def mul_f64(self, rhs: Float64) -> Dd:
        var p = two_prod(self.hi, rhs)
        return quick_two_sum(p.hi, p.lo + self.lo * rhs)

    @always_inline
    def sqr(self) -> Dd:
        var p = two_prod(self.hi, self.hi)
        return quick_two_sum(p.hi, p.lo + 2.0 * self.hi * self.lo)

    def div(self, rhs: Dd) -> Dd:
        var q1 = self.hi / rhs.hi
        var r1 = self.sub(rhs.mul_f64(q1))
        var q2 = r1.hi / rhs.hi
        var r2 = r1.sub(rhs.mul_f64(q2))
        var q3 = r2.hi / rhs.hi
        return quick_two_sum(q1, q2).add_f64(q3)


@always_inline
def quick_two_sum(a: Float64, b: Float64) -> Dd:
    """Error-free sum of `a` and `b` assuming `|a| >= |b|`."""
    var s = a + b
    var e = b - (s - a)
    return Dd(s, e)


@always_inline
def two_sum(a: Float64, b: Float64) -> Dd:
    """Unconditional error-free sum of `a` and `b` (Knuth)."""
    var s = a + b
    var v = s - a
    var e = (a - (s - v)) + (b - v)
    return Dd(s, e)


@always_inline
def two_prod(a: Float64, b: Float64) -> Dd:
    """Error-free product via Dekker/Veltkamp splitting (no FMA required)."""
    var p = a * b
    var ca = SPLIT * a
    var abig = ca - a
    var ahi = ca - abig
    var alo = a - ahi
    var cb = SPLIT * b
    var bbig = cb - b
    var bhi = cb - bbig
    var blo = b - bhi
    var err = ((ahi * bhi - p) + ahi * blo + alo * bhi) + alo * blo
    return Dd(p, err)


def eval_mixed_poly(
    u: Float64,
    dd_hi: SIMD[DType.uint64, 32],
    dd_lo: SIMD[DType.uint64, 32],
    n_dd: Int,
    tail: SIMD[DType.uint64, 32],
    n_tail: Int,
) -> Dd:
    """`sum dd[k] u^k + u^n_dd sum tail[j] u^j`: f64 Horner for the tail, double-double for the head."""
    var p: Float64 = 0.0
    for i in range(n_tail - 1, -1, -1):
        p = p * u + tbl(tail, i)
    var acc = Dd.from_f64(p)
    for i in range(n_dd - 1, -1, -1):
        acc = acc.mul_f64(u).add(Dd(tbl(dd_hi, i), tbl(dd_lo, i)))
    return acc
