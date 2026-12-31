# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/transform.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the transform cases from the Rust golden driver for bit-exact comparison."""

from std.math import nan, inf
from rune_vector.lib import Affine2, Transform2D


def bits(v: Float32) -> String:
    var digits = "0123456789abcdef"
    var value = UInt32(v.to_bits())
    var out = String()
    for i in range(8):
        var shift = UInt32((7 - i) * 4)
        var nibble = Int((value >> shift) & 0xF)
        out += digits[byte=nibble]
    return out


def dump(label: String, a: Affine2):
    var m = a.as_array()
    print(
        label,
        bits(m[0]), bits(m[1]), bits(m[2]), bits(m[3]), bits(m[4]), bits(m[5]),
        "det", bits(a.determinant()), "stroke", bits(a.stroke_scale()),
        "finite", 1 if a.is_finite() else 0,
        "identity", 1 if a.is_identity() else 0,
        "axis", 1 if a.is_axis_aligned_positive() else 0,
    )


def main():
    dump("identity", Affine2.IDENTITY())
    dump("translate", Affine2.translate(12.5, -7.25))
    dump("scale", Affine2.scale(2.0, 0.5))
    dump("uniform_scale", Affine2.uniform_scale(3.0))
    dump("rotate", Affine2.rotate(0.75))
    dump("rotate_about", Affine2.rotate_about(0.75, SIMD[DType.float32, 2](10.0, -4.0)))
    dump("skew", Affine2.skew(0.3, -0.2))
    dump("skew_sanitized", Affine2.skew(nan[DType.float32](), inf[DType.float32]()))

    var composed = Affine2.translate(100.0, -20.0).concat(Affine2.rotate(0.375)).concat(
        Affine2.scale(2.0, 0.75)
    )
    dump("composed", composed)
    var p = composed.transform_point(SIMD[DType.float32, 2](3.25, -8.5))
    print("point", bits(p[0]), bits(p[1]))
    if composed.inverse():
        dump("inverse", composed.inverse().value())
    else:
        print("inverse none")
    print("singular_inverse", 1 if not Bool(Affine2.scale(0.0, 2.0).inverse()) else 0)

    var transform = (
        Transform2D.new()
        .translated(SIMD[DType.float32, 2](12.0, -7.5))
        .scaled_xy(SIMD[DType.float32, 2](2.0, 0.5))
        .rotated(0.75)
        .with_pivot(SIMD[DType.float32, 2](10.0, 20.0))
    )
    dump("transform", transform.to_affine())
    var skewed = (
        Transform2D.new()
        .translated(SIMD[DType.float32, 2](-3.0, 4.5))
        .scaled_xy(SIMD[DType.float32, 2](1.25, 0.8))
        .rotated(-0.4)
        .skewed(SIMD[DType.float32, 2](0.12, -0.08))
        .with_pivot(SIMD[DType.float32, 2](7.0, 2.0))
    )
    dump("transform_skew", skewed.to_affine())
    var sanitized = Transform2D(
        SIMD[DType.float32, 2](nan[DType.float32](), 4.0),
        SIMD[DType.float32, 2](inf[DType.float32](), 2.0),
        nan[DType.float32](),
        SIMD[DType.float32, 2](-inf[DType.float32](), 0.0),
        SIMD[DType.float32, 2](nan[DType.float32](), 0.0),
    )
    dump("transform_sanitized", sanitized.to_affine())
