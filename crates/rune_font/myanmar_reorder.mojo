# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/{myanmar.rs,mod.rs}
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Myanmar mym2 glyph reordering after locl and ccmp."""

import rune_font.myanmar_category as mc
from rune_font.mark_sort import MARK_INSERTION_SORT_LIMIT
from rune_font.myanmar_preprocess import MYANMAR_BASE_POSITION, NON_MYANMAR_CATEGORY_BIT

comptime PRE_MATRA: UInt8 = 2
comptime PRE_CONSONANT: UInt8 = 3
comptime AFTER_MAIN: UInt8 = 5
comptime BEFORE_SUBJOINED: UInt8 = 7
comptime BELOW_CONSONANT: UInt8 = 8
comptime AFTER_SUBJOINED: UInt8 = 9


trait MyanmarReorderGlyph(Copyable, Deinitable):
    def syllable_id(self) -> UInt8:
        ...

    def category(self) -> UInt8:
        ...

    def position(self) -> UInt8:
        ...

    def set_position(mut self, position: UInt8):
        ...

    def cluster(self) -> UInt32:
        ...

    def set_cluster(mut self, cluster: UInt32):
        ...


def _raw_category[Glyph: MyanmarReorderGlyph](glyph: Glyph) -> UInt8:
    return glyph.category() & 0x7F


def _is_base(category: UInt8) -> Bool:
    return (
        category == mc.MYANMAR_CONSONANT or category == mc.MYANMAR_RA
        or category == mc.MYANMAR_INDEPENDENT_VOWEL or category == mc.MYANMAR_GENERIC_BASE
        or category == mc.MYANMAR_DOTTED_CIRCLE
    )


def _sort_positions[Glyph: MyanmarReorderGlyph](
    slots: Span[Glyph, MutAnyOrigin], mut scratch: List[Glyph]
) -> Bool:
    var changed = False
    if len(slots) <= MARK_INSERTION_SORT_LIMIT:
        for index in range(1, len(slots)):
            var insertion = index
            var key = slots[index].copy()
            while insertion > 0 and slots[insertion - 1].position() > key.position():
                slots[insertion] = slots[insertion - 1].copy()
                insertion -= 1
                changed = True
            slots[insertion] = key^
        return changed

    var counts = List[Int](length=16, fill=0)
    var previous = 0
    for slot in slots:
        var position = min(Int(slot.position()), 15)
        if position < previous:
            changed = True
        previous = position
        counts[position] += 1
    if not changed:
        return False

    var offset = 0
    for position in range(16):
        var next = offset + counts[position]
        counts[position] = offset
        offset = next
    scratch.clear()
    scratch.reserve(len(slots))
    for slot in slots:
        scratch.append(slot.copy())
    for slot in scratch:
        var position = min(Int(slot.position()), 15)
        slots[counts[position]] = slot.copy()
        counts[position] += 1
    scratch.clear()
    return True


def _reverse[Glyph: MyanmarReorderGlyph](slots: Span[Glyph, MutAnyOrigin], start: Int, end: Int):
    for index in range((end - start) // 2):
        var left = start + index
        var right = end - 1 - index
        var saved = slots[left].copy()
        slots[left] = slots[right].copy()
        slots[right] = saved^


def _reorder_syllable[Glyph: MyanmarReorderGlyph](
    slots: Span[Glyph, MutAnyOrigin], mut scratch: List[Glyph]
):
    var first = 0
    if (
        len(slots) >= 3 and _raw_category(slots[0]) == mc.MYANMAR_RA
        and _raw_category(slots[1]) == mc.MYANMAR_ASAT
        and _raw_category(slots[2]) == mc.MYANMAR_HALANT
    ):
        first = 3
    var base = 0
    for index in range(first, len(slots)):
        if _is_base(_raw_category(slots[index])):
            base = index
            break
    for index in range(first):
        slots[index].set_position(AFTER_MAIN)
    for index in range(first, base):
        slots[index].set_position(PRE_CONSONANT)
    var index = max(first, base)
    if index < len(slots):
        slots[index].set_position(MYANMAR_BASE_POSITION)
        index += 1

    var position = AFTER_MAIN
    for trailing in range(index, len(slots)):
        var category = _raw_category(slots[trailing])
        if category == mc.MYANMAR_MEDIAL_RA:
            slots[trailing].set_position(PRE_CONSONANT)
        elif category == mc.MYANMAR_PREBASE_VOWEL:
            slots[trailing].set_position(PRE_MATRA)
        elif category == mc.MYANMAR_VARIATION_SELECTOR:
            slots[trailing].set_position(slots[trailing - 1].position())
        elif position == AFTER_MAIN and category == mc.MYANMAR_BELOW_VOWEL:
            position = BELOW_CONSONANT
            slots[trailing].set_position(position)
        elif position == BELOW_CONSONANT and category == mc.MYANMAR_A:
            slots[trailing].set_position(BEFORE_SUBJOINED)
        else:
            if position == BELOW_CONSONANT and category != mc.MYANMAR_BELOW_VOWEL:
                position = AFTER_SUBJOINED
            slots[trailing].set_position(position)

    var moved = _sort_positions[Glyph](slots, scratch)
    var left_start = len(slots)
    var left_end = len(slots)
    for index in range(len(slots)):
        if slots[index].position() == PRE_MATRA:
            if left_start == len(slots):
                left_start = index
            left_end = index + 1
    if left_end - left_start > 1:
        _reverse[Glyph](slots, left_start, left_end)
        var group = left_start
        for index in range(left_start, left_end):
            if _raw_category(slots[index]) == mc.MYANMAR_PREBASE_VOWEL:
                _reverse[Glyph](slots, group, index + 1)
                group = index + 1
        moved = True
    if moved:
        var cluster = slots[0].cluster()
        for slot in slots:
            cluster = min(cluster, slot.cluster())
        for index in range(len(slots)):
            slots[index].set_cluster(cluster)


def reorder_myanmar[Glyph: MyanmarReorderGlyph](
    slots: Span[Glyph, MutAnyOrigin], mut scratch: List[Glyph]
):
    """Reorder tagged mym2 syllables and preserve non-Myanmar syllables."""
    var start = 0
    while start < len(slots):
        var id = slots[start].syllable_id()
        var end = start + 1
        while end < len(slots) and slots[end].syllable_id() == id:
            end += 1
        if slots[start].category() & NON_MYANMAR_CATEGORY_BIT == 0:
            _reorder_syllable[Glyph](slots[start:end], scratch)
        start = end
