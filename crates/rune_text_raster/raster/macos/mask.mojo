# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/macos/mask.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Public single-glyph entry point for CoreGraphics-style grayscale masks."""

from std.math import isfinite
from std.collections import Optional
from rune_core.color import Color
from rune_font.sfnt import FontRef
from rune_text_raster.raster.macos.smoothing import (
    Job,
    Smoothing,
    color_bucket,
    radius_for_bucket,
)
from rune_text_types.tt_raster import ApplePipeline


@fieldwise_init
struct MaskPlacement(Copyable, Equatable, ImplicitlyCopyable):
    var left: Int32
    var top: Int32
    var width: UInt32
    var height: UInt32


@fieldwise_init
struct SmoothingInk(Copyable, Equatable, ImplicitlyCopyable):
    var value: UInt8

    @staticmethod
    def of(color: Color) -> SmoothingInk:
        return SmoothingInk(color_bucket(color))

    def bucket(self) -> UInt8:
        return min(self.value, UInt8(4))


def _wrap_add(a: UInt64, b: UInt64) -> UInt64:
    comptime MAX_U64: UInt64 = 0xFFFFFFFFFFFFFFFF
    if a > MAX_U64 - b:
        return a - (MAX_U64 - b) - 1
    return a + b


def _coords_key(coords: List[Int16]) -> UInt64:
    var key: UInt64 = 0
    for coord in coords:
        var product: UInt64 = 0
        for _ in range(31):
            product = _wrap_add(product, key)
        key = _wrap_add(product, UInt64(UInt16(coord)))
    return key


def smoothed_glyph(
    var font_data: List[UInt8],
    font_index: UInt32,
    var coords: List[Int16],
    glyph: UInt16,
    ppem: Float32,
    phase_x: Float32,
    ink: SmoothingInk,
) -> Optional[Tuple[List[UInt8], MaskPlacement]]:
    """Rasterize one font glyph into an 8-bit CoreGraphics-style coverage mask.

    Returns `None` for invalid faces, non-finite or non-positive size, invalid phase, empty
    outlines, and masks with no non-zero coverage.
    """
    if (
        not isfinite(Float64(ppem))
        or ppem <= 0.0
        or not isfinite(Float64(phase_x))
    ):
        return None
    var font: FontRef
    try:
        font = FontRef(font_data^, font_index)
    except:
        return None
    var key: Tuple[UInt64, UInt32, UInt64] = (
        1,
        font_index,
        _coords_key(coords),
    )
    var smoothing = Smoothing()
    smoothing.set_pipeline(ApplePipeline.SMOOTHED)
    var job = Job(
        font.copy(),
        key,
        coords.copy(),
        glyph,
        ppem,
        phase_x,
        Float32(0.0),
        radius_for_bucket(Float64(ppem), ink.bucket()),
        UInt8(0),
    )
    var result = smoothing.mask(job)
    if not result:
        return None
    var data = result.value()[0].copy()
    var at = result.value()[1]
    if at.width == 0 or at.height == 0:
        return None
    var has_ink = False
    for byte in data:
        if byte != 0:
            has_ink = True
            break
    if not has_ink:
        return None
    return Optional[Tuple[List[UInt8], MaskPlacement]](
        (data^, MaskPlacement(at.left, at.top, at.width, at.height))
    )
