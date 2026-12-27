# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-webp/src/vp8l/huffman.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""VP8L prefix-code tables: one flat `entries` list per group, root 8 bits plus subtables."""

from rune_webp.webp_error import ByteBudget
from rune_webp.webp_vp8l_bit import BitReader

comptime MAX_CODE_LEN: Int = 15
comptime ROOT_BITS: Int = 8
comptime ROOT_SIZE: Int = 256
comptime FLAG_SUBTABLE: UInt32 = 0x80000000
comptime SUB_OFFSET_MASK: UInt32 = 0x007FFFFF
comptime NUM_CODE_LEN_CODES: Int = 19
comptime CL_MAX_LEN: Int = 7
comptime CL_TABLE_SIZE: Int = 128
comptime DEFAULT_CODE_LEN: Int = 8
comptime MAX_ALPHABET_SIZE: Int = 256 + 24 + (1 << 11)
comptime MAX_GROUP_ALPHABET: Int = MAX_ALPHABET_SIZE + 256 * 3 + 40
# size_of::<HuffmanGroup>() in the Rust build (Vec + 5 trees of 12 bytes + u8, padded to 8)
comptime HUFFMAN_GROUP_SIZE: Int = 88


def code_len_order() -> List[Int]:
    return [17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]


def reverse_code(code: Int, length: Int) -> Int:
    """Reverse the low `length` bits of `code`."""
    var r = 0
    var c = code
    for _ in range(length):
        r = (r << 1) | (c & 1)
        c >>= 1
    return r


@fieldwise_init
struct HuffmanTree(Copyable, ImplicitlyCopyable):
    var offset: Int
    var mask: Int
    var max_bits: Int


struct HuffmanGroup(Copyable):
    var entries: List[UInt32]
    var green: HuffmanTree
    var red: HuffmanTree
    var blue: HuffmanTree
    var alpha: HuffmanTree
    var dist: HuffmanTree
    var literal_max_bits: Int

    def __init__(out self):
        self.entries = List[UInt32]()
        self.green = HuffmanTree(0, 0, 0)
        self.red = HuffmanTree(0, 0, 0)
        self.blue = HuffmanTree(0, 0, 0)
        self.alpha = HuffmanTree(0, 0, 0)
        self.dist = HuffmanTree(0, 0, 0)
        self.literal_max_bits = 0

    @staticmethod
    def read(mut br: BitReader, green_size: Int, mut budget: ByteBudget) raises -> HuffmanGroup:
        if green_size == 0 or green_size > MAX_ALPHABET_SIZE:
            raise Error("InvalidHuffmanTable")
        var sizes: List[Int] = [green_size, 256, 256, 256, 40]
        var all_lengths = List[UInt8](length=MAX_GROUP_ALPHABET, fill=0)
        var parsed = List[ParsedTree]()
        var len_off = 0
        for i in range(5):
            parsed.append(read_tree(br, all_lengths, len_off, sizes[i]))
            len_off += sizes[i]

        var total_entries = 0
        for i in range(5):
            total_entries += parsed[i].entry_count()
        budget.charge(total_entries * 4)
        var entries = List[UInt32](length=total_entries, fill=0)

        var trees = List[HuffmanTree]()
        len_off = 0
        var cursor = 0
        for i in range(5):
            trees.append(write_tree(parsed[i], all_lengths, len_off, sizes[i], entries, cursor))
            len_off += sizes[i]

        var g = HuffmanGroup()
        g.entries = entries^
        g.green = trees[0]
        g.red = trees[1]
        g.blue = trees[2]
        g.alpha = trees[3]
        g.dist = trees[4]
        g.literal_max_bits = (
            g.green.max_bits + g.red.max_bits + g.blue.max_bits + g.alpha.max_bits
        )
        return g^

    def decode(self, tree: HuffmanTree, mut br: BitReader) raises -> Int:
        if br.available() < tree.max_bits:
            br.fill()
        var entry = resolve_entry(self.entries, tree, br.peek())
        var ln = Int(entry >> 16)
        if br.available() < ln:
            raise Error("UnexpectedEof")
        br.consume(ln)
        return Int(entry & 0xFFFF)


@always_inline
def resolve_entry(entries: List[UInt32], tree: HuffmanTree, peek: UInt64) -> UInt32:
    var first = entries[tree.offset + (Int(peek & 0xFFFFFFFF) & tree.mask)]
    if (first & FLAG_SUBTABLE) == 0:
        return first
    var sub_offset = Int((first >> 8) & SUB_OFFSET_MASK)
    var sub_mask = (1 << Int(first & 0xFF)) - 1
    return entries[sub_offset + (Int((peek >> 8) & 0xFFFFFFFF) & sub_mask)]


struct ParsedTree(Copyable):
    var kind: Int  # 0 single, 1 two, 2 normal
    var s0: Int
    var s1: Int
    var count: List[Int]
    var max_bits: Int
    var total_entries: Int
    var sub_bits: List[UInt8]

    def __init__(out self):
        self.kind = 0
        self.s0 = 0
        self.s1 = 0
        self.count = List[Int]()
        self.max_bits = 0
        self.total_entries = 0
        self.sub_bits = List[UInt8]()

    def entry_count(self) -> Int:
        if self.kind == 0:
            return 1
        if self.kind == 1:
            return 2
        return self.total_entries


def read_tree(mut br: BitReader, mut out: List[UInt8], off: Int, n: Int) raises -> ParsedTree:
    if br.read_bit():
        return read_simple(br, n)
    return read_normal(br, out, off, n)


def read_simple(mut br: BitReader, alphabet_size: Int) raises -> ParsedTree:
    var num_symbols = br.read_bits(1) + 1
    var is_first_8bits = br.read_bits(1)
    var s0 = br.read_bits(8 if is_first_8bits == 1 else 1)
    if s0 >= alphabet_size:
        raise Error("InvalidHuffmanTable")
    var t = ParsedTree()
    if num_symbols == 1:
        t.kind = 0
        t.s0 = s0
        return t^
    var s1 = br.read_bits(8)
    if s1 >= alphabet_size:
        raise Error("InvalidHuffmanTable")
    t.kind = 1
    t.s0 = s0
    t.s1 = s1
    return t^


struct CodeLenTable(Copyable):
    var single: Bool
    var sym: Int
    var table: List[Int]  # (len << 8) | sym
    var max_bits: Int

    def __init__(out self):
        self.single = False
        self.sym = 0
        self.table = List[Int]()
        self.max_bits = 0

    @staticmethod
    def build(lengths: List[Int]) raises -> CodeLenTable:
        var count = List[Int](length=CL_MAX_LEN + 1, fill=0)
        var present = 0
        var single_sym = 0
        var single_len = 0
        var max_bits = 0
        var left = 1 << CL_MAX_LEN
        for sym in range(NUM_CODE_LEN_CODES):
            var ln = lengths[sym]
            if ln == 0:
                continue
            if ln > CL_MAX_LEN:
                raise Error("InvalidHuffmanTable")
            var weight = 1 << (CL_MAX_LEN - ln)
            if weight > left:
                raise Error("InvalidHuffmanTable")
            left -= weight
            count[ln] += 1
            present += 1
            single_sym = sym
            single_len = ln
            if ln > max_bits:
                max_bits = ln
        if present == 0:
            raise Error("InvalidHuffmanTable")
        var t = CodeLenTable()
        if present == 1:
            if single_len != 1:
                raise Error("InvalidHuffmanTable")
            t.single = True
            t.sym = single_sym
            return t^
        if left != 0:
            raise Error("InvalidHuffmanTable")

        var next_code = List[Int](length=CL_MAX_LEN + 1, fill=0)
        var code = 0
        for bits in range(1, max_bits + 1):
            code = (code + count[bits - 1]) << 1
            next_code[bits] = code
        var table = List[Int](length=CL_TABLE_SIZE, fill=0)
        for sym in range(NUM_CODE_LEN_CODES):
            var ln = lengths[sym]
            if ln == 0:
                continue
            var c = next_code[ln]
            next_code[ln] += 1
            var rev = reverse_code(c, ln)
            var step = 1 << ln
            var packed = (ln << 8) | sym
            var idx = rev
            while idx < CL_TABLE_SIZE:
                table[idx] = packed
                idx += step
        t.table = table^
        t.max_bits = max_bits
        return t^

    def decode(self, mut br: BitReader) raises -> Int:
        if self.single:
            return self.sym
        if br.available() < self.max_bits:
            br.fill()
        var entry = self.table[Int(br.peek() & UInt64(CL_TABLE_SIZE - 1))]
        var ln = entry >> 8
        if ln == 0 or br.available() < ln:
            if ln == 0:
                raise Error("InvalidBitstream")
            raise Error("UnexpectedEof")
        br.consume(ln)
        return entry & 0xFF


def read_normal(mut br: BitReader, mut out: List[UInt8], off: Int, alphabet_size: Int) raises -> ParsedTree:
    var num_cl = 4 + br.read_bits(4)
    var cl_lengths = List[Int](length=NUM_CODE_LEN_CODES, fill=0)
    var order = code_len_order()
    for i in range(num_cl):
        cl_lengths[order[i]] = br.read_bits(3)
    var cl_table = CodeLenTable.build(cl_lengths)

    var max_symbol = alphabet_size
    if br.read_bit():
        var len_nbits = 2 + 2 * br.read_bits(3)
        var m = 2 + br.read_bits(len_nbits)
        if m > alphabet_size:
            raise Error("InvalidHuffmanTable")
        max_symbol = m

    var symbol = 0
    var prev_len = DEFAULT_CODE_LEN
    while symbol < alphabet_size:
        if max_symbol == 0:
            break
        max_symbol -= 1
        var code_len = cl_table.decode(br)
        if code_len < 16:
            out[off + symbol] = UInt8(code_len)
            symbol += 1
            if code_len != 0:
                prev_len = code_len
        else:
            var extra_bits: Int
            var offset: Int
            var fill_val = 0
            if code_len == 16:
                extra_bits = 2
                offset = 3
                fill_val = prev_len
            elif code_len == 17:
                extra_bits = 3
                offset = 3
            elif code_len == 18:
                extra_bits = 7
                offset = 11
            else:
                raise Error("InvalidHuffmanTable")
            var repeat = offset + br.read_bits(extra_bits)
            if repeat > alphabet_size - symbol:
                raise Error("InvalidHuffmanTable")
            for j in range(repeat):
                out[off + symbol + j] = UInt8(fill_val)
            symbol += repeat

    return parse_canonical(out, off, alphabet_size)


def compute_next_codes(count: List[Int], max_bits: Int) -> List[Int]:
    var next_code = List[Int](length=MAX_CODE_LEN + 1, fill=0)
    var code = 0
    for bits in range(1, max_bits + 1):
        code = (code + count[bits - 1]) << 1
        next_code[bits] = code
    return next_code^


def parse_canonical(lengths: List[UInt8], off: Int, n: Int) raises -> ParsedTree:
    var count = List[Int](length=MAX_CODE_LEN + 1, fill=0)
    var present = 0
    var single_sym = 0
    var single_len = 0
    var max_bits = 0
    var left = 1 << MAX_CODE_LEN

    for sym in range(n):
        var ln = Int(lengths[off + sym])
        if ln == 0:
            continue
        if ln > MAX_CODE_LEN:
            raise Error("InvalidHuffmanTable")
        var weight = 1 << (MAX_CODE_LEN - ln)
        if weight > left:
            raise Error("InvalidHuffmanTable")
        left -= weight
        count[ln] += 1
        present += 1
        single_sym = sym
        single_len = ln
        if ln > max_bits:
            max_bits = ln
    if present == 0:
        raise Error("InvalidHuffmanTable")
    var t = ParsedTree()
    if present == 1:
        if single_len != 1:
            raise Error("InvalidHuffmanTable")
        t.kind = 0
        t.s0 = single_sym
        return t^
    if left != 0:
        raise Error("InvalidHuffmanTable")

    var sub_bits = List[UInt8](length=ROOT_SIZE, fill=0)
    var total_entries = ROOT_SIZE
    if max_bits > ROOT_BITS:
        var first_code = compute_next_codes(count, max_bits)
        for bits in range(ROOT_BITS + 1, max_bits + 1):
            var cnt = count[bits]
            if cnt == 0:
                continue
            var shift = bits - ROOT_BITS
            var first_prefix = first_code[bits] >> shift
            var last_prefix = (first_code[bits] + cnt - 1) >> shift
            var need = bits - ROOT_BITS
            for prefix in range(first_prefix, last_prefix + 1):
                sub_bits[reverse_code(prefix & 0xFF, 8)] = UInt8(need)
        for i in range(ROOT_SIZE):
            if sub_bits[i] != 0:
                total_entries += 1 << Int(sub_bits[i])
    t.kind = 2
    t.count = count^
    t.max_bits = max_bits
    t.total_entries = total_entries
    t.sub_bits = sub_bits^
    return t^


def write_tree(
    parsed: ParsedTree,
    lengths: List[UInt8],
    len_off: Int,
    n: Int,
    mut entries: List[UInt32],
    mut cursor: Int,
) -> HuffmanTree:
    var offset = cursor
    if parsed.kind == 0:
        entries[offset] = UInt32(parsed.s0)
        cursor = offset + 1
        return HuffmanTree(offset, 0, 0)
    if parsed.kind == 1:
        entries[offset] = UInt32((1 << 16) | parsed.s0)
        entries[offset + 1] = UInt32((1 << 16) | parsed.s1)
        cursor = offset + 2
        return HuffmanTree(offset, 1, 1)
    var max_b = parsed.max_bits
    var next_code = compute_next_codes(parsed.count, max_b)
    var sub_cursor = offset + ROOT_SIZE
    if max_b > ROOT_BITS:
        for r in range(ROOT_SIZE):
            var sb = Int(parsed.sub_bits[r])
            if sb != 0:
                entries[offset + r] = FLAG_SUBTABLE | (UInt32(sub_cursor) << 8) | UInt32(sb)
                sub_cursor += 1 << sb

    for sym in range(n):
        var ln = Int(lengths[len_off + sym])
        if ln == 0:
            continue
        var c = next_code[ln]
        next_code[ln] += 1
        var rev = reverse_code(c, ln)
        var packed = UInt32((ln << 16) | sym)
        if ln <= ROOT_BITS:
            var step = 1 << ln
            var idx = rev
            while idx < ROOT_SIZE:
                entries[offset + idx] = packed
                idx += step
        else:
            var root_entry = entries[offset + (rev & (ROOT_SIZE - 1))]
            var sub_offset = Int((root_entry >> 8) & SUB_OFFSET_MASK)
            var sub_size = 1 << Int(root_entry & 0xFF)
            var step = 1 << (ln - ROOT_BITS)
            var idx = rev >> ROOT_BITS
            while idx < sub_size:
                entries[sub_offset + idx] = packed
                idx += step
    cursor = sub_cursor
    return HuffmanTree(offset, ROOT_SIZE - 1, parsed.max_bits)
