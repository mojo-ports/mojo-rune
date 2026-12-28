# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image/src/ktx2/zstd/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure RFC 8878 Zstandard frame decompressor for KTX2 supercompression scheme 2.

Deviations (Mojo 1.3):
- Rust `OutputSink` trait is replaced by one concrete `ZOut` (a preallocated `List[UInt8]` plus `written`).
  The Rust `Vec<u8>` sink exists only under `cfg(test)`; `decompress` below is its equivalent.
- `decompress_into` copies the decoded bytes into the caller's `dst` list (Rust writes in place).
- The XXH64 checksum is `rune_zstd.zstd_xxhash64.xxhash64` (same algorithm, already ported).
- Rust `Result<_, ImageError>` is `raises` with the `ImageError("KTX2 zstd: ...")` message.
"""

from rune_image.ktx2.zstd.tables import (
    FseTable,
    HuffTable,
    RevBitReader,
    ll_base_table,
    ll_bits_table,
    ml_base_table,
    ml_bits_table,
    predef_ll_table,
    predef_ml_table,
    predef_of_table,
    sub_bytes,
    sub_tail,
    zerr,
)
from rune_zstd.zstd_xxhash64 import xxhash64


comptime ZSTD_MAGIC: UInt64 = 0xFD2FB528
comptime SKIPPABLE_MAGIC_LO: UInt64 = 0x184D2A50
comptime SKIPPABLE_MAGIC_HI: UInt64 = 0x184D2A5F
comptime MAX_BLOCK_SIZE: Int = 128 * 1024
comptime MAX_WINDOW_SIZE: Int = 128 * 1024 * 1024
comptime INT_MAX_U64: UInt64 = 0x7FFFFFFFFFFFFFFF


struct FrameState(Movable):
    """Rust `FrameState`: Huffman and sequence tables plus the three repeat offsets."""

    var huff: HuffTable
    var ll: FseTable
    var of: FseTable
    var ml: FseTable
    var rep: List[Int]

    def __init__(out self):
        self.huff = HuffTable()
        self.ll = FseTable()
        self.of = FseTable()
        self.ml = FseTable()
        self.rep = List[Int]()
        self.rep.append(1)
        self.rep.append(4)
        self.rep.append(8)

    def reset_frame(mut self):
        self.huff.clear()
        self.ll.clear()
        self.of.clear()
        self.ml.clear()
        self.rep = List[Int]()
        self.rep.append(1)
        self.rep.append(4)
        self.rep.append(8)


struct ZOut(Movable):
    """Output buffer with `written` bytes filled. `buf` length is the output limit."""

    var buf: List[UInt8]
    var written: Int

    def __init__(out self, var buf: List[UInt8]):
        self.buf = buf^
        self.written = 0

    def push_range(mut self, src: List[UInt8], start: Int, end: Int):
        for k in range(end - start):
            self.buf[self.written + k] = src[start + k]
        self.written += end - start

    def push_repeat(mut self, byte: UInt8, count: Int):
        for k in range(count):
            self.buf[self.written + k] = byte
        self.written += count

    def copy_match(mut self, start: Int, length: Int):
        """Byte-wise forward copy from `start` to `written`. Every caller keeps the source ending at or
        before `written`, so this matches Rust `copy_within` for the non-overlapping case it uses."""
        for k in range(length):
            self.buf[self.written + k] = self.buf[start + k]
        self.written += length


def read_le(input: List[UInt8], pos: Int, nbytes: Int, msg: String) raises -> UInt64:
    if pos < 0 or pos + nbytes > len(input):
        raise zerr(msg)
    var v: UInt64 = 0
    for k in range(nbytes):
        v |= UInt64(input[pos + k]) << UInt64(8 * k)
    return v


def decode_literals(
    block: List[UInt8], max_blk: Int, mut state: FrameState, mut literals: List[UInt8]
) raises -> Int:
    literals.clear()
    if len(block) == 0:
        raise zerr("empty compressed block")
    var h0 = Int(block[0])
    var lit_type = h0 & 3
    var size_fmt = (h0 >> 2) & 3
    if lit_type <= 1:
        var regen: Int
        var hdr_len: Int
        if size_fmt == 0 or size_fmt == 2:
            regen = h0 >> 3
            hdr_len = 1
        elif size_fmt == 1:
            if len(block) < 2:
                raise zerr("truncated literals header")
            regen = ((Int(block[0]) | (Int(block[1]) << 8)) >> 4) & 0xFFF
            hdr_len = 2
        else:
            if len(block) < 3:
                raise zerr("truncated literals header")
            var v = Int(block[0]) | (Int(block[1]) << 8) | (Int(block[2]) << 16)
            regen = (v >> 4) & 0xFFFFF
            hdr_len = 3
        if regen > max_blk:
            raise zerr("literals exceed block limit")
        if lit_type == 0:
            literals = sub_bytes(block, hdr_len, hdr_len + regen, "truncated raw literals")
            return hdr_len + regen
        if hdr_len >= len(block):
            raise zerr("truncated RLE literal")
        var byte = block[hdr_len]
        literals.resize(regen, byte)
        return hdr_len + 1

    var single_stream: Bool
    var regen: Int
    var comp: Int
    var hdr_len: Int
    if size_fmt == 0 or size_fmt == 1:
        if len(block) < 3:
            raise zerr("truncated compressed literals header")
        var v = (Int(block[0]) | (Int(block[1]) << 8) | (Int(block[2]) << 16)) >> 4
        single_stream = size_fmt == 0
        regen = v & 0x3FF
        comp = (v >> 10) & 0x3FF
        hdr_len = 3
    elif size_fmt == 2:
        if len(block) < 4:
            raise zerr("truncated compressed literals header")
        var v = Int(read_le(block, 0, 4, "truncated compressed literals header") >> 4)
        single_stream = False
        regen = v & 0x3FFF
        comp = (v >> 14) & 0x3FFF
        hdr_len = 4
    else:
        if len(block) < 5:
            raise zerr("truncated compressed literals header")
        var v = Int(read_le(block, 0, 5, "truncated compressed literals header") >> 4)
        single_stream = False
        regen = v & 0x3FFFF
        comp = (v >> 18) & 0x3FFFF
        hdr_len = 5
    if regen > max_blk:
        raise zerr("compressed literals exceed block limit")
    var payload = sub_bytes(block, hdr_len, hdr_len + comp, "truncated compressed literals")
    var stream_start = 0
    if lit_type == 2:
        stream_start = state.huff.read_into(payload)
    elif state.huff.is_empty():
        raise zerr("treeless literals without previous Huffman table")
    var streams = sub_tail(payload, stream_start, "missing Huffman streams")
    if single_stream:
        state.huff.decode_stream(streams, literals, regen)
    else:
        state.huff.decode_four_streams(streams, literals, regen)
    return hdr_len + comp


def load_seq_table(
    mode: Int,
    section: List[UInt8],
    pos: Int,
    mut prev: FseTable,
    predef: List[Int],
    predef_log: Int,
    max_sym: Int,
    max_log: Int,
) raises -> Int:
    if mode == 0:
        prev.from_probs_into(predef, predef_log)
        return 0
    if mode == 1:
        if pos >= len(section):
            raise zerr("truncated RLE sequence table")
        var sym = Int(section[pos])
        if sym > max_sym:
            raise zerr("RLE sequence symbol out of range")
        prev.set_rle(sym)
        return 1
    if mode == 2:
        var tail = sub_tail(section, pos, "truncated FSE sequence table")
        return prev.read_into(tail, max_sym, max_log)
    if prev.is_empty():
        raise zerr("repeat sequence table without previous table")
    return 0


def decode_sequences(
    section: List[UInt8],
    literals: List[UInt8],
    mut state: FrameState,
    frame_start: Int,
    window_size: Int,
    max_output: Int,
    mut out: ZOut,
) raises:
    if len(section) == 0:
        raise zerr("missing sequences section")
    var b0 = Int(section[0])
    var num_seq: Int
    var pos: Int
    if b0 == 0:
        num_seq = 0
        pos = 1
    elif b0 < 128:
        num_seq = b0
        pos = 1
    elif b0 < 255:
        if len(section) < 2:
            raise zerr("truncated sequence count")
        num_seq = ((b0 - 128) << 8) + Int(section[1])
        pos = 2
    else:
        if len(section) < 3:
            raise zerr("truncated sequence count")
        num_seq = Int(section[1]) + (Int(section[2]) << 8) + 0x7F00
        pos = 3
    if num_seq == 0:
        if len(literals) > max_output - out.written:
            raise zerr("decompressed output exceeds limit")
        out.push_range(literals, 0, len(literals))
        return
    if pos >= len(section):
        raise zerr("missing sequence compression modes")
    var modes = Int(section[pos])
    pos += 1
    if (modes & 3) != 0:
        raise zerr("non-zero reserved sequence mode bits")
    var ll_mode = (modes >> 6) & 3
    var of_mode = (modes >> 4) & 3
    var ml_mode = (modes >> 2) & 3
    pos += load_seq_table(ll_mode, section, pos, state.ll, predef_ll_table(), 6, 35, 9)
    pos += load_seq_table(of_mode, section, pos, state.of, predef_of_table(), 5, 31, 8)
    pos += load_seq_table(ml_mode, section, pos, state.ml, predef_ml_table(), 6, 52, 9)

    var ll_base = ll_base_table()
    var ll_bits = ll_bits_table()
    var ml_base = ml_base_table()
    var ml_bits = ml_bits_table()

    var br = RevBitReader(sub_tail(section, pos, "missing sequence bitstream"))
    var ll_s = br.read_bits(state.ll.accuracy_log)
    var of_s = br.read_bits(state.of.accuracy_log)
    var ml_s = br.read_bits(state.ml.accuracy_log)
    var lit_pos = 0

    for i in range(num_seq):
        if ll_s >= len(state.ll.entries):
            raise zerr("LL state out of bounds")
        if of_s >= len(state.of.entries):
            raise zerr("OF state out of bounds")
        if ml_s >= len(state.ml.entries):
            raise zerr("ML state out of bounds")
        var ll_e = state.ll.entries[ll_s]
        var of_e = state.of.entries[of_s]
        var ml_e = state.ml.entries[ml_s]
        var of_code = of_e.symbol
        var ml_code = ml_e.symbol
        var ll_code = ll_e.symbol
        if of_code > 31 or ml_code >= len(ml_base) or ll_code >= len(ll_base):
            raise zerr("sequence code out of range")
        var of_extra = br.read_bits(of_code)
        var ml_extra = br.read_bits(ml_bits[ml_code])
        var ll_extra = br.read_bits(ll_bits[ll_code])
        if i + 1 < num_seq:
            ll_s = ll_e.baseline + br.read_bits(ll_e.nb_bits)
            ml_s = ml_e.baseline + br.read_bits(ml_e.nb_bits)
            of_s = of_e.baseline + br.read_bits(of_e.nb_bits)
        var lit_len = ll_base[ll_code] + ll_extra
        var match_len = ml_base[ml_code] + ml_extra
        var of_val = (1 << of_code) + of_extra
        var offset: Int
        if of_val > 3:
            offset = of_val - 3
            var r0 = state.rep[0]
            var r1 = state.rep[1]
            state.rep = List[Int]()
            state.rep.append(offset)
            state.rep.append(r0)
            state.rep.append(r1)
        else:
            var idx = (of_val - 1) + (1 if lit_len == 0 else 0)
            var r0 = state.rep[0]
            var r1 = state.rep[1]
            var r2 = state.rep[2]
            if idx == 3:
                if r0 <= 1:
                    raise zerr("zero repeat offset")
                offset = r0 - 1
                state.rep = List[Int]()
                state.rep.append(offset)
                state.rep.append(r0)
                state.rep.append(r1)
            else:
                offset = state.rep[idx]
                if idx == 1:
                    state.rep = List[Int]()
                    state.rep.append(r1)
                    state.rep.append(r0)
                    state.rep.append(r2)
                elif idx == 2:
                    state.rep = List[Int]()
                    state.rep.append(r2)
                    state.rep.append(r0)
                    state.rep.append(r1)
        var lit_end = lit_pos + lit_len
        if lit_end > len(literals):
            raise zerr("literals exhausted")
        var next_len = out.written + lit_len + match_len
        if next_len > max_output:
            raise zerr("decompressed output exceeds limit")
        out.push_range(literals, lit_pos, lit_end)
        lit_pos = lit_end
        if offset == 0 or offset > out.written - frame_start or offset > window_size:
            raise zerr("match offset out of window")
        var match_start = out.written - offset
        if offset >= match_len:
            out.copy_match(match_start, match_len)
        elif offset == 1:
            var byte = out.buf[match_start]
            out.push_repeat(byte, match_len)
        else:
            # Overlapping match (`1 < offset < match_len`): exponential doubling, as in upstream.
            var avail = offset
            var remaining = match_len
            while remaining > avail:
                out.copy_match(match_start, avail)
                remaining -= avail
                avail <<= 1
            out.copy_match(match_start, remaining)
    if not br.is_empty():
        raise zerr("trailing bits in sequence bitstream")
    if len(literals) - lit_pos > max_output - out.written:
        raise zerr("decompressed output exceeds limit")
    out.push_range(literals, lit_pos, len(literals))


def decompress_impl(input: List[UInt8], max_output: Int, mut out: ZOut) raises:
    """Decompresses concatenated RFC 8878 frames (skipping skippable frames) into `out`."""
    var pos = 0
    var n = len(input)
    var literals = List[UInt8]()
    var state = FrameState()
    var saw_frame = False

    while pos < n:
        var magic = read_le(input, pos, 4, "truncated frame magic")
        pos += 4
        if magic >= SKIPPABLE_MAGIC_LO and magic <= SKIPPABLE_MAGIC_HI:
            var skip = Int(read_le(input, pos, 4, "truncated skippable frame"))
            pos = pos + 4 + skip
            if pos > n:
                raise zerr("truncated skippable frame body")
            continue
        if magic != ZSTD_MAGIC:
            raise zerr("invalid zstd magic")
        saw_frame = True
        if pos >= n:
            raise zerr("truncated frame header descriptor")
        var fhd = Int(input[pos])
        pos += 1
        if (fhd & 0x18) != 0:
            raise zerr("reserved frame header bit set")
        var fcs_flag = (fhd >> 6) & 3
        var single_segment = ((fhd >> 5) & 1) != 0
        var has_checksum = ((fhd >> 2) & 1) != 0
        var dict_flag = fhd & 3
        var window_size = 0
        if not single_segment:
            if pos >= n:
                raise zerr("truncated window descriptor")
            var wd = Int(input[pos])
            pos += 1
            var exp = wd >> 3
            var mant = wd & 7
            var base = 1 << (10 + exp)
            var ws = base + (base >> 3) * mant
            window_size = ws if ws < MAX_WINDOW_SIZE else MAX_WINDOW_SIZE
        var dict_bytes = 0
        if dict_flag == 1:
            dict_bytes = 1
        elif dict_flag == 2:
            dict_bytes = 2
        elif dict_flag == 3:
            dict_bytes = 4
        if dict_bytes > 0:
            var db = sub_bytes(input, pos, pos + dict_bytes, "truncated dictionary id")
            pos += dict_bytes
            for b in db:
                if b != 0:
                    raise zerr("external zstd dictionaries are unsupported")
        var has_fcs = False
        var fcs = 0
        if fcs_flag == 0 and single_segment:
            has_fcs = True
            fcs = Int(read_le(input, pos, 1, "truncated content size"))
            pos += 1
        elif fcs_flag == 1:
            has_fcs = True
            fcs = Int(read_le(input, pos, 2, "truncated content size")) + 256
            pos += 2
        elif fcs_flag == 2:
            has_fcs = True
            fcs = Int(read_le(input, pos, 4, "truncated content size"))
            pos += 4
        elif fcs_flag == 3:
            has_fcs = True
            var v = read_le(input, pos, 8, "truncated content size")
            pos += 8
            if v > INT_MAX_U64:
                raise zerr("content size exceeds platform limit")
            fcs = Int(v)
        if has_fcs:
            if fcs > max_output - out.written:
                raise zerr("declared frame content size exceeds limit")
            if single_segment:
                window_size = fcs if fcs > 1 else 1
        elif window_size == 0:
            window_size = max_output if max_output > 1024 else 1024
        var frame_start = out.written
        state.reset_frame()
        while True:
            if pos + 3 > n:
                raise zerr("truncated block header")
            var bh = Int(input[pos]) | (Int(input[pos + 1]) << 8) | (Int(input[pos + 2]) << 16)
            pos += 3
            var last_block = (bh & 1) != 0
            var block_type = (bh >> 1) & 3
            var block_size = bh >> 3
            var max_blk = MAX_BLOCK_SIZE if MAX_BLOCK_SIZE < window_size else window_size
            if block_size > max_blk:
                raise zerr("block size exceeds RFC 8878 limit")
            if block_type == 0:
                var src = sub_bytes(input, pos, pos + block_size, "truncated raw block")
                pos += block_size
                if block_size > max_output - out.written:
                    raise zerr("decompressed output exceeds limit")
                out.push_range(src, 0, block_size)
            elif block_type == 1:
                if pos >= n:
                    raise zerr("truncated RLE block")
                var byte = input[pos]
                pos += 1
                if block_size > max_output - out.written:
                    raise zerr("decompressed output exceeds limit")
                out.push_repeat(byte, block_size)
            elif block_type == 2:
                var block = sub_bytes(input, pos, pos + block_size, "truncated compressed block")
                pos += block_size
                var lit_used = decode_literals(block, max_blk, state, literals)
                var seq_section = sub_tail(block, lit_used, "missing sequences section")
                var block_max_output = out.written + max_blk
                if max_output < block_max_output:
                    block_max_output = max_output
                decode_sequences(
                    seq_section, literals, state, frame_start, window_size, block_max_output, out
                )
            else:
                raise zerr("reserved block type")
            if last_block:
                break
        if has_fcs and out.written - frame_start != fcs:
            raise zerr("decompressed frame size mismatch")
        if has_checksum:
            var want = read_le(input, pos, 4, "truncated content checksum")
            pos += 4
            var got = xxhash64(out.buf, 0, frame_start, out.written) & 0xFFFFFFFF
            if got != want:
                raise zerr("content checksum mismatch")
    if not saw_frame:
        raise zerr("empty zstd stream")


def decompress_into(input: List[UInt8], mut dst: List[UInt8]) raises -> Int:
    """Rust `decompress_into`: decodes into `dst` (the output limit is `len(dst)`) and returns bytes written."""
    var max_output = len(dst)
    var out = ZOut(List[UInt8](length=max_output, fill=0))
    decompress_impl(input, max_output, out)
    for i in range(out.written):
        dst[i] = out.buf[i]
    return out.written


def decompress(input: List[UInt8], max_output: Int) raises -> List[UInt8]:
    """Rust test-only `decompress` (Vec sink): returns the decoded bytes, at most `max_output`."""
    var out = ZOut(List[UInt8](length=max_output, fill=0))
    decompress_impl(input, max_output, out)
    var res = List[UInt8](capacity=out.written)
    for i in range(out.written):
        res.append(out.buf[i])
    return res^
