# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/color_table.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.io import FileHandle
from rune_font.be import u16_at, u32_at


def _sfnt_has_color_table(file: FileHandle) raises -> Bool:
    var header = file.read_bytes(12)
    if len(header) != 12:
        return False
    var magic = u32_at(header, 0).value()
    if magic != 0x00010000 and magic != 0x4F54544F and magic != 0x74727565 and magic != 0x74797031:
        return False
    var count = Int(u16_at(header, 4).value())
    if count == 0 or count > 1024:
        return False
    var records = file.read_bytes(count * 16)
    if len(records) != count * 16:
        return False
    for i in range(count):
        var tag = u32_at(records, i * 16).value()
        if tag == 0x434F4C52 or tag == 0x43424454 or tag == 0x73626978:  # COLR, CBDT, sbix
            return True
    return False


def reader_has_color_table(file: FileHandle, index: Optional[UInt32]) -> Bool:
    """Checks an SFNT or TTC table directory for COLR, CBDT, or sbix."""
    try:
        var magic = u32_at(file.read_bytes(4), 0)
        if not magic:
            return False
        if magic.value() != 0x74746366:  # ttcf
            if index.or_else(0) != 0:
                return False
            return file.seek(0) == 0 and _sfnt_has_color_table(file)
        var count = u32_at(file.read_bytes(8), 4)
        if not count:
            return False
        var start = index.or_else(0)
        if start >= count.value():
            return False
        var stop = start + 1 if index else min(count.value(), 64)
        for i in range(Int(start), Int(stop)):
            var index_offset = 12 + i * 4
            if file.seek(index_offset) != UInt64(index_offset):
                return False
            var offset = u32_at(file.read_bytes(4), 0)
            if not offset:
                return False
            try:
                if file.seek(Int(offset.value())) == UInt64(offset.value()) and _sfnt_has_color_table(file):
                    return True
            except:
                # A bad face directory can precede a valid one.
                continue
    except:
        return False
    return False


def file_has_color_table(path: String, index: Optional[UInt32] = None) -> Bool:
    try:
        with open(path, "r") as file:
            return reader_has_color_table(file, index)
    except:
        return False
