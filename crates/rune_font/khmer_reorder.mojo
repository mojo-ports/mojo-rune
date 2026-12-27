# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/{khmer.rs,mod.rs}
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Khmer Coeng + Ro and pre-base vowel reordering."""

from rune_font.khmer_syllable import KHMER_COENG, KHMER_PREBASE_VOWEL, KHMER_RO

comptime KHMER_PREF_MASK: UInt32 = 1 << 13
comptime KHMER_BLWF_MASK: UInt32 = 1 << 14
comptime KHMER_ABVF_MASK: UInt32 = 1 << 15
comptime KHMER_PSTF_MASK: UInt32 = 1 << 17
comptime KHMER_CFAR_MASK: UInt32 = 1 << 23
comptime POSTBASE_MASK = KHMER_BLWF_MASK | KHMER_ABVF_MASK | KHMER_PSTF_MASK


trait KhmerReorderGlyph(Copyable, Deinitable):
    def khmer_category(self) -> UInt8:
        ...

    def khmer_cluster(self) -> UInt32:
        ...

    def set_khmer_cluster(mut self, cluster: UInt32):
        ...

    def add_khmer_mask(mut self, mask: UInt32):
        ...


def _merge_prefix[Glyph: KhmerReorderGlyph](
    glyphs: Span[Glyph, MutAnyOrigin], prefix_end: Int
):
    var cluster = glyphs[0].khmer_cluster()
    for index in range(1, prefix_end):
        cluster = min(cluster, glyphs[index].khmer_cluster())

    var end = prefix_end
    if cluster != glyphs[end - 1].khmer_cluster():
        while (
            end < len(glyphs)
            and glyphs[end - 1].khmer_cluster() == glyphs[end].khmer_cluster()
        ):
            end += 1
    for index in range(end):
        glyphs[index].set_khmer_cluster(cluster)


def _rotate_prefix[Glyph: KhmerReorderGlyph](
    glyphs: Span[Glyph, MutAnyOrigin], end: Int, count: Int
):
    var last = glyphs[end - 1].copy()
    var previous = glyphs[end - 2].copy()
    for index in range(end - 1, count - 1, -1):
        glyphs[index] = glyphs[index - count].copy()
    if count == 2:
        glyphs[0] = previous^
    glyphs[count - 1] = last^


def reorder_khmer_syllable[Glyph: KhmerReorderGlyph](
    glyphs: Span[Glyph, MutAnyOrigin]
):
    """Reorder one categorized Khmer syllable, updating masks and clusters."""
    for index in range(1, len(glyphs)):
        glyphs[index].add_khmer_mask(POSTBASE_MASK)

    var coengs = 0
    for index in range(1, len(glyphs)):
        var category = glyphs[index].khmer_category()
        if category == KHMER_COENG and coengs < 2 and index + 1 < len(glyphs):
            coengs += 1
            if glyphs[index + 1].khmer_category() == KHMER_RO:
                glyphs[index].add_khmer_mask(KHMER_PREF_MASK)
                glyphs[index + 1].add_khmer_mask(KHMER_PREF_MASK)
                var pair_end = index + 2
                _merge_prefix(glyphs, pair_end)
                _rotate_prefix(glyphs, pair_end, 2)
                for trailing in range(pair_end, len(glyphs)):
                    glyphs[trailing].add_khmer_mask(KHMER_CFAR_MASK)
                coengs = 2
        elif category == KHMER_PREBASE_VOWEL:
            _merge_prefix(glyphs, index + 1)
            _rotate_prefix(glyphs, index + 1, 1)
