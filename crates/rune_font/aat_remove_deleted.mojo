# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-font/src/ot/aat/morx.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Remove deleted-glyph sentinels after AAT morx processing."""

def aat_remove_deleted_glyphs(mut glyphs: List[UInt16]) -> UInt32:
    var write_index=0
    var removed:UInt32=0
    for read_index in range(len(glyphs)):
        if glyphs[read_index]==0xFFFF:
            removed+=1
        else:
            if write_index!=read_index:
                glyphs[write_index]=glyphs[read_index]
            write_index+=1
    while len(glyphs)>write_index:
        _=glyphs.pop()
    return removed
