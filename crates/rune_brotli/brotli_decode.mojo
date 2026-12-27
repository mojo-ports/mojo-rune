# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-brotli/src/decode.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 7932 Brotli meta-block decoder.

Deviations from Rust: output is an `OutBuf` (a zero-filled `List` with a logical length) so hot
loops can write through raw pointers; `decompress_into` moves the caller's `out` in and back out,
so partial output stays visible after an error exactly like the Rust `&mut Vec<u8>`. `OutOfMemory`
is never raised. Errors are `Error("<variant>")` strings, see `brotli_error.mojo`.
"""

from rune_brotli.brotli_mem import memcpy_bytes, memset_bytes

from rune_brotli.brotli_bit import BitReader
from rune_brotli.brotli_context import (
    DISTANCE_CONTEXT_BITS,
    LITERAL_CONTEXT_BITS,
    build_context_lut,
    decode_context_map,
)
from rune_brotli.brotli_dict import DictTables, MAX_TRANSFORMED_WORD_LEN, MAX_WORD_LEN, MIN_WORD_LEN, decode_word
from rune_brotli.brotli_error import INT_MAX, input_limit_error, output_limit_error
from rune_brotli.brotli_huffman import HuffmanTable, HuffmanTreeGroup, decode_literals
from rune_brotli.brotli_tables import (
    block_len_nbits,
    block_len_offset,
    CMD_COPY_EXTRA_SHIFT,
    CMD_COPY_OFFSET_SHIFT,
    CMD_DIST_CONTEXT_SHIFT,
    CMD_IMPLICIT_SHIFT,
    CMD_INSERT_EXTRA_SHIFT,
    INITIAL_DIST_RB0,
    INITIAL_DIST_RB1,
    INITIAL_DIST_RB2,
    INITIAL_DIST_RB3,
    MAX_ALLOWED_DISTANCE,
    NUM_BLOCK_LENGTH_CODES,
    NUM_DISTANCE_SHORT_CODES,
    NUM_INSERT_AND_COPY_CODES,
    NUM_LITERAL_CODES,
    WINDOW_GAP,
    build_cmd_lut,
    decode_window_bits,
    distance_alphabet_size,
)

comptime LITERAL_CONTEXT_SIZE: Int = 1 << LITERAL_CONTEXT_BITS
comptime MAX_BLOCK_TYPES: Int = 256


struct OutBuf(Movable):
    """Output buffer: `buf` is the backing store (zero-filled), `n` the logical length."""

    var buf: List[UInt8]
    var n: Int

    def __init__(out self):
        self.buf = List[UInt8]()
        self.n = 0

    @always_inline
    def ensure(mut self, extra: Int, target_len: Int):
        """Guarantees `len(buf) - n >= extra` (callers keep `n + extra <= target_len`)."""
        if len(self.buf) - self.n >= extra:
            return
        var remaining = target_len - self.n
        var grow = min(max(max(len(self.buf), 64), extra), remaining)
        self.buf.resize(self.n + grow, 0)

    @always_inline
    def ptr(mut self) -> Pointer[UInt8, MutAnyOrigin]:
        return self.buf.unsafe_ptr().unsafe_origin_cast[MutAnyOrigin]()


@always_inline
def _check_output_limit(current: Int, add: Int, max_output_bytes: Int) raises -> Int:
    if add > INT_MAX - current:
        raise output_limit_error(-1)
    var target = current + add
    if target > max_output_bytes:
        raise output_limit_error(target)
    return target


def decompress(input: List[UInt8]) raises -> List[UInt8]:
    """Decompresses a Brotli stream with no explicit output limit."""
    return decompress_limit(input, INT_MAX)


def decompress_limit(input: List[UInt8], max_output_bytes: Int) raises -> List[UInt8]:
    """Like `decompress`, but fails with `OutputLimitExceeded` beyond `max_output_bytes` and with
    `InvalidPadding` if trailing bytes follow the final meta-block."""
    var out = List[UInt8]()
    var consumed = decompress_into(input, out, max_output_bytes)
    if consumed != len(input):
        raise Error("InvalidPadding")
    return out^


def decompress_into(input: List[UInt8], mut out: List[UInt8], max_output_bytes: Int) raises -> Int:
    """Appends the decompressed bytes to `out`, capping total `len(out)` at `max_output_bytes`.

    Returns the number of input bytes consumed up to the byte-aligned end of the final meta-block.
    Back-references and literal contexts are confined to bytes written by this call. On error `out`
    holds the bytes decoded so far."""
    if len(out) > max_output_bytes:
        raise output_limit_error(len(out))
    var ob = OutBuf()
    ob.n = len(out)
    swap(ob.buf, out)
    var consumed = 0
    var err = String("")
    var failed = False
    try:
        consumed = _decompress_core(input, ob, max_output_bytes)
    except e:
        failed = True
        err = String(e)
    ob.buf.resize(ob.n, 0)
    swap(ob.buf, out)
    if failed:
        raise Error(err)
    return consumed


def _decompress_core(input: List[UInt8], mut ob: OutBuf, max_output_bytes: Int) raises -> Int:
    var out_base = ob.n
    var bits = BitReader(input)
    var wbits = decode_window_bits(bits)
    var max_backward = (1 << wbits) - WINDOW_GAP
    var dist_ring = DistRing()
    var tabs = Tables()

    while True:
        var h_is_last = bits.read_bits(1) != 0
        # Meta-block header: kind 0 = LastEmpty, 1 = Metadata, 2 = Uncompressed, 3 = Compressed.
        var kind: Int
        var mlen = 0
        if h_is_last and bits.read_bits(1) != 0:
            kind = 0
        else:
            var mnibbles_code = bits.read_bits(2)
            if mnibbles_code == 3:
                if bits.read_bits(1) != 0:
                    raise Error("InvalidHeader")
                var mskiplen = bits.read_bits(2)
                var skip_bytes = 0
                if mskiplen != 0:
                    for i in range(mskiplen):
                        var byte = bits.read_bits(8)
                        if i + 1 == mskiplen and mskiplen > 1 and byte == 0:
                            raise Error("InvalidHeader")
                        skip_bytes |= byte << (i * 8)
                    skip_bytes += 1
                kind = 1
                mlen = skip_bytes
            else:
                var mnibbles = mnibbles_code + 4
                for i in range(mnibbles):
                    var nibble = bits.read_bits(4)
                    if i + 1 == mnibbles and mnibbles > 4 and nibble == 0:
                        raise Error("InvalidHeader")
                    mlen |= nibble << (i * 4)
                mlen += 1
                var is_uncompressed = (not h_is_last) and bits.read_bits(1) != 0
                kind = 2 if is_uncompressed else 3

        if kind == 0:
            bits.align_byte()
            break
        elif kind == 1:
            bits.align_byte()
            _ = bits.read_aligned_slice(mlen)
        elif kind == 2:
            _ = _check_output_limit(ob.n, mlen, max_output_bytes)
            bits.align_byte()
            var start = bits.read_aligned_slice(mlen)
            ob.ensure(mlen, ob.n + mlen)
            memcpy_bytes(ob.ptr().unsafe_offset(ob.n), input.unsafe_ptr().unsafe_offset(start), mlen)
            ob.n += mlen
        else:
            var target_len = _check_output_limit(ob.n, mlen, max_output_bytes)
            # Pre-reserve a bounded estimate so typical meta-blocks avoid repeated doubling without
            # trusting an arbitrary 16 MiB header on tiny input.
            var remaining_approx = max(len(input) - (bits.bit_pos() >> 3), 0)
            var hint = min(min(mlen, max(remaining_approx * 4, 4_096)), max(target_len - ob.n, 0))
            ob.ensure(hint, ob.n + hint)
            _decode_compressed_metablock(
                bits, ob, out_base, max_backward, mlen, target_len, dist_ring, tabs
            )
        if h_is_last:
            bits.align_byte()
            break

    return bits.byte_pos()


struct Tables(Movable):
    """Per-call lookup tables built once."""

    var cmd_lut: List[Int]
    var ctx_lut: List[UInt8]
    var dict: DictTables

    def __init__(out self):
        self.cmd_lut = build_cmd_lut()
        self.ctx_lut = build_context_lut()
        self.dict = DictTables()


struct DistRing(Movable):
    var rb: SIMD[DType.int64, 4]
    var idx: Int

    def __init__(out self):
        self.rb = SIMD[DType.int64, 4](
            Int64(INITIAL_DIST_RB0), Int64(INITIAL_DIST_RB1), Int64(INITIAL_DIST_RB2), Int64(INITIAL_DIST_RB3)
        )
        self.idx = 0

    @always_inline
    def last(self) -> Int:
        return Int(self.rb[(self.idx - 1) & 3])

    @always_inline
    def short_code(self, code: Int) raises -> Int:
        var index_offset: Int
        var value_offset: Int
        # SHORT_DIST_INDEX_OFFSET / SHORT_DIST_VALUE_OFFSET inlined.
        if code < 4:
            index_offset = 3 - code
            value_offset = 0
        else:
            var k = code - 4
            index_offset = 3 if k < 6 else 2
            var j = k if k < 6 else k - 6
            var mag = (j >> 1) + 1
            value_offset = mag if (j & 1) == 1 else -mag
        var slot = (self.idx + index_offset) & 3
        var dist = Int(self.rb[slot]) + value_offset
        if dist <= 0:
            raise Error("InvalidDistance")
        return dist

    @always_inline
    def push(mut self, dist: Int):
        self.rb[self.idx & 3] = Int64(dist)
        self.idx += 1


struct BlockStream(Movable):
    var curr_type: Int
    var remaining: Int
    var is_multi: Bool
    var num_types: Int
    var prev_type: Int
    var type_tree: HuffmanTable
    var len_tree: HuffmanTable

    def __init__(out self):
        self.curr_type = 0
        self.remaining = 0
        self.is_multi = False
        self.num_types = 1
        self.prev_type = 1
        self.type_tree = HuffmanTable()
        self.len_tree = HuffmanTable()

    @staticmethod
    def read(mut bits: BitReader) raises -> BlockStream:
        var s = BlockStream()
        var num_types = bits.decode_var_len_uint8() + 1
        if num_types == 1:
            return s^
        s.type_tree = HuffmanTable.read(bits, num_types + 2)
        s.len_tree = HuffmanTable.read(bits, NUM_BLOCK_LENGTH_CODES)
        s.remaining = _read_block_length(bits, s.len_tree)
        s.is_multi = True
        s.num_types = num_types
        s.prev_type = 1
        return s^

    @always_inline
    def next_type(mut self, mut bits: BitReader) raises -> Int:
        if self.is_multi:
            if self.remaining == 0:
                self.advance_block(bits)
            self.remaining -= 1
        return self.curr_type

    @always_inline
    def take_run(mut self, want: Int, mut bits: BitReader, mut run: Int) raises -> Int:
        """Consumes up to `want` (>= 1) symbols from the active block, switching blocks first when
        a multi-block stream has `remaining == 0`. Returns the block type; `run` gets the count."""
        if not self.is_multi:
            run = want
            return self.curr_type
        if self.remaining == 0:
            self.advance_block(bits)
        run = min(want, self.remaining)
        self.remaining -= run
        return self.curr_type

    @no_inline
    def advance_block(mut self, mut bits: BitReader) raises:
        if not self.is_multi:
            raise Error("InvalidBlockLength")
        var code = self.type_tree.decode(bits)
        var nxt: Int
        if code == 0:
            nxt = self.prev_type
        elif code == 1:
            nxt = self.curr_type + 1
        else:
            nxt = code - 2
        if nxt >= self.num_types:
            nxt -= self.num_types
        self.prev_type = self.curr_type
        self.curr_type = nxt
        self.remaining = _read_block_length(bits, self.len_tree)


@always_inline
def _read_block_length(mut bits: BitReader, tree: HuffmanTable) raises -> Int:
    var code = tree.decode(bits)
    var extra = bits.read_bits(block_len_nbits(code))
    return block_len_offset(code) + extra


@always_inline
def _decode_distance(
    mut bits: BitReader, dcode: Int, npostfix: Int, ndirect: Int, dist_ring: DistRing, mut is_code0: Bool
) raises -> Int:
    if dcode < NUM_DISTANCE_SHORT_CODES:
        is_code0 = dcode == 0
        return dist_ring.short_code(dcode)
    is_code0 = False
    if dcode < NUM_DISTANCE_SHORT_CODES + ndirect:
        return dcode - NUM_DISTANCE_SHORT_CODES + 1
    var adjusted = dcode - NUM_DISTANCE_SHORT_CODES - ndirect
    var postfix = adjusted & ((1 << npostfix) - 1)
    var shifted = adjusted >> npostfix
    var nbits = (shifted >> 1) + 1
    var extra = bits.read_bits(nbits)
    var offset = ((2 + (shifted & 1)) << nbits) - 4
    return 1 + ndirect + ((offset + extra) << npostfix) + postfix


def _decode_compressed_metablock(
    mut bits: BitReader,
    mut ob: OutBuf,
    out_base: Int,
    max_backward: Int,
    mlen: Int,
    target_len: Int,
    mut dist_ring: DistRing,
    tabs: Tables,
) raises:
    var lit_block = BlockStream.read(bits)
    var cmd_block = BlockStream.read(bits)
    var dist_block = BlockStream.read(bits)

    var dist_params = bits.read_bits(6)
    var npostfix = dist_params & 3
    var ndirect = (dist_params >> 2) << npostfix

    var num_lit_types = lit_block.num_types
    var ctx_modes = List[Int](capacity=num_lit_types)
    for _ in range(num_lit_types):
        ctx_modes.append(bits.read_bits(2))

    var lit_cmap = List[UInt8]()
    var num_lit_trees = decode_context_map(bits, num_lit_types << LITERAL_CONTEXT_BITS, lit_cmap)
    var dist_cmap = List[UInt8]()
    var num_dist_trees = decode_context_map(bits, dist_block.num_types << DISTANCE_CONTEXT_BITS, dist_cmap)
    var num_dist_syms = distance_alphabet_size(npostfix, ndirect)

    var lit_trees = HuffmanTreeGroup.read(bits, num_lit_trees, NUM_LITERAL_CODES)
    var cmd_trees = HuffmanTreeGroup.read(bits, cmd_block.num_types, NUM_INSERT_AND_COPY_CODES)
    var dist_trees = HuffmanTreeGroup.read(bits, num_dist_trees, num_dist_syms)

    # uniform_lit_trees[t] = the single tree used by every context of block type t, or -1.
    var uniform_lit_trees = List[Int](length=num_lit_types, fill=-1)
    if num_lit_trees == 1:
        for t in range(num_lit_types):
            uniform_lit_trees[t] = 0
    else:
        for t in range(num_lit_types):
            var first = lit_cmap[t * LITERAL_CONTEXT_SIZE]
            var uniform = True
            for k in range(1, LITERAL_CONTEXT_SIZE):
                if lit_cmap[t * LITERAL_CONTEXT_SIZE + k] != first:
                    uniform = False
                    break
            if uniform:
                uniform_lit_trees[t] = Int(first)
    var lit_type = lit_block.curr_type
    var lut_base = (ctx_modes[lit_type] & 3) * 512
    var map_base = lit_type * LITERAL_CONTEXT_SIZE
    var lit_uniform = uniform_lit_trees[lit_type]
    var cmd_type = cmd_block.curr_type

    var word_buf = List[UInt8](length=MAX_TRANSFORMED_WORD_LEN, fill=0)
    var meta_remaining = mlen
    var cmd_lut = tabs.cmd_lut.unsafe_ptr()

    while meta_remaining > 0:
        var bit_start = bits.bit_pos()
        var next_cmd_type = cmd_block.next_type(bits)
        if next_cmd_type != cmd_type:
            cmd_type = next_cmd_type
        var cmd_code = cmd_trees.decode(cmd_type, bits)

        var cmd = cmd_lut[unsafe_offset=cmd_code]
        var insert_len = (cmd & 0xFFFF) + bits.read_bits((cmd >> CMD_INSERT_EXTRA_SHIFT) & 0xFF)
        var copy_len = ((cmd >> CMD_COPY_OFFSET_SHIFT) & 0xFFFF) + bits.read_bits(
            (cmd >> CMD_COPY_EXTRA_SHIFT) & 0xFF
        )

        if insert_len > meta_remaining:
            raise Error("InvalidBlockLength")
        if insert_len != 0:
            ob.ensure(insert_len, target_len)
            var lit_remaining = insert_len
            while lit_remaining > 0:
                var run = 0
                var next_lit_type = lit_block.take_run(lit_remaining, bits, run)
                if next_lit_type != lit_type:
                    lit_type = next_lit_type
                    lut_base = (ctx_modes[lit_type] & 3) * 512
                    map_base = lit_type * LITERAL_CONTEXT_SIZE
                    lit_uniform = uniform_lit_trees[lit_type]
                var op = ob.ptr()
                if lit_uniform >= 0:
                    decode_literals(lit_trees.entries, lit_trees.offsets[lit_uniform], run, bits, op, ob.n)
                else:
                    # Reload p1/p2 from `out` so a preceding uniform run or copy preserves the exact
                    # RFC 7932 literal context without reading before `out_base`.
                    var emitted = ob.n - out_base
                    var p1 = Int(op[unsafe_offset=ob.n - 1]) if emitted >= 1 else 0
                    var p2 = Int(op[unsafe_offset=ob.n - 2]) if emitted >= 2 else 0
                    lit_trees.decode_context_literals(
                        run, tabs.ctx_lut, lut_base, lit_cmap, map_base, p1, p2, bits, op, ob.n
                    )
                lit_remaining -= run
            meta_remaining -= insert_len
            if meta_remaining == 0:
                break

        var dist: Int
        var is_code0: Bool
        if ((cmd >> CMD_IMPLICIT_SHIFT) & 1) != 0:
            dist = dist_ring.last()
            is_code0 = True
        else:
            var dist_type = dist_block.next_type(bits)
            var dctx = (cmd >> CMD_DIST_CONTEXT_SHIFT) & 0xF
            var dtree_idx = Int(dist_cmap[(dist_type << DISTANCE_CONTEXT_BITS) + dctx])
            var dcode = dist_trees.decode(dtree_idx, bits)
            is_code0 = False
            dist = _decode_distance(bits, dcode, npostfix, ndirect, dist_ring, is_code0)

        var max_dist = min(ob.n - out_base, max_backward)
        if dist <= max_dist:
            if copy_len > meta_remaining:
                raise Error("InvalidBlockLength")
            if not is_code0:
                dist_ring.push(dist)
            ob.ensure(copy_len, target_len)
            var op = ob.ptr()
            var start = ob.n - dist
            if dist >= copy_len:
                memcpy_bytes(op.unsafe_offset(ob.n), op.unsafe_offset(start), copy_len)
            elif dist == 1:
                memset_bytes(op.unsafe_offset(ob.n), op[unsafe_offset=start], copy_len)
            else:
                var avail = dist
                var remaining = copy_len
                var w = ob.n
                while remaining > avail:
                    memcpy_bytes(op.unsafe_offset(w), op.unsafe_offset(start), avail)
                    w += avail
                    remaining -= avail
                    avail <<= 1
                memcpy_bytes(op.unsafe_offset(w), op.unsafe_offset(start), remaining)
            ob.n += copy_len
            meta_remaining -= copy_len
        else:
            if dist > MAX_ALLOWED_DISTANCE or copy_len < MIN_WORD_LEN or copy_len > MAX_WORD_LEN:
                raise Error("InvalidDistance")
            var word_id = dist - max_dist - 1
            var word_len = decode_word(tabs.dict, copy_len, word_id, word_buf)
            if word_len == 0 and insert_len == 0 and bits.bit_pos() == bit_start:
                raise Error("InvalidBlockLength")
            if word_len > meta_remaining:
                raise Error("InvalidBlockLength")
            ob.ensure(word_len, target_len)
            memcpy_bytes(ob.ptr().unsafe_offset(ob.n), word_buf.unsafe_ptr().unsafe_origin_cast[MutAnyOrigin](), word_len)
            ob.n += word_len
            meta_remaining -= word_len
