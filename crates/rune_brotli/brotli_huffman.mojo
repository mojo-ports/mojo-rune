# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-brotli/src/huffman.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""RFC 7932 section 3.4-3.5 simple and complex canonical prefix-code decoding.

A table entry is packed into one UInt32: `bits | value << 8`. When `bits <= ROOT_BITS`, `value` is
the decoded symbol and `bits` its exact length. When `bits > ROOT_BITS` (root table only),
`bits - ROOT_BITS` is the second-level table width and `value` is the offset of the subtable
relative to the start of the owning tree.
"""

from rune_brotli.brotli_bit import BitReader
from rune_brotli.brotli_tables import NUM_INSERT_AND_COPY_CODES

comptime ROOT_BITS: Int = 8
comptime ROOT_SIZE: Int = 1 << ROOT_BITS
comptime ROOT_MASK: Int = ROOT_SIZE - 1
comptime MAX_CODE_LEN: Int = 15
comptime THREE_SYMBOL_BITS: Int = MAX_CODE_LEN * 3
comptime LITERAL_CONTEXT_SIZE: Int = 64
comptime LITERAL_CONTEXT_MASK: Int = LITERAL_CONTEXT_SIZE - 1
comptime MAX_CL_LEN: Int = 5
comptime CL_TABLE_SIZE: Int = 1 << MAX_CL_LEN
comptime CL_TABLE_MASK: Int = CL_TABLE_SIZE - 1
comptime NUM_CL_CODES: Int = 18
comptime DEFAULT_CODE_LEN: Int = 8


@always_inline
def mk_entry(bits: Int, value: Int) -> UInt32:
    return UInt32(bits | (value << 8))


@always_inline
def reverse_bits_n(v: Int, n: Int) -> Int:
    """Reverses the low `n` bits of `v` (`u16::reverse_bits() >> (16 - n)`)."""
    var x = v & 0xFFFF
    var r = 0
    for _ in range(n):
        r = (r << 1) | (x & 1)
        x >>= 1
    return r


@always_inline
def _decode_sub(ep: Pointer[UInt32, ImmAnyOrigin], base: Int, peek: UInt64, entry: UInt32, ebits: Int) -> Int:
    """Returns `value | total_bits << 16` for a subtable lookup."""
    var sub_bits = ebits - ROOT_BITS
    var sub_mask = (1 << sub_bits) - 1
    var sub_off = Int(entry >> 8)
    var sub = ep[unsafe_offset=base + sub_off + (Int(peek >> UInt64(ROOT_BITS)) & sub_mask)]
    return Int(sub >> 8) | ((ROOT_BITS + Int(sub & 0xFF)) << 16)


@always_inline
def decode_symbol_ready(ep: Pointer[UInt32, ImmAnyOrigin], base: Int, peek: UInt64) -> Int:
    """Decodes one symbol from `peek`; returns `sym | len << 16`."""
    var entry = ep[unsafe_offset=base + (Int(peek) & ROOT_MASK)]
    var ebits = Int(entry & 0xFF)
    if ebits <= ROOT_BITS:
        return Int(entry >> 8) | (ebits << 16)
    return _decode_sub(ep, base, peek, entry, ebits)


@always_inline
def decode_from(entries: List[UInt32], base: Int, mut bits: BitReader) raises -> Int:
    if bits.available() < MAX_CODE_LEN:
        bits.refill()
    var peek = bits.peek_raw()
    var ep = entries.unsafe_ptr().unsafe_origin_cast[ImmAnyOrigin]()
    var r = decode_symbol_ready(ep, base, peek)
    var total_bits = r >> 16
    if bits.available() < total_bits:
        raise Error("UnexpectedEof")
    bits.drop_bits(total_bits)
    return r & 0xFFFF


struct HuffmanTable(Copyable, Movable):
    """Single two-level canonical prefix-code lookup table."""

    var entries: List[UInt32]

    def __init__(out self):
        self.entries = List[UInt32]()

    @staticmethod
    def read(mut bits: BitReader, alphabet_size: Int) raises -> HuffmanTable:
        var t = HuffmanTable()
        read_tree_into(bits, alphabet_size, t.entries)
        return t^

    @always_inline
    def decode(self, mut bits: BitReader) raises -> Int:
        return decode_from(self.entries, 0, bits)


struct HuffmanTreeGroup(Movable):
    """Contiguous collection of prefix-code tables sharing one backing allocation."""

    var entries: List[UInt32]
    var offsets: List[Int]

    def __init__(out self):
        self.entries = List[UInt32]()
        self.offsets = List[Int]()

    @staticmethod
    def read(mut bits: BitReader, num_trees: Int, alphabet_size: Int) raises -> HuffmanTreeGroup:
        var g = HuffmanTreeGroup()
        g.entries.reserve(num_trees * ROOT_SIZE)
        g.offsets.reserve(num_trees)
        for _ in range(num_trees):
            g.offsets.append(len(g.entries))
            read_tree_into(bits, alphabet_size, g.entries)
        return g^

    @always_inline
    def decode(self, tree_idx: Int, mut bits: BitReader) raises -> Int:
        return decode_from(self.entries, self.offsets[tree_idx], bits)

    @always_inline
    def tree_is_single(self, tree_idx: Int) -> Bool:
        return Int(self.entries[self.offsets[tree_idx]] & 0xFF) == 0

    def decode_context_literals(
        self,
        count: Int,
        ctx_lut: List[UInt8],
        lut_base: Int,
        ctx_map: List[UInt8],
        map_base: Int,
        p1_in: Int,
        p2_in: Int,
        mut bits: BitReader,
        op: Pointer[UInt8, MutAnyOrigin],
        mut n: Int,
    ) raises:
        """Decodes `count` context-mapped literal bytes to `op[unsafe_offset=n..]` (caller reserved `count`).

        `p1` is the most recent byte, `p2` precedes it. Three literals are decoded per refill check
        while at least THREE_SYMBOL_BITS buffered bits remain, then single-symbol decoding finishes
        the tail so errors and partial output match Rust.
        """
        var remaining = count
        var p1 = p1_in
        var p2 = p2_in
        var ep = self.entries.unsafe_ptr().unsafe_origin_cast[ImmAnyOrigin]()
        var lp = ctx_lut.unsafe_ptr()
        var mp = ctx_map.unsafe_ptr()
        var offp = self.offsets.unsafe_ptr()
        while remaining >= 3:
            if bits.available() < THREE_SYMBOL_BITS:
                bits.refill()
                if bits.available() < THREE_SYMBOL_BITS:
                    break
            var peek = bits.peek_raw()
            var ctx0 = Int(lp[unsafe_offset=lut_base + p1] | lp[unsafe_offset=lut_base + (p2 | 256)])
            var r0 = decode_symbol_ready(ep, offp[unsafe_offset=Int(mp[unsafe_offset=map_base + (ctx0 & LITERAL_CONTEXT_MASK)])], peek)
            var l0 = r0 & 0xFF
            var len0 = r0 >> 16
            var ctx1 = Int(lp[unsafe_offset=lut_base + l0] | lp[unsafe_offset=lut_base + (p1 | 256)])
            var r1 = decode_symbol_ready(
                ep, offp[unsafe_offset=Int(mp[unsafe_offset=map_base + (ctx1 & LITERAL_CONTEXT_MASK)])], peek >> UInt64(len0)
            )
            var l1 = r1 & 0xFF
            var consumed01 = len0 + (r1 >> 16)
            var ctx2 = Int(lp[unsafe_offset=lut_base + l1] | lp[unsafe_offset=lut_base + (l0 | 256)])
            var r2 = decode_symbol_ready(
                ep, offp[unsafe_offset=Int(mp[unsafe_offset=map_base + (ctx2 & LITERAL_CONTEXT_MASK)])], peek >> UInt64(consumed01)
            )
            var l2 = r2 & 0xFF
            bits.drop_bits(consumed01 + (r2 >> 16))
            op[unsafe_offset=n] = UInt8(l0)
            op[unsafe_offset=n + 1] = UInt8(l1)
            op[unsafe_offset=n + 2] = UInt8(l2)
            n += 3
            p2 = l1
            p1 = l2
            remaining -= 3
        for _ in range(remaining):
            var ctx = Int(lp[unsafe_offset=lut_base + p1] | lp[unsafe_offset=lut_base + (p2 | 256)])
            var tree_idx = Int(mp[unsafe_offset=map_base + (ctx & LITERAL_CONTEXT_MASK)])
            var lit = decode_from(self.entries, offp[unsafe_offset=tree_idx], bits) & 0xFF
            op[unsafe_offset=n] = UInt8(lit)
            n += 1
            p2 = p1
            p1 = lit


def decode_literals(
    entries: List[UInt32],
    base: Int,
    count: Int,
    mut bits: BitReader,
    op: Pointer[UInt8, MutAnyOrigin],
    mut n: Int,
) raises:
    """Decodes `count` literal bytes from one tree (at `base` in `entries`) into `op[unsafe_offset=n..]`.

    Single-symbol trees (`bits == 0`) fill directly without reading bits; multi-symbol trees decode
    three literals per refill check while THREE_SYMBOL_BITS bits remain, then fall back to singles.
    """
    var remaining = count
    var ep = entries.unsafe_ptr().unsafe_origin_cast[ImmAnyOrigin]()
    var root0 = entries[base]
    if Int(root0 & 0xFF) == 0:
        var v = UInt8(root0 >> 8)
        for i in range(remaining):
            op[unsafe_offset=n + i] = v
        n += remaining
        return
    while remaining >= 3:
        if bits.available() < THREE_SYMBOL_BITS:
            bits.refill()
            if bits.available() < THREE_SYMBOL_BITS:
                break
        var peek = bits.peek_raw()
        var r0 = decode_symbol_ready(ep, base, peek)
        var len0 = r0 >> 16
        var r1 = decode_symbol_ready(ep, base, peek >> UInt64(len0))
        var consumed01 = len0 + (r1 >> 16)
        var r2 = decode_symbol_ready(ep, base, peek >> UInt64(consumed01))
        bits.drop_bits(consumed01 + (r2 >> 16))
        op[unsafe_offset=n] = UInt8(r0 & 0xFF)
        op[unsafe_offset=n + 1] = UInt8(r1 & 0xFF)
        op[unsafe_offset=n + 2] = UInt8(r2 & 0xFF)
        n += 3
        remaining -= 3
    for _ in range(remaining):
        op[unsafe_offset=n] = UInt8(decode_from(entries, base, bits) & 0xFF)
        n += 1


def read_tree_into(mut bits: BitReader, alphabet_size: Int, mut entries: List[UInt32]) raises:
    if alphabet_size < 2 or alphabet_size > NUM_INSERT_AND_COPY_CODES:
        raise Error("InvalidHuffmanTree")
    var base = len(entries)
    entries.resize(base + ROOT_SIZE, 0)
    var hskip = bits.read_bits(2)
    if hskip == 1:
        _read_simple_tree(bits, alphabet_size, entries, base)
    else:
        _read_complex_tree(bits, hskip, alphabet_size, base, entries)


def _read_simple_tree(mut bits: BitReader, alphabet_size: Int, mut table: List[UInt32], base: Int) raises:
    var nsym = bits.read_bits(2) + 1
    # u32::BITS - (alphabet_size - 1).leading_zeros()
    var alphabet_bits = 0
    var am = alphabet_size - 1
    while am != 0:
        alphabet_bits += 1
        am >>= 1
    var syms = List[Int](length=4, fill=0)
    for i in range(nsym):
        var sym = bits.read_bits(alphabet_bits)
        if sym >= alphabet_size:
            raise Error("InvalidHuffmanTree")
        for j in range(i):
            if syms[j] == sym:
                raise Error("InvalidHuffmanTree")
        syms[i] = sym

    var fill: Int
    if nsym == 1:
        table[base + 0] = mk_entry(0, syms[0])
        fill = 1
    elif nsym == 2:
        if syms[0] > syms[1]:
            var t = syms[0]
            syms[0] = syms[1]
            syms[1] = t
        table[base + 0] = mk_entry(1, syms[0])
        table[base + 1] = mk_entry(1, syms[1])
        fill = 2
    elif nsym == 3:
        if syms[1] > syms[2]:
            var t = syms[1]
            syms[1] = syms[2]
            syms[2] = t
        table[base + 0] = mk_entry(1, syms[0])
        table[base + 2] = mk_entry(1, syms[0])
        table[base + 1] = mk_entry(2, syms[1])
        table[base + 3] = mk_entry(2, syms[2])
        fill = 4
    else:
        if bits.read_bits(1) == 0:
            # sort_unstable on 4 elements
            for i in range(1, 4):
                var key = syms[i]
                var j = i - 1
                while j >= 0 and syms[j] > key:
                    syms[j + 1] = syms[j]
                    j -= 1
                syms[j + 1] = key
            table[base + 0] = mk_entry(2, syms[0])
            table[base + 2] = mk_entry(2, syms[1])
            table[base + 1] = mk_entry(2, syms[2])
            table[base + 3] = mk_entry(2, syms[3])
            fill = 4
        else:
            if syms[2] > syms[3]:
                var t = syms[2]
                syms[2] = syms[3]
                syms[3] = t
            var e0 = mk_entry(1, syms[0])
            var e1 = mk_entry(2, syms[1])
            table[base + 0] = e0
            table[base + 2] = e0
            table[base + 4] = e0
            table[base + 6] = e0
            table[base + 1] = e1
            table[base + 5] = e1
            table[base + 3] = mk_entry(3, syms[2])
            table[base + 7] = mk_entry(3, syms[3])
            fill = 8

    while fill < ROOT_SIZE:
        for i in range(fill):
            table[base + fill + i] = table[base + i]
        fill <<= 1


def _read_code_length_table(mut bits: BitReader, hskip: Int) raises -> List[UInt32]:
    var cl_order: List[Int] = [1, 2, 3, 4, 0, 5, 17, 6, 16, 7, 8, 9, 10, 11, 12, 13, 14, 15]
    var cl_prefix_len: List[Int] = [2, 2, 2, 3, 2, 2, 2, 4, 2, 2, 2, 3, 2, 2, 2, 4]
    var cl_prefix_val: List[Int] = [0, 4, 3, 2, 0, 4, 3, 1, 0, 4, 3, 2, 0, 4, 3, 5]
    var cl_lens = List[Int](length=NUM_CL_CODES, fill=0)
    var cl_count = List[Int](length=MAX_CL_LEN + 1, fill=0)
    var space = CL_TABLE_SIZE
    var num_codes = 0

    for oi in range(hskip, NUM_CL_CODES):
        var order_idx = cl_order[oi]
        if bits.available() < 4:
            bits.refill()
        var ix = Int(bits.peek_raw()) & 15
        var plen = cl_prefix_len[ix]
        if bits.available() < plen:
            raise Error("UnexpectedEof")
        var val = cl_prefix_val[ix]
        bits.drop_bits(plen)
        cl_lens[order_idx] = val
        if val != 0:
            space -= CL_TABLE_SIZE >> val
            num_codes += 1
            cl_count[val] += 1
            if space <= 0:
                break

    if num_codes != 1 and space != 0:
        raise Error("InvalidHuffmanTree")

    var table = List[UInt32](length=CL_TABLE_SIZE, fill=0)
    if num_codes == 1:
        var only = -1
        for i in range(NUM_CL_CODES):
            if cl_lens[i] != 0:
                only = i
                break
        if only < 0:
            raise Error("InvalidHuffmanTree")
        for i in range(CL_TABLE_SIZE):
            table[i] = mk_entry(0, only)
        return table^

    var next_code = List[Int](length=MAX_CL_LEN + 1, fill=0)
    for b in range(2, MAX_CL_LEN + 1):
        next_code[b] = ((next_code[b - 1] + cl_count[b - 1]) << 1) & 0xFFFF
    for sym in range(NUM_CL_CODES):
        var length = cl_lens[sym]
        if length != 0:
            var code = next_code[length]
            next_code[length] = (code + 1) & 0xFFFF
            var rev = reverse_bits_n(code, length)
            var step = 1 << length
            var entry = mk_entry(length, sym)
            var idx = rev
            while idx < CL_TABLE_SIZE:
                table[idx] = entry
                idx += step
    return table^


def _read_complex_tree(
    mut bits: BitReader, hskip: Int, alphabet_size: Int, base: Int, mut entries: List[UInt32]
) raises:
    var cl_table = _read_code_length_table(bits, hskip)
    var sym_lens = List[Int](length=NUM_INSERT_AND_COPY_CODES, fill=0)
    var bl_count = List[Int](length=MAX_CODE_LEN + 1, fill=0)
    var sym = 0
    var prev_len = DEFAULT_CODE_LEN
    var repeat = 0
    var repeat_len = 0
    var space = 1 << MAX_CODE_LEN

    while sym < alphabet_size and space > 0:
        if bits.available() < MAX_CL_LEN:
            bits.refill()
        var entry = cl_table[Int(bits.peek_raw()) & CL_TABLE_MASK]
        var ebits = Int(entry & 0xFF)
        if bits.available() < ebits:
            raise Error("UnexpectedEof")
        bits.drop_bits(ebits)
        var code_len = Int(entry >> 8) & 0xFF
        if code_len < 16:
            repeat = 0
            if code_len != 0:
                sym_lens[sym] = code_len
                prev_len = code_len
                space -= (1 << MAX_CODE_LEN) >> code_len
                bl_count[code_len] += 1
            sym += 1
        else:
            var extra_bits: Int
            var new_len: Int
            if code_len == 16:
                extra_bits = 2
                new_len = prev_len
            else:
                extra_bits = 3
                new_len = 0
            var delta = bits.read_bits(extra_bits)
            if repeat_len != new_len:
                repeat = 0
                repeat_len = new_len
            var old_repeat = repeat
            if repeat > 0:
                repeat = (repeat - 2) << extra_bits
            repeat += delta + 3
            var rdelta = repeat - old_repeat
            if rdelta > alphabet_size - sym:
                raise Error("InvalidHuffmanTree")
            if repeat_len != 0:
                for i in range(rdelta):
                    sym_lens[sym + i] = repeat_len
                space -= rdelta << (MAX_CODE_LEN - repeat_len)
                bl_count[repeat_len] += rdelta
            sym += rdelta

    if space != 0:
        raise Error("InvalidHuffmanTree")

    _build_two_level_table(sym_lens, alphabet_size, bl_count, base, entries)


def _build_two_level_table(
    sym_lens: List[Int], alphabet_size: Int, bl_count: List[Int], base: Int, mut entries: List[UInt32]
) raises:
    var next_code = List[Int](length=MAX_CODE_LEN + 1, fill=0)
    for b in range(2, MAX_CODE_LEN + 1):
        next_code[b] = ((next_code[b - 1] + bl_count[b - 1]) << 1) & 0xFFFF

    var sub_max = List[Int](length=ROOT_SIZE, fill=0)
    for b in range(ROOT_BITS + 1, MAX_CODE_LEN + 1):
        var code = next_code[b]
        var shift = b - ROOT_BITS
        for _ in range(bl_count[b]):
            var root = reverse_bits_n((code >> shift) & 0xFF, 8)
            sub_max[root] = b
            code = (code + 1) & 0xFFFF

    var total = ROOT_SIZE
    for root in range(ROOT_SIZE):
        var max_len = sub_max[root]
        if max_len > ROOT_BITS:
            entries[base + root] = mk_entry(max_len, total & 0xFFFF)
            total += 1 << (max_len - ROOT_BITS)
    if total > ROOT_SIZE:
        entries.resize(base + total, 0)

    for sym in range(alphabet_size):
        var length = sym_lens[sym]
        if length == 0:
            continue
        var code = next_code[length]
        next_code[length] = (code + 1) & 0xFFFF
        if length <= ROOT_BITS:
            var rev = reverse_bits_n(code, length)
            var step = 1 << length
            var entry = mk_entry(length, sym)
            var idx = rev
            while idx < ROOT_SIZE:
                entries[base + idx] = entry
                idx += step
        else:
            var suffix_len = length - ROOT_BITS
            var root = reverse_bits_n((code >> suffix_len) & 0xFF, 8)
            var rootent = entries[base + root]
            var sub_bits = Int(rootent & 0xFF) - ROOT_BITS
            var sub_off = Int(rootent >> 8)
            var suffix = code & ((1 << suffix_len) - 1)
            var rev_suffix = reverse_bits_n(suffix, suffix_len)
            var step = 1 << suffix_len
            var sub_size = 1 << sub_bits
            var entry = mk_entry(suffix_len, sym)
            var idx = rev_suffix
            while idx < sub_size:
                entries[base + sub_off + idx] = entry
                idx += step
