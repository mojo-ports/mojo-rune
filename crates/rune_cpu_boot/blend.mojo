# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cpu-boot/src/blend.rs (scalar path)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The GPU's premultiplied source-over on a `Bgra8Unorm` target, byte for byte: the fragment colour
converted to the target's 8-bit steps first (round to nearest, ties to even), then
`src + dst * (1 - src.a)`, rounded the same way. This is upstream's scalar kernel; the SIMD
kernels (SSE2/AVX2/NEON/wasm) are bit-identical optimisations of it and are not ported.
"""
from std.memory import bitcast
from rune_paint.types import V4

# Adding 1.5 * 2^23 to a float in [0, 255] rounds it to an integer, ties to even, and leaves
# that integer in the low mantissa bits.
comptime MAGIC: Float32 = 12582912.0


@always_inline
def q(v: Float32) -> UInt8:
    """A float in 0..=255 to the byte the GPU stores."""
    if v != v:
        return 0
    var c = min(max(v, Float32(0.0)), Float32(255.0))
    return UInt8(bitcast[DType.uint32](c + MAGIC) & 0xFF)


@always_inline
def steps(v: Float32) -> Float32:
    """`v` (0..=1) in the target's 8-bit steps, as a float in 0..=255."""
    if v != v:
        return 0.0
    var c = min(max(v * 255.0, Float32(0.0)), Float32(255.0))
    return (c + MAGIC) - MAGIC


def clear_pixel(clear: V4) -> SIMD[DType.uint8, 4]:
    """B, G, R, A bytes of the clear colour."""
    var c = clear
    for k in range(4):
        c[k] = min(max(c[k], Float32(0.0)), Float32(1.0)) * 255.0
    return SIMD[DType.uint8, 4](q(c[2]), q(c[1]), q(c[0]), q(c[3]))


def over_rgba(mut buf: List[UInt8], at: Int, c: V4):
    """Blends premultiplied RGBA `c` (0..=1) over the B, G, R, A pixel at byte offset `at`."""
    var b = steps(c[2])
    var g = steps(c[1])
    var r = steps(c[0])
    var a = steps(c[3])
    var keep = 1.0 - a / 255.0
    buf[at] = q(b + Float32(buf[at]) * keep)
    buf[at + 1] = q(g + Float32(buf[at + 1]) * keep)
    buf[at + 2] = q(r + Float32(buf[at + 2]) * keep)
    buf[at + 3] = q(a + Float32(buf[at + 3]) * keep)


def over_lcd(mut buf: List[UInt8], at: Int, c: V4, k: V4):
    """Blends a subpixel source over the B, G, R, A pixel at byte offset `at` (blend.rs
    `over_lcd_px`): `c` is premultiplied R, G, B, A (0..=1) and `k` the per-channel coverage R, G, B
    (`k[3]` unused), so each colour channel keeps `1 - k` of what is under it."""
    var s0 = steps(c[2])
    var s1 = steps(c[1])
    var s2 = steps(c[0])
    var s3 = steps(c[3])
    var keep0 = 1.0 - steps(k[2]) / 255.0
    var keep1 = 1.0 - steps(k[1]) / 255.0
    var keep2 = 1.0 - steps(k[0]) / 255.0
    var keep3 = 1.0 - s3 / 255.0
    buf[at] = q(s0 + Float32(buf[at]) * keep0)
    buf[at + 1] = q(s1 + Float32(buf[at + 1]) * keep1)
    buf[at + 2] = q(s2 + Float32(buf[at + 2]) * keep2)
    buf[at + 3] = q(s3 + Float32(buf[at + 3]) * keep3)
