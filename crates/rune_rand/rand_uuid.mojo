# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-rand/src/uuid.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 9562 version 4 UUID generation, formatting, and strict ASCII-hex parsing."""

from rune_rand.rand_error import EntropyError, UuidError
from rune_rand.rand_os import fill_os_random

comptime HYPHENATED_LEN = 36


def hex_val(b: UInt8) -> Int:
    """Returns 0..15, or -1 for a non-hex byte (HEX_LUT)."""
    if b >= 48 and b <= 57:
        return Int(b) - 48
    if b >= 97 and b <= 102:
        return Int(b) - 87
    if b >= 65 and b <= 70:
        return Int(b) - 55
    return -1


def is_hyphen_pos(i: Int) -> Bool:
    return i == 4 or i == 6 or i == 8 or i == 10


@fieldwise_init
struct Uuid(Copyable, Equatable, Comparable, Writable, Defaultable):
    """128-bit UUID stored as 16 big-endian bytes in four u32-free lists (hi, lo words)."""

    var hi: UInt64
    var lo: UInt64

    def __init__(out self):
        self.hi = 0
        self.lo = 0

    @staticmethod
    def nil() -> Self:
        return Self(0, 0)

    def is_nil(self) -> Bool:
        return self.hi == 0 and self.lo == 0

    @staticmethod
    def from_bytes(bytes: List[UInt8]) -> Self:
        var hi: UInt64 = 0
        var lo: UInt64 = 0
        for i in range(8):
            hi = (hi << 8) | UInt64(bytes[i])
            lo = (lo << 8) | UInt64(bytes[8 + i])
        return Self(hi, lo)

    def byte(self, i: Int) -> UInt8:
        if i < 8:
            return UInt8((self.hi >> UInt64(8 * (7 - i))) & 0xFF)
        return UInt8((self.lo >> UInt64(8 * (15 - i))) & 0xFF)

    def as_bytes(self) -> List[UInt8]:
        var out = List[UInt8](length=16, fill=0)
        for i in range(16):
            out[i] = self.byte(i)
        return out^

    def into_bytes(self) -> List[UInt8]:
        return self.as_bytes()

    @staticmethod
    def from_u128(value: UInt128) -> Self:
        return Self(UInt64((value >> 64).cast[DType.uint64]()), UInt64(value.cast[DType.uint64]()))

    def as_u128(self) -> UInt128:
        return (self.hi.cast[DType.uint128]() << 64) | self.lo.cast[DType.uint128]()

    def version_num(self) -> UInt8:
        return self.byte(6) >> 4

    def is_rfc9562_variant(self) -> Bool:
        return (self.byte(8) & 0xC0) == 0x80

    @staticmethod
    def new_v4() raises EntropyError -> Self:
        var bytes = List[UInt8](length=16, fill=0)
        fill_os_random(bytes)
        return Self.from_random_bytes_v4(bytes^)

    @staticmethod
    def from_random_bytes_v4(var bytes: List[UInt8]) -> Self:
        bytes[6] = (bytes[6] & 0x0F) | 0x40
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return Self.from_bytes(bytes)

    def encode_hyphenated(self) -> String:
        comptime HEX = "0123456789abcdef".as_bytes()
        var out = List[UInt8](capacity=HYPHENATED_LEN)
        for i in range(16):
            if is_hyphen_pos(i):
                out.append(45)
            var b = self.byte(i)
            out.append(HEX[Int(b >> 4)])
            out.append(HEX[Int(b & 0x0F)])
        return String(unsafe_from_utf8=out)

    @staticmethod
    def parse_str(input: String) raises UuidError -> Self:
        """Validates raw UTF-8 bytes (no slicing), so multi-byte input errors rather than panics."""
        var raw = input.as_bytes()
        if len(raw) != HYPHENATED_LEN:
            raise UuidError.invalid_length(len(raw))
        var out = List[UInt8](length=16, fill=0)
        var pos = 0
        for i in range(16):
            if is_hyphen_pos(i):
                if raw[pos] != 45:
                    raise UuidError.invalid_hyphen(pos)
                pos += 1
            var hi = hex_val(raw[pos])
            if hi < 0:
                raise UuidError.invalid_hex_byte(pos)
            var lo = hex_val(raw[pos + 1])
            if lo < 0:
                raise UuidError.invalid_hex_byte(pos + 1)
            out[i] = UInt8((hi << 4) | lo)
            pos += 2
        return Self.from_bytes(out)

    def __lt__(self, other: Self) -> Bool:
        if self.hi != other.hi:
            return self.hi < other.hi
        return self.lo < other.lo

    def __eq__(self, other: Self) -> Bool:
        return self.hi == other.hi and self.lo == other.lo

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.encode_hyphenated())

    def write_repr_to(self, mut writer: Some[Writer]):
        writer.write("Uuid(\"", self.encode_hyphenated(), "\")")
