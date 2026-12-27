# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-brotli/src/bit.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""LSB-first 64-bit bitstream reader with strict zero-padding checks.

Invariant: valid bits occupy indices `0..len` of `buf`; all bits at indices `>= len` are zero.
The reader borrows the input bytes by raw pointer: the caller must keep the input `List` alive.
"""


struct BitReader(Movable):
    var data: Pointer[UInt8, ImmUntrackedOrigin]
    var n: Int
    var pos: Int
    var buf: UInt64
    var len: Int

    def __init__(out self, data: List[UInt8]):
        self.data = data.unsafe_ptr().unsafe_origin_cast[ImmUntrackedOrigin]()
        self.n = len(data)
        self.pos = 0
        self.buf = 0
        self.len = 0

    @always_inline
    def available(self) -> Int:
        return self.len

    @always_inline
    def peek_raw(self) -> UInt64:
        return self.buf

    @always_inline
    def drop_bits(mut self, n: Int):
        self.buf >>= UInt64(n)
        self.len -= n

    @always_inline
    def refill(mut self):
        """Refills `buf` to at least 57 valid bits whenever enough input bytes remain."""
        if self.len > 56:
            return
        if self.pos + 8 <= self.n:
            var chunk = self.data.unsafe_offset(self.pos).unsafe_bitcast[UInt64]().unsafe_load[alignment=1]()
            var taken_bits = (64 - self.len) & ~7
            self.buf |= chunk << UInt64(self.len)
            self.pos += taken_bits >> 3
            self.len += taken_bits
            self.buf &= (~UInt64(0)) >> UInt64(64 - self.len)
            return
        self.refill_slow()

    @no_inline
    def refill_slow(mut self):
        while self.len <= 56 and self.pos < self.n:
            self.buf |= UInt64(self.data[unsafe_offset=self.pos]) << UInt64(self.len)
            self.pos += 1
            self.len += 8

    @always_inline
    def read_bits(mut self, n: Int) raises -> Int:
        """Reads `n` (0..=24) bits LSB-first."""
        if n == 0:
            return 0
        if self.len < n:
            self.refill()
            if self.len < n:
                raise Error("UnexpectedEof")
        var val = Int(self.buf & ((UInt64(1) << UInt64(n)) - 1))
        self.buf >>= UInt64(n)
        self.len -= n
        return val

    def decode_var_len_uint8(mut self) raises -> Int:
        """RFC 7932 section 9.2 `VarLenUint8` in 0..=255."""
        if self.read_bits(1) == 0:
            return 0
        var nbits = self.read_bits(3)
        if nbits == 0:
            return 1
        var extra = self.read_bits(nbits)
        return (1 << nbits) + extra

    @always_inline
    def align_byte(mut self) raises:
        """Advances to the next byte boundary and rejects any non-zero padding bits."""
        var pad = self.len & 7
        if pad != 0:
            if (self.buf & ((UInt64(1) << UInt64(pad)) - 1)) != 0:
                raise Error("InvalidPadding")
            self.buf >>= UInt64(pad)
            self.len -= pad

    @always_inline
    def byte_pos(self) -> Int:
        return self.pos - (self.len >> 3)

    @always_inline
    def bit_pos(self) -> Int:
        return self.pos * 8 - self.len

    @always_inline
    def remaining_bytes(self) -> Int:
        return (self.n - self.pos) + (self.len >> 3)

    def read_aligned_slice(mut self, n: Int) raises -> Int:
        """Consumes `n` bytes from the byte-aligned position; returns the start offset."""
        if self.remaining_bytes() < n:
            raise Error("UnexpectedEof")
        var start = self.byte_pos()
        self.pos = start + n
        self.buf = 0
        self.len = 0
        return start
