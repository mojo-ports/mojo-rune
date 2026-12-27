# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

def _read_u16(data: List[UInt8], pos: Int) -> UInt16:
    return (UInt16(data[pos]) << UInt16(8)) | UInt16(data[pos + 1])


def _read_u32(data: List[UInt8], pos: Int) -> UInt32:
    return (
        (UInt32(data[pos]) << UInt32(24))
        | (UInt32(data[pos + 1]) << UInt32(16))
        | (UInt32(data[pos + 2]) << UInt32(8))
        | UInt32(data[pos + 3])
    )


def _is_sfnt_flavor(data: List[UInt8], pos: Int) -> Bool:
    return (
        (data[pos] == 0 and data[pos + 1] == 1 and data[pos + 2] == 0 and data[pos + 3] == 0)
        or (data[pos] == 0x4F and data[pos + 1] == 0x54 and data[pos + 2] == 0x54 and data[pos + 3] == 0x4F)
        or (data[pos] == 0x74 and data[pos + 1] == 0x72 and data[pos + 2] == 0x75 and data[pos + 3] == 0x65)
        or (data[pos] == 0x74 and data[pos + 1] == 0x79 and data[pos + 2] == 0x70 and data[pos + 3] == 0x31)
    )


def sfnt_table_records(data: List[UInt8], index: UInt32 = 0) -> Optional[List[UInt8]]:
    if len(data) < 4:
        return None
    var face_offset = 0
    var is_ttc = data[0] == 0x74 and data[1] == 0x74 and data[2] == 0x63 and data[3] == 0x66
    if is_ttc:
        if len(data) < 12:
            return None
        var num_fonts = _read_u32(data, 8)
        if index >= num_fonts:
            return None
        var offset_pos = 12 + Int(index) * 4
        if offset_pos + 4 > len(data):
            return None
        face_offset = Int(_read_u32(data, offset_pos))
    elif index != 0:
        return None
    if face_offset < 0 or face_offset + 12 > len(data):
        return None
    if not _is_sfnt_flavor(data, face_offset):
        return None
    var num_tables = Int(_read_u16(data, face_offset + 4))
    if num_tables == 0 or num_tables > 1024:
        return None
    var records_start = face_offset + 12
    var records_end = records_start + num_tables * 16
    if records_end > len(data):
        return None
    var records = List[UInt8](capacity=num_tables * 16)
    for pos in range(records_start, records_end):
        records.append(data[pos])
    return Optional[List[UInt8]](records^)
