# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/woff2/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounds-checked big-endian binary reader used across WOFF2 parsing and table reconstruction.

Errors are raised as `Error("<Woff2Error variant>")` with the payload after a space, exactly like the
golden text of the Rust driver: `InvalidHeader <msg>`, `SizeLimitExceeded limit=<n>`,
`TruncatedInput`, `InvalidTableDirectory <msg>`, `BrotliDecompressFailed`,
`DecompressedSizeMismatch expected=<e> actual=<a>`, `InvalidTransform <msg>`,
`InvalidCollection <msg>`, `InvalidSignature`, `Unsupported`.
The cursor borrows `data` by raw pointer: the caller keeps the `List` alive. A "slice" of the buffer is
passed around as an (offset, length) pair.
"""


def error_kind(e: Error) -> String:
    """Variant name of a WOFF2 error (text before the first space)."""
    var s = String(e)
    var parts = s.split(" ")
    return String(parts[0])


def size_limit(limit: Int) -> Error:
    return Error("SizeLimitExceeded limit=" + String(limit))


def invalid_transform(msg: String) -> Error:
    return Error("InvalidTransform " + msg)


def invalid_header(msg: String) -> Error:
    return Error("InvalidHeader " + msg)


def invalid_table_directory(msg: String) -> Error:
    return Error("InvalidTableDirectory " + msg)


def invalid_collection(msg: String) -> Error:
    return Error("InvalidCollection " + msg)


@always_inline
def round4(n: Int) -> Int:
    """`round4` for non-overflowing sizes (Rust returns None on usize overflow, impossible here)."""
    return (n + 3) & ~3


struct Cursor(Copyable, Movable):
    var data: Pointer[UInt8, ImmUntrackedOrigin]
    var pos: Int
    var end: Int

    def __init__(out self, data: List[UInt8], start: Int, end: Int):
        self.data = data.unsafe_ptr().unsafe_origin_cast[ImmUntrackedOrigin]()
        self.pos = start
        self.end = end

    @always_inline
    def remaining(self) -> Int:
        return max(self.end - self.pos, 0)

    @always_inline
    def read_u8(mut self) raises -> Int:
        if self.pos >= self.end:
            raise Error("TruncatedInput")
        var b = Int(self.data[unsafe_offset=self.pos])
        self.pos += 1
        return b

    @always_inline
    def read_bytes(mut self, length: Int) raises -> Int:
        """Advances over `length` bytes; returns the start offset of the slice."""
        if length < 0 or length > self.end - self.pos:
            raise Error("TruncatedInput")
        var start = self.pos
        self.pos += length
        return start

    @always_inline
    def read_u16(mut self) raises -> Int:
        var s = self.read_bytes(2)
        return (Int(self.data[unsafe_offset=s]) << 8) | Int(self.data[unsafe_offset=s + 1])

    @always_inline
    def read_i16(mut self) raises -> Int:
        var v = self.read_u16()
        return v - 0x10000 if v >= 0x8000 else v

    @always_inline
    def read_u32(mut self) raises -> Int:
        var s = self.read_bytes(4)
        return (
            (Int(self.data[unsafe_offset=s]) << 24)
            | (Int(self.data[unsafe_offset=s + 1]) << 16)
            | (Int(self.data[unsafe_offset=s + 2]) << 8)
            | Int(self.data[unsafe_offset=s + 3])
        )

    def read_base128(mut self) raises -> Int:
        """WOFF2 `UIntBase128` variable-length integer (W3C WOFF2 4.1)."""
        var accum = 0
        for i in range(5):
            var b = self.read_u8()
            if i == 0 and b == 0x80:
                raise invalid_table_directory("leading zero in UIntBase128")
            if (accum & 0xFE00_0000) != 0:
                raise invalid_table_directory("UIntBase128 overflow")
            accum = ((accum << 7) | (b & 0x7F)) & 0xFFFF_FFFF
            if (b & 0x80) == 0:
                return accum
        raise invalid_table_directory("UIntBase128 exceeds 5 bytes")

    def read_255_u16(mut self) raises -> Int:
        """WOFF2 `255UInt16` compact unsigned 16-bit integer (W3C WOFF2 4.1)."""
        var code = self.read_u8()
        if code == 253:
            return self.read_u16()
        if code == 255:
            return self.read_u8() + 253
        if code == 254:
            return self.read_u8() + 253 * 2
        return code
