# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/wire.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Native-endian X11 wire reads and writes over `List[UInt8]` (Rust slices).

Deviations from Rust: `Result<T, ParseError>` becomes `raises` (message from errors.mojo).
Rust `Vec<u8>` / `&mut [u8]` become `List[UInt8]`. The reads are little-endian on this machine
(aarch64 and x86_64 are both little-endian; Rust used `from_ne_bytes`, so this is the same).
Rust `u32s_to_bytes` / `u16s_to_bytes` are `u32s_to_bytes` / `u16s_to_bytes` here."""

from std.memory import bitcast

from rune_x11.errors import PARSE_INSUFFICIENT_DATA, parse_error


def rd_u8(buf: List[UInt8], off: Int) raises -> UInt8:
    if off < 0 or off >= len(buf):
        raise parse_error(PARSE_INSUFFICIENT_DATA)
    return buf[off]


def rd_u16(buf: List[UInt8], off: Int) raises -> UInt16:
    if off < 0 or off + 2 > len(buf):
        raise parse_error(PARSE_INSUFFICIENT_DATA)
    return UInt16(buf[off]) | (UInt16(buf[off + 1]) << 8)


def rd_i16(buf: List[UInt8], off: Int) raises -> Int16:
    return Int16(bitcast[DType.int16](rd_u16(buf, off)))


def rd_u32(buf: List[UInt8], off: Int) raises -> UInt32:
    if off < 0 or off + 4 > len(buf):
        raise parse_error(PARSE_INSUFFICIENT_DATA)
    var v: UInt32 = 0
    for i in range(4):
        v |= UInt32(buf[off + i]) << UInt32(8 * i)
    return v


def rd_i32(buf: List[UInt8], off: Int) raises -> Int32:
    return Int32(bitcast[DType.int32](rd_u32(buf, off)))


def check_capacity(remaining: Int, count: Int, elem_size: Int) raises -> Int:
    """Rust `check_capacity`: `count * elem_size` must fit in `remaining` bytes."""
    if count < 0 or elem_size < 0:
        raise parse_error(PARSE_INSUFFICIENT_DATA)
    if count > 0 and elem_size > 0 and count > remaining // elem_size:
        raise parse_error(PARSE_INSUFFICIENT_DATA)
    return count


def rd_u32_vec(buf: List[UInt8], off: Int, count: Int) raises -> List[UInt32]:
    """`count` native-endian u32 words starting at `off` (the offset after is off + 4 * count)."""
    var n = check_capacity(len(buf) - off, count, 4) if off >= 0 else 0
    var out = List[UInt32](capacity=n)
    for i in range(n):
        out.append(rd_u32(buf, off + 4 * i))
    return out^


def wr_u16(mut dst: List[UInt8], off: Int, val: UInt16):
    dst[off] = UInt8(val & 0xFF)
    dst[off + 1] = UInt8(val >> 8)


def wr_i16(mut dst: List[UInt8], off: Int, val: Int16):
    wr_u16(dst, off, bitcast[DType.uint16](val))


def wr_u32(mut dst: List[UInt8], off: Int, val: UInt32):
    for i in range(4):
        dst[off + i] = UInt8((val >> UInt32(8 * i)) & 0xFF)


def wr_i32(mut dst: List[UInt8], off: Int, val: Int32):
    wr_u32(dst, off, bitcast[DType.uint32](val))


def u32s_to_bytes(words: List[UInt32]) -> List[UInt8]:
    var out = List[UInt8](capacity=len(words) * 4)
    for i in range(len(words)):
        for b in range(4):
            out.append(UInt8((words[i] >> UInt32(8 * b)) & 0xFF))
    return out^


def u16s_to_bytes(words: List[UInt16]) -> List[UInt8]:
    var out = List[UInt8](capacity=len(words) * 2)
    for i in range(len(words)):
        out.append(UInt8(words[i] & 0xFF))
        out.append(UInt8(words[i] >> 8))
    return out^
