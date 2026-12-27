# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-deflate/src/huffman.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Canonical RFC 1951 Huffman decode tables (two-level lookup) and length-limited code builder.

Errors are raised as `Error("<DeflateError variant name>")`.
"""

from rune_deflate.tables import (
    MAX_BITS,
    MAX_CL_SYMS,
    MAX_DIST_SYMS,
    MAX_LITLEN_SYMS,
    FIXED_LITLEN_SYMS,
    fixed_litlen_lengths,
    fixed_dist_lengths,
)

comptime FLAG_SUBTABLE: UInt32 = UInt32(1) << 31

comptime KIND_CODE_LENGTH: Int = 0
comptime KIND_LITLEN: Int = 1
comptime KIND_DIST: Int = 2


def reverse_code(code: UInt32, length: Int) -> UInt32:
    """Reverses the low `length` bits of `code` (Rust: `code.reverse_bits() >> (32 - length)`)."""
    var r = UInt32(0)
    var c = code
    for _ in range(length):
        r = (r << 1) | (c & 1)
        c >>= 1
    return r


struct HuffmanTable(Copyable):
    """Two-level canonical Huffman decode table in a single `List[UInt32]`.

    Entry: `0` unused; leaf `(symbol << 8) | bit_length`;
    redirect `FLAG_SUBTABLE | (sub_offset << 8) | sub_bits`.
    """

    var entries: List[UInt32]
    var table_bits: Int

    def __init__(out self):
        self.entries = List[UInt32]()
        self.table_bits = 0

    def clear(mut self):
        self.entries.clear()
        self.table_bits = 0

    def build(
        mut self,
        lengths: List[UInt8],
        lo: Int,
        hi: Int,
        max_bits: Int,
        root_bits: Int,
        kind: Int,
    ) raises:
        """Rebuilds the table from canonical bit `lengths[lo:hi]`."""
        var counts = List[Int](length=MAX_BITS + 1, fill=0)
        var max_len = 0
        for i in range(lo, hi):
            var l = Int(lengths[i])
            if l > max_bits:
                raise Error("InvalidHuffmanTree")
            if l > 0:
                counts[l] += 1
                if l > max_len:
                    max_len = l

        if max_len == 0:
            self.entries.clear()
            self.table_bits = 0
            if kind == KIND_DIST:
                return
            raise Error("InvalidHuffmanTree")

        var left = 1
        for l in range(1, max_len + 1):
            left = (left << 1) - counts[l]
            if left < 0:
                raise Error("InvalidHuffmanTree")
        if left > 0:
            var allow_single = (kind == KIND_LITLEN or kind == KIND_DIST) and max_len == 1
            if not allow_single:
                raise Error("InvalidHuffmanTree")

        var offsets = List[Int](length=MAX_BITS + 1, fill=0)
        var total = 0
        for l in range(1, max_len + 1):
            offsets[l] = total
            total += counts[l]
        var sorted = List[UInt16](length=FIXED_LITLEN_SYMS, fill=0)
        for sym in range(hi - lo):
            var l = Int(lengths[lo + sym])
            if l > 0:
                sorted[offsets[l]] = UInt16(sym)
                offsets[l] += 1

        var table_bits = min(root_bits, max_len)
        var root_size = 1 << table_bits
        var root_mask = root_size - 1
        self.entries.clear()
        self.entries.resize(root_size, UInt32(0))
        self.table_bits = table_bits

        var huff = UInt32(0)
        var sym_idx = 0
        var overflow_start_huff = UInt32(0)
        var overflow_start_idx = 0
        for l in range(1, max_len + 1):
            if l == table_bits + 1:
                overflow_start_huff = huff
                overflow_start_idx = sym_idx
            var count = counts[l]
            for _ in range(count):
                var sym = sorted[sym_idx]
                sym_idx += 1
                var rev = Int(reverse_code(huff, l))
                if l <= table_bits:
                    var entry = (UInt32(sym) << 8) | UInt32(l)
                    var step = 1 << l
                    var idx = rev
                    while idx < root_size:
                        self.entries[idx] = entry
                        idx += step
                else:
                    var root_idx = rev & root_mask
                    var sub_len = UInt32(l - table_bits)
                    var prev = self.entries[root_idx] & 0xFF
                    if sub_len > prev:
                        self.entries[root_idx] = FLAG_SUBTABLE | sub_len
                huff += 1
            huff <<= 1

        if max_len <= table_bits:
            return

        for root_idx in range(root_size):
            var slot = self.entries[root_idx]
            if slot & FLAG_SUBTABLE != 0:
                var sub_bits = Int(slot & 0xFF)
                var sub_offset = len(self.entries)
                self.entries.resize(sub_offset + (1 << sub_bits), UInt32(0))
                self.entries[root_idx] = FLAG_SUBTABLE | (UInt32(sub_offset) << 8) | UInt32(sub_bits)

        huff = overflow_start_huff
        sym_idx = overflow_start_idx
        for l in range(table_bits + 1, max_len + 1):
            var count = counts[l]
            var sub_len = l - table_bits
            var step = 1 << sub_len
            for _ in range(count):
                var sym = sorted[sym_idx]
                sym_idx += 1
                var rev = Int(reverse_code(huff, l))
                var root_slot = self.entries[rev & root_mask]
                var sub_offset = Int((root_slot & ~FLAG_SUBTABLE) >> 8)
                var sub_size = 1 << Int(root_slot & 0xFF)
                var entry = (UInt32(sym) << 8) | UInt32(sub_len)
                var idx = rev >> table_bits
                while idx < sub_size:
                    self.entries[sub_offset + idx] = entry
                    idx += step
                huff += 1
            huff <<= 1


def _sort_leaves(mut w: List[UInt64], mut s: List[UInt16], n: Int):
    """Stable insertion sort by (weight, symbol); symbols arrive ascending so this equals tuple sort."""
    for i in range(1, n):
        var kw = w[i]
        var ks = s[i]
        var j = i - 1
        while j >= 0 and (w[j] > kw or (w[j] == kw and s[j] > ks)):
            w[j + 1] = w[j]
            s[j + 1] = s[j]
            j -= 1
        w[j + 1] = kw
        s[j + 1] = ks


def build_code_lengths(
    freqs: List[UInt32], nfreq: Int, max_bits: Int, mut out: List[UInt8]
) -> Int:
    """Length-limited canonical Huffman bit lengths for `freqs[:nfreq]` into `out[:nfreq]`.

    Returns the number of active symbols.
    """
    for i in range(nfreq):
        out[i] = 0
    var lw = List[UInt64](length=FIXED_LITLEN_SYMS, fill=0)
    var ls = List[UInt16](length=FIXED_LITLEN_SYMS, fill=0)
    var n = 0
    for sym in range(nfreq):
        var f = freqs[sym]
        if f > 0:
            lw[n] = UInt64(f)
            ls[n] = UInt16(sym)
            n += 1
    if n == 0:
        return 0
    if n == 1:
        out[Int(ls[0])] = 1
        return 1
    if n == 2:
        out[Int(ls[0])] = 1
        out[Int(ls[1])] = 1
        return 2

    _sort_leaves(lw, ls, n)

    var iw = List[UInt64](length=FIXED_LITLEN_SYMS, fill=0)
    var parent = List[UInt16](length=FIXED_LITLEN_SYMS * 2, fill=0)
    var li = 0
    var ii = 0
    for icount in range(n - 1):
        var picks = List[Int](length=2, fill=0)
        var wts = List[UInt64](length=2, fill=0)
        for k in range(2):
            if li < n and (ii >= icount or lw[li] <= iw[ii]):
                picks[k] = li
                wts[k] = lw[li]
                li += 1
            else:
                picks[k] = n + ii
                wts[k] = iw[ii]
                ii += 1
        var new_node = n + icount
        iw[icount] = wts[0] + wts[1]
        parent[picks[0]] = UInt16(new_node)
        parent[picks[1]] = UInt16(new_node)

    var root = 2 * n - 2
    var depth = List[UInt8](length=FIXED_LITLEN_SYMS * 2, fill=0)
    var i = root - 1
    while i >= 0:
        var pd = Int(depth[Int(parent[i])])
        depth[i] = UInt8(min(pd + 1, 255))
        i -= 1

    var bl_count = List[Int](length=MAX_BITS + 1, fill=0)
    var kraft = 0
    var target = 1 << max_bits
    for k in range(n):
        var l = max(min(Int(depth[k]), max_bits), 1)
        bl_count[l] += 1
        kraft += 1 << (max_bits - l)

    while kraft > target:
        var l = max_bits - 1
        while l > 1 and bl_count[l] == 0:
            l -= 1
        bl_count[l] -= 1
        bl_count[l + 1] += 1
        kraft -= 1 << (max_bits - l - 1)

    while kraft < target:
        var deficit = target - kraft
        for l in range(2, max_bits + 1):
            var gain = 1 << (max_bits - l)
            if bl_count[l] > 0 and gain <= deficit:
                bl_count[l] -= 1
                bl_count[l - 1] += 1
                kraft += gain
                break

    var leaf_idx = 0
    var l = max_bits
    while l >= 1:
        for _ in range(bl_count[l]):
            out[Int(ls[leaf_idx])] = UInt8(l)
            leaf_idx += 1
        l -= 1
    return n


def build_enc_codes(
    lengths: List[UInt8], nlen: Int, max_bits: Int, mut codes: List[UInt16]
):
    """Bit-reversed canonical codewords (LSB-first emission) from `lengths[:nlen]`."""
    var counts = List[Int](length=MAX_BITS + 1, fill=0)
    for i in range(nlen):
        counts[Int(lengths[i])] += 1
    counts[0] = 0
    var next_code = List[UInt32](length=MAX_BITS + 1, fill=0)
    var code = UInt32(0)
    for bits in range(1, max_bits + 1):
        code = (code + UInt32(counts[bits - 1])) << 1
        next_code[bits] = code
    for sym in range(nlen):
        var l = Int(lengths[sym])
        if l > 0:
            var c = next_code[l]
            next_code[l] = c + 1
            codes[sym] = UInt16(reverse_code(c, l))
        else:
            codes[sym] = 0


def rle_code_lengths(
    lens: List[UInt8],
    n: Int,
    mut rle: List[UInt8],
    mut extra: List[UInt8],
    mut freq: List[UInt32],
):
    """Run-length encodes code lengths with symbols 16/17/18."""
    rle.clear()
    extra.clear()
    var i = 0
    while i < n:
        var val = lens[i]
        var run = 1
        while i + run < n and lens[i + run] == val:
            run += 1
        i += run
        if val == 0:
            while run >= 11:
                var take = min(run, 138)
                rle.append(18)
                extra.append(UInt8(take - 11))
                freq[18] += 1
                run -= take
            if run >= 3:
                rle.append(17)
                extra.append(UInt8(run - 3))
                freq[17] += 1
                run = 0
            for _ in range(run):
                rle.append(0)
                extra.append(0)
                freq[0] += 1
        else:
            rle.append(val)
            extra.append(0)
            freq[Int(val)] += 1
            run -= 1
            while run >= 3:
                var take = min(run, 6)
                rle.append(16)
                extra.append(UInt8(take - 3))
                freq[16] += 1
                run -= take
            for _ in range(run):
                rle.append(val)
                extra.append(0)
                freq[Int(val)] += 1
