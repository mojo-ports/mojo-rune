# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/mips.rs (byte)
# and crates/rune-image/src/mips/area/horiz.rs (horiz_opaque_pixel, horiz_opaque_linear_u16,
# horiz_rgba_pixel). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared items of the mips import cycle (part 72.3).

Deviations (Mojo 1.3 has no traits-as-generics over `[u8; 3]`/`[u8; 4]` here, and no closures):
- `SourcePixel` is replaced by rows of `SIMD[DType.uint8, 4]`. Opaque kernels ignore lane 3, so an
  RGB8 row is passed with alpha 255 in lane 3; the output is identical to the Rust `[u8; 3]` path.
- The sRGB decode table is passed in as `dec` (the `SRGB.decode_u16` of `rune_image.mips.srgb`).
- Output rows are `SIMD[DType.uint32, 4]` (lane 3 unused for opaque kernels), written into a
  caller-owned `mut horiz` list, zipped against the spans as in Rust.
- `downsample_opaque_f64_alive` / `downsample_rgba_f64_alive` are not here: they need the precise
  part's inner functions and an `alive` closure, so they stay in their own part.
"""

from rune_image.mips.area.mod import AxisWeights, WEIGHT_BITS, WEIGHT_HALF
from rune_image.mips.srgb import byte_of


def byte(v: Float32) -> UInt8:
    """Rust `byte(v)`: `(v.clamp(0.0, 1.0) * 255.0).round() as u8`."""
    return byte_of(v)


def finish_rgb_u32(r: UInt64, g: UInt64, b: UInt64) -> SIMD[DType.uint32, 4]:
    """Rust `finish_opaque_rgb`: `(x + WEIGHT_HALF) >> WEIGHT_BITS` per channel."""
    return SIMD[DType.uint32, 4](
        UInt32((r + WEIGHT_HALF) >> UInt64(WEIGHT_BITS)),
        UInt32((g + WEIGHT_HALF) >> UInt64(WEIGHT_BITS)),
        UInt32((b + WEIGHT_HALF) >> UInt64(WEIGHT_BITS)),
        UInt32(0),
    )


def horiz_opaque_pixel(
    row: List[SIMD[DType.uint8, 4]],
    x_weights: AxisWeights,
    dec: List[UInt16],
    mut horiz: List[SIMD[DType.uint32, 4]],
):
    """Horizontal fixed-point linear-light filter for one opaque sRGB row (alpha ignored)."""
    for i in range(min(len(x_weights.spans), len(horiz))):
        var span = x_weights.spans[i]
        var r = UInt64(0)
        var g = UInt64(0)
        var b = UInt64(0)
        for k in range(span.len):
            var p = row[span.start + k]
            var w = UInt64(x_weights.weights[span.offset + k])
            r += UInt64(dec[Int(p[0])]) * w
            g += UInt64(dec[Int(p[1])]) * w
            b += UInt64(dec[Int(p[2])]) * w
        horiz[i] = finish_rgb_u32(r, g, b)


def horiz_opaque_linear_u16(
    row: List[SIMD[DType.uint16, 4]],
    x_weights: AxisWeights,
    mut horiz: List[SIMD[DType.uint32, 4]],
):
    """Horizontal fixed-point filter for one already-linear `u16` RGB row (lane 3 ignored)."""
    for i in range(min(len(x_weights.spans), len(horiz))):
        var span = x_weights.spans[i]
        var r = UInt64(0)
        var g = UInt64(0)
        var b = UInt64(0)
        for k in range(span.len):
            var p = row[span.start + k]
            var w = UInt64(x_weights.weights[span.offset + k])
            r += UInt64(p[0]) * w
            g += UInt64(p[1]) * w
            b += UInt64(p[2]) * w
        horiz[i] = finish_rgb_u32(r, g, b)


def horiz_rgba_pixel[PREMUL: Bool](
    row: List[SIMD[DType.uint8, 4]],
    x_weights: AxisWeights,
    dec: List[UInt16],
    mut horiz: List[SIMD[DType.uint32, 4]],
):
    """Horizontal fixed-point filter for one straight-alpha sRGB RGBA8 row.

    `horiz[i] = [sum(dec*alpha*wx) >> 17 per channel, sum(alpha*wx)]`; with PREMUL the colour
    term uses 255*wx instead of alpha*wx. Transparent taps (alpha 0) are skipped.
    """
    for i in range(min(len(x_weights.spans), len(horiz))):
        var span = x_weights.spans[i]
        var r = UInt64(0)
        var g = UInt64(0)
        var b = UInt64(0)
        var a = UInt64(0)
        for k in range(span.len):
            var p = row[span.start + k]
            var pa = UInt64(p[3])
            if pa == 0:
                continue
            var w = UInt64(x_weights.weights[span.offset + k])
            var aw = pa * w
            var rw = aw
            comptime if PREMUL:
                rw = UInt64(255) * w
            r += UInt64(dec[Int(p[0])]) * rw
            g += UInt64(dec[Int(p[1])]) * rw
            b += UInt64(dec[Int(p[2])]) * rw
            a += aw
        horiz[i] = SIMD[DType.uint32, 4](
            UInt32((r + (UInt64(1) << UInt64(16))) >> UInt64(17)),
            UInt32((g + (UInt64(1) << UInt64(16))) >> UInt64(17)),
            UInt32((b + (UInt64(1) << UInt64(16))) >> UInt64(17)),
            UInt32(a),
        )
