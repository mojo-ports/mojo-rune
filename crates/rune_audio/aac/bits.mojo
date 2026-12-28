# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/aac/mod.rs (BitReader)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""MSB-first bit reader used by the AAC raw data block parser (aac/mod.rs `BitReader`)."""


struct AacBitReader(Copyable):
    var data: List[UInt8]
    var byte: Int
    var bit: Int

    def __init__(out self, var data: List[UInt8]):
        self.data = data^
        self.byte = 0
        self.bit = 0

    def bits_left(self) -> Int:
        var rem = len(self.data) - self.byte
        if rem < 0:
            rem = 0
        return rem * 8 - self.bit

    def read_bit(mut self) raises -> Int:
        if self.byte >= len(self.data):
            raise Error("UnexpectedEof")
        var cur = Int(self.data[self.byte])
        var shift = 7 - self.bit
        self.bit += 1
        if self.bit == 8:
            self.bit = 0
            self.byte += 1
        return (cur >> shift) & 1

    def read_bits(mut self, count: Int) raises -> Int:
        if count == 0:
            return 0
        if count > 32 or self.bits_left() < count:
            raise Error("UnexpectedEof")
        var value = 0
        var remaining = count
        while remaining > 0:
            var avail = 8 - self.bit
            var take = remaining if remaining < avail else avail
            var shift = avail - take
            var mask = (1 << take) - 1
            var chunk = (Int(self.data[self.byte]) >> shift) & mask
            value = (value << take) | chunk
            self.bit += take
            if self.bit == 8:
                self.bit = 0
                self.byte += 1
            remaining -= take
        return value

    def skip_bits(mut self, count: Int) raises:
        if count > self.bits_left():
            raise Error("UnexpectedEof")
        var total = self.bit + count
        self.byte += total // 8
        self.bit = total % 8

    def byte_align(mut self):
        if self.bit != 0:
            self.bit = 0
            self.byte += 1
