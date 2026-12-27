# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-deflate/src/tables.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Shared RFC 1951 DEFLATE constants and code lookup tables.

Constant arrays are `List`s returned by builder functions (no static arrays in Mojo 1.3).
"""

comptime MAX_BITS: Int = 15
comptime MAX_CL_BITS: Int = 7
comptime MAX_LITLEN_SYMS: Int = 286
comptime MAX_DIST_SYMS: Int = 30
comptime MAX_DIST_HEADER_SYMS: Int = 32
comptime MAX_CL_SYMS: Int = 19
comptime FIXED_LITLEN_SYMS: Int = 288
comptime FIXED_DIST_SYMS: Int = 32
comptime END_OF_BLOCK: Int = 256
comptime INT_MAX: Int = 0x7FFFFFFFFFFFFFFF


def _ints(*vals: Int) -> List[Int]:
    var out = List[Int](capacity=len(vals))
    for v in vals:
        out.append(v)
    return out^


def code_len_order() -> List[Int]:
    return _ints(16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15)


def len_base() -> List[Int]:
    return _ints(3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258)


def len_extra() -> List[Int]:
    return _ints(0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0)


def dist_base() -> List[Int]:
    return _ints(1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577)


def dist_extra() -> List[Int]:
    return _ints(0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13)


def fixed_litlen_lengths() -> List[UInt8]:
    var lens = List[UInt8](capacity=FIXED_LITLEN_SYMS)
    for i in range(FIXED_LITLEN_SYMS):
        if i < 144:
            lens.append(8)
        elif i < 256:
            lens.append(9)
        elif i < 280:
            lens.append(7)
        else:
            lens.append(8)
    return lens^


def fixed_dist_lengths() -> List[UInt8]:
    var lens = List[UInt8](capacity=FIXED_DIST_SYMS)
    for _ in range(FIXED_DIST_SYMS):
        lens.append(5)
    return lens^


@fieldwise_init
struct Code(Copyable, ImplicitlyCopyable):
    """`(symbol, extra_bits, extra_value)` as returned by `length_to_code` / `dist_to_code`."""

    var sym: Int
    var extra: Int
    var value: Int


struct CodeTables(Copyable):
    """Bundles the base/extra tables plus the length and distance code lookups."""

    var len_base: List[Int]
    var len_extra: List[Int]
    var dist_base: List[Int]
    var dist_extra: List[Int]
    var len_code: List[UInt8]
    var dist_code: List[UInt8]

    def __init__(out self):
        self.len_base = len_base()
        self.len_extra = len_extra()
        self.dist_base = dist_base()
        self.dist_extra = dist_extra()
        self.len_code = List[UInt8](length=256, fill=0)
        for code in range(29):
            var base = self.len_base[code] - 3
            var span = 1 << self.len_extra[code]
            var k = 0
            while k < span and base + k < 256:
                self.len_code[base + k] = UInt8(code)
                k += 1
        self.dist_code = List[UInt8](length=512, fill=0)
        for code in range(30):
            var base = self.dist_base[code] - 1
            var span = 1 << self.dist_extra[code]
            if base < 256:
                for k in range(span):
                    self.dist_code[base + k] = UInt8(code)
            else:
                var start = base >> 7
                var count = span >> 7
                for k in range(count):
                    self.dist_code[256 + start + k] = UInt8(code)

    def length_to_code(self, length: Int) -> Code:
        """Match length `3..=258` -> `(257 + idx, extra_bits, extra_value)`."""
        var idx = Int(self.len_code[length - 3])
        return Code(257 + idx, self.len_extra[idx], length - self.len_base[idx])

    def dist_to_code(self, dist: Int) -> Code:
        """Match distance `1..=32768` -> `(idx, extra_bits, extra_value)`."""
        var d = dist - 1
        var idx: Int
        if d < 256:
            idx = Int(self.dist_code[d])
        else:
            idx = Int(self.dist_code[256 + (d >> 7)])
        return Code(idx, self.dist_extra[idx], dist - self.dist_base[idx])
