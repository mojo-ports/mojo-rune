# Port-only test for crates/rune_shape/libm_ffi.mojo (no direct Rust test counterpart).
# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/gradient.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Checks the combined-sincos FFI path against the split sinf/cosf path.

Run: pixi run mojo run --Werror --fp-mode contract=off -I crates crates/rune_shape/tests/test_libm_ffi.mojo
"""
from std.testing import assert_equal, assert_true, TestSuite
from rune_shape.libm_ffi import sin_cos_f32, sin_cos_f32_split, hypot_f32


def test_zero_angle_is_exact() raises:
    var a = sin_cos_f32(0.0)
    assert_equal(a[0], 0.0)
    assert_equal(a[1], 1.0)
    var b = sin_cos_f32_split(0.0)
    assert_equal(b[0], 0.0)
    assert_equal(b[1], 1.0)


def test_combined_and_split_agree_within_one_ulp() raises:
    # Deterministic LCG over [-10, 10). Also checks that the two paths really differ somewhere,
    # so the stret call is live and not folded into the split calls.
    var state: UInt64 = 0x9E3779B97F4A7C15
    var any_bit_diff = False
    for _ in range(100000):
        state = state * 6364136223846793005 + 1442695040888963407
        var u = Float32(Int(state >> 40)) / Float32(1 << 24)
        var x = (u * 2.0 - 1.0) * 10.0
        var c = sin_cos_f32(x)
        var d = sin_cos_f32_split(x)
        if _check_one(c[0], d[0]):
            any_bit_diff = True
        if _check_one(c[1], d[1]):
            any_bit_diff = True
    assert_true(any_bit_diff, "expected at least one bit-level difference between the two paths")


def _check_one(p: Float32, q: Float32) raises -> Bool:
    """Asserts |p - q| <= 1 ulp of q, and returns True when p != q."""
    var diff = p - q
    if diff < 0.0:
        diff = -diff
    var mag = q if q >= 0.0 else -q
    assert_true(diff <= Float32(1.1920929e-7) * mag + 1e-30, "combined vs split differ by more than 1 ulp")
    return p != q


def test_hypot_exact_triple() raises:
    assert_equal(hypot_f32(3.0, 4.0), 5.0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
