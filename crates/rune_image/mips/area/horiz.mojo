# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/mips/area/horiz.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Horizontal fixed-point filters for one source row (part 72.5).

The kernels themselves live in `rune_image.shared_types_72_3` (part 72.3, the import-cycle
breaker). This module gives the Rust names their Mojo entry points for the non-indexed paths:
`horiz_opaque_rgb`, `horiz_opaque_rgba`, `horiz_rgba` and `horiz_rgb_into_rgba`.

Deviations: Rust `[u8; 3]` / `[u8; 4]` rows are `List[SIMD[DType.uint8, 4]]` with lane 3 as
alpha (255 for RGB8 rows, see 72.3). Rust's `SRGB.decode_u16` is passed in as `dec`. The Rust
`const PREMUL` generic is a `comptime` Bool parameter.

Not ported (horiz.rs lines 151-347, the palette path): `linearize_palette`, `horiz_opaque_indexed`
and its `_1`, `_2`, `_4`, `_8` variants. They need the indexed-PNG palette types, which Mojo does
not have yet. Upstream has 0 `#[test]` functions in horiz.rs, so no tests are owed here.
"""

from rune_image.mips.area.mod import AxisWeights
from rune_image.shared_types_72_3 import horiz_opaque_pixel, horiz_rgba_pixel


def horiz_opaque_rgb(
    row: List[SIMD[DType.uint8, 4]],
    x_weights: AxisWeights,
    dec: List[UInt16],
    mut horiz: List[SIMD[DType.uint32, 4]],
):
    """Rust `horiz_opaque_rgb`: opaque sRGB RGB8 row, alpha lane ignored."""
    horiz_opaque_pixel(row, x_weights, dec, horiz)


def horiz_opaque_rgba(
    row: List[SIMD[DType.uint8, 4]],
    x_weights: AxisWeights,
    dec: List[UInt16],
    mut horiz: List[SIMD[DType.uint32, 4]],
):
    """Rust `horiz_opaque_rgba`: opaque sRGB RGBA8 row, alpha ignored."""
    horiz_opaque_pixel(row, x_weights, dec, horiz)


def horiz_rgba(
    row: List[SIMD[DType.uint8, 4]],
    x_weights: AxisWeights,
    dec: List[UInt16],
    mut horiz: List[SIMD[DType.uint32, 4]],
):
    """Rust `horiz_rgba`: straight-alpha sRGB RGBA8 row, linear premultiplied accumulate."""
    horiz_rgba_pixel[False](row, x_weights, dec, horiz)


def horiz_rgb_into_rgba(
    row: List[SIMD[DType.uint8, 4]],
    x_weights: AxisWeights,
    dec: List[UInt16],
    mut horiz: List[SIMD[DType.uint32, 4]],
):
    """Rust `horiz_rgb_into_rgba`: RGB8 row written into RGBA accumulators (lane 3 must be 255)."""
    horiz_rgba_pixel[False](row, x_weights, dec, horiz)
