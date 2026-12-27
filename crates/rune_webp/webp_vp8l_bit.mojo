# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/src/vp8l/bit.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""LSB-first bit reader (owns a copy of the payload bytes; fields are public for the fast path)."""


struct BitReader(Copyable):
    var data: List[UInt8]
    var pos: Int
    var buf: UInt64
    var bits: Int

    def __init__(out self, var data: List[UInt8]):
        self.data = data^
        self.pos = 0
        self.buf = 0
        self.bits = 0

    def fill(mut self):
        var n = len(self.data)
        if self.bits >= 56 or self.pos >= n:
            return
        var rem = n - self.pos
        if rem >= 8:
            var p = self.pos
            var word: UInt64 = 0
            for i in range(8):
                word |= UInt64(self.data[p + i]) << UInt64(8 * i)
            self.buf |= word << UInt64(self.bits)
            var nbytes = (64 - self.bits) >> 3
            self.pos += nbytes
            self.bits += nbytes << 3
            if self.bits < 64:
                self.buf &= (UInt64(1) << UInt64(self.bits)) - 1
        else:
            while self.bits <= 56 and self.pos < n:
                self.buf |= UInt64(self.data[self.pos]) << UInt64(self.bits)
                self.pos += 1
                self.bits += 8

    def peek(self) -> UInt64:
        return self.buf

    def available(self) -> Int:
        return self.bits

    def remaining_bits(self) -> Int:
        var r = len(self.data) - self.pos
        if r < 0:
            r = 0
        return r * 8 + self.bits

    def consume(mut self, n: Int):
        self.buf >>= UInt64(n)
        self.bits -= n

    def read_bits(mut self, n: Int) raises -> Int:
        if n == 0:
            return 0
        if self.bits < n:
            self.fill()
            if self.bits < n:
                raise Error("UnexpectedEof")
        var val = Int(self.buf & ((UInt64(1) << UInt64(n)) - 1))
        self.buf >>= UInt64(n)
        self.bits -= n
        return val

    def read_bit(mut self) raises -> Bool:
        return self.read_bits(1) != 0
