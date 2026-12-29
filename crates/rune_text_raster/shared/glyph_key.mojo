# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas.rs (GlyphKey, GlyphMap)
# and crates/rune-text-raster/src/atlas/fill/key.rs (bitfield constructors and accessors)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Packed 32-byte glyph atlas key: four 8-byte words (font, coords, size|dilation, meta).

meta = glyph:24 | index:16 | subpx:6 | subpy:2 | apple:8 | skew:6 | bold:1 | color:1.

Hash: the Rust `Hash` impl writes the rotated meta word first, then font, coords and size|dilation,
so the Fx value (`fx_hash`) is computed in that order.

Deviations:
- The Rust `Hash` feeds an `Fx` hasher. Mojo `Dict` uses its own hasher, so `GlyphMap` is a plain
  `Dict`. Iteration order is not part of the port's output.
- Layout rule: `const _: () = assert!(size_of::<GlyphKey>() == 32)` is not ported (no `size_of`).
  The golden checks each of the five fields instead.
- `with_glyph` is the `cfg(test)` hook from key.rs. It is kept here because the tests use it.
"""
from std.bit import rotate_bits_left
from std.hash import Hasher

from rune_motion.fx import Fx


struct GlyphKey(Copyable, Equatable, Hashable, ImplicitlyCopyable):
    var font: UInt64
    var coords: UInt64
    var size: UInt32
    var dilation: UInt32
    var meta: UInt64

    comptime MAX_GLYPH: UInt32 = 0xFFFFFF
    comptime MAX_SUBPX: UInt8 = 63
    comptime MAX_SUBPY: UInt8 = 3
    comptime MAX_SKEW: UInt8 = 63
    comptime COLOR_BIT: UInt64 = 0x8000000000000000
    comptime COLOR_META_MASK: UInt64 = 0xFFFFFFFFFF

    def __init__(
        out self,
        font: UInt64,
        coords: UInt64,
        size: UInt32,
        dilation: UInt32,
        meta: UInt64,
    ):
        self.font = font
        self.coords = coords
        self.size = size
        self.dilation = dilation
        self.meta = meta

    @staticmethod
    def from_raw(
        font: UInt64,
        index: UInt32,
        glyph: UInt32,
        size: UInt32,
        coords: UInt64,
        subpx: UInt8,
        subpy: UInt8,
        dilation: UInt32,
        apple: UInt8,
        skew: UInt8,
        bold: Bool,
        color: Bool,
    ) -> GlyphKey:
        var meta = UInt64(glyph & Self.MAX_GLYPH)
        meta |= UInt64(index & 0xFFFF) << 24
        meta |= UInt64(subpx & Self.MAX_SUBPX) << 40
        meta |= UInt64(subpy & Self.MAX_SUBPY) << 46
        meta |= UInt64(apple) << 48
        meta |= UInt64(skew & Self.MAX_SKEW) << 56
        if bold:
            meta |= UInt64(1) << 62
        if color:
            meta |= Self.COLOR_BIT
        return GlyphKey(font, coords, size, dilation, meta)

    @staticmethod
    def new(
        font: UInt64,
        index: UInt32,
        glyph: UInt32,
        size: UInt32,
        coords: UInt64,
        subpx: UInt8,
        subpy: UInt8,
        dilation: UInt32,
        apple: UInt8,
        skew: UInt8,
        bold: Bool,
    ) -> GlyphKey:
        debug_assert(glyph <= Self.MAX_GLYPH and index <= 0xFFFF, "GlyphKey.new: glyph or index out of range")
        debug_assert(
            subpx <= Self.MAX_SUBPX and subpy <= Self.MAX_SUBPY and skew <= Self.MAX_SKEW,
            "GlyphKey.new: subpixel or skew out of range",
        )
        return Self.from_raw(
            font, index, glyph, size, coords, subpx, subpy, dilation, apple, skew, bold, False
        )

    def for_color(self) -> GlyphKey:
        return GlyphKey(self.font, self.coords, self.size, 0, self.meta & Self.COLOR_META_MASK)

    def with_font(self, font: UInt64, color: Bool) -> GlyphKey:
        var meta = self.meta | Self.COLOR_BIT if color else self.meta & ~Self.COLOR_BIT
        return GlyphKey(font, self.coords, self.size, self.dilation, meta)

    def with_glyph(self, glyph: UInt32) -> GlyphKey:
        debug_assert(glyph <= Self.MAX_GLYPH, "GlyphKey.with_glyph: glyph out of range")
        var keep = self.meta & ~UInt64(Self.MAX_GLYPH)
        return GlyphKey(self.font, self.coords, self.size, self.dilation, keep | UInt64(glyph & Self.MAX_GLYPH))

    def glyph(self) -> UInt32:
        return UInt32(self.meta & 0x00FFFFFF)

    def index(self) -> UInt32:
        return UInt32((self.meta >> 24) & 0xFFFF)

    def subpx(self) -> UInt8:
        return UInt8((self.meta >> 40) & 0x3F)

    def subpy(self) -> UInt8:
        return UInt8((self.meta >> 46) & 0x03)

    def apple(self) -> UInt8:
        return UInt8((self.meta >> 48) & 0xFF)

    def skew(self) -> UInt8:
        return UInt8((self.meta >> 56) & 0x3F)

    def bold(self) -> Bool:
        return (self.meta & (UInt64(1) << 62)) != 0

    def color(self) -> Bool:
        return (self.meta & Self.COLOR_BIT) != 0

    def fx_hash(self) -> UInt64:
        """The Fx value of `Hash` for this key, in the Rust write order."""
        var h = Fx()
        h.add(rotate_bits_left[32](self.meta))
        h.add(self.font)
        h.add(self.coords)
        h.add(UInt64(self.size) | (UInt64(self.dilation) << 32))
        return h.finish()

    def __eq__(self, other: Self) -> Bool:
        return (
            self.font == other.font
            and self.coords == other.coords
            and self.size == other.size
            and self.dilation == other.dilation
            and self.meta == other.meta
        )

    def __hash__[H: Hasher](self, mut hasher: H):
        rotate_bits_left[32](self.meta).__hash__(hasher)
        self.font.__hash__(hasher)
        self.coords.__hash__(hasher)
        (UInt64(self.size) | (UInt64(self.dilation) << 32)).__hash__(hasher)


comptime GlyphMap[V: Copyable & Movable] = Dict[GlyphKey, V]
