# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/use_shaper/reorder.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""USE per-syllable Repha and pre-base glyph reordering."""

from rune_font.mark_sort import MARK_INSERTION_SORT_LIMIT
from rune_font.use_category import (
    F_ABV, F_BLW, F_PST, FM_ABV, FM_BLW, FM_PST, H, HVM, IS, M_ABV, M_BLW,
    M_PRE, M_PST, R, V_ABV, V_BLW, V_PRE, V_PST, VM_ABV, VM_BLW, VM_PRE, VM_PST,
)
from rune_font.use_pre_merge import UsePreMergeGlyph, merge_use_pre_segment_clusters


comptime USE_VIRAMA_CLUSTER: UInt8 = 1
comptime USE_SAKOT_CLUSTER: UInt8 = 2
comptime USE_STANDARD_CLUSTER: UInt8 = 3
comptime USE_SYMBOL_CLUSTER: UInt8 = 6
comptime USE_BROKEN_CLUSTER: UInt8 = 8


trait UseReorderGlyph(UsePreMergeGlyph):
    def use_syllable_tag(self) -> UInt8:
        ...

    def use_syllable_kind(self) -> UInt8:
        ...

    def use_category(self) -> UInt8:
        ...

    def use_lig_id(self) -> UInt16:
        ...

    def use_lig_comp(self) -> UInt8:
        ...

    def set_use_category(mut self, category: UInt8):
        ...


def _reorderable(kind: UInt8) -> Bool:
    return (
        kind == USE_VIRAMA_CLUSTER or kind == USE_SAKOT_CLUSTER
        or kind == USE_STANDARD_CLUSTER or kind == USE_SYMBOL_CLUSTER
        or kind == USE_BROKEN_CLUSTER
    )


def _is_halant[Glyph: UseReorderGlyph](glyph: Glyph) -> Bool:
    var category = glyph.use_category()
    return (
        (category == H or category == HVM or category == IS)
        and not (glyph.use_lig_id() != 0 and glyph.use_lig_comp() == 0)
    )


def _is_post_base(category: UInt8) -> Bool:
    return (
        category == F_ABV or category == F_BLW or category == F_PST
        or category == FM_ABV or category == FM_BLW or category == FM_PST
        or category == M_ABV or category == M_BLW or category == M_PST or category == M_PRE
        or category == V_ABV or category == V_BLW or category == V_PST or category == V_PRE
        or category == VM_ABV or category == VM_BLW or category == VM_PST or category == VM_PRE
    )


def _is_pre[Glyph: UseReorderGlyph](glyph: Glyph) -> Bool:
    return (
        (glyph.use_category() == V_PRE or glyph.use_category() == VM_PRE)
        and glyph.use_lig_comp() == 0
    )


def _merge_range[Glyph: UseReorderGlyph](glyphs: Span[Glyph, MutAnyOrigin], start0: Int, end0: Int):
    var end = min(end0, len(glyphs))
    if end - start0 < 2:
        return
    var start = start0
    var min_cluster = glyphs[start].use_cluster()
    for i in range(start + 1, end):
        min_cluster = min(min_cluster, glyphs[i].use_cluster())
    if min_cluster != glyphs[end - 1].use_cluster():
        while end < len(glyphs) and glyphs[end - 1].use_cluster() == glyphs[end].use_cluster():
            end += 1
    if min_cluster != glyphs[start].use_cluster():
        while start > 0 and glyphs[start - 1].use_cluster() == glyphs[start].use_cluster():
            start -= 1
    for i in range(start, end):
        glyphs[i].set_use_cluster(min_cluster)


def _rotate_left[Glyph: UseReorderGlyph](glyphs: Span[Glyph, MutAnyOrigin], start: Int, end: Int):
    var first = glyphs[start].copy()
    for i in range(start, end):
        glyphs[i] = glyphs[i + 1].copy()
    glyphs[end] = first^


def _rotate_right[Glyph: UseReorderGlyph](glyphs: Span[Glyph, MutAnyOrigin], start: Int, end: Int):
    var last = glyphs[end].copy()
    for i in range(end, start, -1):
        glyphs[i] = glyphs[i - 1].copy()
    glyphs[start] = last^


def _reorder_syllable[Glyph: UseReorderGlyph](
    glyphs: Span[Glyph, MutAnyOrigin], mut scratch: List[Glyph]
):
    var count = len(glyphs)
    if count < 2 or not _reorderable(glyphs[0].use_syllable_kind() & 0x0F):
        return
    if glyphs[0].use_category() == R:
        for i in range(1, count):
            var post = _is_post_base(glyphs[i].use_category()) or _is_halant[Glyph](glyphs[i])
            if post or i == count - 1:
                var target = i - 1 if post else i
                if target > 0:
                    _merge_range[Glyph](glyphs, 0, target + 1)
                    _rotate_left[Glyph](glyphs, 0, target)
                break

    if count <= MARK_INSERTION_SORT_LIMIT:
        var segment_start = 0
        for i in range(count):
            if _is_halant[Glyph](glyphs[i]):
                segment_start = i + 1
            elif _is_pre[Glyph](glyphs[i]) and segment_start < i:
                _merge_range[Glyph](glyphs, segment_start, i + 1)
                _rotate_right[Glyph](glyphs, segment_start, i)
        return

    var segment_start = 0
    while segment_start < count:
        if _is_halant[Glyph](glyphs[segment_start]):
            segment_start += 1
            continue
        var segment_end = segment_start + 1
        var last_pre = -1
        while segment_end < count and not _is_halant[Glyph](glyphs[segment_end]):
            if _is_pre[Glyph](glyphs[segment_end]):
                last_pre = segment_end
            segment_end += 1
        if last_pre >= 0:
            merge_use_pre_segment_clusters[Glyph](glyphs, segment_start, last_pre)
            scratch.clear()
            scratch.reserve(last_pre - segment_start + 1)
            for i in range(segment_start, last_pre + 1):
                scratch.append(glyphs[i].copy())
            var write = segment_start
            for i in range(len(scratch) - 1, 0, -1):
                if _is_pre[Glyph](scratch[i]):
                    glyphs[write] = scratch[i].copy()
                    write += 1
            glyphs[write] = scratch[0].copy()
            write += 1
            for i in range(1, len(scratch)):
                if not _is_pre[Glyph](scratch[i]):
                    glyphs[write] = scratch[i].copy()
                    write += 1
            scratch.clear()
        segment_start = segment_end + 1


def reorder_use_syllable[Glyph: UseReorderGlyph](
    glyphs: Span[Glyph, MutAnyOrigin], mut scratch: List[Glyph]
):
    """Apply USE Repha and pre-base reordering to one already-tagged syllable."""
    _reorder_syllable[Glyph](glyphs, scratch)


def reorder_use_syllables[Glyph: UseReorderGlyph](
    glyphs: Span[Glyph, MutAnyOrigin], mut scratch: List[Glyph]
):
    """Apply USE reordering to every contiguous tagged syllable in the glyph buffer."""
    var start = 0
    while start < len(glyphs):
        var tag = glyphs[start].use_syllable_tag()
        var end = start + 1
        while end < len(glyphs) and glyphs[end].use_syllable_tag() == tag:
            end += 1
        _reorder_syllable[Glyph](glyphs[start:end], scratch)
        start = end
