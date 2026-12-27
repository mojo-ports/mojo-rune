# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-patch/src/patch.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_patch.varint import decode_u64_at, zigzag_decode

comptime MAGIC: UInt32 = 0xB1DF
comptime VERSION: UInt32 = 0x1000
comptime HEADER_LEN = 8


def _read_u32(data: List[UInt8], start: Int) -> UInt32:
    return UInt32(data[start]) | (UInt32(data[start + 1]) << 8) | (
        UInt32(data[start + 2]) << 16
    ) | (UInt32(data[start + 3]) << 24)


def _patch_into(
    old: List[UInt8], data: List[UInt8], mut out: List[UInt8], limit: UInt64
) raises:
    if len(data) < HEADER_LEN:
        raise Error("unexpected end of binary patch stream")
    if _read_u32(data, 0) != MAGIC:
        raise Error("wrong patch magic")
    if _read_u32(data, 4) != VERSION:
        raise Error("wrong patch version")

    var pos = HEADER_LEN
    var old_pos = 0
    var base = len(out)
    while pos < len(data):
        var add = decode_u64_at(data, pos)
        pos += add[1]
        if add[0] > limit - UInt64(len(out) - base):
            raise Error("patched output exceeds limit")
        if add[0] > UInt64(len(old) - old_pos):
            raise Error("patch add record exceeded base input bounds")
        if add[0] > UInt64(len(data) - pos):
            raise Error("unexpected end of binary patch stream")
        var add_len = Int(add[0])
        for i in range(add_len):
            out.append(old[old_pos + i] + data[pos + i])
        old_pos += add_len
        pos += add_len

        var copy_record = decode_u64_at(data, pos)
        pos += copy_record[1]
        if copy_record[0] > limit - UInt64(len(out) - base):
            raise Error("patched output exceeds limit")
        if copy_record[0] > UInt64(len(data) - pos):
            raise Error("unexpected end of binary patch stream")
        var copy_len = Int(copy_record[0])
        for i in range(copy_len):
            out.append(data[pos + i])
        pos += copy_len

        var offset = decode_u64_at(data, pos)
        pos += offset[1]
        var seek = zigzag_decode(offset[0])
        if seek < -Int64(old_pos) or seek > Int64(len(old) - old_pos):
            raise Error("patch seek moved base cursor out of bounds")
        old_pos += Int(seek)


def patch_into_with_limit(
    old: List[UInt8], data: List[UInt8], mut out: List[UInt8], limit: UInt64
) raises -> Int:
    """Appends at most limit bytes and restores the original length on error."""
    var start = len(out)
    try:
        _patch_into(old, data, out, limit)
    except error:
        while len(out) > start:
            _ = out.pop()
        raise error
    return len(out) - start


def patch_into(old: List[UInt8], data: List[UInt8], mut out: List[UInt8]) raises -> Int:
    return patch_into_with_limit(old, data, out, ~UInt64(0))


def patch_with_limit(old: List[UInt8], data: List[UInt8], limit: UInt64) raises -> List[UInt8]:
    """Applies a complete patch with a cap on the reconstructed byte count."""
    var out = List[UInt8]()
    _ = patch_into_with_limit(old, data, out, limit)
    return out^


def patch(old: List[UInt8], data: List[UInt8]) raises -> List[UInt8]:
    return patch_with_limit(old, data, ~UInt64(0))
