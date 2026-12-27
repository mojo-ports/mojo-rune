# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-libm/src/hyper.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Hyperbolic functions (`sinh`, `cosh`, `tanh`) for `f64` and `f32`."""
from rune_libm.libm_dd import Dd
from rune_libm.libm_bits import copysign, fabs, is_nan
from rune_libm.libm_roots import inf64
from rune_libm.libm_exp import exp_dd_small, exp_half, expm1_dd

comptime TINY_27: Float64 = 7.450580596923828e-09  # 2^-27
comptime TINY_28: Float64 = 3.725290298461914e-09  # 2^-28


def sinh(x: Float64) -> Float64:
    if is_nan(x):
        return x
    var ax = fabs(x)
    if ax < TINY_28:
        return x
    if ax < 28.0:
        var t = expm1_dd(ax)
        var r = t.add(t.div(t.add_f64(1.0)))
        return copysign(0.5 * r.to_f64(), x)
    if ax > 710.5:
        return copysign(inf64(), x)
    return copysign(exp_half(ax), x)


def cosh(x: Float64) -> Float64:
    if is_nan(x):
        return x
    var ax = fabs(x)
    if ax < TINY_27:
        return 1.0
    if ax < 28.0:
        var t = exp_dd_small(ax)
        return 0.5 * t.add(Dd.from_f64(1.0).div(t)).to_f64()
    if ax > 710.5:
        return inf64()
    return exp_half(ax)


def tanh(x: Float64) -> Float64:
    if is_nan(x):
        return x
    var ax = fabs(x)
    if ax < TINY_28:
        return x
    if ax >= 20.0:
        return copysign(1.0, x)
    var t = expm1_dd(2.0 * ax)
    return copysign(t.div(t.add_f64(2.0)).to_f64(), x)


def sinhf(x: Float32) -> Float32:
    return Float32(sinh(Float64(x)))


def coshf(x: Float32) -> Float32:
    return Float32(cosh(Float64(x)))


def tanhf(x: Float32) -> Float32:
    return Float32(tanh(Float64(x)))
