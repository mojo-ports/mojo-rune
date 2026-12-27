# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-jpeg/src/huffman.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Canonical Huffman tables (9-bit primary LUT + 16-bit fallback) and the MSB-first JPEG
bitstream reader with `0xFF 0x00` byte-unstuffing and `0xFF` fill-byte handling.

Deviation: the Rust SWAR refill fast path is not ported (the slow path yields identical state).
`BitReader` borrows the input bytes (origin-parametrized pointer). `marker` is `-1` for `None`.
"""

from std.bit import byte_swap
from std.memory import bitcast
from rune_jpeg.error import err_missing_huffman, err_restart

comptime LUT_BITS: Int = 9
comptime LUT_SIZE: Int = 512


struct HuffmanTable(Copyable):
    var valid: Bool
    var lut: List[UInt16]
    var min_code: List[Int]
    var max_code: List[Int]
    var val_offset: List[Int]
    var values: List[UInt8]

    def __init__(out self):
        self.valid = False
        self.lut = List[UInt16](length=LUT_SIZE, fill=0)
        self.min_code = List[Int](length=16, fill=0)
        self.max_code = List[Int](length=16, fill=0)
        self.val_offset = List[Int](length=16, fill=0)
        self.values = List[UInt8](length=256, fill=0)

    @always_inline
    def decode(self, mut br: BitReader[_]) raises -> Int:
        if br.count < 16:
            br.refill()
        if br.count == 0:
            raise Error("UnexpectedEof")
        var top = Int(br.buf >> UInt64(64 - LUT_BITS))
        var entry = Int(self.lut[top])
        var ln = entry >> 8
        if ln != 0:
            if ln <= br.count:
                br.buf <<= UInt64(ln)
                br.count -= ln
                return entry & 0xFF
            raise Error("UnexpectedEof")
        return self.decode_slow(br)

    def decode_slow(self, mut br: BitReader[_]) raises -> Int:
        var avail = min(br.count, 16)
        for ln in range(LUT_BITS + 1, avail + 1):
            var bits = Int(br.buf >> UInt64(64 - ln))
            if bits >= self.min_code[ln - 1] and bits < self.max_code[ln - 1]:
                var idx = self.val_offset[ln - 1] + (bits - self.min_code[ln - 1])
                br.buf <<= UInt64(ln)
                br.count -= ln
                return Int(self.values[idx])
        if br.count < 16:
            raise Error("UnexpectedEof")
        raise Error("InvalidHuffmanCode")


def build_huffman(counts: List[Int], vals: List[UInt8], vals_start: Int, total: Int) raises -> HuffmanTable:
    """Builds a validated table from `BITS` (16 counts) and `total` symbols at `vals[vals_start:]`."""
    var t = HuffmanTable()
    var sum = 0
    for c in counts:
        sum += c
    if sum > 256 or sum != total:
        raise Error("InvalidHuffmanTable")
    for i in range(total):
        t.values[i] = vals[vals_start + i]
    var code = 0
    var idx = 0
    for ln in range(1, 17):
        var count = counts[ln - 1]
        var limit = 1 << ln
        var end_code = code + count
        if end_code >= limit:
            raise Error("InvalidHuffmanTable")
        t.min_code[ln - 1] = code
        t.max_code[ln - 1] = end_code
        t.val_offset[ln - 1] = idx
        if ln <= LUT_BITS:
            var shift = LUT_BITS - ln
            var span = 1 << shift
            for _ in range(count):
                var sym = Int(t.values[idx])
                var entry = UInt16((ln << 8) | sym)
                var base = code << shift
                for j in range(span):
                    t.lut[base + j] = entry
                code += 1
                idx += 1
        else:
            code = end_code
            idx += count
        code <<= 1
    t.valid = True
    return t^


def lookup_table(tables: List[HuffmanTable], idx: Int, is_ac: Bool) raises:
    """Raises `MissingHuffmanTable` if slot `idx` is undefined."""
    if idx < 0 or idx >= len(tables) or not tables[idx].valid:
        raise err_missing_huffman(is_ac, idx)


struct BitReader[mut: Bool, //, origin: Origin[mut=mut]](Copyable):
    """MSB-first scan bit reader. Borrows the input bytes through a raw pointer (the caller keeps the
    `List` alive and unmodified for the reader's lifetime), like Rust's `&[u8]`."""

    var ptr: Pointer[UInt8, Self.origin]
    var n: Int
    var pos: Int
    var buf: UInt64
    var count: Int
    var marker: Int

    def __init__(out self, ref [Self.origin] data: List[UInt8], start: Int):
        self.ptr = data.unsafe_ptr().unsafe_origin_cast[Self.origin]()
        self.n = len(data)
        self.pos = min(start, len(data))
        self.buf = 0
        self.count = 0
        self.marker = -1

    @always_inline
    def refill(mut self):
        if self.marker >= 0 or self.count > 56:
            return
        # SWAR fast path: take up to 7 bytes at once when no 0xFF lies in the next 8 bytes.
        if self.pos + 8 <= self.n:
            var word = byte_swap(bitcast[DType.uint64, 1](self.ptr.unsafe_load[width=8, alignment=1](self.pos)))
            var has_ff = (~word - UInt64(0x0101010101010101)) & word & UInt64(0x8080808080808080)
            if has_ff == 0:
                var take = (64 - self.count) >> 3
                self.buf |= word >> UInt64(self.count)
                self.count += take * 8
                self.buf &= ~UInt64(0) << UInt64(64 - self.count)
                self.pos += take
                return
        self.refill_slow()

    def refill_slow(mut self):
        var n = self.n
        while self.count <= 56:
            if self.marker >= 0 or self.pos >= n:
                break
            var b = Int(self.ptr.unsafe_load(self.pos))
            self.pos += 1
            if b != 0xFF:
                self.buf |= UInt64(b) << UInt64(56 - self.count)
                self.count += 8
                continue
            # Skip repeated 0xFF fill bytes (T.81 B.1.1.2).
            while True:
                if self.pos >= n:
                    return
                var nxt = Int(self.ptr.unsafe_load(self.pos))
                self.pos += 1
                if nxt == 0x00:
                    self.buf |= UInt64(0xFF) << UInt64(56 - self.count)
                    self.count += 8
                    break
                if nxt != 0xFF:
                    self.marker = nxt
                    return

    @always_inline
    def read_bits(mut self, nbits: Int) raises -> Int:
        if self.count < nbits:
            self.refill()
            if self.count < nbits:
                raise Error("UnexpectedEof")
        var val = Int(self.buf >> UInt64(64 - nbits))
        self.buf <<= UInt64(nbits)
        self.count -= nbits
        return val

    def read_bit(mut self) raises -> Int:
        return self.read_bits(1)

    def receive_extend(mut self, nbits: Int) raises -> Int:
        if nbits == 0:
            return 0
        if nbits > 16:
            raise Error("InvalidHuffmanCode")
        var v = self.read_bits(nbits)
        var vt = 1 << (nbits - 1)
        if v < vt:
            return v + ((-1) << nbits) + 1
        return v

    def consume_restart(mut self, expected_idx: Int) raises:
        var expected = 0xD0 | (expected_idx & 7)
        if self.count >= 8:
            raise err_restart(expected, self.marker)
        self.buf = 0
        self.count = 0
        var found: Int
        if self.marker >= 0:
            found = self.marker
            self.marker = -1
        else:
            found = self.read_next_marker_at_pos()
        if found != expected:
            raise err_restart(expected, found)

    def finish_scan(mut self) -> Tuple[Int, Int]:
        """Returns `(marker or -1, byte offset after marker)`."""
        if self.marker >= 0:
            var m = self.marker
            self.marker = -1
            return (m, self.pos)
        self.buf = 0
        self.count = 0
        var n = self.n
        while self.pos < n:
            if self.ptr.unsafe_load(self.pos) == 0xFF:
                self.pos += 1
                while self.pos < n and self.ptr.unsafe_load(self.pos) == 0xFF:
                    self.pos += 1
                if self.pos >= n:
                    return (-1, n)
                var nxt = Int(self.ptr.unsafe_load(self.pos))
                self.pos += 1
                if nxt != 0x00:
                    return (nxt, self.pos)
            else:
                self.pos += 1
        return (-1, n)

    def read_next_marker_at_pos(mut self) -> Int:
        var n = self.n
        if self.pos >= n or self.ptr.unsafe_load(self.pos) != 0xFF:
            return -1
        self.pos += 1
        while self.pos < n and self.ptr.unsafe_load(self.pos) == 0xFF:
            self.pos += 1
        if self.pos >= n:
            return -1
        var nxt = Int(self.ptr.unsafe_load(self.pos))
        self.pos += 1
        if nxt != 0x00:
            return nxt
        return -1
