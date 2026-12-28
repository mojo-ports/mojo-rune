# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""AAT morx non-contextual glyph substitution pass."""

from rune_font.aat_lookup_format0 import aat_lookup_format0_u16
from rune_font.aat_lookup_format2 import aat_lookup_format2_u16
from rune_font.aat_lookup_format4 import aat_lookup_format4_u16
from rune_font.aat_lookup_format6 import aat_lookup_format6_u16
from rune_font.aat_lookup_format8 import aat_lookup_format8_u16
from rune_font.aat_lookup_format10 import aat_lookup_format10_u16
from rune_font.otl import GlyphInfo


@fieldwise_init
struct AatNonContextualResult(Copyable, ImplicitlyCopyable):
    var budget_left: UInt32
    var has_deleted: Bool


def _aat_substitution(table: Span[UInt8, _], gid: UInt16) -> Optional[UInt16]:
    if len(table) < 2:
        return Optional[UInt16]()
    var fmt = (UInt16(table[0]) << 8) | UInt16(table[1])
    if fmt == 0:
        return aat_lookup_format0_u16(table, gid)
    elif fmt == 2:
        return aat_lookup_format2_u16(table, gid)
    elif fmt == 4:
        return aat_lookup_format4_u16(table, gid)
    elif fmt == 6:
        return aat_lookup_format6_u16(table, gid)
    elif fmt == 8:
        return aat_lookup_format8_u16(table, gid)
    elif fmt == 10:
        return aat_lookup_format10_u16(table, gid)
    return Optional[UInt16]()


def aat_apply_non_contextual(
    glyphs: Span[UInt16, MutAnyOrigin], lookup_table: Span[UInt8, _], budget: UInt32,
) -> AatNonContextualResult:
    var remaining = budget
    var has_deleted = False
    for index in range(len(glyphs)):
        if remaining == 0:
            break
        remaining -= 1
        var replacement = _aat_substitution(lookup_table, glyphs[index])
        if replacement:
            glyphs[index] = replacement.value()
            has_deleted = has_deleted or replacement.value() == 0xFFFF
    return AatNonContextualResult(remaining, has_deleted)


def aat_apply_non_contextual_glyphinfo(
    mut glyphs: List[GlyphInfo], lookup_table: Span[UInt8, _], budget: UInt32,
) -> AatNonContextualResult:
    """Apply lookups while preserving the distinction between no mapping and identity mapping."""
    var remaining = budget
    var has_deleted = False
    for index in range(len(glyphs)):
        if remaining == 0:
            break
        remaining -= 1
        var replacement = _aat_substitution(lookup_table, glyphs[index].gid)
        if replacement:
            glyphs[index].gid = replacement.value()
            glyphs[index].substituted = True
            has_deleted = has_deleted or replacement.value() == 0xFFFF
    return AatNonContextualResult(remaining, has_deleted)
