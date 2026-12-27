# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/use_shaper/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Font-dependent canonical mark splitting for the Universal Shaping Engine."""

from rune_unicode.lookup import lookup
from rune_unicode.normalize import Decomposed, decompose_canonical_one


trait UseSplitMarkCmap:
    def map(self, cp: UInt32) -> UInt16:
        """Return the cmap glyph ID, using zero for missing or .notdef."""
        ...


trait UseSplitMarkGlyph(Copyable, Deinitable):
    def use_codepoint(self) -> UInt32:
        ...

    def with_use_character(self, cp: UInt32, gid: UInt16) -> Self:
        """Copy the slot with a replacement code point and glyph ID."""
        ...


@fieldwise_init
struct UseMarkSplit(Copyable, ImplicitlyCopyable):
    var first: UInt32
    var first_gid: UInt16
    var second: UInt32
    var second_gid: UInt16


def mapped_use_mark_split[Cmap: UseSplitMarkCmap](
    cmap: Cmap, cp: UInt32
) -> Optional[UseMarkSplit]:
    if not lookup(cp).general_category().is_mark():
        return Optional[UseMarkSplit]()
    match decompose_canonical_one(cp):
        case Decomposed.Expansion(first, second):
            var first_gid = cmap.map(first)
            if first_gid != 0:
                var second_gid = cmap.map(second)
                if second_gid != 0:
                    return UseMarkSplit(first, first_gid, second, second_gid)
        case Decomposed.Singleton(_):
            pass
    return Optional[UseMarkSplit]()


def split_use_marks[Glyph: UseSplitMarkGlyph, Cmap: UseSplitMarkCmap](
    cmap: Cmap, mut glyphs: List[Glyph], mut scratch: List[Glyph], max_len: Int
) raises:
    """Split mapped marks by one canonical decomposition step."""
    var extra = 0
    for glyph in glyphs:
        if mapped_use_mark_split(cmap, glyph.use_codepoint()):
            extra += 1
    if extra == 0:
        return
    if len(glyphs) > max_len or extra > max_len - len(glyphs):
        raise Error("USE mark expansion limit exceeded")

    scratch.clear()
    scratch.reserve(len(glyphs) + extra)
    for glyph in glyphs:
        var mapped = mapped_use_mark_split(cmap, glyph.use_codepoint())
        if mapped:
            var parts = mapped.value()
            scratch.append(glyph.with_use_character(parts.first, parts.first_gid))
            scratch.append(glyph.with_use_character(parts.second, parts.second_gid))
        else:
            scratch.append(glyph.copy())
    swap(glyphs, scratch)
    scratch.clear()
