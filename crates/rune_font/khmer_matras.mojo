# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/khmer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Font-dependent glyph expansion for Khmer split matras."""

from rune_font.khmer_syllable import is_khmer_split_matra

comptime KHMER_PREBASE_MATRA: UInt32 = 0x17C1


trait KhmerMatraGlyph(Copyable, Deinitable):
    def matra_codepoint(self) -> UInt32:
        ...

    def matra_glyph_id(self) -> UInt16:
        ...

    def with_matra_character(self, cp: UInt32, glyph_id: UInt16) -> Self:
        """Return a copy with the code point and glyph ID replaced."""
        ...


def _needs_split[Glyph: KhmerMatraGlyph](glyph: Glyph) -> Bool:
    return (
        is_khmer_split_matra(glyph.matra_codepoint())
        and glyph.matra_glyph_id() != 0
    )


def split_khmer_matras[Glyph: KhmerMatraGlyph](
    prefix_gid: UInt16, mut glyphs: List[Glyph], mut scratch: List[Glyph], max_len: Int
) raises:
    """Split mapped matras using the cmap glyph ID for U+17C1 (zero if missing)."""
    if prefix_gid == 0:
        return

    var splits = 0
    for glyph in glyphs:
        if _needs_split(glyph):
            splits += 1
    if len(glyphs) > max_len or splits > max_len - len(glyphs):
        raise Error("Khmer matra expansion limit exceeded")
    if splits == 0:
        return

    scratch.clear()
    scratch.reserve(len(glyphs) + splits)
    for glyph in glyphs:
        if _needs_split(glyph):
            scratch.append(glyph.with_matra_character(KHMER_PREBASE_MATRA, prefix_gid))
        scratch.append(glyph.copy())
    swap(glyphs, scratch)
    scratch.clear()
