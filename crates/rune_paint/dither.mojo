# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/dither.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Element-local triangular-PDF dithering for gradients and soft-shadow alpha."""
from std.math import floor, isfinite
from std.memory import bitcast
from rune_motion.oklab import srgb_decode, srgb_encode
from rune_paint.types import V4

comptime GRADIENT_RGB_DITHER: Float32 = Float32(2.0 / 255.0)
comptime GRADIENT_ALPHA_DITHER: Float32 = Float32(3.0 / 255.0)
comptime SHADOW_ALPHA_DITHER: Float32 = Float32(3.0 / 255.0)
comptime DITHER_ZERO_GATE: Float32 = Float32(4.0 / 255.0)


@always_inline
def _mul_add_u32(a: UInt32, b: UInt32, c: UInt32) -> UInt32:
    """Rust-style wrapping `a * b + c`, evaluated wide to avoid signed overflow."""
    return UInt32((UInt64(a) * UInt64(b) + UInt64(c)) & UInt64(0xFFFFFFFF))


@always_inline
def _coord_bits(x: Float32) -> UInt32:
    """Rust `floor(x) as i32 as u32`, including saturating float-to-int edges."""
    var f = floor(x)
    if f >= Float32(2147483648.0):
        return UInt32(0x7FFFFFFF)
    if f <= Float32(-2147483648.0):
        return UInt32(0x80000000)
    return bitcast[DType.uint32](Int32(Int(f)))


def pcg2d(v: SIMD[DType.uint32, 2]) -> SIMD[DType.uint32, 2]:
    """2D PCG hash with explicit wrapping 32-bit unsigned arithmetic."""
    var h = v
    h[0] = _mul_add_u32(h[0], UInt32(1664525), UInt32(1013904223))
    h[1] = _mul_add_u32(h[1], UInt32(1664525), UInt32(1013904223))
    h[0] = _mul_add_u32(h[1], UInt32(1664525), h[0])
    h[1] = _mul_add_u32(h[0], UInt32(1664525), h[1])
    h[0] ^= h[0] >> 16
    h[1] ^= h[1] >> 16
    h[0] = _mul_add_u32(h[1], UInt32(1664525), h[0])
    h[1] = _mul_add_u32(h[0], UInt32(1664525), h[1])
    h[0] ^= h[0] >> 16
    h[1] ^= h[1] >> 16
    return h


def grain(local: SIMD[DType.float32, 2]) -> Float32:
    """Deterministic TPDF noise in `[-1, 1)`, keyed by floored element-local pixels."""
    if not isfinite(local[0]) or not isfinite(local[1]):
        return 0.0
    var h = pcg2d(SIMD[DType.uint32, 2](_coord_bits(local[0]), _coord_bits(local[1])))
    var u0 = Float32(h[0] >> 8) * Float32(1.0 / 16777216.0)
    var u1 = Float32(h[1] >> 8) * Float32(1.0 / 16777216.0)
    return u0 + u1 - 1.0


def zero_gate(a: Float32) -> Float32:
    """Smoothstep gate that suppresses dither in faint shadow tails."""
    if not isfinite(a):
        return 0.0
    var t = min(max(a / DITHER_ZERO_GATE, Float32(0.0)), Float32(1.0))
    return t * t * (3.0 - 2.0 * t)


@always_inline
def _gradient_channel(premul: Float32, alpha_in: Float32, alpha_out: Float32, n: Float32, srgb_blend: Bool) -> Float32:
    if not isfinite(premul):
        return 0.0
    var straight = min(max(premul / alpha_in, Float32(0.0)), Float32(1.0))
    var encoded: Float32
    if srgb_blend:
        encoded = straight
    else:
        encoded = srgb_encode(straight)
    var nudged = min(max(encoded + n * GRADIENT_RGB_DITHER, Float32(0.0)), Float32(1.0))
    var rgb: Float32
    if srgb_blend:
        rgb = nudged
    else:
        rgb = srgb_decode(nudged)
    var out = rgb * alpha_out
    if isfinite(out):
        return min(max(out, Float32(0.0)), alpha_out)
    return 0.0


def dither_gradient(
    col: V4, a: V4, b: V4, local: SIMD[DType.float32, 2], srgb_blend: Bool
) -> V4:
    """Dithers a premultiplied gradient sample while preserving premultiplication."""
    if col[3] <= 0.0 or not isfinite(col[3]):
        return col
    if a[0] == b[0] and a[1] == b[1] and a[2] == b[2] and a[3] == b[3]:
        return col
    var n = grain(local)
    var alpha: Float32
    if a[3] >= 1.0 and b[3] >= 1.0:
        alpha = 1.0
    else:
        alpha = min(max(col[3] + n * GRADIENT_ALPHA_DITHER, Float32(0.0)), Float32(1.0))
    if alpha <= 0.0:
        return V4(0.0)
    return V4(
        _gradient_channel(col[0], col[3], alpha, n, srgb_blend),
        _gradient_channel(col[1], col[3], alpha, n, srgb_blend),
        _gradient_channel(col[2], col[3], alpha, n, srgb_blend),
        alpha,
    )


@always_inline
def _alpha_channel(premul: Float32, scale: Float32, alpha: Float32) -> Float32:
    if isfinite(premul):
        return min(max(premul * scale, Float32(0.0)), alpha)
    return 0.0


def dither_alpha(col: V4, local: SIMD[DType.float32, 2]) -> V4:
    """Dithers premultiplied soft-shadow alpha, scaling RGB to keep `rgb <= alpha`."""
    var a0 = col[3]
    if a0 <= 0.0 or not isfinite(a0):
        return col
    var alpha = min(
        max(a0 + grain(local) * SHADOW_ALPHA_DITHER * zero_gate(a0), Float32(0.0)),
        Float32(1.0),
    )
    if alpha <= 0.0:
        return V4(0.0)
    var scale = alpha / a0
    return V4(
        _alpha_channel(col[0], scale, alpha),
        _alpha_channel(col[1], scale, alpha),
        _alpha_channel(col[2], scale, alpha),
        alpha,
    )


def can_skip_dithered_alpha_8bit(c: V4) -> Bool:
    """Whether all channels still round to zero after the largest positive shadow dither."""
    for k in range(4):
        if not isfinite(c[k]):
            return False
    var m = max(max(c[0], c[1]), max(c[2], c[3]))
    return (m + SHADOW_ALPHA_DITHER * zero_gate(c[3])) * 255.0 <= 0.5
