# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/system_fonts/installed/sfnt.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

def _read_u16(data: List[UInt8], pos: Int) -> UInt16:
    return (UInt16(data[pos]) << UInt16(8)) | UInt16(data[pos + 1])


def _read_i32(data: List[UInt8], pos: Int) -> Int32:
    var raw = (
        (UInt32(data[pos]) << UInt32(24))
        | (UInt32(data[pos + 1]) << UInt32(16))
        | (UInt32(data[pos + 2]) << UInt32(8))
        | UInt32(data[pos + 3])
    )
    if raw <= UInt32(0x7FFFFFFF):
        return Int32(raw)
    return Int32(Int64(raw) - Int64(0x1_0000_0000))


def fvar_wght_axis(table: List[UInt8]) -> Optional[Tuple[Float32, Float32]]:
    if len(table) < 16 or _read_u16(table, 0) != 1:
        return None
    var axes_offset = Int(_read_u16(table, 4))
    var axis_count = min(Int(_read_u16(table, 8)), 64)
    var axis_size = Int(_read_u16(table, 10))
    if axis_size < 20:
        return None
    for i in range(axis_count):
        var base = axes_offset + i * axis_size
        if base + 20 > len(table):
            return None
        if (
            table[base] == UInt8(0x77) and table[base + 1] == UInt8(0x67)
            and table[base + 2] == UInt8(0x68) and table[base + 3] == UInt8(0x74)
        ):
            var minimum = Float32(_read_i32(table, base + 4)) / Float32(65536)
            var maximum = Float32(_read_i32(table, base + 12)) / Float32(65536)
            return Optional[Tuple[Float32, Float32]]((minimum, maximum))
    return None
