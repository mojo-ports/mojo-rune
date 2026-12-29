# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Compact glyph records shared by the text breaker and atlas implementation."""

@fieldwise_init
struct AtlasGlyph(Copyable, ImplicitlyCopyable):
    """A placed alpha mask and its bearings in one atlas page."""

    var x: UInt16
    var y: UInt16
    var w: UInt16
    var h: UInt16
    var left: Int16
    var top: Int16
    var page: UInt8
    var lcd: Bool

    @staticmethod
    def new(
        page: Int,
        x: UInt32,
        y: UInt32,
        w: UInt32,
        h: UInt32,
        left: Int,
        top: Int,
        lcd: Bool,
    ) -> AtlasGlyph:
        var clamped_left = Int16(max(-32768, min(32767, left)))
        var clamped_top = Int16(max(-32768, min(32767, top)))
        return AtlasGlyph(
            UInt16(x),
            UInt16(y),
            UInt16(w),
            UInt16(h),
            clamped_left,
            clamped_top,
            UInt8(page),
            lcd,
        )

    def texels(self) -> UInt32:
        return UInt32(self.w) * UInt32(self.h)


@fieldwise_init
struct ColorGlyph(Copyable, ImplicitlyCopyable):
    """RGBA image placement and bearings for a cached colour glyph."""

    var index: UInt32
    var used: Bool
    var left: Int32
    var top: Int32
    var w: UInt32
    var h: UInt32
