# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/shaper/face_select/cold.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Cold cmap coverage checks used when an ASCII face cache has no validated coverage mask."""

from rune_text_fonts.collection import FaceInfo, FontCollection

comptime ASCII_PRINTABLE_START: Int = 0x20
comptime ASCII_PRINTABLE_END: Int = 0x7E


def face_covers_ascii(collection: FontCollection, face: FaceInfo, used_mask: UInt128) -> Bool:
    """Checks all printable ASCII bytes present in a caller-supplied usage mask."""
    for byte in range(ASCII_PRINTABLE_START, ASCII_PRINTABLE_END + 1):
        if (used_mask & (UInt128(1) << UInt128(byte))) == 0:
            continue
        var glyph = collection.glyph_for(face, UInt32(byte))
        if not glyph or glyph.value() == 0:
            return False
    return True
