# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Stable combining-mark ordering and cluster merging for complex scripts."""

comptime MARK_INSERTION_SORT_LIMIT = 32


trait CombiningMarkGlyph(Copyable, Deinitable):
    def mark_class(self) -> UInt8:
        """Return the script-specific combining class for this slot."""
        ...

    def mark_cluster(self) -> UInt32:
        ...

    def set_mark_cluster(mut self, cluster: UInt32):
        ...


def merge_mark_clusters[Glyph: CombiningMarkGlyph](
    glyphs: Span[Glyph, MutAnyOrigin], start: Int, end: Int
):
    """Merge a range to its minimum cluster, extending equal-cluster boundaries."""
    var first = start
    var last = min(end, len(glyphs))
    if first < 0 or first >= last - 1:
        return

    var cluster = glyphs[first].mark_cluster()
    for index in range(first + 1, last):
        cluster = min(cluster, glyphs[index].mark_cluster())
    if cluster != glyphs[last - 1].mark_cluster():
        while (
            last < len(glyphs)
            and glyphs[last - 1].mark_cluster() == glyphs[last].mark_cluster()
        ):
            last += 1
    if cluster != glyphs[first].mark_cluster():
        while (
            first > 0
            and glyphs[first - 1].mark_cluster() == glyphs[first].mark_cluster()
        ):
            first -= 1
    for index in range(first, last):
        glyphs[index].set_mark_cluster(cluster)


def _sort_short_run[Glyph: CombiningMarkGlyph](
    glyphs: Span[Glyph, MutAnyOrigin], start: Int, end: Int, merge: Bool
):
    for index in range(start + 1, end):
        var key_class = glyphs[index].mark_class()
        var insertion = index
        while insertion > start and glyphs[insertion - 1].mark_class() > key_class:
            insertion -= 1
        if insertion == index:
            continue
        if merge:
            merge_mark_clusters[Glyph](glyphs, insertion, index + 1)
        var key = glyphs[index].copy()
        for position in range(index, insertion, -1):
            glyphs[position] = glyphs[position - 1].copy()
        glyphs[insertion] = key^


def _sort_long_run[Glyph: CombiningMarkGlyph](
    glyphs: Span[Glyph, MutAnyOrigin], mut scratch: List[Glyph],
    start: Int, end: Int, merge: Bool,
):
    var counts = List[Int](length=256, fill=0)
    var previous = 0
    var sorted = True
    for index in range(start, end):
        var category = Int(glyphs[index].mark_class())
        if category < previous:
            sorted = False
        previous = category
        counts[category] += 1
    if sorted:
        return

    var offset = start
    for category in range(256):
        var next = offset + counts[category]
        counts[category] = offset
        offset = next

    scratch.clear()
    scratch.reserve(end - start)
    for index in range(start, end):
        scratch.append(glyphs[index].copy())
    for glyph in scratch:
        var category = Int(glyph.mark_class())
        glyphs[counts[category]] = glyph.copy()
        counts[category] += 1
    scratch.clear()
    if merge:
        merge_mark_clusters[Glyph](glyphs, start, end)


def sort_marks_by_class[Glyph: CombiningMarkGlyph](
    glyphs: Span[Glyph, MutAnyOrigin], mut scratch: List[Glyph], merge: Bool = True
):
    """Stably sort each contiguous run of nonzero combining classes."""
    var index = 0
    while index < len(glyphs):
        if glyphs[index].mark_class() == 0:
            index += 1
            continue
        var start = index
        while index < len(glyphs) and glyphs[index].mark_class() != 0:
            index += 1
        if index - start <= MARK_INSERTION_SORT_LIMIT:
            _sort_short_run[Glyph](glyphs, start, index, merge)
        else:
            _sort_long_run[Glyph](glyphs, scratch, start, index, merge)
