# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/mp3/huffman.rs (BitReader, BitReservoir)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""MSB-first bit reader over a bounded bit range, and the 2048-byte bit reservoir.

The Rust reader is a 64-bit reservoir. This port reads bit by bit with the same observable
results: the same values, the same `remaining()`, and the same `UnexpectedEof` cases.
Errors are raised as `Error(<name>)` with the Mp3Error name (`UnexpectedEof`, `InvalidData`, ...).
"""

comptime RESERVOIR_CAP: Int = 2048


struct BitReader(Copyable):
    var data: List[UInt8]
    var bit_pos: Int
    var bit_end: Int

    def __init__(out self, var data: List[UInt8], bit_pos_in: Int, bit_end_in: Int):
        var cap = len(data) * 8
        var end = bit_end_in if bit_end_in < cap else cap
        var pos = bit_pos_in if bit_pos_in < end else end
        self.data = data^
        self.bit_pos = pos
        self.bit_end = end

    def remaining(self) -> Int:
        return self.bit_end - self.bit_pos

    def read_bit(mut self) raises -> Bool:
        if self.remaining() == 0:
            raise Error("UnexpectedEof")
        var b = Int(self.data[self.bit_pos >> 3])
        var v = (b >> (7 - (self.bit_pos & 7))) & 1
        self.bit_pos += 1
        return v != 0

    def read_bits(mut self, count: Int) raises -> Int:
        if count == 0:
            return 0
        if count > 32 or self.remaining() < count:
            raise Error("UnexpectedEof")
        var v = 0
        for _ in range(count):
            var b = Int(self.data[self.bit_pos >> 3])
            var bit = (b >> (7 - (self.bit_pos & 7))) & 1
            v = (v << 1) | bit
            self.bit_pos += 1
        return v

    def skip_bits(mut self, count: Int) raises:
        if self.remaining() < count:
            raise Error("UnexpectedEof")
        self.bit_pos += count

    def peek_u8(self) -> Int:
        """The next 8 bits, or -1 when fewer than 8 remain."""
        if self.remaining() < 8:
            return -1
        var v = 0
        for i in range(8):
            var p = self.bit_pos + i
            v = (v << 1) | ((Int(self.data[p >> 3]) >> (7 - (p & 7))) & 1)
        return v

    def consume(mut self, count: Int):
        self.bit_pos += count


struct BitReservoir(Copyable):
    var buf: List[UInt8]
    var len: Int
    var consumed: Int

    def __init__(out self):
        self.buf = List[UInt8]()
        for _ in range(RESERVOIR_CAP):
            self.buf.append(0)
        self.len = 0
        self.consumed = 0

    def clear(mut self):
        self.len = 0
        self.consumed = 0

    def fill(mut self, pkt_main: List[UInt8], main_data_begin: Int) raises -> Int:
        """Appends `pkt_main` after the unread reservoir bytes. Returns the underflow in bytes."""
        var end = main_data_begin + len(pkt_main)
        if end > RESERVOIR_CAP:
            raise Error("InvalidData")
        var unread = self.len - self.consumed
        if unread < 0:
            unread = 0
        var underflow: Int
        if main_data_begin <= unread:
            var src_start = self.len - main_data_begin
            _copy_within(self.buf, src_start, self.len, 0)
            for i in range(len(pkt_main)):
                self.buf[main_data_begin + i] = pkt_main[i]
            self.len = end
            underflow = 0
        else:
            var src_start = self.len - unread
            _copy_within(self.buf, src_start, self.len, 0)
            var new_len = unread + len(pkt_main)
            for i in range(len(pkt_main)):
                self.buf[unread + i] = pkt_main[i]
            self.len = new_len
            underflow = main_data_begin - unread
        self.consumed = 0
        return underflow

    def consume(mut self, nbytes: Int):
        var c = self.consumed + nbytes
        self.consumed = self.len if self.len < c else c

    def as_slice(self) -> List[UInt8]:
        var out = List[UInt8]()
        for i in range(self.consumed, self.len):
            out.append(self.buf[i])
        return out^


def _copy_within(mut buf: List[UInt8], start: Int, end: Int, dst: Int):
    """`copy_within(start..end, dst)` with overlap-safe ordering."""
    var n = end - start
    if dst < start:
        for i in range(n):
            buf[dst + i] = buf[start + i]
    else:
        var i = n - 1
        while i >= 0:
            buf[dst + i] = buf[start + i]
            i -= 1
