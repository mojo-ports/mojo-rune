# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-motion/src/value.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""OKLab / sRGB helpers that rune-core's colour module imports from rune_motion.

The OKLab conversions and premultiplied lanes come from the motion port (`motion/value.mojo`,
imported with `-I motion`); this file only adapts their signatures to the `(l, a, b)` calling
style used here and keeps its own `srgb_decode` / `srgb_encode`. Motion's versions call the
`Float32` `pow`, which differs from Rust's `powf` by up to 5 ulp (see the golden check); here
`powf` evaluates in `Float64` and rounds once, which matches Rust bit-for-bit on the golden grid.
"""
from std.math import pow
import rune_motion.value as mv

comptime V4 = SIMD[DType.float32, 4]
comptime PREMUL_ALPHA_EPS = mv.PREMUL_ALPHA_EPS
comptime F32_MAX: Float32 = 3.4028234663852886e38


def clamp01(x: Float32) -> Float32:
    """Rust `f32::clamp(0.0, 1.0)`; NaN stays NaN."""
    if x != x:
        return x
    return min(max(x, Float32(0.0)), Float32(1.0))


def linear_to_oklab(r: Float32, g: Float32, b: Float32) -> V4:
    return mv.linear_to_oklab(r, g, b)


def oklab_to_linear(ll: Float32, a: Float32, b: Float32) -> V4:
    """OKLab to unclamped linear sRGB (lane 3 is unused, 0)."""
    return mv.oklab_to_linear(V4(ll, a, b, 0.0))


def premul_oklab_lanes(l: Float32, a: Float32, b: Float32, alpha: Float32) -> V4:
    return mv.premul_oklab_lanes(V4(l, a, b, 0.0), alpha)


def unpremul_oklab_lanes(lanes: V4) -> Optional[V4]:
    """Returns `[L, a, b, clamped_alpha]` or None."""
    var r = mv.unpremul_oklab_lanes(lanes)
    if not r:
        return None
    var t = r.value()
    var lab = t[0]
    return Optional[V4](V4(lab[0], lab[1], lab[2], t[1]))


def powf(x: Float32, y: Float32) -> Float32:
    """f32 pow evaluated in f64 then rounded once (tracks libm powf, which is near correctly rounded)."""
    return Float32(pow(x.cast[DType.float64](), y.cast[DType.float64]()))


def srgb_decode(c: Float32) -> Float32:
    if c <= 0.04045:
        return c / 12.92
    return powf((c + 0.055) / 1.055, 2.4)


def srgb_encode(c: Float32) -> Float32:
    if c <= 0.0031308:
        return c * 12.92
    return 1.055 * powf(c, Float32(1.0) / Float32(2.4)) - 0.055
