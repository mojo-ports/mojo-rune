# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/src/blend.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Scalar W3C separable blending oracle. Inputs and outputs are premultiplied in the
# caller's working colour space; light with RGB greater than alpha must be normalized first.

from std.testing import TestSuite, assert_equal
from rune_libm.libm_roots import sqrtf


enum Separable(Copyable, ImplicitlyCopyable, Equatable):
    case Multiply
    case Screen
    case Overlay
    case SoftLight


def blend_channel(mode: Separable, s: Float32, b: Float32) -> Float32:
    if mode == Separable.Multiply:
        return b * s
    elif mode == Separable.Screen:
        return b + s - b * s
    elif mode == Separable.Overlay:
        if b <= 0.5:
            return 2.0 * b * s
        return 1.0 - 2.0 * (1.0 - b) * (1.0 - s)
    if s <= 0.5:
        return b - (1.0 - 2.0 * s) * b * (1.0 - b)
    var d: Float32
    if b <= 0.25:
        d = ((16.0 * b - 12.0) * b + 4.0) * b
    else:
        d = sqrtf(max(b, Float32(0.0)))
    return b + (2.0 * s - 1.0) * (d - b)


def composite(mode: Separable, src: SIMD[DType.float32, 4], dst: SIMD[DType.float32, 4]) -> SIMD[DType.float32, 4]:
    var sa = src[3]
    var da = dst[3]
    var out = SIMD[DType.float32, 4](0.0)
    for c in range(3):
        var s: Float32 = src[c] / sa if sa > 0.0 else Float32(0.0)
        var b: Float32 = dst[c] / da if da > 0.0 else Float32(0.0)
        var blended = blend_channel(mode, s, b)
        out[c] = src[c] * (1.0 - da) + sa * da * blended + dst[c] * (1.0 - sa)
    out[3] = sa + da * (1.0 - sa)
    return out


def test_transparent_backdrops_preserve_the_source_in_every_mode() raises:
    var src = SIMD[DType.float32, 4](0.12, 0.24, 0.06, 0.3)
    var zero = SIMD[DType.float32, 4](0.0)
    var modes: List[Separable] = [Separable.Multiply, Separable.Screen, Separable.Overlay, Separable.SoftLight]
    for i in range(len(modes)):
        var got = composite(modes[i], src, zero)
        for c in range(4):
            assert_equal(got[c], src[c])


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
