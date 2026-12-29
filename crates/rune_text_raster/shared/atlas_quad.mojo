# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-raster/src/atlas.rs (IconKey, GlyphQuad)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Atlas quad boundary types: `IconKey` (the key of a monochrome icon mask in the glyph atlas) and
`GlyphQuad` (one glyph to draw), with `atlas_page` and `atlas_uv`.

Deviations:
- `Option<Outline>` is `Optional[Outline]`.
- `atlas_page` is `self.uv[1] as usize / ATLAS_SIZE`. Rust `as usize` saturates: negative and NaN
  values give 0, large values give `usize::MAX`. `_f32_to_u64_sat` copies that rule with `UInt64`
  (Mojo `Int` is signed, so `UInt64` is the closer type for the saturating cast).
- `#[derive(Hash)]` on `IconKey` feeds the `Fx` hasher. `fx_hash` writes the fields in Rust's
  derive order: the `IconCacheKey` discriminant, its payload, `size`, `stroke_scale`. Both the
  discriminant (`isize`) and the payload go through `write_usize`/`write_u64`, which `Fx` adds as-is.
- `Debug` is not ported.
"""
from std.collections import Optional
from std.hash import Hasher

from rune_motion.fx import Fx
from rune_paint.atlas import ATLAS_SIZE
from rune_text_raster.outline.mod import Outline
from rune_text_types.tt_icon_data import IconCacheKey


struct IconKey(Copyable, Equatable, Hashable, ImplicitlyCopyable):
    var icon: IconCacheKey
    var size: UInt32
    var stroke_scale: UInt16

    def __init__(out self, icon: IconCacheKey, size: UInt32, stroke_scale: UInt16):
        self.icon = icon
        self.size = size
        self.stroke_scale = stroke_scale

    def __eq__(self, other: Self) -> Bool:
        return self.icon == other.icon and self.size == other.size and self.stroke_scale == other.stroke_scale

    def __hash__[H: Hasher](self, mut hasher: H):
        self.icon.__hash__(hasher)
        self.size.__hash__(hasher)
        self.stroke_scale.__hash__(hasher)

    def fx_hash(self) -> UInt64:
        """The `Fx` value of the derived `Hash` for this key, in the Rust write order."""
        var h = Fx()
        match self.icon:
            case IconCacheKey.Static(address):
                h.add(0)
                h.add(UInt64(address))
            case IconCacheKey.Dynamic(generation):
                h.add(1)
                h.add(generation)
        h.add(UInt64(self.size))
        h.add(UInt64(self.stroke_scale))
        return h.finish()


def _f32_to_u64_sat(v: Float32) -> UInt64:
    """Rust `v as u64`: truncate toward zero, NaN and negatives to 0, saturate at u64::MAX."""
    if not (v > 0.0):
        return 0
    if v >= 18446744073709551615.0:
        return UInt64.max
    return UInt64(v)


struct GlyphQuad(Copyable, ImplicitlyCopyable):
    var rect: SIMD[DType.float32, 4]
    """Device-pixel rect."""
    var uv: SIMD[DType.float32, 2]
    """Atlas origin with the page packed into y (`page * ATLAS_SIZE + y`)."""
    var ink: UInt32
    var byte: UInt32
    var color: UInt32
    """0 for none, else the colour glyph index plus one."""
    var outline: Optional[Outline]
    var lcd: Bool

    def __init__(
        out self,
        rect: SIMD[DType.float32, 4],
        uv: SIMD[DType.float32, 2],
        ink: UInt32,
        byte: UInt32,
        color: UInt32,
        outline: Optional[Outline],
        lcd: Bool,
    ):
        self.rect = rect
        self.uv = uv
        self.ink = ink
        self.byte = byte
        self.color = color
        self.outline = outline
        self.lcd = lcd

    def atlas_page(self) -> Int:
        """Alpha atlas page: `uv[1] as usize / ATLAS_SIZE`."""
        return Int(_f32_to_u64_sat(self.uv[1]) // UInt64(ATLAS_SIZE))

    def atlas_uv(self) -> SIMD[DType.float32, 2]:
        """Pixel origin within `atlas_page`, without the packed page index."""
        var base = Float32(self.atlas_page() * Int(ATLAS_SIZE))
        return SIMD[DType.float32, 2](self.uv[0], self.uv[1] - base)
