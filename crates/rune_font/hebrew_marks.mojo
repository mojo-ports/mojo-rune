# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/hebrew.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Hebrew modified combining-mark ordering and cluster adjustment."""

from rune_font.mark_sort import CombiningMarkGlyph, sort_marks_by_class

comptime PATAH_CLASS: UInt8 = 20
comptime QAMATS_CLASS: UInt8 = 21
comptime SHEVA_CLASS: UInt8 = 22
comptime HIRIQ_CLASS: UInt8 = 23
comptime METEG_CLASS: UInt8 = 25
comptime BELOW_CLASS: UInt8 = 220


def _adjust_hebrew_order[Glyph: CombiningMarkGlyph](
    glyphs: Span[Glyph, MutAnyOrigin]
) -> Bool:
    for index in range(len(glyphs) - 2):
        var first = glyphs[index].mark_class()
        var second = glyphs[index + 1].mark_class()
        var third = glyphs[index + 2].mark_class()
        if (
            (first == PATAH_CLASS or first == QAMATS_CLASS)
            and (second == SHEVA_CLASS or second == HIRIQ_CLASS)
            and (third == METEG_CLASS or third == BELOW_CLASS)
        ):
            var saved = glyphs[index + 1].copy()
            glyphs[index + 1] = glyphs[index + 2].copy()
            glyphs[index + 2] = saved^
            return True
    return False


def reorder_hebrew_marks[Glyph: CombiningMarkGlyph](
    glyphs: Span[Glyph, MutAnyOrigin], mut scratch: List[Glyph]
):
    """Reorder runs whose slots expose Hebrew modified combining classes."""
    var end = 0
    while end < len(glyphs):
        var previous = glyphs[end].mark_class()
        if previous == 0:
            end += 1
            continue
        var start = end
        end += 1
        var changed = False
        while end < len(glyphs):
            var category = glyphs[end].mark_class()
            if category == 0:
                break
            if category < previous:
                changed = True
            previous = category
            end += 1

        if changed:
            sort_marks_by_class[Glyph](glyphs[start:end], scratch, False)
        var adjusted = _adjust_hebrew_order[Glyph](glyphs[start:end])
        if changed or adjusted:
            # Hebrew merges the reordered mark run without extending across
            # either boundary, even if an adjacent base shares its cluster.
            var cluster = glyphs[start].mark_cluster()
            for index in range(start + 1, end):
                cluster = min(cluster, glyphs[index].mark_cluster())
            for index in range(start, end):
                glyphs[index].set_mark_cluster(cluster)
