# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-deflate/src/inflate.rs and stream.rs (InflateScratch)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 1951 raw DEFLATE decompressor with two-level canonical Huffman tables and strict output caps.

Errors are raised as `Error("<DeflateError variant>")` (e.g. `Error("InvalidDistance")`).
Deviation: the guarded 8-byte-refill fast path is not ported; only the general loop (same results).
`OutOfMemory` is never raised and `OutputLimitExceeded` carries no `needed` payload.
"""

from rune_deflate.huffman import (
    FLAG_SUBTABLE,
    KIND_CODE_LENGTH,
    KIND_LITLEN,
    KIND_DIST,
    HuffmanTable,
)
from rune_deflate.tables import (
    MAX_BITS,
    MAX_CL_BITS,
    MAX_CL_SYMS,
    MAX_DIST_HEADER_SYMS,
    MAX_DIST_SYMS,
    MAX_LITLEN_SYMS,
    END_OF_BLOCK,
    INT_MAX,
    code_len_order,
    len_base,
    len_extra,
    dist_base,
    dist_extra,
    fixed_litlen_lengths,
    fixed_dist_lengths,
)

comptime LITLEN_ROOT_BITS: Int = 10
comptime DIST_ROOT_BITS: Int = 8
comptime CL_ROOT_BITS: Int = 7
comptime DEFAULT_MAX_CONSECUTIVE_EMPTY_BLOCKS: Int = 64
comptime DEFAULT_MAX_WINDOW_BYTES: Int = 32768
comptime NO_LIMIT: Int = -1


@fieldwise_init
struct InflateLimits(Copyable, ImplicitlyCopyable):
    """Safety bounds; `-1` means `None` for the optional caps."""

    var max_output_bytes: Int
    var max_blocks: Int
    var max_consecutive_empty_blocks: Int
    var max_total_empty_blocks: Int
    var max_window_bytes: Int

    @staticmethod
    def new(max_output_bytes: Int) -> InflateLimits:
        return InflateLimits(
            max_output_bytes,
            NO_LIMIT,
            DEFAULT_MAX_CONSECUTIVE_EMPTY_BLOCKS,
            NO_LIMIT,
            DEFAULT_MAX_WINDOW_BYTES,
        )


struct InflateScratch(Copyable):
    var litlen: HuffmanTable
    var dist: HuffmanTable
    var cl: HuffmanTable
    var fixed_litlen: HuffmanTable
    var fixed_dist: HuffmanTable
    var fixed_ready: Bool
    var code_lens: List[UInt8]
    var len_base: List[Int]
    var len_extra: List[Int]
    var dist_base: List[Int]
    var dist_extra: List[Int]
    var order: List[Int]
    var fast_enabled: Bool

    def __init__(out self):
        self.litlen = HuffmanTable()
        self.dist = HuffmanTable()
        self.cl = HuffmanTable()
        self.fixed_litlen = HuffmanTable()
        self.fixed_dist = HuffmanTable()
        self.fixed_ready = False
        self.code_lens = List[UInt8](length=MAX_LITLEN_SYMS + MAX_DIST_HEADER_SYMS, fill=0)
        self.len_base = len_base()
        self.len_extra = len_extra()
        self.dist_base = dist_base()
        self.dist_extra = dist_extra()
        self.order = code_len_order()
        self.fast_enabled = True

    def clear(mut self):
        self.litlen.clear()
        self.dist.clear()
        self.cl.clear()

    def ensure_fixed(mut self) raises:
        if self.fixed_ready:
            return
        var ll = fixed_litlen_lengths()
        var dl = fixed_dist_lengths()
        self.fixed_litlen.build(ll, 0, len(ll), MAX_BITS, 9, KIND_LITLEN)
        self.fixed_dist.build(dl, 0, len(dl), MAX_BITS, 5, KIND_DIST)
        self.fixed_ready = True


struct BitReader(Copyable):
    """Bit state over a borrowed byte list (the list is passed to each method)."""

    var pos: Int
    var buf: UInt64
    var len: Int

    def __init__(out self, start_pos: Int):
        self.pos = start_pos
        self.buf = 0
        self.len = 0

    def refill(mut self, data: List[UInt8]):
        if self.len >= 56:
            return
        var n = len(data)
        while self.len <= 56 and self.pos < n:
            self.buf |= UInt64(data[self.pos]) << UInt64(self.len)
            self.pos += 1
            self.len += 8

    def read_bits(mut self, data: List[UInt8], n: Int) raises -> Int:
        if n == 0:
            return 0
        if self.len < n:
            self.refill(data)
            if self.len < n:
                raise Error("UnexpectedEof")
        var val = Int(self.buf & ((UInt64(1) << UInt64(n)) - 1))
        self.buf >>= UInt64(n)
        self.len -= n
        return val

    def decode(
        mut self, data: List[UInt8], entries: List[UInt32], table_bits: Int
    ) raises -> Int:
        if table_bits == 0:
            raise Error("InvalidHuffmanTree")
        if self.len < MAX_BITS:
            self.refill(data)
            if self.len == 0:
                raise Error("UnexpectedEof")
        var root_idx = Int(self.buf & ((UInt64(1) << UInt64(table_bits)) - 1))
        var entry = entries[root_idx]
        if entry & FLAG_SUBTABLE == 0:
            var bits = Int(entry & 0xFF)
            if bits == 0:
                raise Error("InvalidHuffmanTree")
            if bits > self.len:
                raise Error("UnexpectedEof")
            self.buf >>= UInt64(bits)
            self.len -= bits
            return Int(entry >> 8)
        if self.len < table_bits:
            raise Error("UnexpectedEof")
        var sub_bits = Int(entry & 0xFF)
        var sub_offset = Int((entry & ~FLAG_SUBTABLE) >> 8)
        var sub_idx = Int((self.buf >> UInt64(table_bits)) & ((UInt64(1) << UInt64(sub_bits)) - 1))
        var sub_entry = entries[sub_offset + sub_idx]
        var sub_len = Int(sub_entry & 0xFF)
        if sub_len == 0:
            raise Error("InvalidHuffmanTree")
        var total = table_bits + sub_len
        if total > self.len:
            raise Error("UnexpectedEof")
        self.buf >>= UInt64(total)
        self.len -= total
        return Int(sub_entry >> 8)

    def align_byte(mut self):
        var discard = self.len & 7
        self.buf >>= UInt64(discard)
        self.len -= discard
        self.pos -= self.len >> 3
        self.buf = 0
        self.len = 0


def _read_dynamic_tables(
    data: List[UInt8], mut bits: BitReader, mut scratch: InflateScratch
) raises:
    var header = bits.read_bits(data, 14)
    var hlit = (header & 0x1F) + 257
    var hdist = ((header >> 5) & 0x1F) + 1
    var hclen = ((header >> 10) & 0x0F) + 4
    if hlit > MAX_LITLEN_SYMS or hdist > MAX_DIST_HEADER_SYMS:
        raise Error("InvalidDynamicHeader")

    var cl_lens = List[UInt8](length=MAX_CL_SYMS, fill=0)
    for i in range(hclen):
        cl_lens[scratch.order[i]] = UInt8(bits.read_bits(data, 3))
    scratch.cl.build(cl_lens, 0, MAX_CL_SYMS, MAX_CL_BITS, CL_ROOT_BITS, KIND_CODE_LENGTH)

    var total = hlit + hdist
    var idx = 0
    while idx < total:
        var sym = bits.decode(data, scratch.cl.entries, scratch.cl.table_bits)
        if sym <= 15:
            scratch.code_lens[idx] = UInt8(sym)
            idx += 1
        elif sym == 16:
            if idx == 0:
                raise Error("InvalidDynamicHeader")
            var prev = scratch.code_lens[idx - 1]
            var repeat = bits.read_bits(data, 2) + 3
            if idx + repeat > total:
                raise Error("InvalidDynamicHeader")
            for k in range(repeat):
                scratch.code_lens[idx + k] = prev
            idx += repeat
        elif sym == 17:
            var repeat = bits.read_bits(data, 3) + 3
            if idx + repeat > total:
                raise Error("InvalidDynamicHeader")
            for k in range(repeat):
                scratch.code_lens[idx + k] = 0
            idx += repeat
        elif sym == 18:
            var repeat = bits.read_bits(data, 7) + 11
            if idx + repeat > total:
                raise Error("InvalidDynamicHeader")
            for k in range(repeat):
                scratch.code_lens[idx + k] = 0
            idx += repeat
        else:
            raise Error("InvalidDynamicHeader")

    if scratch.code_lens[END_OF_BLOCK] == 0:
        raise Error("InvalidHuffmanTree")

    scratch.litlen.build(scratch.code_lens, 0, hlit, MAX_BITS, LITLEN_ROOT_BITS, KIND_LITLEN)
    scratch.dist.build(scratch.code_lens, hlit, total, MAX_BITS, DIST_ROOT_BITS, KIND_DIST)


def _check_space(out_len: Int, add: Int, max_output_bytes: Int) raises:
    if out_len + add > max_output_bytes:
        raise Error("OutputLimitExceeded")


def _inflate_stored(
    data: List[UInt8], mut bits: BitReader, mut out: List[UInt8], max_output_bytes: Int
) raises:
    bits.align_byte()
    if bits.pos + 4 > len(data):
        raise Error("UnexpectedEof")
    var length = Int(data[bits.pos]) | (Int(data[bits.pos + 1]) << 8)
    var nlen = Int(data[bits.pos + 2]) | (Int(data[bits.pos + 3]) << 8)
    bits.pos += 4
    if length != (~nlen & 0xFFFF):
        raise Error("InvalidStoredLength")
    if bits.pos + length > len(data):
        raise Error("UnexpectedEof")
    _check_space(len(out), length, max_output_bytes)
    for i in range(length):
        out.append(data[bits.pos + i])
    bits.pos += length


comptime FAST_OUT_MARGIN: Int = 260
comptime FAST_BUDGET: Int = 65536
comptime LITERAL_LIMIT: UInt32 = UInt32(END_OF_BLOCK) << 8


@always_inline
def _load8(data: List[UInt8], pos: Int) -> UInt64:
    var p = data.unsafe_ptr()
    return (
        UInt64(p[unsafe_offset=pos])
        | (UInt64(p[unsafe_offset=pos + 1]) << 8)
        | (UInt64(p[unsafe_offset=pos + 2]) << 16)
        | (UInt64(p[unsafe_offset=pos + 3]) << 24)
        | (UInt64(p[unsafe_offset=pos + 4]) << 32)
        | (UInt64(p[unsafe_offset=pos + 5]) << 40)
        | (UInt64(p[unsafe_offset=pos + 6]) << 48)
        | (UInt64(p[unsafe_offset=pos + 7]) << 56)
    )


def _inflate_huffman_fast(
    data: List[UInt8],
    mut bits: BitReader,
    lit_entries: List[UInt32],
    lit_tb: Int,
    dist_entries: List[UInt32],
    dist_tb: Int,
    mut out: List[UInt8],
    n0: Int,
    out_end: Int,
    out_base: Int,
    max_window: Int,
    scratch: InflateScratch,
    mut eob: Bool,
) raises -> Int:
    """Guarded 64-bit refill loop; `out` must already be sized past `out_end + 259`.

    Returns the logical output length reached; sets `eob` when END_OF_BLOCK was consumed.
    Subtables, empty tables and unterminated tokens are left for the general loop.
    """
    eob = False
    var n = n0
    if lit_tb == 0 or lit_tb > LITLEN_ROOT_BITS or dist_tb > DIST_ROOT_BITS or bits.len >= 64:
        return n
    var lit_mask = (UInt64(1) << UInt64(lit_tb)) - 1
    var dist_mask = UInt64(0) if dist_tb == 0 else (UInt64(1) << UInt64(dist_tb)) - 1
    var lit_p = lit_entries.unsafe_ptr()
    var dist_p = dist_entries.unsafe_ptr()
    var op = out.unsafe_ptr()
    var fast_in_end = len(data) - 8
    var pos = bits.pos
    var buf = bits.buf
    var blen = bits.len

    while pos <= fast_in_end and n <= out_end:
        buf |= _load8(data, pos) << UInt64(blen)
        pos += (63 - blen) >> 3
        blen |= 56

        var entry = lit_p[unsafe_offset=Int(buf & lit_mask)]
        var nb = Int(entry & 0xFF)
        if entry < LITERAL_LIMIT and nb != 0:
            var b0 = UInt8(entry >> 8)
            buf >>= UInt64(nb)
            blen -= nb
            entry = lit_p[unsafe_offset=Int(buf & lit_mask)]
            nb = Int(entry & 0xFF)
            if entry < LITERAL_LIMIT and nb != 0:
                op[unsafe_offset=n] = b0
                op[unsafe_offset=n + 1] = UInt8(entry >> 8)
                n += 2
                buf >>= UInt64(nb)
                blen -= nb
                continue
            op[unsafe_offset=n] = b0
            n += 1

        if entry & FLAG_SUBTABLE != 0 or nb == 0:
            break
        var sym = Int(entry >> 8)
        if sym == END_OF_BLOCK:
            buf >>= UInt64(nb)
            blen -= nb
            eob = True
            break
        if sym > 285:
            raise Error("InvalidSymbol")

        var tok_buf = buf
        var tok_blen = blen
        buf >>= UInt64(nb)
        blen -= nb
        var lidx = sym - 257
        var lextra = scratch.len_extra[lidx]
        var length = scratch.len_base[lidx] + Int(buf & ((UInt64(1) << UInt64(lextra)) - 1))
        buf >>= UInt64(lextra)
        blen -= lextra

        if dist_tb == 0:
            buf = tok_buf
            blen = tok_blen
            break
        var dentry = dist_p[unsafe_offset=Int(buf & dist_mask)]
        var dbits = Int(dentry & 0xFF)
        if dentry & FLAG_SUBTABLE != 0 or dbits == 0:
            buf = tok_buf
            blen = tok_blen
            break
        var dsym = Int(dentry >> 8)
        if dsym >= MAX_DIST_SYMS:
            raise Error("InvalidSymbol")
        buf >>= UInt64(dbits)
        blen -= dbits
        var dextra = scratch.dist_extra[dsym]
        var dist = scratch.dist_base[dsym] + Int(buf & ((UInt64(1) << UInt64(dextra)) - 1))
        buf >>= UInt64(dextra)
        blen -= dextra

        if dist == 0 or dist > min(n - out_base, max_window):
            raise Error("InvalidDistance")
        var src = n - dist
        for i in range(length):
            op[unsafe_offset=n + i] = op[unsafe_offset=src + i]
        n += length

    bits.pos = pos
    bits.buf = buf & ((UInt64(1) << UInt64(blen)) - 1)
    bits.len = blen
    return n


def _inflate_huffman(
    data: List[UInt8],
    mut bits: BitReader,
    lit: HuffmanTable,
    dist_table: HuffmanTable,
    mut out: List[UInt8],
    out_base: Int,
    limits: InflateLimits,
    scratch: InflateScratch,
    fast_enabled: Bool,
) raises:
    var max_output_bytes = limits.max_output_bytes
    var use_fast = len(data) >= 8 and fast_enabled
    while True:
        if use_fast and bits.pos <= len(data) - 8:
            var budget = min(max_output_bytes - len(out), FAST_BUDGET)
            if budget >= FAST_OUT_MARGIN:
                var n0 = len(out)
                out.resize(n0 + budget, 0)
                var eob = False
                var n: Int
                try:
                    n = _inflate_huffman_fast(
                        data, bits, lit.entries, lit.table_bits, dist_table.entries,
                        dist_table.table_bits, out, n0, n0 + budget - FAST_OUT_MARGIN,
                        out_base, limits.max_window_bytes, scratch, eob,
                    )
                except e:
                    out.shrink(n0)
                    raise e^
                out.shrink(n)
                if eob:
                    return
        if bits.len < 48:
            bits.refill(data)
        var sym = bits.decode(data, lit.entries, lit.table_bits)
        if sym < END_OF_BLOCK:
            _check_space(len(out), 1, max_output_bytes)
            out.append(UInt8(sym))
            continue
        if sym == END_OF_BLOCK:
            return
        if sym > 285:
            raise Error("InvalidSymbol")

        var lidx = sym - 257
        var length = scratch.len_base[lidx] + bits.read_bits(data, scratch.len_extra[lidx])

        var dsym = bits.decode(data, dist_table.entries, dist_table.table_bits)
        if dsym >= MAX_DIST_SYMS:
            raise Error("InvalidSymbol")
        var dist = scratch.dist_base[dsym] + bits.read_bits(data, scratch.dist_extra[dsym])

        var max_dist = min(len(out) - out_base, limits.max_window_bytes)
        if dist == 0 or dist > max_dist:
            raise Error("InvalidDistance")

        _check_space(len(out), length, max_output_bytes)
        var start = len(out) - dist
        for i in range(length):
            out.append(out[start + i])


def inflate_raw_stream_with_limits(
    src: List[UInt8],
    start_pos: Int,
    mut out: List[UInt8],
    limits: InflateLimits,
    mut scratch: InflateScratch,
) raises -> Int:
    """Inflates a raw DEFLATE stream at `src[start_pos:]`, appending to `out`.

    Returns the byte offset following the byte-aligned end of the stream.
    """
    if start_pos > len(src):
        raise Error("UnexpectedEof")
    if len(out) > limits.max_output_bytes:
        raise Error("OutputLimitExceeded")
    var out_base = len(out)
    var bits = BitReader(start_pos)
    var blocks = 0
    var empty_blocks = 0
    var total_empty_blocks = 0

    while True:
        var header = bits.read_bits(src, 3)
        var bfinal = header & 1
        var btype = header >> 1
        var before_len = len(out)

        if btype == 0:
            _inflate_stored(src, bits, out, limits.max_output_bytes)
        elif btype == 1:
            scratch.ensure_fixed()
            _inflate_huffman(src, bits, scratch.fixed_litlen, scratch.fixed_dist, out, out_base, limits, scratch, scratch.fast_enabled)
        elif btype == 2:
            _read_dynamic_tables(src, bits, scratch)
            _inflate_huffman(src, bits, scratch.litlen, scratch.dist, out, out_base, limits, scratch, scratch.fast_enabled)
        else:
            raise Error("InvalidBlockType")

        blocks += 1
        if limits.max_blocks != NO_LIMIT and blocks > limits.max_blocks:
            raise Error("TooManyBlocks")
        if len(out) == before_len:
            empty_blocks += 1
            if (
                limits.max_consecutive_empty_blocks != NO_LIMIT
                and empty_blocks > limits.max_consecutive_empty_blocks
            ):
                raise Error("TooManyBlocks")
            total_empty_blocks += 1
            if (
                limits.max_total_empty_blocks != NO_LIMIT
                and total_empty_blocks > limits.max_total_empty_blocks
            ):
                raise Error("TooManyBlocks")
        else:
            empty_blocks = 0
        if bfinal != 0:
            break

    bits.align_byte()
    return bits.pos


def inflate_raw_stream(
    src: List[UInt8], start_pos: Int, mut out: List[UInt8], max_output_bytes: Int
) raises -> Int:
    var scratch = InflateScratch()
    return inflate_raw_stream_with_limits(
        src, start_pos, out, InflateLimits.new(max_output_bytes), scratch
    )


def decompress_raw_limit(src: List[UInt8], max_output_bytes: Int) raises -> List[UInt8]:
    var out = List[UInt8]()
    _ = inflate_raw_stream(src, 0, out, max_output_bytes)
    return out^


def decompress_raw(src: List[UInt8]) raises -> List[UInt8]:
    return decompress_raw_limit(src, INT_MAX)
