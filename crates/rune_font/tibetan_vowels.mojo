# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/tibetan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Font-dependent decomposition of compound Tibetan vowels."""

comptime VowelChars = SIMD[DType.uint32, 4]
comptime VowelGlyphs = SIMD[DType.uint16, 4]


trait TibetanVowelCmap:
    def map(self, cp: UInt32) -> UInt16:
        """Return the glyph ID, using zero for missing or .notdef."""
        ...


@fieldwise_init
struct TibetanVowelParts(Copyable):
    var length: Int
    var chars: VowelChars
    var glyphs: VowelGlyphs


def _map_parts[Cmap: TibetanVowelCmap](
    cmap: Cmap, first: UInt32, second: UInt32, third: UInt32 = 0
) -> Optional[TibetanVowelParts]:
    var first_gid = cmap.map(first)
    var second_gid = cmap.map(second)
    if first_gid == 0 or second_gid == 0:
        return Optional[TibetanVowelParts]()
    var third_gid = UInt16(0)
    if third != 0:
        third_gid = cmap.map(third)
        if third_gid == 0:
            return Optional[TibetanVowelParts]()
    return Optional[TibetanVowelParts](
        TibetanVowelParts(
            2 if third == 0 else 3,
            VowelChars(first, second, third, 0),
            VowelGlyphs(first_gid, second_gid, third_gid, 0),
        )
    )


def tibetan_vowel_decomposition[Cmap: TibetanVowelCmap](
    cmap: Cmap, cp: UInt32
) -> Optional[TibetanVowelParts]:
    """Return the first fully mapped decomposition of the compound vowel."""
    match cp:
        case 0x0F73:
            return _map_parts(cmap, 0x0F71, 0x0F72)
        case 0x0F75:
            return _map_parts(cmap, 0x0F71, 0x0F74)
        case 0x0F76:
            return _map_parts(cmap, 0x0FB2, 0x0F80)
        case 0x0F78:
            return _map_parts(cmap, 0x0FB3, 0x0F80)
        case 0x0F81:
            return _map_parts(cmap, 0x0F71, 0x0F80)
        case 0x0F77 | 0x0F79:
            var base = UInt32(0x0FB2) if cp == 0x0F77 else UInt32(0x0FB3)
            var primary = _map_parts(cmap, base, 0x0F71, 0x0F80)
            if primary:
                return primary^
            return _map_parts(cmap, base, 0x0F81)
        case _:
            return Optional[TibetanVowelParts]()
