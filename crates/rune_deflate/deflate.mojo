# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-deflate/src/deflate.rs and stream.rs (DeflateScratch)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 1951 raw DEFLATE compressor (levels 0..=9), byte-identical to upstream.

Deviations: the streaming `RawDeflater` and sync-flush entry point are not ported (only the one-shot
`compress_raw`); the run-length `insert_match_hashes` shortcut is replaced by the scalar loop it is
tested to be equal to; match comparison is byte-wise instead of 8 bytes at a time (same result).
"""

from rune_deflate.huffman import build_code_lengths, build_enc_codes, rle_code_lengths
from rune_deflate.tables import (
    CodeTables,
    Code,
    MAX_BITS,
    MAX_CL_BITS,
    MAX_CL_SYMS,
    MAX_DIST_SYMS,
    MAX_LITLEN_SYMS,
    END_OF_BLOCK,
    INT_MAX,
    FIXED_LITLEN_SYMS,
    FIXED_DIST_SYMS,
    code_len_order,
    fixed_litlen_lengths,
    fixed_dist_lengths,
)

comptime DEFAULT_LEVEL: Int = 6
comptime WINDOW_SIZE: Int = 32768
comptime WINDOW_MASK: Int = WINDOW_SIZE - 1
comptime HASH_BITS: Int = 15
comptime HASH_SIZE: Int = 1 << HASH_BITS
comptime MIN_MATCH: Int = 3
comptime MAX_MATCH: Int = 258
comptime MAX_STORED_BLOCK: Int = 65535
comptime BLOCK_TOKEN_LIMIT: Int = 16384
comptime NONE: UInt32 = 0xFFFFFFFF
comptime SLIDE_AT: Int = 0x40000000
comptime SLIDE_BY: Int = SLIDE_AT - WINDOW_SIZE
comptime FLAG_MATCH: UInt32 = UInt32(1) << 31


@fieldwise_init
struct LevelConfig(Copyable, ImplicitlyCopyable):
    var max_chain: Int
    var nice_len: Int
    var good_len: Int
    var max_lazy: Int


def level_config(level: Int) -> LevelConfig:
    """`LEVELS[level - 1]` for `level` in `1..=9`."""
    if level == 1:
        return LevelConfig(4, 16, 4, 0)
    if level == 2:
        return LevelConfig(8, 24, 4, 0)
    if level == 3:
        return LevelConfig(16, 32, 8, 4)
    if level == 4:
        return LevelConfig(32, 48, 8, 8)
    if level == 5:
        return LevelConfig(64, 64, 16, 16)
    if level == 6:
        return LevelConfig(128, 128, 16, 32)
    if level == 7:
        return LevelConfig(256, 192, 32, 64)
    if level == 8:
        return LevelConfig(512, 258, 32, 128)
    return LevelConfig(1024, 258, 64, 258)


struct Deflater(Copyable):
    """Scratch buffers (`DeflateScratch`) plus the bit writer for one-shot compression."""

    var head: List[UInt32]
    var prev: List[UInt32]
    var tokens: List[UInt32]
    var litlen_freq: List[UInt32]
    var dist_freq: List[UInt32]
    var cl_rle: List[UInt8]
    var cl_extra: List[UInt8]
    var tabs: CodeTables
    var order: List[Int]
    var fixed_ll_lens: List[UInt8]
    var fixed_d_lens: List[UInt8]
    var fixed_ll_codes: List[UInt16]
    var fixed_d_codes: List[UInt16]
    var out: List[UInt8]
    var bit_buf: UInt64
    var bit_len: Int
    var cur_base: Int
    var cur_block_start: Int
    var cur_pos: Int
    var has_pending: Bool
    var pending_len: Int
    var pending_dist: Int

    def __init__(out self):
        self.head = List[UInt32]()
        self.prev = List[UInt32]()
        self.tokens = List[UInt32]()
        self.litlen_freq = List[UInt32](length=MAX_LITLEN_SYMS, fill=0)
        self.dist_freq = List[UInt32](length=MAX_DIST_SYMS, fill=0)
        self.cl_rle = List[UInt8]()
        self.cl_extra = List[UInt8]()
        self.tabs = CodeTables()
        self.order = code_len_order()
        self.fixed_ll_lens = fixed_litlen_lengths()
        self.fixed_d_lens = fixed_dist_lengths()
        self.fixed_ll_codes = List[UInt16](length=FIXED_LITLEN_SYMS, fill=0)
        self.fixed_d_codes = List[UInt16](length=FIXED_DIST_SYMS, fill=0)
        build_enc_codes(self.fixed_ll_lens, FIXED_LITLEN_SYMS, 9, self.fixed_ll_codes)
        build_enc_codes(self.fixed_d_lens, FIXED_DIST_SYMS, 5, self.fixed_d_codes)
        self.out = List[UInt8]()
        self.bit_buf = 0
        self.bit_len = 0
        self.cur_base = 0
        self.cur_block_start = 0
        self.cur_pos = 0
        self.has_pending = False
        self.pending_len = 0
        self.pending_dist = 0

    def reset_cursor(mut self):
        self.cur_base = 0
        self.cur_block_start = 0
        self.cur_pos = 0
        self.has_pending = False
        self.pending_len = 0
        self.pending_dist = 0

    def prepare_lz77(mut self):
        if len(self.head) != HASH_SIZE:
            self.head = List[UInt32](length=HASH_SIZE, fill=NONE)
        else:
            for i in range(HASH_SIZE):
                self.head[i] = NONE
        if len(self.prev) != WINDOW_SIZE:
            self.prev = List[UInt32](length=WINDOW_SIZE, fill=NONE)
        else:
            for i in range(WINDOW_SIZE):
                self.prev[i] = NONE
        self.reset_block()

    def reset_block(mut self):
        self.tokens.clear()
        for i in range(MAX_LITLEN_SYMS):
            self.litlen_freq[i] = 0
        for i in range(MAX_DIST_SYMS):
            self.dist_freq[i] = 0

    # ----- bit writer -----

    def write_bits(mut self, val: UInt32, n: Int):
        self.bit_buf |= UInt64(val) << UInt64(self.bit_len)
        self.bit_len += n
        if self.bit_len >= 32:
            var w = UInt32(self.bit_buf & 0xFFFFFFFF)
            self.out.append(UInt8(w & 0xFF))
            self.out.append(UInt8((w >> 8) & 0xFF))
            self.out.append(UInt8((w >> 16) & 0xFF))
            self.out.append(UInt8((w >> 24) & 0xFF))
            self.bit_buf >>= 32
            self.bit_len -= 32

    def align_byte(mut self):
        while self.bit_len >= 8:
            self.out.append(UInt8(self.bit_buf & 0xFF))
            self.bit_buf >>= 8
            self.bit_len -= 8
        if self.bit_len > 0:
            self.out.append(UInt8(self.bit_buf & 0xFF))
            self.bit_buf = 0
            self.bit_len = 0

    # ----- LZ77 -----

    def push_literal(mut self, byte: UInt8):
        self.tokens.append(UInt32(byte))
        self.litlen_freq[Int(byte)] += 1

    def push_match(mut self, length: Int, dist: Int):
        var tok = FLAG_MATCH | (UInt32(length - 3) << 16) | UInt32(dist - 1)
        self.tokens.append(tok)
        var lc = self.tabs.length_to_code(length)
        var dc = self.tabs.dist_to_code(dist)
        self.litlen_freq[lc.sym] += 1
        self.dist_freq[dc.sym] += 1

    def insert_hash(mut self, src: List[UInt8], pos: Int, base: Int) -> UInt32:
        var v = UInt32(src[pos]) | (UInt32(src[pos + 1]) << 8) | (UInt32(src[pos + 2]) << 16)
        var h = Int((v * UInt32(0x1E35A7BD)) >> UInt32(32 - HASH_BITS))
        var prev = self.head[h]
        self.prev[pos & WINDOW_MASK] = prev
        self.head[h] = UInt32(pos - base)
        return prev

    def insert_match_hashes(mut self, src: List[UInt8], pos: Int, m_len: Int, start: Int, base: Int):
        var end = min(pos + m_len, max(len(src) - (MIN_MATCH - 1), 0))
        for p in range(start, end):
            _ = self.insert_hash(src, p, base)

    def shift_hash_tables(mut self, shift: Int):
        var s = UInt32(shift)
        for i in range(len(self.head)):
            var v = self.head[i]
            self.head[i] = NONE if (v == NONE or v < s) else v - s
        for i in range(len(self.prev)):
            var v = self.prev[i]
            self.prev[i] = NONE if (v == NONE or v < s) else v - s

    def find_match(
        self,
        src: List[UInt8],
        pos: Int,
        base: Int,
        cand_rel_in: UInt32,
        prev_len: Int,
        cfg: LevelConfig,
    ) -> Tuple[Int, Int]:
        var max_len = min(len(src) - pos, MAX_MATCH)
        if max_len < MIN_MATCH or prev_len >= max_len:
            return (0, 0)
        var cand_rel = cand_rel_in
        var min_pos = max(pos - WINDOW_SIZE, 0)
        var chain = cfg.max_chain >> 2 if prev_len >= cfg.good_len else cfg.max_chain
        var nice_len = min(cfg.nice_len, max_len)
        var best_len = max(prev_len, MIN_MATCH - 1)
        var best_dist = 0
        var b0 = src[pos]
        var b1 = src[pos + 1]
        var b2 = src[pos + 2]
        var end_byte = src[pos + best_len]

        while cand_rel != NONE and chain > 0:
            chain -= 1
            var cand = base + Int(cand_rel)
            if cand < min_pos or cand >= pos:
                break
            if (
                src[cand + best_len] == end_byte
                and src[cand] == b0
                and src[cand + 1] == b1
                and src[cand + 2] == b2
            ):
                var mlen = 3
                while mlen < max_len and src[cand + mlen] == src[pos + mlen]:
                    mlen += 1
                if mlen > best_len:
                    best_len = mlen
                    best_dist = pos - cand
                    if best_len >= nice_len:
                        break
                    end_byte = src[pos + best_len]
            cand_rel = self.prev[cand & WINDOW_MASK]

        if best_dist == 0:
            return (0, 0)
        return (best_len, best_dist)

    def maybe_flush(
        mut self, src: List[UInt8], mut block_start: Int, pos: Int, step: Int
    ):
        if len(self.tokens) >= BLOCK_TOKEN_LIMIT or (pos - block_start) + step > MAX_STORED_BLOCK:
            self.flush_block(src, block_start, pos, False)
            block_start = pos

    def run_lz77_to(mut self, src: List[UInt8], limit: Int, cfg: LevelConfig):
        """Runs the matcher over `src` up to `limit`, resuming from and updating the cursor."""
        var n = len(src)
        var base = self.cur_base
        var block_start = self.cur_block_start
        var pos = self.cur_pos
        var has_pending = self.has_pending
        var pending_len = self.pending_len
        var pending_dist = self.pending_dist

        while pos < limit:
            if pos - base >= SLIDE_AT:
                self.shift_hash_tables(SLIDE_BY)
                base += SLIDE_BY

            var m_len = 0
            var m_dist = 0
            if has_pending:
                m_len = pending_len
                m_dist = pending_dist
                has_pending = False
            elif pos + MIN_MATCH <= n:
                var head = self.insert_hash(src, pos, base)
                var r = self.find_match(src, pos, base, head, 0, cfg)
                m_len = r[0]
                m_dist = r[1]

            if m_len >= MIN_MATCH:
                if cfg.max_lazy > 0 and m_len < cfg.max_lazy and pos + 1 + MIN_MATCH <= n:
                    var next_pos = pos + 1
                    var next_head = self.insert_hash(src, next_pos, base)
                    var r = self.find_match(src, next_pos, base, next_head, m_len, cfg)
                    if r[0] > m_len:
                        self.maybe_flush(src, block_start, pos, 1)
                        self.push_literal(src[pos])
                        pos += 1
                        has_pending = True
                        pending_len = r[0]
                        pending_dist = r[1]
                        continue
                    self.maybe_flush(src, block_start, pos, m_len)
                    self.push_match(m_len, m_dist)
                    self.insert_match_hashes(src, pos, m_len, pos + 2, base)
                    pos += m_len
                    continue

                self.maybe_flush(src, block_start, pos, m_len)
                self.push_match(m_len, m_dist)
                self.insert_match_hashes(src, pos, m_len, pos + 1, base)
                pos += m_len
            else:
                self.maybe_flush(src, block_start, pos, 1)
                self.push_literal(src[pos])
                pos += 1

        self.cur_base = base
        self.cur_block_start = block_start
        self.cur_pos = pos
        self.has_pending = has_pending
        self.pending_len = pending_len
        self.pending_dist = pending_dist

    # ----- block emission -----

    def write_tokens(
        mut self,
        ll_codes: List[UInt16],
        ll_lens: List[UInt8],
        d_codes: List[UInt16],
        d_lens: List[UInt8],
    ):
        for ti in range(len(self.tokens)):
            var tok = self.tokens[ti]
            if tok & FLAG_MATCH == 0:
                var s = Int(tok)
                self.write_bits(UInt32(ll_codes[s]), Int(ll_lens[s]))
            else:
                var length = Int((tok & ~FLAG_MATCH) >> 16) + 3
                var dist = Int(tok & 0xFFFF) + 1
                var lc = self.tabs.length_to_code(length)
                self.write_bits(UInt32(ll_codes[lc.sym]), Int(ll_lens[lc.sym]))
                if lc.extra > 0:
                    self.write_bits(UInt32(lc.value), lc.extra)
                var dc = self.tabs.dist_to_code(dist)
                self.write_bits(UInt32(d_codes[dc.sym]), Int(d_lens[dc.sym]))
                if dc.extra > 0:
                    self.write_bits(UInt32(dc.value), dc.extra)
        var eob = END_OF_BLOCK
        self.write_bits(UInt32(ll_codes[eob]), Int(ll_lens[eob]))

    def flush_block(mut self, src: List[UInt8], raw_start: Int, raw_end: Int, bfinal: Bool):
        var raw_len = raw_end - raw_start
        self.litlen_freq[END_OF_BLOCK] = 1

        var extra_bits = 0
        for i in range(29):
            extra_bits += Int(self.litlen_freq[257 + i]) * self.tabs.len_extra[i]
        for i in range(MAX_DIST_SYMS):
            extra_bits += Int(self.dist_freq[i]) * self.tabs.dist_extra[i]

        var pad = (8 - (((self.bit_len & 7) + 3) & 7)) & 7
        var stored_bits = 3 + pad + 32 + raw_len * 8

        var fixed_bits = 3 + extra_bits
        for s in range(MAX_LITLEN_SYMS):
            fixed_bits += Int(self.litlen_freq[s]) * Int(self.fixed_ll_lens[s])
        for s in range(MAX_DIST_SYMS):
            fixed_bits += Int(self.dist_freq[s]) * 5

        var ll_lens = List[UInt8](length=MAX_LITLEN_SYMS, fill=0)
        var d_lens = List[UInt8](length=MAX_DIST_SYMS, fill=0)
        _ = build_code_lengths(self.litlen_freq, MAX_LITLEN_SYMS, MAX_BITS, ll_lens)
        _ = build_code_lengths(self.dist_freq, MAX_DIST_SYMS, MAX_BITS, d_lens)

        var hlit = MAX_LITLEN_SYMS
        while hlit > 257 and ll_lens[hlit - 1] == 0:
            hlit -= 1
        var hdist = MAX_DIST_SYMS
        while hdist > 1 and d_lens[hdist - 1] == 0:
            hdist -= 1

        var combined = List[UInt8](length=MAX_LITLEN_SYMS + MAX_DIST_SYMS, fill=0)
        for i in range(hlit):
            combined[i] = ll_lens[i]
        for i in range(hdist):
            combined[hlit + i] = d_lens[i]

        var cl_freq = List[UInt32](length=MAX_CL_SYMS, fill=0)
        rle_code_lengths(combined, hlit + hdist, self.cl_rle, self.cl_extra, cl_freq)

        var cl_lens = List[UInt8](length=MAX_CL_SYMS, fill=0)
        var cl_active = build_code_lengths(cl_freq, MAX_CL_SYMS, MAX_CL_BITS, cl_lens)

        var hclen = MAX_CL_SYMS
        while hclen > 4 and cl_lens[self.order[hclen - 1]] == 0:
            hclen -= 1

        var dyn_bits = INT_MAX
        if cl_active >= 2:
            var bits = 3 + 14 + hclen * 3 + extra_bits
            for s in range(MAX_CL_SYMS):
                bits += Int(cl_freq[s]) * Int(cl_lens[s])
            bits += Int(cl_freq[16]) * 2 + Int(cl_freq[17]) * 3 + Int(cl_freq[18]) * 7
            for s in range(MAX_LITLEN_SYMS):
                bits += Int(self.litlen_freq[s]) * Int(ll_lens[s])
            for s in range(MAX_DIST_SYMS):
                bits += Int(self.dist_freq[s]) * Int(d_lens[s])
            dyn_bits = bits

        var final_bit = UInt32(1) if bfinal else UInt32(0)
        if stored_bits <= fixed_bits and stored_bits <= dyn_bits:
            self.write_bits(final_bit, 3)
            self.align_byte()
            var n = raw_len & 0xFFFF
            self.out.append(UInt8(n & 0xFF))
            self.out.append(UInt8(n >> 8))
            var nn = ~n & 0xFFFF
            self.out.append(UInt8(nn & 0xFF))
            self.out.append(UInt8(nn >> 8))
            for i in range(raw_start, raw_end):
                self.out.append(src[i])
        elif fixed_bits <= dyn_bits:
            self.write_bits(final_bit | (UInt32(1) << 1), 3)
            self.write_tokens(self.fixed_ll_codes.copy(), self.fixed_ll_lens.copy(), self.fixed_d_codes.copy(), self.fixed_d_lens.copy())
        else:
            self.write_bits(final_bit | (UInt32(2) << 1), 3)
            self.write_bits(UInt32(hlit - 257), 5)
            self.write_bits(UInt32(hdist - 1), 5)
            self.write_bits(UInt32(hclen - 4), 4)
            for i in range(hclen):
                self.write_bits(UInt32(cl_lens[self.order[i]]), 3)
            var cl_codes = List[UInt16](length=MAX_CL_SYMS, fill=0)
            build_enc_codes(cl_lens, MAX_CL_SYMS, MAX_CL_BITS, cl_codes)
            for i in range(len(self.cl_rle)):
                var sym = Int(self.cl_rle[i])
                var extra = UInt32(self.cl_extra[i])
                self.write_bits(UInt32(cl_codes[sym]), Int(cl_lens[sym]))
                if sym == 16:
                    self.write_bits(extra, 2)
                elif sym == 17:
                    self.write_bits(extra, 3)
                elif sym == 18:
                    self.write_bits(extra, 7)
            var ll_codes = List[UInt16](length=MAX_LITLEN_SYMS, fill=0)
            var d_codes = List[UInt16](length=MAX_DIST_SYMS, fill=0)
            build_enc_codes(ll_lens, MAX_LITLEN_SYMS, MAX_BITS, ll_codes)
            build_enc_codes(d_lens, MAX_DIST_SYMS, MAX_BITS, d_codes)
            self.write_tokens(ll_codes, ll_lens, d_codes, d_lens)

        self.reset_block()


def _write_stored_block(src: List[UInt8], start: Int, end: Int, is_final: Bool, mut out: List[UInt8]):
    var n = end - start
    out.append(UInt8(1) if is_final else UInt8(0))
    out.append(UInt8(n & 0xFF))
    out.append(UInt8(n >> 8))
    var nn = ~n & 0xFFFF
    out.append(UInt8(nn & 0xFF))
    out.append(UInt8(nn >> 8))
    for i in range(start, end):
        out.append(src[i])


def _write_stored_stream(src: List[UInt8], is_final: Bool, mut out: List[UInt8]):
    if len(src) == 0:
        if is_final:
            out.append(0x01)
            out.append(0x00)
            out.append(0x00)
            out.append(0xFF)
            out.append(0xFF)
        return
    var offset = 0
    while offset < len(src):
        var end = min(offset + MAX_STORED_BLOCK, len(src))
        _write_stored_block(src, offset, end, is_final and end == len(src), out)
        offset = end


def _sync_marker(mut out: List[UInt8]):
    out.append(0x00)
    out.append(0x00)
    out.append(0x00)
    out.append(0xFF)
    out.append(0xFF)


def compress_raw_blocks(mut d: Deflater, src: List[UInt8], level_in: Int, bfinal: Bool):
    """Appends the stream for `src` to `d.out` (`bfinal=False` ends with a byte-aligned sync flush)."""
    var level = min(max(level_in, 0), 9)
    if level == 0:
        _write_stored_stream(src, bfinal, d.out)
        if not bfinal:
            _sync_marker(d.out)
        return
    if len(src) == 0:
        if bfinal:
            d.out.append(0x03)
            d.out.append(0x00)
        else:
            _sync_marker(d.out)
        return
    d.reset_cursor()
    d.prepare_lz77()
    d.run_lz77_to(src, len(src), level_config(level))
    d.flush_block(src, d.cur_block_start, len(src), bfinal)
    if not bfinal:
        d.write_bits(0, 3)
        d.align_byte()
        d.out.append(0x00)
        d.out.append(0x00)
        d.out.append(0xFF)
        d.out.append(0xFF)
    else:
        d.align_byte()


def compress_raw(src: List[UInt8], level: Int) -> List[UInt8]:
    """Compresses `src` into a raw DEFLATE stream at `level` (`0..=9`; larger values clamp to 9)."""
    var d = Deflater()
    compress_raw_blocks(d, src, level, True)
    return d.out.copy()


def compress_raw_sync_flush(src: List[UInt8], level: Int) -> List[UInt8]:
    """Non-final block(s) for `src` followed by an empty stored sync-flush block."""
    var d = Deflater()
    compress_raw_blocks(d, src, level, False)
    return d.out.copy()


comptime STREAM_LOOKAHEAD: Int = MAX_MATCH + MIN_MATCH + 1
comptime STREAM_WINDOW_CAP: Int = 256 * 1024


struct RawDeflater(Copyable):
    """Incremental raw DEFLATE compressor, byte-identical to `compress_raw` for any chunking.

    Output accumulates in `d.out`; `take_output` moves it into a caller list.
    """

    var level: Int
    var initialized: Bool
    var has_input: Bool
    var window: List[UInt8]
    var d: Deflater

    def __init__(out self, level: Int):
        self.level = min(max(level, 0), 9)
        self.initialized = False
        self.has_input = False
        self.window = List[UInt8]()
        self.d = Deflater()

    def take_output(mut self, mut out: List[UInt8]):
        out.extend(self.d.out.copy())
        self.d.out.clear()

    def write(mut self, input: List[UInt8], start: Int, end: Int, mut out: List[UInt8]):
        if end <= start:
            return
        self.has_input = True
        var pos = start
        if self.level == 0:
            while pos < end:
                if len(self.window) == 0 and end - pos > MAX_STORED_BLOCK:
                    _write_stored_block(input, pos, pos + MAX_STORED_BLOCK, False, self.d.out)
                    pos += MAX_STORED_BLOCK
                    continue
                if len(self.window) == MAX_STORED_BLOCK:
                    _write_stored_block(self.window, 0, len(self.window), False, self.d.out)
                    self.window.clear()
                    continue
                var take = min(end - pos, MAX_STORED_BLOCK - len(self.window))
                for i in range(take):
                    self.window.append(input[pos + i])
                pos += take
            self.take_output(out)
            return

        while pos < end:
            var take = min(end - pos, STREAM_WINDOW_CAP - len(self.window))
            for i in range(take):
                self.window.append(input[pos + i])
            pos += take
            if len(self.window) == STREAM_WINDOW_CAP:
                self.run_lz77_to(STREAM_WINDOW_CAP - STREAM_LOOKAHEAD)
                self.compact_window()
        self.take_output(out)

    def run_lz77_to(mut self, limit: Int):
        if not self.initialized:
            self.d.reset_cursor()
            self.d.prepare_lz77()
            self.initialized = True
        self.d.run_lz77_to(self.window, limit, level_config(self.level))

    def compact_window(mut self):
        var keep_from = min(self.d.cur_block_start, max(self.d.cur_pos - WINDOW_SIZE, 0))
        var shift = keep_from & ~WINDOW_MASK
        var n = len(self.window)
        for i in range(shift, n):
            self.window[i - shift] = self.window[i]
        self.window.shrink(n - shift)
        self.d.cur_block_start -= shift
        self.d.cur_pos -= shift
        self.d.shift_hash_tables(shift)

    def finish(mut self, mut out: List[UInt8]):
        if self.level == 0:
            _write_stored_block(self.window, 0, len(self.window), True, self.d.out)
            self.take_output(out)
            return
        if not self.has_input:
            self.d.out.append(0x03)
            self.d.out.append(0x00)
            self.take_output(out)
            return
        var end = len(self.window)
        self.run_lz77_to(end)
        self.d.flush_block(self.window, self.d.cur_block_start, end, True)
        self.d.align_byte()
        self.take_output(out)
