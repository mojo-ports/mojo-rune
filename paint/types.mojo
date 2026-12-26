# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/lib.rs (re-exports)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared SIMD aliases and small numeric helpers used by the paint ABI."""
from std.math import isinf

comptime V4 = SIMD[DType.float32, 4]
comptime U4 = SIMD[DType.uint32, 4]


def round_away(x: Float32) -> Float32:
    """Rust `f32::round`: nearest integer, ties away from zero (exact, unlike `floor(x + 0.5)`)."""
    var a = abs(x)
    var t = Float32(Int(a))
    if a - t >= 0.5:
        t += 1.0
    if x < 0.0:
        return -t
    return t


def sanitize_unit_opacity(v: Float32) -> Float32:
    """Clamps an opacity to 0..=1, mapping NaN, -Inf and -0.0 to +0.0 and +Inf to 1.0."""
    if v != v:
        return 0.0
    if isinf(v):
        return 1.0 if v > 0.0 else Float32(0.0)
    if v <= 0.0:
        return 0.0
    if v >= 1.0:
        return 1.0
    return v
