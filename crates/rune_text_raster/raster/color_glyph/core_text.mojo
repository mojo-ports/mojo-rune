# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/raster/color_glyph/core_text.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Draw an unsupported sbix strike through Core Text and Core Graphics."""

from std.math import ceil, floor, isfinite
from rune_objc.cf.mod import CfRef
from rune_objc.cf.values import CFArray, CFData
from rune_objc.core_graphics.types import CGImageAlphaInfo
from rune_objc.core_graphics.wrappers import CGColorSpace, CGContext
from rune_objc.core_text.mod import (
    CTFont,
    CTFontDescriptor,
    CTFontOrientation,
    create_font_descriptors_from_data,
)
from rune_objc.runtime.mod import CGPoint
from rune_svg.geom import Placement
from rune_text_fonts.fonts_blob import FontBlob
from rune_text_raster.raster.apple_cf import font_data

comptime MAX_SIDE: Int = 1024
comptime MARGIN: Float64 = 1.0


@fieldwise_init
struct Face(Copyable):
    var source_data: CfRef[CFData]
    var descriptor: CfRef[CTFontDescriptor]

    @staticmethod
    def open(blob: FontBlob, index: UInt32) -> Optional[Face]:
        var data = font_data(blob)
        if not data:
            return None
        var descriptors = create_font_descriptors_from_data(data.value()[])
        if not descriptors:
            return None
        var descriptor = _descriptor_at(descriptors.take(), Int(index))
        if not descriptor:
            return None
        return Optional[Face](Face(data.value().copy(), descriptor.take()))

    def rasterize_rgba(
        self, glyph: UInt16, size: Float32
    ) -> Optional[Tuple[List[UInt8], Placement]]:
        if not isfinite(size) or size <= 0.0:
            return None
        var font = CTFont.with_font_descriptor(
            self.descriptor[], Float64(size), 0
        )
        if not font:
            return None
        var bounds = font.value()[].bounding_rects_for_glyphs(
            CTFontOrientation.Default, [glyph], 0
        )
        if (
            not isfinite(bounds.origin.x)
            or not isfinite(bounds.origin.y)
            or not isfinite(bounds.size.width)
            or not isfinite(bounds.size.height)
            or bounds.size.width <= 0.0
            or bounds.size.height <= 0.0
        ):
            return None
        var x0 = floor(bounds.origin.x) - MARGIN
        var y0 = floor(bounds.origin.y) - MARGIN
        var x1 = ceil(bounds.origin.x + bounds.size.width) + MARGIN
        var y1 = ceil(bounds.origin.y + bounds.size.height) + MARGIN
        var width_f = x1 - x0
        var height_f = y1 - y0
        if (
            not isfinite(x0)
            or not isfinite(y0)
            or not isfinite(x1)
            or not isfinite(y1)
            or width_f <= 0.0
            or height_f <= 0.0
            or width_f > Float64(MAX_SIDE)
            or height_f > Float64(MAX_SIDE)
            or x0 < -2147483648.0
            or y0 < -2147483648.0
            or x1 > 2147483647.0
            or y1 > 2147483647.0
        ):
            return None
        var width = Int(width_f)
        var height = Int(height_f)
        var data = List[UInt8](length=width * height * 4, fill=0)
        var space = CGColorSpace.srgb()
        if not space:
            return None
        var drawn = _draw_glyph(
            font.value()[], glyph, x0, y0, width, height, data, space.value()[]
        )
        if not drawn:
            return None
        _unpremultiply(data)
        return Optional[Tuple[List[UInt8], Placement]](
            (
                data^,
                Placement(Int32(x0), Int32(y1), UInt32(width), UInt32(height)),
            )
        )


def _descriptor_at(
    descriptors: CfRef[CFArray], index: Int
) -> Optional[CfRef[CTFontDescriptor]]:
    if index < 0 or index >= descriptors[].len():
        return None
    var raw = descriptors[].get_raw(index)
    if not raw:
        return None
    return CfRef[CTFontDescriptor].from_get_rule(raw.value())


def _draw_glyph(
    font: CTFont,
    glyph: UInt16,
    x0: Float64,
    y0: Float64,
    width: Int,
    height: Int,
    mut data: List[UInt8],
    space: CGColorSpace,
) -> Bool:
    var context = CGContext.new_bitmap(
        Int(data.unsafe_ptr()),
        UInt(width),
        UInt(height),
        UInt(8),
        UInt(width * 4),
        space.as_ptr(),
        CGImageAlphaInfo.PremultipliedLast.value,
    )
    if not context:
        return False
    var position = CGPoint(-x0, -y0)
    font.draw_glyphs([glyph], [position], context.value()[])
    return True


def _unpremultiply(mut data: List[UInt8]):
    var pixels = len(data) // 4
    for i in range(pixels):
        var at = i * 4
        var alpha = Int(data[at + 3])
        if alpha != 0 and alpha != 255:
            for c in range(3):
                var channel = Int(data[at + c])
                data[at + c] = UInt8(
                    min((channel * 255 + alpha // 2) // alpha, 255)
                )
