# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.


def count_non_notdef_mappings(glyphs: List[Optional[UInt16]]) -> Int:
    """Count cmap lookups that resolve to an existing, nonzero glyph ID."""
    var count = 0
    for glyph in glyphs:
        if glyph and glyph.value() != UInt16(0):
            count += 1
    return count
