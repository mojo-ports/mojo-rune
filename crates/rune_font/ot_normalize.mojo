# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/normalize.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_font.cmap import Cmap
from rune_font.gsub import merge_cluster_range
from rune_unicode.normalize import canonical_combining_class, compose_canonical, decompose_canonical_one
from rune_font.otl import GlyphInfo
from rune_font.combining_class import hebrew_combining_class


def is_default_ignorable(cp: UInt32) -> Bool:
    return (
        cp == 0xAD or cp == 0x34F or cp == 0x61C or 0x17B4 <= cp <= 0x17B5
        or 0x180B <= cp <= 0x180F or 0x200B <= cp <= 0x200F or 0x202A <= cp <= 0x202E
        or 0x2060 <= cp <= 0x206F or 0xFE00 <= cp <= 0xFE0F or cp == 0xFEFF
        or 0xFFF0 <= cp <= 0xFFF8 or 0x1D173 <= cp <= 0x1D17A or 0xE0000 <= cp <= 0xE0FFF
    )


def decompose_shortest_mapped(cmap: Cmap, source: GlyphInfo, mut reverse: List[GlyphInfo]) -> Bool:
    reverse.clear()
    var cp = source.codepoint
    for _ in range(8):
        var first: UInt32
        match decompose_canonical_one(cp):
            case .Singleton(single):
                if single == cp:
                    return False
                first = single
            case .Expansion(left, right):
                var gid = cmap.map_codepoint(right).or_else(0)
                if gid == 0 or len(reverse) == 7:
                    return False
                var piece = source
                piece.codepoint = right
                piece.gid = gid
                reverse.append(piece)
                first = left
        var gid = cmap.map_codepoint(first).or_else(0)
        if gid != 0:
            var piece = source
            piece.codepoint = first
            piece.gid = gid
            reverse.append(piece)
            return True
        cp = first
    return False


def combining_class(cp: UInt32) -> UInt8:
    var ccc = canonical_combining_class(cp)
    if 27 <= ccc <= 32:
        return ccc + 1
    if ccc == 33:
        return 27
    return ccc


def normalize_missing_glyphs(
    cmap: Cmap, mut glyphs: List[GlyphInfo], merge: Bool, hebrew: Bool = False,
) -> List[GlyphInfo]:
    var work = List[GlyphInfo](capacity=len(glyphs))
    var pieces = List[GlyphInfo](capacity=8)
    for glyph in glyphs:
        if glyph.gid == 0 and glyph.codepoint >= 0xC0 and decompose_shortest_mapped(cmap, glyph, pieces):
            for i in range(len(pieces) - 1, -1, -1):
                work.append(pieces[i])
        else:
            work.append(glyph)
    for i in range(1, len(work)):
        var ccc = _normalization_class(work[i].codepoint, hebrew)
        if ccc != 0:
            var j = i
            while j > 0 and _normalization_class(work[j - 1].codepoint, hebrew) > ccc:
                j -= 1
            if j < i:
                if merge:
                    merge_cluster_range(work, j, i + 1)
                var slot = work[i]
                for k in range(i, j, -1):
                    work[k] = work[k - 1]
                work[j] = slot

    var starter = -1
    var last_ccc: UInt8 = 0
    var output = List[GlyphInfo](capacity=len(work))
    for i in range(len(work)):
        var glyph = work[i]
        var ccc = _normalization_class(glyph.codepoint, hebrew)
        if ccc != 0 and starter >= 0 and (last_ccc == 0 or last_ccc < ccc):
            var composed = compose_canonical(output[starter].codepoint, glyph.codepoint)
            if composed:
                var gid = cmap.map_codepoint(composed.value()).or_else(0)
                if gid != 0:
                    output[starter].codepoint = composed.value()
                    output[starter].gid = gid
                    if merge:
                        var cluster = glyph.cluster
                        for k in range(starter, len(output)):
                            cluster = min(cluster, output[k].cluster)
                        var start = starter
                        while start > 0 and output[start - 1].cluster == output[starter].cluster:
                            start -= 1
                        for k in range(start, len(output)):
                            output[k].cluster = cluster
                        var next = i + 1
                        while next < len(work) and work[next].cluster == glyph.cluster:
                            work[next].cluster = cluster
                            next += 1
                    continue
        if ccc == 0:
            starter = len(output)
        last_ccc = ccc
        output.append(glyph)
    return output^


def _normalization_class(cp: UInt32, hebrew: Bool) -> UInt8:
    return hebrew_combining_class(cp) if hebrew else combining_class(cp)
