# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Begin/restore the coverage-directed glyph order around one morx subtable body."""

from rune_font.aat_morx_coverage import aat_morx_coverage
from rune_font.otl import GlyphInfo


@fieldwise_init
struct AatMorxSubtableOrder(Copyable, ImplicitlyCopyable):
    var direction_eligible: Bool
    var reversed: Bool


def aat_morx_begin_subtable_order(
    mut glyphs: List[GlyphInfo], coverage: UInt32, is_rtl: Bool,
) -> AatMorxSubtableOrder:
    """Return direction eligibility and reverse logical glyphs when upstream coverage requests it.

    Call after chain feature-mask selection; this helper does not test subtable flags.
    """
    var decision = aat_morx_coverage(coverage, is_rtl)
    if decision.skip_for_direction:
        return AatMorxSubtableOrder(False, False)
    if decision.reverse_glyphs:
        glyphs.reverse()
    return AatMorxSubtableOrder(True, decision.reverse_glyphs)


def aat_morx_restore_subtable_order(mut glyphs: List[GlyphInfo], order: AatMorxSubtableOrder):
    """Restore logical glyph order after a successfully entered subtable body."""
    if order.direction_eligible and order.reversed:
        glyphs.reverse()
