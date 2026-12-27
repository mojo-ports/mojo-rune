# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-zstd/src/encode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 8878 encoder: Raw, RLE and compressed blocks (bounded hash-chain LZ77, predefined/RLE FSE
sequence tables, optional xxHash64 checksum). Byte-identical to the Rust encoder.
Deviations: inputs of 1 GiB or more raise Error("InvalidParameter") (the Rust sliding re-base at
SLIDE_AT is not ported); `match_len` compares byte-wise instead of 8-byte words (same result)."""

from std.bit import count_trailing_zeros
from rune_zstd.zstd_error import MAX_BLOCK_SIZE, MAX_WINDOW_LOG, MIN_WINDOW_LOG
from rune_zstd.zstd_fse import (
    CodeTables,
    PredefEncTables,
    FseEncTable,
    RevBitWriter,
    fse_encode,
    ll_code_and_extra,
    ml_code_and_extra,
    of_code_and_extra,
)
from rune_zstd.zstd_xxhash64 import xxhash64

comptime DEFAULT_LEVEL: Int = 3
comptime DEFAULT_WINDOW_LOG: Int = 20
comptime HASH_BITS: Int = 14
comptime HASH_SIZE: Int = 1 << 14
comptime ENC_WINDOW: Int = 65536
comptime ENC_WINDOW_MASK: Int = 65535
comptime NONE: Int = 0xFFFFFFFF
comptime SLIDE_AT: Int = 0x40000000


@fieldwise_init
struct EncodeOptions(Copyable, ImplicitlyCopyable):
    var level: Int
    var window_log: Int
    var checksum: Bool

    @staticmethod
    def new(level: Int) -> EncodeOptions:
        return EncodeOptions(level, DEFAULT_WINDOW_LOG, False)

    @staticmethod
    def default() -> EncodeOptions:
        return EncodeOptions.new(DEFAULT_LEVEL)

    def with_window_log(self, window_log: Int) -> EncodeOptions:
        return EncodeOptions(self.level, window_log, self.checksum)

    def with_checksum(self, checksum: Bool) -> EncodeOptions:
        return EncodeOptions(self.level, self.window_log, checksum)


@fieldwise_init
struct EncodedSeq(Copyable, ImplicitlyCopyable):
    var ll_code: Int
    var ll_bits: Int
    var ll_extra: Int
    var of_code: Int
    var of_extra: Int
    var ml_code: Int
    var ml_bits: Int
    var ml_extra: Int


struct EncodeScratch(Copyable):
    var head: List[Int]
    var prev: List[Int]
    var literals: List[UInt8]
    var seqs: List[EncodedSeq]
    var comp_buf: List[UInt8]
    var predef: PredefEncTables
    var codes: CodeTables
    var fast: Bool

    def __init__(out self, fast: Bool = True) raises:
        self.fast = fast
        self.head = List[Int]()
        self.prev = List[Int]()
        self.literals = List[UInt8]()
        self.seqs = List[EncodedSeq]()
        self.comp_buf = List[UInt8]()
        self.predef = PredefEncTables()
        self.codes = CodeTables()

    def clear(mut self):
        for i in range(len(self.head)):
            self.head[i] = NONE
        for i in range(len(self.prev)):
            self.prev[i] = NONE
        self.literals.clear()
        self.seqs.clear()
        self.comp_buf.clear()

    def ensure_lz77(mut self):
        if len(self.head) != HASH_SIZE:
            self.head = List[Int](length=HASH_SIZE, fill=NONE)
        if len(self.prev) != ENC_WINDOW:
            self.prev = List[Int](length=ENC_WINDOW, fill=NONE)

    def slide(mut self, drop_n: Int):
        """Re-bases hash-chain positions after `drop_n` leading bytes were removed from the history."""
        for i in range(len(self.head)):
            var v = self.head[i]
            if v != NONE:
                self.head[i] = v - drop_n if v >= drop_n else NONE
        for i in range(len(self.prev)):
            var v = self.prev[i]
            if v != NONE:
                self.prev[i] = v - drop_n if v >= drop_n else NONE

    def insert(mut self, src: List[UInt8], base: Int, pos: Int):
        var h = hash4(src, base + pos)
        self.prev[pos & ENC_WINDOW_MASK] = self.head[h]
        self.head[h] = pos


@fieldwise_init
struct LevelConfig(Copyable, ImplicitlyCopyable):
    var max_chain: Int
    var nice_len: Int
    var max_insert: Int


def level_config(level: Int) -> LevelConfig:
    var l = level
    if l < 1:
        l = 1
    if l > 22:
        l = 22
    if l == 1:
        return LevelConfig(4, 16, 0)
    if l <= 3:
        return LevelConfig(8, 32, 2)
    if l <= 6:
        return LevelConfig(16, 64, 8)
    if l <= 12:
        return LevelConfig(32, 128, 16)
    if l <= 18:
        return LevelConfig(64, 256, 32)
    return LevelConfig(128, 512, 64)


@always_inline
def _read4(src: List[UInt8], pos: Int) -> Int:
    return Int(src[pos]) | (Int(src[pos + 1]) << 8) | (Int(src[pos + 2]) << 16) | (Int(src[pos + 3]) << 24)


@always_inline
def hash4(src: List[UInt8], pos: Int) -> Int:
    var v = _read4(src, pos)
    return ((v * 0x9E3779B1) & 0xFFFFFFFF) >> (32 - HASH_BITS)


def match_len(src: List[UInt8], a: Int, b: Int, limit: Int) -> Int:
    var n = 0
    while n < limit and src[a + n] == src[b + n]:
        n += 1
    return n


def match_len_fast(src: List[UInt8], a: Int, b: Int, limit: Int) -> Int:
    """Word-at-a-time match_len (8 bytes per step, trailing-zero count on the first difference)."""
    var p = src.unsafe_ptr()
    var pa = p.unsafe_offset(a)
    var pb = p.unsafe_offset(b)
    var n = 0
    while n + 8 <= limit:
        var wa = pa.unsafe_offset(n).unsafe_bitcast[UInt64]().unsafe_load[alignment=1]()
        var wb = pb.unsafe_offset(n).unsafe_bitcast[UInt64]().unsafe_load[alignment=1]()
        var diff = wa ^ wb
        if diff != 0:
            return n + Int(count_trailing_zeros(diff) >> 3)
        n += 8
    while n < limit:
        if pa.unsafe_offset(n)[] != pb.unsafe_offset(n)[]:
            return n
        n += 1
    return limit


def is_all_same_byte(bytes: List[UInt8], start: Int, end: Int) -> Bool:
    if end <= start:
        return True
    var first = bytes[start]
    for i in range(start + 1, end):
        if bytes[i] != first:
            return False
    return True


def is_all_same_byte_fast(bytes: List[UInt8], start: Int, end: Int) -> Bool:
    """Word-at-a-time is_all_same_byte."""
    if end <= start:
        return True
    var p = bytes.unsafe_ptr().unsafe_offset(start)
    var n = end - start
    var first = p[]
    var pattern = UInt64(first) * 0x0101010101010101
    var i = 0
    while i + 8 <= n:
        if p.unsafe_offset(i).unsafe_bitcast[UInt64]().unsafe_load[alignment=1]() != pattern:
            return False
        i += 8
    while i < n:
        if p.unsafe_offset(i)[] != first:
            return False
        i += 1
    return True


def encode_offset(mut rep: List[Int], offset: Int, lit_len: Int) -> Int:
    if lit_len > 0:
        if offset == rep[0]:
            return 1
        elif offset == rep[1]:
            var t = rep[0]
            rep[0] = rep[1]
            rep[1] = t
            return 2
        elif offset == rep[2]:
            var r0 = rep[0]
            var r1 = rep[1]
            rep[0] = rep[2]
            rep[1] = r0
            rep[2] = r1
            return 3
        else:
            rep[2] = rep[1]
            rep[1] = rep[0]
            rep[0] = offset
            return offset + 3
    elif offset == rep[1]:
        var t = rep[0]
        rep[0] = rep[1]
        rep[1] = t
        return 1
    elif offset == rep[2]:
        var r0 = rep[0]
        var r1 = rep[1]
        rep[0] = rep[2]
        rep[1] = r0
        rep[2] = r1
        return 2
    elif rep[0] > 1 and offset == rep[0] - 1:
        rep[2] = rep[1]
        rep[1] = rep[0]
        rep[0] = offset
        return 3
    else:
        rep[2] = rep[1]
        rep[1] = rep[0]
        rep[0] = offset
        return offset + 3


def write_block_header(mut out: List[UInt8], last: Bool, kind: Int, size: Int):
    var bh = (1 if last else 0) | (kind << 1) | (size << 3)
    out.append(UInt8(bh & 0xFF))
    out.append(UInt8((bh >> 8) & 0xFF))
    out.append(UInt8((bh >> 16) & 0xFF))


struct FrameHeaderInfo(Copyable):
    var effective_window: Int
    var max_block_size: Int

    def __init__(out self, effective_window: Int, max_block_size: Int):
        self.effective_window = effective_window
        self.max_block_size = max_block_size


def write_frame_header(
    mut out: List[UInt8], has_content_size: Bool, content_size: Int, window_log: Int, checksum: Bool
) -> FrameHeaderInfo:
    var wlog = window_log
    if wlog < MIN_WINDOW_LOG:
        wlog = MIN_WINDOW_LOG
    if wlog > MAX_WINDOW_LOG:
        wlog = MAX_WINDOW_LOG
    var win_bytes = 1 << wlog
    var single_segment = has_content_size and content_size <= win_bytes
    var fcs_flag: Int
    if not has_content_size:
        fcs_flag = 0
    elif single_segment and content_size <= 255:
        fcs_flag = 0
    elif content_size >= 256 and content_size <= 65791:
        fcs_flag = 1
    elif content_size <= 0xFFFFFFFF:
        fcs_flag = 2
    else:
        fcs_flag = 3
    out.append(0x28)
    out.append(0xB5)
    out.append(0x2F)
    out.append(0xFD)
    var fhd = (fcs_flag << 6) | ((1 if single_segment else 0) << 5) | ((1 if checksum else 0) << 2)
    out.append(UInt8(fhd))
    if not single_segment:
        out.append(UInt8((wlog - MIN_WINDOW_LOG) << 3))
    if has_content_size:
        var sz = content_size
        if fcs_flag == 0:
            if single_segment:
                out.append(UInt8(sz & 0xFF))
        elif fcs_flag == 1:
            var v = sz - 256
            out.append(UInt8(v & 0xFF))
            out.append(UInt8((v >> 8) & 0xFF))
        elif fcs_flag == 2:
            for i in range(4):
                out.append(UInt8((sz >> (8 * i)) & 0xFF))
        else:
            for i in range(8):
                out.append(UInt8((sz >> (8 * i)) & 0xFF))
    var effective_window = content_size if single_segment else win_bytes
    return FrameHeaderInfo(effective_window, min(MAX_BLOCK_SIZE, effective_window))


def write_raw_or_rle_literals(mut out: List[UInt8], literals: List[UInt8]):
    var n = len(literals)
    var is_rle = n >= 2 and is_all_same_byte(literals, 0, n)
    var lit_type = 1 if is_rle else 0
    if n < 32:
        out.append(UInt8((n << 3) | lit_type))
    elif n < 4096:
        var v = (n << 4) | (1 << 2) | lit_type
        out.append(UInt8(v & 0xFF))
        out.append(UInt8((v >> 8) & 0xFF))
    else:
        var v = (n << 4) | (3 << 2) | lit_type
        out.append(UInt8(v & 0xFF))
        out.append(UInt8((v >> 8) & 0xFF))
        out.append(UInt8((v >> 16) & 0xFF))
    if is_rle:
        out.append(literals[0])
    else:
        for i in range(n):
            out.append(literals[i])


@fieldwise_init
struct SeqEnc(Copyable, ImplicitlyCopyable):
    """Either predefined table (is_rle False) or RLE of one symbol."""

    var is_rle: Bool
    var sym: Int

    def mode_bits(self) -> Int:
        return 1 if self.is_rle else 0


def _pick_ll(seqs: List[EncodedSeq]) -> SeqEnc:
    var first = seqs[0].ll_code
    if len(seqs) >= 2:
        var all_same = True
        for i in range(1, len(seqs)):
            if seqs[i].ll_code != first:
                all_same = False
                break
        if all_same:
            return SeqEnc(True, first)
    return SeqEnc(False, 0)


def _pick_of(seqs: List[EncodedSeq]) -> SeqEnc:
    var first = seqs[0].of_code
    if len(seqs) >= 2:
        var all_same = True
        for i in range(1, len(seqs)):
            if seqs[i].of_code != first:
                all_same = False
                break
        if all_same:
            return SeqEnc(True, first)
    return SeqEnc(False, 0)


def _pick_ml(seqs: List[EncodedSeq]) -> SeqEnc:
    var first = seqs[0].ml_code
    if len(seqs) >= 2:
        var all_same = True
        for i in range(1, len(seqs)):
            if seqs[i].ml_code != first:
                all_same = False
                break
        if all_same:
            return SeqEnc(True, first)
    return SeqEnc(False, 0)


def _acc_log(e: SeqEnc, t: FseEncTable) -> Int:
    return 0 if e.is_rle else t.accuracy_log


def _init_state(e: SeqEnc, t: FseEncTable, sym: Int) -> Int:
    return 0 if e.is_rle else t.init_state(sym)


def _enc_write(
    e: SeqEnc, t: FseEncTable, state: Int, sym: Int, mut bw: RevBitWriter, mut out: List[UInt8]
) -> Int:
    """Encode `sym` from `state`, write its bits, return the next state."""
    if e.is_rle:
        return 0
    var step = fse_encode(t, state, sym)
    bw.write_bits(out, step.bits, step.nb_bits)
    return step.state


def encode_sequences_section(seqs: List[EncodedSeq], predef: PredefEncTables, mut out: List[UInt8]):
    var n = len(seqs)
    if n < 128:
        out.append(UInt8(n))
    elif n < 0x7F00:
        out.append(UInt8((n >> 8) + 128))
        out.append(UInt8(n & 0xFF))
    else:
        var r = n - 0x7F00
        out.append(255)
        out.append(UInt8(r & 0xFF))
        out.append(UInt8((r >> 8) & 0xFF))
    var ll_enc = _pick_ll(seqs)
    var of_enc = _pick_of(seqs)
    var ml_enc = _pick_ml(seqs)
    out.append(UInt8((ll_enc.mode_bits() << 6) | (of_enc.mode_bits() << 4) | (ml_enc.mode_bits() << 2)))
    if ll_enc.is_rle:
        out.append(UInt8(ll_enc.sym))
    if of_enc.is_rle:
        out.append(UInt8(of_enc.sym))
    if ml_enc.is_rle:
        out.append(UInt8(ml_enc.sym))

    var bw = RevBitWriter()
    var last = seqs[n - 1]
    var ll_s = _init_state(ll_enc, predef.ll, last.ll_code)
    var of_s = _init_state(of_enc, predef.of, last.of_code)
    var ml_s = _init_state(ml_enc, predef.ml, last.ml_code)
    bw.write_bits(out, last.ll_extra, last.ll_bits)
    bw.write_bits(out, last.ml_extra, last.ml_bits)
    bw.write_bits(out, last.of_extra, last.of_code)
    var i = n - 2
    while i >= 0:
        var s = seqs[i]
        of_s = _enc_write(of_enc, predef.of, of_s, s.of_code, bw, out)
        ml_s = _enc_write(ml_enc, predef.ml, ml_s, s.ml_code, bw, out)
        ll_s = _enc_write(ll_enc, predef.ll, ll_s, s.ll_code, bw, out)
        bw.write_bits(out, s.ll_extra, s.ll_bits)
        bw.write_bits(out, s.ml_extra, s.ml_bits)
        bw.write_bits(out, s.of_extra, s.of_code)
        i -= 1
    bw.write_bits(out, ml_s, _acc_log(ml_enc, predef.ml))
    bw.write_bits(out, of_s, _acc_log(of_enc, predef.of))
    bw.write_bits(out, ll_s, _acc_log(ll_enc, predef.ll))
    bw.finish(out)


def _ml(fast: Bool, src: List[UInt8], a: Int, b: Int, limit: Int) -> Int:
    if fast:
        return match_len_fast(src, a, b, limit)
    return match_len(src, a, b, limit)


def encode_block(
    src: List[UInt8],
    base: Int,
    block_start: Int,
    block_end: Int,
    last: Bool,
    level: Int,
    effective_window: Int,
    mut rep: List[Int],
    mut scratch: EncodeScratch,
    mut out: List[UInt8],
):
    """Encodes src[base+block_start .. base+block_end]; positions are relative to `base` (the Rust
    code passes `&src[base..]`), hash-chain entries are stored relative to `base`."""
    var fast = scratch.fast
    var block_len = block_end - block_start
    var abs_start = base + block_start
    var abs_end = base + block_end
    if block_len == 0:
        write_block_header(out, last, 0, 0)
        return
    var same: Bool
    if fast:
        same = is_all_same_byte_fast(src, abs_start, abs_end)
    else:
        same = is_all_same_byte(src, abs_start, abs_end)
    if block_len >= 2 and same:
        write_block_header(out, last, 1, block_len)
        out.append(src[abs_start])
        return
    if level <= 0 or block_len < 16:
        write_block_header(out, last, 0, block_len)
        for i in range(abs_start, abs_end):
            out.append(src[i])
        return

    scratch.ensure_lz77()
    scratch.literals.clear()
    scratch.seqs.clear()
    scratch.comp_buf.clear()

    var cfg = level_config(level)
    var max_dist = min(effective_window, ENC_WINDOW)
    var saved0 = rep[0]
    var saved1 = rep[1]
    var saved2 = rep[2]
    var pos = block_start
    var anchor = block_start

    while pos < block_end:
        var max_match = block_end - pos
        var lit_len = pos - anchor
        var best_len = 0
        var best_off = 0

        if max_match >= 3 and pos > 0:
            for k in range(3):
                var cand_off: Int
                if lit_len > 0:
                    cand_off = rep[k]
                elif k == 2:
                    cand_off = rep[0] - 1 if rep[0] > 0 else 0
                else:
                    cand_off = rep[k + 1]
                if cand_off > 0 and cand_off <= pos and cand_off <= max_dist:
                    var ml = _ml(fast, src, base + pos - cand_off, base + pos, max_match)
                    if ml >= 3 and ml > best_len:
                        best_len = ml
                        best_off = cand_off

        var stop_len = min(cfg.nice_len, max_match)
        if max_match >= 4 and best_len < stop_len:
            var h = hash4(src, base + pos)
            var target4 = _read4(src, base + pos)
            var end_byte = src[base + pos + best_len]
            var cand = scratch.head[h]
            var chain = cfg.max_chain
            var min_pos = pos - max_dist if pos > max_dist else 0
            while cand != NONE and chain > 0:
                var c = cand
                if c < min_pos or c >= pos:
                    break
                if src[base + c + best_len] == end_byte and _read4(src, base + c) == target4:
                    var ml = 4 + _ml(fast, src, base + c + 4, base + pos + 4, max_match - 4)
                    if ml > best_len:
                        best_len = ml
                        best_off = pos - c
                        if best_len >= stop_len:
                            break
                        end_byte = src[base + pos + best_len]
                var nxt = scratch.prev[c & ENC_WINDOW_MASK]
                if nxt >= cand:
                    break
                cand = nxt
                chain -= 1

        if max_match >= 4:
            scratch.insert(src, base, pos)

        if best_len >= 3:
            for i in range(base + anchor, base + pos):
                scratch.literals.append(src[i])
            var of_val = encode_offset(rep, best_off, lit_len)
            var ll = ll_code_and_extra(scratch.codes, lit_len)
            var ofc = of_code_and_extra(of_val)
            var ml = ml_code_and_extra(scratch.codes, best_len)
            scratch.seqs.append(
                EncodedSeq(ll.code, ll.bits, ll.extra, ofc.code, ofc.extra, ml.code, ml.bits, ml.extra)
            )
            var limit = min(pos + best_len, block_end - 3 if block_end > 3 else 0)
            limit = min(limit, pos + 1 + cfg.max_insert)
            var p = pos + 1
            while p < limit:
                scratch.insert(src, base, p)
                p += 1
            pos += best_len
            anchor = pos
        else:
            pos += 1

    if len(scratch.seqs) == 0:
        rep[0] = saved0
        rep[1] = saved1
        rep[2] = saved2
        write_block_header(out, last, 0, block_len)
        for i in range(abs_start, abs_end):
            out.append(src[i])
        return
    for i in range(base + anchor, abs_end):
        scratch.literals.append(src[i])
    write_raw_or_rle_literals(scratch.comp_buf, scratch.literals)
    encode_sequences_section(scratch.seqs, scratch.predef, scratch.comp_buf)

    if len(scratch.comp_buf) < block_len:
        write_block_header(out, last, 2, len(scratch.comp_buf))
        for i in range(len(scratch.comp_buf)):
            out.append(scratch.comp_buf[i])
    else:
        rep[0] = saved0
        rep[1] = saved1
        rep[2] = saved2
        write_block_header(out, last, 0, block_len)
        for i in range(abs_start, abs_end):
            out.append(src[i])


def compress(src: List[UInt8], level: Int) raises -> List[UInt8]:
    return compress_with_options(src, EncodeOptions.new(level))


def compress_with_options(src: List[UInt8], options: EncodeOptions) raises -> List[UInt8]:
    var scratch = EncodeScratch()
    var out = List[UInt8]()
    compress_with_scratch(src, options, out, scratch)
    return out^


def compress_into(src: List[UInt8], options: EncodeOptions, mut out: List[UInt8]) raises:
    var scratch = EncodeScratch()
    compress_with_scratch(src, options, out, scratch)


def compress_with_scratch(
    src: List[UInt8], options: EncodeOptions, mut out: List[UInt8], mut scratch: EncodeScratch
) raises:
    scratch.clear()
    var info = write_frame_header(out, True, len(src), options.window_log, options.checksum)
    if len(src) == 0:
        write_block_header(out, True, 0, 0)
    else:
        var rep: List[Int] = [1, 4, 8]
        var base = 0
        var pos = 0
        while pos < len(src):
            var end = min(pos + info.max_block_size, len(src))
            if end - base >= SLIDE_AT:
                scratch.clear()
                base = pos - ENC_WINDOW if pos > ENC_WINDOW else 0
            var last = end == len(src)
            encode_block(
                src, base, pos - base, end - base, last, options.level, info.effective_window, rep, scratch, out
            )
            pos = end
    if options.checksum:
        var cs = Int(xxhash64(src, 0) & 0xFFFFFFFF)
        for i in range(4):
            out.append(UInt8((cs >> (8 * i)) & 0xFF))
