# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/outline.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Outline glyph draw records and compact hinting keys."""
from std.memory import bitcast

comptime V2 = SIMD[DType.float32, 2]
comptime V4 = SIMD[DType.float32, 4]

comptime TEXT_WEIGHT: Float64 = 0.93
comptime HINT_REACH: Float32 = 1.5
comptime EXTRACT_COMMANDS_MAX_BYTES: Int = 32 * 1024
comptime EXTRACT_TEXELS_MAX_BYTES: Int = 32 * 1024
comptime EXTRACT_BUILD_MAX_BYTES: Int = 64 * 1024


@fieldwise_init
struct Outline(Copyable, ImplicitlyCopyable):
    """What the uber shader needs to draw a glyph from its outline."""
    var pen: V2
    var scale: Float32
    var zoom: Float32
    var record: UInt32
    var hint: UInt32
    var radius: Float32
    var coverage: UInt32

    def rect(self, bbox: V4) -> V4:
        """Device-pixel rect `[x, y, width, height]` holding the hinted and dilated glyph."""
        var reach = HINT_REACH if self.hint != 0 else Float32(0.0)
        var x0 = bbox[0] * self.scale - self.radius - 1.0
        var x1 = bbox[2] * self.scale + self.radius + 1.0
        var y0 = bbox[1] * self.scale - reach - 1.0
        var y1 = bbox[3] * self.scale + 2.0 * self.radius + reach + 1.0
        return V4(
            self.pen[0] + x0 * self.zoom,
            self.pen[1] - y1 * self.zoom,
            (x1 - x0) * self.zoom,
            (y1 - y0) * self.zoom,
        )


union Hinting(Copyable, ImplicitlyCopyable):
    """How an outline is fitted to the pixel grid before storage."""
    case None_()
    case TrueType(Float32)
    case Auto(Float32)
    case Vertical(Float32)
    case Mono(Float32)

    def key(self) -> UInt64:
        """Encodes the hint kind in the upper half and the ppem's f32 bits below."""
        match self:
            case Hinting.None_():
                return UInt64(0)
            case Hinting.TrueType(ppem):
                return UInt64(bitcast[DType.uint32](ppem))
            case Hinting.Auto(ppem):
                return (UInt64(1) << 32) | UInt64(bitcast[DType.uint32](ppem))
            case Hinting.Vertical(ppem):
                return (UInt64(2) << 32) | UInt64(bitcast[DType.uint32](ppem))
            case Hinting.Mono(ppem):
                return (UInt64(3) << 32) | UInt64(bitcast[DType.uint32](ppem))

    @staticmethod
    def from_key(bits: UInt64) -> Hinting:
        """Reconstructs a hinting mode from `key()`, mapping unknown tags to `None`."""
        if bits == 0:
            return Hinting.None_()
        var ppem_bits = UInt32(bits & UInt64(0xFFFFFFFF))
        var ppem = bitcast[DType.float32](ppem_bits)
        match bits >> 32:
            case 0:
                return Hinting.TrueType(ppem)
            case 1:
                return Hinting.Auto(ppem)
            case 2:
                return Hinting.Vertical(ppem)
            case 3:
                return Hinting.Mono(ppem)
            case _:
                return Hinting.None_()
