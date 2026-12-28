# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/complex/use_shaper/reorder.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cluster merging used by the large-syllable USE pre-base reorder path."""


trait UsePreMergeGlyph(Copyable, Deinitable):
    def use_cluster(self) -> UInt32:
        ...

    def set_use_cluster(mut self, value: UInt32):
        ...

    def is_use_pre(self) -> Bool:
        ...


def merge_use_pre_segment_clusters[Glyph: UsePreMergeGlyph](
    glyphs: Span[Glyph, MutAnyOrigin], seg_start: Int, last_pre: Int,
):
    """Apply the cumulative cluster merge for one non-halant segment.

    Call this immediately before moving its pre-base glyphs ahead of the segment, with
    `seg_start` at the segment's first glyph and `last_pre` at its final pre-base glyph.
    """
    var left = seg_start
    var right = seg_start
    var cur_min = glyphs[seg_start].use_cluster()
    var merged_min = cur_min
    for i in range(seg_start + 1, last_pre + 1):
        var eff = glyphs[i].use_cluster()
        if i < right:
            eff = merged_min
        cur_min = min(cur_min, eff)
        if glyphs[i].is_use_pre():
            if cur_min != eff:
                var r = i + 1
                while r < len(glyphs) and glyphs[r].use_cluster() == eff:
                    r += 1
                right = r
            else:
                right = max(right, i + 1)
            if cur_min != merged_min:
                while left > 0 and glyphs[left - 1].use_cluster() == merged_min:
                    left -= 1
            merged_min = cur_min
    for i in range(left, right):
        glyphs[i].set_use_cluster(merged_min)
