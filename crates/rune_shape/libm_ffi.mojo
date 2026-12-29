# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/gradient.rs
# (sin_cos and hypot call sites). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""C libm entry points for `f32` sin/cos/hypot, matching the Rust build profile.

Rust `f32::sin_cos` lowers differently by profile. A release build (`-O`) merges sin and cos into
Apple's combined `__sincosf_stret`. A debug build calls `sinf` and `cosf` one at a time. The two
can differ by 1 ulp on some inputs. `sin_cos_f32` follows the release path (the shipping build, and
the reference for the Lottie golden). `sin_cos_f32_split` follows the debug path.
"""
from std.ffi import external_call


struct _SinCosF32(RegisterPassable, Copyable, ImplicitlyCopyable):
    """C `struct { float s; float c; }`, returned in s0/s1 as the ABI requires."""

    var s: Float32
    var c: Float32


def sin_cos_f32(x: Float32) -> Tuple[Float32, Float32]:
    """(sin x, cos x) via the combined `__sincosf_stret`, as a Rust release build does."""
    var r = external_call["__sincosf_stret", _SinCosF32](x)
    return (r.s, r.c)


def sin_cos_f32_split(x: Float32) -> Tuple[Float32, Float32]:
    """(sin x, cos x) via separate `sinf` and `cosf` calls, as a Rust debug build does."""
    return (external_call["sinf", Float32](x), external_call["cosf", Float32](x))


def hypot_f32(a: Float32, b: Float32) -> Float32:
    """`hypotf(a, b)`, as Rust `f32::hypot` calls it."""
    return external_call["hypotf", Float32](a, b)
