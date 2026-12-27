# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot/src/raster/fp16.rs and raster.rs (sanitize_layer_rgba)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""What an `Rgba16Float` layer texel keeps: round toward zero to binary16 (scalar path), kept as f32."""
from std.math import isfinite, trunc
from std.memory import bitcast
from rune_paint.types import V4

comptime F16_MAX: Float32 = 65504.0
comptime MIN_NORMAL_F16: Float32 = 6.1035156e-5
comptime SUBNORMAL_SCALE: Float32 = 16777216.0


@always_inline
def f16(v: Float32) -> Float32:
    """`v` rounded toward zero to half precision; finite overflow saturates to +-65504."""
    if isfinite(v) and abs(v) > F16_MAX:
        return F16_MAX if v > 0.0 else -F16_MAX
    if abs(v) >= MIN_NORMAL_F16:
        return bitcast[DType.float32](bitcast[DType.uint32](v) & UInt32(0xFFFFE000))
    return trunc(v * SUBNORMAL_SCALE) / SUBNORMAL_SCALE


@always_inline
def f16x4(v: V4) -> V4:
    return V4(f16(v[0]), f16(v[1]), f16(v[2]), f16(v[3]))


@always_inline
def sanitize_layer_rgba(c: V4) -> V4:
    """NaN channels to 0, magnitudes (including Inf) clamped to +-65504."""
    var o = c
    for k in range(4):
        var v = c[k]
        if v != v:
            o[k] = 0.0
        else:
            o[k] = min(max(v, -F16_MAX), F16_MAX)
    return o


@always_inline
def unit_opacity(v: Float32) -> Float32:
    """Clamps an opacity to 0..=1, mapping NaN and -0.0 to +0.0."""
    if v != v or v <= 0.0:
        return 0.0
    return min(v, Float32(1.0))
