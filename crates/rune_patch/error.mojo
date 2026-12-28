# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-patch/src/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Error messages of PatchError. Errors are raised as Error(message) with the Rust Display text."""

comptime MSG_UNEXPECTED_EOF = "unexpected end of binary patch stream"
comptime MSG_VARINT_OVERFLOW = "varint overflow in binary patch stream"
comptime MSG_OLD_OUT_OF_BOUNDS = "patch add record exceeded base input bounds"
comptime MSG_SEEK_OUT_OF_BOUNDS = "patch seek moved base cursor out of bounds"
comptime MSG_READER_FAILED = "patch reader previously encountered a fatal error"
comptime MSG_INVALID_PARAMS = "sort_partitions and scan_chunk_size must be at least 1"
comptime MSG_INPUT_TOO_LARGE = "base input exceeds maximum suffix-array length (u32::MAX - 1 bytes)"
comptime MSG_INVALID_MATCH = "diff match ranges fall outside input buffers"
comptime MSG_OUT_OF_MEMORY = "out of memory while allocating patch buffer"


def hex_upper32(value: UInt32) -> String:
    var digits = "0123456789ABCDEF".as_bytes()
    var out = List[UInt8]()
    var v = value
    for _ in range(8):
        out.append(digits[Int((v >> 28) & 15)])
        v = v << 4
    var start = 0
    while start < 7 and out[start] == 48:
        start += 1
    var text = List[UInt8]()
    for i in range(start, 8):
        text.append(out[i])
    return String(unsafe_from_utf8=text)


def msg_wrong_magic(expected: UInt32, actual: UInt32) -> String:
    return "wrong patch magic: expected 0x" + hex_upper32(expected) + ", got 0x" + hex_upper32(actual)


def msg_wrong_version(expected: UInt32, actual: UInt32) -> String:
    return "wrong patch version: expected 0x" + hex_upper32(expected) + ", got 0x" + hex_upper32(actual)


def msg_output_exceeded(needed: UInt64, max_out: UInt64) -> String:
    return "patched output (" + String(needed) + " bytes) exceeds limit (" + String(max_out) + " bytes)"


def msg_output_overflow(max_out: UInt64) -> String:
    return "patched output size overflowed u64 (limit " + String(max_out) + " bytes)"
