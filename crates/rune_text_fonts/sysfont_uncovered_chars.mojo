# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/windows_fast_path.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from rune_font.sfnt import FontRef


def windows_uncovered_chars_in_blobs(
    blobs: List[List[UInt8]], face_index: UInt32, chars: List[UInt32]
) -> List[UInt32]:
    """Keep chars with no nonzero cmap glyph in any valid blob at the selected face index."""
    var uncovered = List[UInt32]()
    for ch in chars:
        var mapped = False
        for data in blobs:
            try:
                var cmap = FontRef(data.copy(), face_index).cmap()
                var glyph = cmap.map_codepoint(ch)
                if glyph and glyph.value() != UInt16(0):
                    mapped = True
                    break
            except:
                pass
        if not mapped:
            uncovered.append(ch)
    return uncovered^
