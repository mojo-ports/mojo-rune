# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/audio/clip/rate.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Exact reduced rational playback rate and sub-frame phase arithmetic for the audio clip player."""

from std.math import round


comptime MIN_RATE: Float32 = 0.01
"""Minimum supported playback speed multiplier (matching `Player::set_rate`)."""
comptime MAX_RATE: Float32 = 64.0
"""Maximum supported playback speed multiplier (matching `Player::set_rate`)."""


def gcd_u128(a0: UInt128, b0: UInt128) -> UInt128:
    var a = a0
    var b = b0
    while b != 0:
        var t = a % b
        a = b
        b = t
    return a if a > 1 else UInt128(1)


def _bit_length_u128(x: UInt128) -> Int:
    var n = 0
    var v = x
    while v != 0:
        v = v >> 1
        n += 1
    return n


def _trailing_zeros_u64(x: UInt64) -> Int:
    if x == 0:
        return 64
    var n = 0
    var v = x
    while (v & 1) == 0:
        v = v >> 1
        n += 1
    return n


@fieldwise_init
struct RationalPhase(Copyable, ImplicitlyCopyable):
    """Exact reduced rational sub-frame phase `num / den` (`0 <= num < den`) preserved across rebases."""

    var num: UInt64
    var den: UInt64

    @staticmethod
    def zero() -> RationalPhase:
        return RationalPhase(0, 1)

    @staticmethod
    def reduced(num: UInt128, den: UInt128) -> RationalPhase:
        if num == 0:
            return RationalPhase.zero()
        var g = gcd_u128(num, den)
        var n = num // g
        var d = den // g
        if d <= UInt128(0xFFFF_FFFF_FFFF_FFFF):
            return RationalPhase(UInt64(n), UInt64(d))
        # d > u64::MAX: shift both down so the denominator fits in 63 bits.
        var shift = _bit_length_u128(d) - 63
        var sd_wide = d >> UInt128(shift)
        var sd = UInt64(sd_wide) if sd_wide > 1 else UInt64(1)
        var sn_wide = n >> UInt128(shift)
        var sn_trunc = UInt64(sn_wide)
        var sn = sn_trunc if sn_trunc < sd - 1 else sd - 1
        var g2 = UInt64(gcd_u128(UInt128(sn), UInt128(sd)))
        return RationalPhase(sn // g2, sd // g2)


def _rate_to_rational(rate: Float32) -> Tuple[UInt64, UInt64]:
    """Converts any finite playback speed in `MIN_RATE..=MAX_RATE` to an exact reduced integer rational.

    Every `f32` in `0.01..=64.0` has exponent `>= -7`, so `rate * 2^30` is an exact integer (<= 37 bits).
    """
    var clamped = min(max(rate, MIN_RATE), MAX_RATE)
    var scaled = UInt64(round(Float64(clamped) * 1073741824.0))
    var shift = min(_trailing_zeros_u64(scaled), 30)
    var num = scaled >> UInt64(shift)
    var den = UInt64(1) << UInt64(30 - shift)
    return (num if num > 1 else UInt64(1), den)


def compute_step_rational(clip_rate: UInt32, out_sample_rate: UInt32, rate: Float32) -> Tuple[UInt64, UInt64]:
    """Exact reduced rational `(step_num, step_den)` source frames per output frame.

    `(clip_rate / out_sample_rate) * rate`, e.g. `44_100 / 48_000` at `1.0x` reduces to `147 / 160`.
    """
    var out_rate = UInt64(out_sample_rate if out_sample_rate > 1 else UInt32(1))
    var r = _rate_to_rational(rate)
    var num = UInt64(clip_rate) * r[0]
    var den = out_rate * r[1]
    var g = UInt64(gcd_u128(UInt128(num), UInt128(den)))
    var sn = num // g
    var sd = den // g
    return (sn if sn > 1 else UInt64(1), sd if sd > 1 else UInt64(1))
