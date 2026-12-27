# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-deflate/src/inflate_stream.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Incremental, pull-based zlib (or raw) inflater with a fixed-size sliding window.

`State` enum payloads are flattened into `st` (state code) plus scalar slots `a..f`.
Errors are raised as `Error("<DeflateError variant>")` and latched.
"""

from rune_deflate.checksum import Adler32
from rune_deflate.huffman import FLAG_SUBTABLE, KIND_CODE_LENGTH, KIND_LITLEN, KIND_DIST
from rune_deflate.inflate import (
    InflateScratch,
    LITLEN_ROOT_BITS,
    DIST_ROOT_BITS,
    CL_ROOT_BITS,
    DEFAULT_MAX_CONSECUTIVE_EMPTY_BLOCKS,
)
from rune_deflate.tables import (
    INT_MAX,
    MAX_BITS,
    MAX_CL_BITS,
    MAX_CL_SYMS,
    MAX_DIST_HEADER_SYMS,
    MAX_DIST_SYMS,
    MAX_LITLEN_SYMS,
    END_OF_BLOCK,
)

comptime WINDOW_SIZE: Int = 32768

comptime S_ZLIB_HEADER: Int = 0
comptime S_BLOCK_HEADER: Int = 1
comptime S_STORED_HEADER: Int = 2
comptime S_STORED_BODY: Int = 3
comptime S_DYN_COUNTS: Int = 4
comptime S_DYN_CL_LENS: Int = 5
comptime S_DYN_CODE_LENS: Int = 6
comptime S_DYN_REPEAT: Int = 7
comptime S_HUFF_SYM: Int = 8
comptime S_PENDING_LIT: Int = 9
comptime S_HUFF_LEN_EXTRA: Int = 10
comptime S_HUFF_DIST_SYM: Int = 11
comptime S_HUFF_DIST_EXTRA: Int = 12
comptime S_HUFF_COPY: Int = 13
comptime S_ZLIB_TRAILER: Int = 14
comptime S_DONE: Int = 15
comptime S_FAILED: Int = 16


@fieldwise_init
struct InflateProgress(Copyable, ImplicitlyCopyable):
    var consumed: Int
    var written: Int
    var done: Bool


comptime FAST_IN_MARGIN: Int = 16
comptime FAST_OUT_MARGIN: Int = 258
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


def inflate_huffman_fast(
    mut bits: Bits,
    lit_entries: List[UInt32],
    lit_tb: Int,
    dist_entries: List[UInt32],
    dist_tb: Int,
    window: List[UInt8],
    win_pos: Int,
    prev_hist: Int,
    input: List[UInt8],
    in_start: Int,
    in_end: Int,
    mut out: List[UInt8],
    out_start: Int,
    out_len: Int,
    len_base: List[Int],
    len_extra: List[Int],
    dist_base: List[Int],
    dist_extra: List[Int],
    mut consumed: Int,
    mut written: Int,
    mut eob: Bool,
):
    """Guarded 64-bit fast Huffman and window-copy loop (port of `inflate_huffman_fast`)."""
    consumed = 0
    written = 0
    eob = False
    if lit_tb == 0 or lit_tb > LITLEN_ROOT_BITS or dist_tb > DIST_ROOT_BITS or bits.len >= 64:
        return
    var lit_mask = (UInt64(1) << UInt64(lit_tb)) - 1
    var dist_mask = UInt64(0) if dist_tb == 0 else (UInt64(1) << UInt64(dist_tb)) - 1
    var lit_p = lit_entries.unsafe_ptr()
    var dist_p = dist_entries.unsafe_ptr()
    var op = out.unsafe_ptr()
    var win_p = window.unsafe_ptr()
    var wmask = len(window) - 1
    var fast_in_end = in_end - FAST_IN_MARGIN
    var fast_out_end = out_start + out_len - FAST_OUT_MARGIN
    var pos = in_start
    var o = out_start
    var buf = bits.buf
    var blen = bits.len

    while pos <= fast_in_end and o <= fast_out_end:
        buf |= _load8(input, pos) << UInt64(blen)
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
                op[unsafe_offset=o] = b0
                op[unsafe_offset=o + 1] = UInt8(entry >> 8)
                o += 2
                buf >>= UInt64(nb)
                blen -= nb
                continue
            op[unsafe_offset=o] = b0
            o += 1
            if o > fast_out_end:
                break

        if entry & FLAG_SUBTABLE != 0 or nb == 0:
            break
        var sym = Int(entry >> 8)
        if sym == END_OF_BLOCK:
            buf >>= UInt64(nb)
            blen -= nb
            eob = True
            break
        if sym > 285 or dist_tb == 0:
            break

        var tok_buf = buf
        var tok_blen = blen
        buf >>= UInt64(nb)
        blen -= nb
        var lidx = sym - 257
        var lextra = len_extra[lidx]
        var length = len_base[lidx] + Int(buf & ((UInt64(1) << UInt64(lextra)) - 1))
        buf >>= UInt64(lextra)
        blen -= lextra

        var dentry = dist_p[unsafe_offset=Int(buf & dist_mask)]
        var dbits = Int(dentry & 0xFF)
        var dsym = Int(dentry >> 8)
        if dentry & FLAG_SUBTABLE != 0 or dbits == 0 or dsym >= MAX_DIST_SYMS:
            buf = tok_buf
            blen = tok_blen
            break
        buf >>= UInt64(dbits)
        blen -= dbits
        var dextra = dist_extra[dsym]
        var dist = dist_base[dsym] + Int(buf & ((UInt64(1) << UInt64(dextra)) - 1))
        buf >>= UInt64(dextra)
        blen -= dextra

        var rel = o - out_start
        if dist == 0 or dist > min(prev_hist + rel, len(window)):
            buf = tok_buf
            blen = tok_blen
            break
        if dist <= rel:
            for i in range(length):
                op[unsafe_offset=o + i] = op[unsafe_offset=o + i - dist]
        else:
            var back = dist - rel
            var from_win = min(back, length)
            var src = (win_pos - back + len(window)) & wmask
            for i in range(from_win):
                op[unsafe_offset=o + i] = win_p[unsafe_offset=(src + i) & wmask]
            for i in range(from_win, length):
                op[unsafe_offset=o + i] = op[unsafe_offset=o + i - dist]
        o += length

    bits.buf = buf & ((UInt64(1) << UInt64(blen)) - 1)
    bits.len = blen
    consumed = pos - in_start
    written = o - out_start


struct Bits(Copyable):
    var buf: UInt64
    var len: Int

    def __init__(out self):
        self.buf = 0
        self.len = 0

    def refill_bits(mut self, input: List[UInt8], in_end: Int, mut in_pos: Int):
        if self.len >= 56:
            return
        if in_end - in_pos >= 8:
            var consumed = (63 - self.len) >> 3
            for i in range(consumed):
                self.buf |= UInt64(input[in_pos + i]) << UInt64(self.len + 8 * i)
            in_pos += consumed
            self.len += consumed * 8
        else:
            while self.len <= 56 and in_pos < in_end:
                self.buf |= UInt64(input[in_pos]) << UInt64(self.len)
                in_pos += 1
                self.len += 8


    def try_read_bits(mut self, n: Int, input: List[UInt8], in_end: Int, mut in_pos: Int) -> Int:
        """Returns the `n`-bit value, or `-1` when not enough input is available."""
        if n == 0:
            return 0
        if self.len < n:
            self.refill_bits(input, in_end, in_pos)
            if self.len < n:
                return -1
        var val = Int(self.buf & ((UInt64(1) << UInt64(n)) - 1))
        self.buf >>= UInt64(n)
        self.len -= n
        return val


    def try_decode(
        mut self,
        entries: List[UInt32],
        tb: Int,
        input: List[UInt8],
        in_end: Int,
        mut in_pos: Int,
    ) raises -> Int:
        """Decodes one symbol; `-1` means more input is needed."""
        if tb == 0:
            raise Error("InvalidHuffmanTree")
        if self.len < MAX_BITS:
            self.refill_bits(input, in_end, in_pos)
            if self.len == 0:
                return -1
        var entry = entries[Int(self.buf & ((UInt64(1) << UInt64(tb)) - 1))]
        var leaf: UInt32
        var base: Int
        var need: Int
        if entry & FLAG_SUBTABLE == 0:
            leaf = entry
            base = 0
            need = tb
        else:
            if self.len < tb:
                return -1
            var sub_bits = Int(entry & 0xFF)
            var sub_off = Int((entry & ~FLAG_SUBTABLE) >> 8)
            var idx = Int((self.buf >> UInt64(tb)) & ((UInt64(1) << UInt64(sub_bits)) - 1))
            leaf = entries[sub_off + idx]
            base = tb
            need = tb + sub_bits
        var bits = Int(leaf & 0xFF)
        if bits == 0:
            if self.len < need:
                return -1
            raise Error("InvalidHuffmanTree")
        var total = base + bits
        if total > self.len:
            return -1
        self.buf >>= UInt64(total)
        self.len -= total
        return Int(leaf >> 8)



struct ZlibInflater(Copyable):
    var st: Int
    var fixed: Bool
    var a: Int
    var b: Int
    var c: Int
    var d: Int
    var e: Int
    var f: Int
    var err: String
    var bits: Bits
    var tmp: List[UInt8]
    var tmp_len: Int
    var raw_mode: Bool
    var bfinal: Bool
    var block_emitted: Bool
    var empty_blocks: Int
    var max_output_bytes: Int
    var total_out: Int
    var member_start: Int
    var window: List[UInt8]
    var window_size: Int
    var window_mask: Int
    var win_pos: Int
    var adler: Adler32
    var scratch: InflateScratch
    var cl_lens: List[UInt8]
    var fast_enabled: Bool

    def __init__(out self, max_output_bytes: Int = INT_MAX):
        self.st = S_ZLIB_HEADER
        self.fixed = False
        self.a = 0
        self.b = 0
        self.c = 0
        self.d = 0
        self.e = 0
        self.f = 0
        self.err = String()
        self.bits = Bits()
        self.tmp = List[UInt8](length=4, fill=0)
        self.tmp_len = 0
        self.raw_mode = False
        self.bfinal = False
        self.block_emitted = False
        self.empty_blocks = 0
        self.max_output_bytes = max_output_bytes
        self.total_out = 0
        self.member_start = 0
        self.window = List[UInt8]()
        self.window_size = 0
        self.window_mask = 0
        self.win_pos = 0
        self.adler = Adler32()
        self.scratch = InflateScratch()
        self.cl_lens = List[UInt8](length=MAX_CL_SYMS, fill=0)
        self.fast_enabled = True

    @staticmethod
    def new_raw_with_limit(max_output_bytes: Int) -> ZlibInflater:
        var inf = ZlibInflater(max_output_bytes)
        inf.st = S_BLOCK_HEADER
        inf.raw_mode = True
        return inf^

    def reset_raw_member(mut self):
        self.st = S_BLOCK_HEADER
        self.bits.buf = 0
        self.bits.len = 0
        self.tmp_len = 0
        self.bfinal = False
        self.block_emitted = False
        self.empty_blocks = 0
        self.member_start = self.total_out
        self.win_pos = 0
        self.raw_mode = True

    def pop_buffered_byte(mut self) -> Int:
        """Returns a whole buffered byte, or `-1` if fewer than 8 bits are buffered."""
        if self.bits.len < 8:
            return -1
        var b = Int(self.bits.buf & 0xFF)
        self.bits.buf >>= 8
        self.bits.len -= 8
        return b

    def init_window(mut self, window_size: Int):
        self.window = List[UInt8](length=window_size, fill=0)
        self.window_size = window_size
        self.window_mask = window_size - 1
        self.win_pos = 0

    def is_done(self) -> Bool:
        return self.st == S_DONE

    def buffered_input(self) -> Int:
        return self.bits.len >> 3

    def decompress(
        mut self,
        input: List[UInt8],
        in_start: Int,
        in_end: Int,
        mut out: List[UInt8],
        out_start: Int,
        out_end: Int,
    ) raises -> InflateProgress:
        """Feeds `input[in_start:in_end]`, writes up to `out_end - out_start` bytes into `out`."""
        if self.st == S_FAILED:
            raise Error(self.err)
        var in_pos = in_start
        var out_pos = out_start
        var adler_pos = out_start
        try:
            self.step_loop(input, in_end, out, out_end, in_pos, out_pos, adler_pos)
        except e:
            self.st = S_FAILED
            self.err = String(e)
            raise e^
        if not self.raw_mode and adler_pos < out_pos:
            self.adler.update(out, adler_pos, out_pos)
        return InflateProgress(in_pos - in_start, out_pos - out_start, self.is_done())

    def step_loop(
        mut self,
        input: List[UInt8],
        in_end: Int,
        mut out: List[UInt8],
        out_end: Int,
        mut in_pos: Int,
        mut out_pos: Int,
        mut adler_pos: Int,
    ) raises:
        while True:
            var st = self.st
            if st == S_ZLIB_HEADER:
                if not self.fill_tmp(2, input, in_end, in_pos):
                    return
                var cmf = Int(self.tmp[0])
                var flg = Int(self.tmp[1])
                var cm = cmf & 0x0F
                var cinfo = cmf >> 4
                if cm != 8 or cinfo > 7 or ((cmf << 8) | flg) % 31 != 0:
                    raise Error("InvalidHeader")
                if flg & 0x20 != 0:
                    raise Error("UnsupportedPresetDict")
                self.init_window(1 << (cinfo + 8))
                self.tmp_len = 0
                self.st = S_BLOCK_HEADER
            elif st == S_BLOCK_HEADER:
                var hdr = self.bits.try_read_bits(3, input, in_end, in_pos)
                if hdr < 0:
                    return
                var next: Int
                var next_fixed = False
                var kind = hdr >> 1
                if kind == 0:
                    next = S_STORED_HEADER
                elif kind == 1:
                    next = S_HUFF_SYM
                    next_fixed = True
                elif kind == 2:
                    next = S_DYN_COUNTS
                else:
                    raise Error("InvalidBlockType")
                if self.window_size == 0:
                    self.init_window(WINDOW_SIZE)
                self.bfinal = (hdr & 1) != 0
                self.block_emitted = False
                if next == S_STORED_HEADER:
                    self.align_byte()
                    self.tmp_len = 0
                self.fixed = next_fixed
                self.st = next
            elif st == S_STORED_HEADER:
                if not self.fill_tmp(4, input, in_end, in_pos):
                    return
                var length = Int(self.tmp[0]) | (Int(self.tmp[1]) << 8)
                var nlen = Int(self.tmp[2]) | (Int(self.tmp[3]) << 8)
                if length != (~nlen & 0xFFFF):
                    raise Error("InvalidStoredLength")
                self.tmp_len = 0
                if length == 0:
                    self.finish_block()
                else:
                    self.check_emit(length)
                    self.a = length
                    self.st = S_STORED_BODY
            elif st == S_STORED_BODY:
                var remaining = self.a
                while remaining > 0 and out_pos < out_end:
                    var b = self.pop_buffered_byte()
                    if b < 0:
                        break
                    self.push_byte(UInt8(b), out, out_pos)
                    remaining -= 1
                if remaining > 0:
                    var take = min(remaining, min(in_end - in_pos, out_end - out_pos))
                    if take > 0:
                        for i in range(take):
                            out[out_pos + i] = input[in_pos + i]
                        self.write_window_slice(out, out_pos, out_pos + take)
                        in_pos += take
                        out_pos += take
                        self.total_out += take
                        self.block_emitted = True
                        remaining -= take
                if remaining == 0:
                    self.finish_block()
                else:
                    self.a = remaining
                    self.st = S_STORED_BODY
                    return
            elif st == S_DYN_COUNTS:
                var hdr = self.bits.try_read_bits(14, input, in_end, in_pos)
                if hdr < 0:
                    return
                var hlit = (hdr & 0x1F) + 257
                var hdist = ((hdr >> 5) & 0x1F) + 1
                var hclen = ((hdr >> 10) & 0x0F) + 4
                if hlit > MAX_LITLEN_SYMS or hdist > MAX_DIST_HEADER_SYMS:
                    raise Error("InvalidDynamicHeader")
                for i in range(MAX_CL_SYMS):
                    self.cl_lens[i] = 0
                self.a = hlit
                self.b = hdist
                self.c = hclen
                self.d = 0
                self.st = S_DYN_CL_LENS
            elif st == S_DYN_CL_LENS:
                var hlit = self.a
                var hdist = self.b
                var hclen = self.c
                var idx = self.d
                while idx < hclen:
                    var bits = self.bits.try_read_bits(3, input, in_end, in_pos)
                    if bits < 0:
                        self.d = idx
                        return
                    self.cl_lens[self.scratch.order[idx]] = UInt8(bits)
                    idx += 1
                self.scratch.cl.build(self.cl_lens, 0, MAX_CL_SYMS, MAX_CL_BITS, CL_ROOT_BITS, KIND_CODE_LENGTH)
                self.a = hlit
                self.b = hlit + hdist
                self.c = 0
                self.st = S_DYN_CODE_LENS
            elif st == S_DYN_CODE_LENS:
                var hlit = self.a
                var total = self.b
                var idx = self.c
                while idx < total:
                    var sym = self.bits.try_decode(self.scratch.cl.entries, self.scratch.cl.table_bits, input, in_end, in_pos)
                    if sym < 0:
                        self.c = idx
                        return
                    if sym <= 15:
                        self.scratch.code_lens[idx] = UInt8(sym)
                        idx += 1
                    elif sym <= 18:
                        if sym == 16 and idx == 0:
                            raise Error("InvalidDynamicHeader")
                        var val: Int
                        var extra_bits: Int
                        var base: Int
                        if sym == 16:
                            val = Int(self.scratch.code_lens[idx - 1])
                            extra_bits = 2
                            base = 3
                        elif sym == 17:
                            val = 0
                            extra_bits = 3
                            base = 3
                        else:
                            val = 0
                            extra_bits = 7
                            base = 11
                        self.a = hlit
                        self.b = total
                        self.c = idx
                        self.d = val
                        self.e = extra_bits
                        self.f = base
                        self.st = S_DYN_REPEAT
                        break
                    else:
                        raise Error("InvalidDynamicHeader")
                if idx == total:
                    if self.scratch.code_lens[END_OF_BLOCK] == 0:
                        raise Error("InvalidHuffmanTree")
                    self.scratch.litlen.build(self.scratch.code_lens, 0, hlit, MAX_BITS, LITLEN_ROOT_BITS, KIND_LITLEN)
                    self.scratch.dist.build(self.scratch.code_lens, hlit, total, MAX_BITS, DIST_ROOT_BITS, KIND_DIST)
                    self.fixed = False
                    self.st = S_HUFF_SYM
            elif st == S_DYN_REPEAT:
                var extra = self.bits.try_read_bits(self.e, input, in_end, in_pos)
                if extra < 0:
                    return
                var idx = self.c
                var repeat = self.f + extra
                if idx + repeat > self.b:
                    raise Error("InvalidDynamicHeader")
                for k in range(repeat):
                    self.scratch.code_lens[idx + k] = UInt8(self.d)
                self.c = idx + repeat
                self.st = S_DYN_CODE_LENS
            elif st == S_HUFF_SYM:
                if self.fixed:
                    self.scratch.ensure_fixed()
                var fast_start = out_pos
                var avail_out = min(self.max_output_bytes - self.total_out, out_end - fast_start)
                if (
                    self.fast_enabled
                    and in_end - in_pos >= FAST_IN_MARGIN
                    and avail_out >= FAST_OUT_MARGIN
                    and self.bits.len < 64
                ):
                    var prev_hist = min(self.total_out - self.member_start, self.window_size)
                    var f_consumed = 0
                    var f_written = 0
                    var f_eob = False
                    if self.fixed:
                        inflate_huffman_fast(
                            self.bits,
                            self.scratch.fixed_litlen.entries, self.scratch.fixed_litlen.table_bits,
                            self.scratch.fixed_dist.entries, self.scratch.fixed_dist.table_bits,
                            self.window, self.win_pos, prev_hist, input, in_pos, in_end,
                            out, fast_start, avail_out,
                            self.scratch.len_base, self.scratch.len_extra,
                            self.scratch.dist_base, self.scratch.dist_extra,
                            f_consumed, f_written, f_eob,
                        )
                    else:
                        inflate_huffman_fast(
                            self.bits,
                            self.scratch.litlen.entries, self.scratch.litlen.table_bits,
                            self.scratch.dist.entries, self.scratch.dist.table_bits,
                            self.window, self.win_pos, prev_hist, input, in_pos, in_end,
                            out, fast_start, avail_out,
                            self.scratch.len_base, self.scratch.len_extra,
                            self.scratch.dist_base, self.scratch.dist_extra,
                            f_consumed, f_written, f_eob,
                        )
                    in_pos += f_consumed
                    if f_written > 0:
                        self.write_window_slice(out, fast_start, fast_start + f_written)
                        out_pos = fast_start + f_written
                        self.total_out += f_written
                        self.block_emitted = True
                    if f_eob:
                        self.finish_block()
                        continue
                var sym: Int
                if self.fixed:
                    sym = self.bits.try_decode(self.scratch.fixed_litlen.entries, self.scratch.fixed_litlen.table_bits, input, in_end, in_pos)
                else:
                    sym = self.bits.try_decode(self.scratch.litlen.entries, self.scratch.litlen.table_bits, input, in_end, in_pos)
                if sym < 0:
                    return
                if sym < END_OF_BLOCK:
                    self.check_emit(1)
                    if out_pos < out_end:
                        self.push_byte(UInt8(sym), out, out_pos)
                    else:
                        self.a = sym
                        self.st = S_PENDING_LIT
                        return
                elif sym == END_OF_BLOCK:
                    self.finish_block()
                elif sym > 285:
                    raise Error("InvalidSymbol")
                else:
                    var lidx = sym - 257
                    var base = self.scratch.len_base[lidx]
                    var extra_bits = self.scratch.len_extra[lidx]
                    if extra_bits == 0:
                        self.a = base
                        self.st = S_HUFF_DIST_SYM
                    else:
                        self.a = base
                        self.b = extra_bits
                        self.st = S_HUFF_LEN_EXTRA
            elif st == S_PENDING_LIT:
                if out_pos >= out_end:
                    return
                self.push_byte(UInt8(self.a), out, out_pos)
                self.st = S_HUFF_SYM
            elif st == S_HUFF_LEN_EXTRA:
                var extra = self.bits.try_read_bits(self.b, input, in_end, in_pos)
                if extra < 0:
                    return
                self.a = self.a + extra
                self.st = S_HUFF_DIST_SYM
            elif st == S_HUFF_DIST_SYM:
                var dsym: Int
                if self.fixed:
                    dsym = self.bits.try_decode(self.scratch.fixed_dist.entries, self.scratch.fixed_dist.table_bits, input, in_end, in_pos)
                else:
                    dsym = self.bits.try_decode(self.scratch.dist.entries, self.scratch.dist.table_bits, input, in_end, in_pos)
                if dsym < 0:
                    return
                if dsym >= MAX_DIST_SYMS:
                    raise Error("InvalidSymbol")
                var base = self.scratch.dist_base[dsym]
                var extra_bits = self.scratch.dist_extra[dsym]
                if extra_bits == 0:
                    self.enter_copy(self.a, base)
                else:
                    self.b = base
                    self.c = extra_bits
                    self.st = S_HUFF_DIST_EXTRA
            elif st == S_HUFF_DIST_EXTRA:
                var extra = self.bits.try_read_bits(self.c, input, in_end, in_pos)
                if extra < 0:
                    return
                self.enter_copy(self.a, self.b + extra)
            elif st == S_HUFF_COPY:
                var avail = out_end - out_pos
                if avail == 0:
                    return
                var dist = self.a
                var remaining = self.b
                var start = out_pos
                var take = min(remaining, avail)
                var from_win = min(dist, take)
                var src = (self.win_pos - dist + self.window_size) & self.window_mask
                for i in range(from_win):
                    out[start + i] = self.window[(src + i) & self.window_mask]
                for i in range(from_win, take):
                    out[start + i] = out[start + i - dist]
                self.write_window_slice(out, start, start + take)
                out_pos = start + take
                self.total_out += take
                self.block_emitted = True
                remaining -= take
                if remaining == 0:
                    self.st = S_HUFF_SYM
                else:
                    self.b = remaining
                    self.st = S_HUFF_COPY
                    return
            elif st == S_ZLIB_TRAILER:
                if not self.fill_tmp(4, input, in_end, in_pos):
                    return
                if adler_pos < out_pos:
                    self.adler.update(out, adler_pos, out_pos)
                    adler_pos = out_pos
                var expected = (
                    (UInt32(self.tmp[0]) << 24)
                    | (UInt32(self.tmp[1]) << 16)
                    | (UInt32(self.tmp[2]) << 8)
                    | UInt32(self.tmp[3])
                )
                if self.adler.checksum() != expected:
                    raise Error("ChecksumMismatch")
                self.st = S_DONE
                return
            elif st == S_DONE:
                return
            else:
                raise Error(self.err)

    def push_byte(mut self, byte: UInt8, mut out: List[UInt8], mut out_pos: Int):
        out[out_pos] = byte
        out_pos += 1
        self.window[self.win_pos] = byte
        self.win_pos = (self.win_pos + 1) & self.window_mask
        self.total_out += 1
        self.block_emitted = True

    def enter_copy(mut self, length: Int, dist: Int) raises:
        var max_dist = min(self.total_out - self.member_start, self.window_size)
        if dist == 0 or dist > max_dist:
            raise Error("InvalidDistance")
        self.check_emit(length)
        self.a = dist
        self.b = length
        self.st = S_HUFF_COPY

    def check_emit(self, add: Int) raises:
        if self.total_out + add > self.max_output_bytes:
            raise Error("OutputLimitExceeded")

    def finish_block(mut self) raises:
        if not self.block_emitted:
            self.empty_blocks += 1
            if self.empty_blocks > DEFAULT_MAX_CONSECUTIVE_EMPTY_BLOCKS:
                raise Error("TooManyBlocks")
        else:
            self.empty_blocks = 0
        if self.bfinal:
            self.align_byte()
            self.tmp_len = 0
            self.st = S_DONE if self.raw_mode else S_ZLIB_TRAILER
        else:
            self.st = S_BLOCK_HEADER

    def align_byte(mut self):
        var discard = self.bits.len & 7
        self.bits.buf >>= UInt64(discard)
        self.bits.len -= discard

    def fill_tmp(mut self, need: Int, input: List[UInt8], in_end: Int, mut in_pos: Int) -> Bool:
        while self.tmp_len < need:
            var byte: UInt8
            var pb = self.pop_buffered_byte()
            if pb >= 0:
                byte = UInt8(pb)
            elif in_pos < in_end:
                byte = input[in_pos]
                in_pos += 1
            else:
                return False
            self.tmp[self.tmp_len] = byte
            self.tmp_len += 1
        return True

    def write_window_slice(mut self, data: List[UInt8], start: Int, end: Int):
        var n = end - start
        if n >= self.window_size:
            var from_ = end - self.window_size
            for i in range(self.window_size):
                self.window[i] = data[from_ + i]
            self.win_pos = 0
            return
        var p = self.win_pos
        for i in range(n):
            self.window[p] = data[start + i]
            p = (p + 1) & self.window_mask
        self.win_pos = p
