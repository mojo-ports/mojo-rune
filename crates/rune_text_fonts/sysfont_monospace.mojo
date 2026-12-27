# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.io import FileHandle

from rune_font.be import u16_at, u32_at


def _sfnt_table_records(file: FileHandle, index: UInt32) raises -> List[UInt8]:
    var magic = u32_at(file.read_bytes(4), 0)
    if not magic:
        return []
    var offset = 0
    if magic.value() == 0x74746366:  # ttcf
        var count = u32_at(file.read_bytes(8), 4)
        if not count or index >= count.value():
            return []
        var entry = 12 + Int(index) * 4
        if file.seek(entry) != UInt64(entry):
            return []
        var face_offset = u32_at(file.read_bytes(4), 0)
        if not face_offset:
            return []
        offset = Int(face_offset.value())
    elif index != 0:
        return []

    if file.seek(offset) != UInt64(offset):
        return []
    var header = file.read_bytes(12)
    if len(header) != 12:
        return []
    var tag = u32_at(header, 0).value()
    if tag != 0x00010000 and tag != 0x4F54544F and tag != 0x74727565 and tag != 0x74797031:
        return []
    var count = Int(u16_at(header, 4).value())
    if count == 0 or count > 1024:
        return []
    var records = file.read_bytes(count * 16)
    if len(records) != count * 16:
        return []
    return records^


def _read_at(file: FileHandle, offset: Int, count: Int) -> List[UInt8]:
    try:
        if file.seek(offset) == UInt64(offset):
            return file.read_bytes(count)
    except:
        pass
    return []


def reader_is_monospace(file: FileHandle, index: UInt32) -> Bool:
    """Checks the selected face's post fixed-pitch flag and OS/2 PANOSE fields."""
    try:
        var records = _sfnt_table_records(file, index)
        var post_offset = 0
        var post_length = 0
        var os2_offset = 0
        var os2_length = 0
        for record in range(0, len(records), 16):
            var tag = u32_at(records, record).value()
            if tag == 0x706F7374:  # post
                post_offset = Int(u32_at(records, record + 8).value())
                post_length = Int(u32_at(records, record + 12).value())
            elif tag == 0x4F532F32:  # OS/2
                os2_offset = Int(u32_at(records, record + 8).value())
                os2_length = Int(u32_at(records, record + 12).value())
        if post_length >= 16 and u32_at(_read_at(file, post_offset + 12, 4), 0).or_else(0) != 0:
            return True
        if os2_length >= 42:
            var panose = _read_at(file, os2_offset + 32, 10)
            return len(panose) == 10 and panose[0] == 2 and panose[3] == 9
    except:
        return False
    return False


def file_is_monospace(path: String, index: UInt32 = 0) -> Bool:
    try:
        with open(path, "r") as file:
            return reader_is_monospace(file, index)
    except:
        return False
