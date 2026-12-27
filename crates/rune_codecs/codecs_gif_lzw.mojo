# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-codecs/src/gif/lzw.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Variable-width GIF LZW decoder (2..=12 bits, LSB-first, deferred clear code).

Deviation: Rust's `PixelBatch` and `FramePixelSink` types are folded into the decoder (the output
is written straight from the dictionary chain). Observable results (pixels, error kinds and their
order) are the same.
"""

from rune_codecs.codecs_png_filter import Ptr, rptr

comptime MAX_CODES: Int = 4096
comptime MAX_CODE_BITS: Int = 12
comptime NO_PREFIX: UInt16 = 65535
comptime LZW_STATE_BYTES: Int = 28672
"""Rust `size_of::<LzwState>()`: 4096 * (2 + 1 + 1 + 2 + 1)."""

comptime P16 = Pointer[UInt16, MutAnyOrigin]


@always_inline
def rptr16(l: List[UInt16]) -> P16:
    return l.unsafe_ptr().unsafe_mut_cast[True]().unsafe_origin_cast[MutAnyOrigin]()


struct LzwState(Copyable):
    var prefix: List[UInt16]
    var suffix: List[UInt8]
    var first: List[UInt8]
    var length: List[UInt16]
    var stack: List[UInt8]

    def __init__(out self):
        self.prefix = List[UInt16](length=MAX_CODES, fill=NO_PREFIX)
        self.suffix = List[UInt8](length=MAX_CODES, fill=0)
        self.first = List[UInt8](length=MAX_CODES, fill=0)
        self.length = List[UInt16](length=MAX_CODES, fill=0)
        self.stack = List[UInt8](length=MAX_CODES, fill=0)


struct BitReader(Copyable):
    var pos: Int
    var block_end: Int
    var terminated: Bool
    var bit_buf: UInt64
    var bit_count: Int

    def __init__(out self, pos: Int):
        self.pos = pos
        self.block_end = pos
        self.terminated = False
        self.bit_buf = 0
        self.bit_count = 0

    def next_byte(mut self, bytes: List[UInt8]) raises -> Int:
        """The next payload byte, or `-1` after the terminator."""
        if self.pos == self.block_end:
            if self.terminated:
                return -1
            if self.pos >= len(bytes):
                raise Error("UnexpectedEof")
            var n = Int(bytes[self.pos])
            self.pos += 1
            if n == 0:
                self.terminated = True
                self.block_end = self.pos
                return -1
            var end = self.pos + n
            if end > len(bytes):
                raise Error("UnexpectedEof")
            self.block_end = end
        var b = Int(bytes[self.pos])
        self.pos += 1
        return b

    @always_inline
    def read_bits(mut self, bytes: List[UInt8], n: Int) raises -> Int:
        """The next `n`-bit code, or `-1` when the sub-block stream ended."""
        while self.bit_count < n:
            # Fast path: whole bytes straight from the active sub-block.
            if self.pos + 8 <= self.block_end:
                var p = bytes.unsafe_ptr()
                var taken = ((64 - self.bit_count) >> 3) << 3
                var word = UInt64(0)
                for k in range(8):
                    word |= UInt64(p.unsafe_load(self.pos + k)) << UInt64(k * 8)
                var mask = (~UInt64(0)) >> UInt64(64 - taken)
                self.bit_buf |= (word & mask) << UInt64(self.bit_count)
                self.pos += taken >> 3
                self.bit_count += taken
                break
            var b = self.next_byte(bytes)
            if b < 0:
                return -1
            self.bit_buf |= UInt64(b) << UInt64(self.bit_count)
            self.bit_count += 8
        var code = Int(self.bit_buf & ((UInt64(1) << UInt64(n)) - 1))
        self.bit_buf >>= UInt64(n)
        self.bit_count -= n
        return code

    def drain(mut self, bytes: List[UInt8]) raises -> Int:
        self.pos = self.block_end
        while not self.terminated:
            if self.pos >= len(bytes):
                raise Error("UnexpectedEof")
            var n = Int(bytes[self.pos])
            self.pos += 1
            if n == 0:
                self.terminated = True
                break
            var end = self.pos + n
            if end > len(bytes):
                raise Error("UnexpectedEof")
            self.pos = end
        return self.pos


@always_inline
def interlace_start(pass_: Int) -> Int:
    if pass_ == 0:
        return 0
    if pass_ == 1:
        return 4
    if pass_ == 2:
        return 2
    return 1


@always_inline
def interlace_step(pass_: Int) -> Int:
    if pass_ < 2:
        return 8
    if pass_ == 2:
        return 4
    return 2


struct FrameSink(Copyable):
    """Index-to-RGBA8 sink; `interlaced` frames scatter through the four GIF passes."""

    var interlaced: Bool
    var width: Int
    var height: Int
    var remaining: Int
    var wpos: Int
    var x: Int
    var y: Int
    var pass_: Int

    def __init__(out self, interlaced: Bool, width: Int, height: Int):
        self.interlaced = interlaced
        self.width = width
        self.height = height
        self.remaining = width * height
        self.wpos = 0
        self.x = 0
        self.y = 0
        self.pass_ = 0

    @always_inline
    def push_one(mut self, dst: Ptr, lut: Ptr, idx: Int):
        var l = lut.unsafe_load[width=4](idx * 4)
        if self.interlaced:
            dst.unsafe_store((self.y * self.width + self.x) * 4, l)
            self.x += 1
            if self.x == self.width:
                self.x = 0
                self._advance_row()
        else:
            dst.unsafe_store(self.wpos, l)
            self.wpos += 4
        self.remaining -= 1

    def _advance_row(mut self):
        self.y += interlace_step(self.pass_)
        while self.y >= self.height:
            self.pass_ += 1
            if self.pass_ >= 4:
                return
            self.y = interlace_start(self.pass_)


def lzw_decode_into(
    mut st: LzwState,
    bytes: List[UInt8],
    start_pos: Int,
    min_code_size: Int,
    mut sink: FrameSink,
    mut out: List[UInt8],
    lut: List[UInt8],
) raises -> Int:
    """Decodes one GIF image's LZW sub-block stream into `out`, drains the remaining sub-blocks,
    and returns the byte offset after the `0x00` terminator.

    `out` must already hold `width * height * 4` bytes. Exact pixel count is enforced:
    `UnexpectedEof` when fewer pixels are decoded, `TrailingData` when a code overflows."""
    if min_code_size < 2 or min_code_size > 8:
        raise Error("InvalidLzwCode")
    var reader = BitReader(start_pos)
    var prefix = rptr16(st.prefix)
    var suffix = rptr(st.suffix)
    var first = rptr(st.first)
    var length = rptr16(st.length)
    var stack = rptr(st.stack)
    var op = rptr(out)
    var lp = rptr(lut)

    var clear_code = 1 << min_code_size
    var eoi_code = clear_code + 1
    var init_code_size = min_code_size + 1
    for i in range(clear_code):
        prefix[unsafe_offset=i] = NO_PREFIX
        suffix[unsafe_offset=i] = UInt8(i)
        first[unsafe_offset=i] = UInt8(i)
        length[unsafe_offset=i] = 1

    var code_size = init_code_size
    var next_code = eoi_code + 1
    var prev_code = -1

    while True:
        var code = reader.read_bits(bytes, code_size)
        if code < 0:
            if sink.remaining == 0:
                break
            raise Error("UnexpectedEof")
        if code == clear_code:
            code_size = init_code_size
            next_code = eoi_code + 1
            prev_code = -1
            continue
        if code == eoi_code:
            break
        if code < next_code:
            var f = first[unsafe_offset=code]
            if code < clear_code:
                if sink.remaining == 0:
                    raise Error("TrailingData")
                sink.push_one(op, lp, Int(f))
            else:
                _push_code(code, sink, op, lp, prefix, suffix, length, stack)
            if prev_code >= 0:
                if next_code < MAX_CODES:
                    next_code = _insert(
                        prev_code, f, next_code, prefix, suffix, first, length
                    )
                    if next_code == (1 << code_size) and code_size < MAX_CODE_BITS:
                        code_size += 1
            prev_code = code
        elif code == next_code and next_code < MAX_CODES:
            if prev_code < 0:
                raise Error("InvalidLzwCode")
            var f = first[unsafe_offset=prev_code]
            if prev_code < clear_code:
                if sink.remaining == 0:
                    raise Error("TrailingData")
                sink.push_one(op, lp, Int(f))
            else:
                _push_code(prev_code, sink, op, lp, prefix, suffix, length, stack)
            if sink.remaining == 0:
                raise Error("TrailingData")
            sink.push_one(op, lp, Int(f))
            next_code = _insert(prev_code, f, next_code, prefix, suffix, first, length)
            if next_code == (1 << code_size) and code_size < MAX_CODE_BITS:
                code_size += 1
            prev_code = code
        else:
            raise Error("InvalidLzwCode")
    if sink.remaining != 0:
        raise Error("UnexpectedEof")
    return reader.drain(bytes)


@always_inline
def _insert(
    prev: Int,
    suffix_byte: UInt8,
    next_code: Int,
    prefix: P16,
    suffix: Ptr,
    first: Ptr,
    length: P16,
) raises -> Int:
    var new_len = Int(length[unsafe_offset=prev]) + 1
    if new_len > MAX_CODES:
        raise Error("InvalidLzwCode")
    prefix[unsafe_offset=next_code] = UInt16(prev)
    suffix[unsafe_offset=next_code] = suffix_byte
    first[unsafe_offset=next_code] = first[unsafe_offset=prev]
    length[unsafe_offset=next_code] = UInt16(new_len)
    return next_code + 1


@always_inline
def _push_code(
    code: Int,
    mut sink: FrameSink,
    op: Ptr,
    lp: Ptr,
    prefix: P16,
    suffix: Ptr,
    length: P16,
    stack: Ptr,
) raises:
    """Expands `code` (`clear_code < code < next_code`) into the sink."""
    var n = Int(length[unsafe_offset=code])
    if n == 0 or n > MAX_CODES:
        raise Error("InvalidLzwCode")
    if n > sink.remaining:
        if sink.interlaced:
            # Interlaced frames keep the accepted prefix, like the Rust sink.
            var c = code
            var k = n - 1
            while k >= 0:
                stack[unsafe_offset=k] = suffix[unsafe_offset=c]
                c = Int(prefix[unsafe_offset=c])
                k -= 1
            var take = sink.remaining
            for i in range(take):
                sink.push_one(op, lp, Int(stack[unsafe_offset=i]))
        raise Error("TrailingData")
    if not sink.interlaced:
        var cur = code
        var k = n - 1
        var base = sink.wpos
        while k >= 0:
            var idx = Int(suffix[unsafe_offset=cur])
            op.unsafe_store(base + k * 4, lp.unsafe_load[width=4](idx * 4))
            cur = Int(prefix[unsafe_offset=cur])
            k -= 1
        sink.wpos += n * 4
        sink.remaining -= n
        return
    var cur = code
    var k = n - 1
    while k >= 0:
        stack[unsafe_offset=k] = suffix[unsafe_offset=cur]
        cur = Int(prefix[unsafe_offset=cur])
        k -= 1
    for i in range(n):
        sink.push_one(op, lp, Int(stack[unsafe_offset=i]))
