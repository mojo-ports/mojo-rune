# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-staging/src/buffer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

comptime ROW_ALIGN: UInt64 = 256

def padded_row_bytes(width: UInt32, bytes_per_pixel: UInt32) -> UInt32:
    var raw = min(UInt64(width) * UInt64(bytes_per_pixel), UInt64(0xFFFFFF00))
    return UInt32(((raw + ROW_ALIGN - 1) // ROW_ALIGN) * ROW_ALIGN)

def try_unpad_rows(data: List[UInt8], row_bytes: UInt64, height: UInt32, padded_row: UInt32) -> Optional[List[UInt8]]:
    var result = List[UInt8]()
    var size = UInt64(len(data))
    if row_bytes == 0 or height == 0 or size < row_bytes:
        return Optional(result^)
    var rows = UInt64(height)
    var stride = UInt64(padded_row)
    if stride != 0:
        rows = min(rows, 1 + (size - row_bytes) // stride)
    if rows > UInt64(0x7FFFFFFFFFFFFFFF) // row_bytes:
        return None
    for y in range(Int(rows)):
        var start = UInt64(y) * stride
        for x in range(Int(start), Int(start + row_bytes)):
            result.append(data[x])
    return Optional(result^)

def unpad_rows(data: List[UInt8], row_bytes: UInt64, height: UInt32, padded_row: UInt32) raises -> List[UInt8]:
    var result = try_unpad_rows(data, row_bytes, height, padded_row)
    if not result:
        raise Error("failed to allocate unpadded row buffer")
    return result.value().copy()
