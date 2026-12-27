# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-deflate/src/adler32.rs and crc32.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 1950 Adler-32 and IEEE 802.3 CRC-32 (with GF(2) combine).

Deviation: CRC-32 uses a single 256-entry byte table instead of slicing-by-8 (same results).
"""

comptime MOD_ADLER: UInt32 = 65521
comptime NMAX: Int = 5552
comptime POLY: UInt32 = 0xEDB88320


struct Adler32(Copyable):
    var a: UInt32
    var b: UInt32

    def __init__(out self):
        self.a = 1
        self.b = 0

    @staticmethod
    def from_checksum(checksum: UInt32) -> Adler32:
        var h = Adler32()
        h.a = (checksum & 0xFFFF) % MOD_ADLER
        h.b = (checksum >> 16) % MOD_ADLER
        return h^

    def reset(mut self):
        self.a = 1
        self.b = 0

    def update(mut self, bytes: List[UInt8], start: Int = 0, end: Int = -1):
        var stop = len(bytes) if end < 0 else end
        var a = self.a
        var b = self.b
        var i = start
        while i < stop:
            var block_end = min(i + NMAX, stop)
            while i < block_end:
                a += UInt32(bytes[i])
                b += a
                i += 1
            a %= MOD_ADLER
            b %= MOD_ADLER
        self.a = a
        self.b = b

    def checksum(self) -> UInt32:
        return (self.b << 16) | self.a

    def finalize(self) -> UInt32:
        return (self.b << 16) | self.a


def adler32(bytes: List[UInt8], start: Int = 0, end: Int = -1) -> UInt32:
    var h = Adler32()
    h.update(bytes, start, end)
    return h.finalize()


def crc_table() -> List[UInt32]:
    var t = List[UInt32](capacity=256)
    for i in range(256):
        var c = UInt32(i)
        for _ in range(8):
            if c & 1 != 0:
                c = (c >> 1) ^ POLY
            else:
                c = c >> 1
        t.append(c)
    return t^


struct Crc32(Copyable):
    var state: UInt32
    var table: List[UInt32]

    def __init__(out self):
        self.state = ~UInt32(0)
        self.table = crc_table()

    @staticmethod
    def from_checksum(checksum: UInt32) -> Crc32:
        var h = Crc32()
        h.state = ~checksum
        return h^

    def reset(mut self):
        self.state = ~UInt32(0)

    def update(mut self, bytes: List[UInt8], start: Int = 0, end: Int = -1):
        var stop = len(bytes) if end < 0 else end
        var crc = self.state
        for i in range(start, stop):
            crc = (crc >> 8) ^ self.table[Int((crc ^ UInt32(bytes[i])) & 0xFF)]
        self.state = crc

    def checksum(self) -> UInt32:
        return ~self.state

    def finalize(self) -> UInt32:
        return ~self.state

    def combine(mut self, other_crc: UInt32, other_len: UInt64):
        self.state = ~crc32_combine(~self.state, other_crc, other_len)


def crc32(bytes: List[UInt8], start: Int = 0, end: Int = -1) -> UInt32:
    var h = Crc32()
    h.update(bytes, start, end)
    return h.finalize()


def gf2_matrix_times(mat: List[UInt32], v: UInt32) -> UInt32:
    var vec = v
    var total = UInt32(0)
    var i = 0
    while vec != 0:
        if vec & 1 != 0:
            total ^= mat[i]
        vec >>= 1
        i += 1
    return total


def gf2_matrix_square(mat: List[UInt32]) -> List[UInt32]:
    var out = List[UInt32](capacity=32)
    for i in range(32):
        out.append(gf2_matrix_times(mat, mat[i]))
    return out^


def crc32_combine(crc1_in: UInt32, crc2: UInt32, len2_in: UInt64) -> UInt32:
    var crc1 = crc1_in
    var len2 = len2_in
    if len2 == 0:
        return crc1 ^ crc2
    var odd = List[UInt32](capacity=32)
    odd.append(POLY)
    var row = UInt32(1)
    for _ in range(31):
        odd.append(row)
        row <<= 1
    var even = gf2_matrix_square(odd)
    odd = gf2_matrix_square(even)
    while True:
        even = gf2_matrix_square(odd)
        if len2 & 1 != 0:
            crc1 = gf2_matrix_times(even, crc1)
        len2 >>= 1
        if len2 == 0:
            break
        odd = gf2_matrix_square(even)
        if len2 & 1 != 0:
            crc1 = gf2_matrix_times(odd, crc1)
        len2 >>= 1
        if len2 == 0:
            break
    return crc1 ^ crc2
