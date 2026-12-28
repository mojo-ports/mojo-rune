# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/color_info.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Colour-tag enums (matrix, transfer, gamut) and the SMPTE ST 2084 PQ transfer functions."""

from rune_motion.oklab import powf
from rune_image.lib import ColorGamut

comptime SDR_REFERENCE_WHITE_NITS: Float32 = 203.0
comptime PQ_PEAK_NITS: Float32 = 10000.0
comptime DEFAULT_HDR_PEAK_NITS: Float32 = 1000.0

comptime PQ_M1: Float32 = Float32(2610.0) / Float32(16384.0)
comptime PQ_M2: Float32 = (Float32(2523.0) / Float32(4096.0)) * Float32(128.0)
comptime PQ_C1: Float32 = Float32(3424.0) / Float32(4096.0)
comptime PQ_C2: Float32 = (Float32(2413.0) / Float32(4096.0)) * Float32(32.0)
comptime PQ_C3: Float32 = (Float32(2392.0) / Float32(4096.0)) * Float32(32.0)


enum Matrix(Copyable, ImplicitlyCopyable, Equatable):
    case Bt601
    case Bt709
    case Bt2020


enum Transfer(Copyable, ImplicitlyCopyable, Equatable):
    case Srgb
    case Bt709
    case Linear
    case Pq
    case Hlg


@fieldwise_init
struct ColorInfo(Copyable, ImplicitlyCopyable):
    var matrix: Matrix
    var transfer: Transfer
    var gamut: ColorGamut


def color_info_default() -> ColorInfo:
    return ColorInfo(Matrix.Bt709, Transfer.Srgb, ColorGamut.Srgb)


def pq_eotf(e: Float32) -> Float32:
    if e <= Float32(0.0) or e != e:
        return Float32(0.0)
    if e >= Float32(1.0):
        return Float32(1.0)
    var p = powf(e, Float32(1.0) / PQ_M2)
    var num = p - PQ_C1
    if num < Float32(0.0):
        num = Float32(0.0)
    var den = PQ_C2 - PQ_C3 * p
    if den < Float32(1e-30):
        den = Float32(1e-30)
    if num <= Float32(0.0):
        return Float32(0.0)
    return powf(num / den, Float32(1.0) / PQ_M1)


def pq_inv_eotf(y: Float32) -> Float32:
    if y <= Float32(0.0) or y != y:
        return Float32(0.0)
    if y >= Float32(1.0):
        return Float32(1.0)
    var ym = powf(y, PQ_M1)
    return powf((PQ_C1 + PQ_C2 * ym) / (Float32(1.0) + PQ_C3 * ym), PQ_M2)
