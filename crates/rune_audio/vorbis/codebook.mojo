# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/vorbis/codebook.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Vorbis codebooks: Huffman trees built from codeword lengths and vector-quantization lookups.

Deviations from upstream `vorbis/codebook.rs`:
- Scalar decoding walks the Huffman tree bit by bit. Upstream uses a 10-bit lookup table in front of
  the same tree; both return the same symbols and the same EOF and error results. `build_lut`'s
  validity check is kept (it runs over all 1024 prefixes at build time) so codebook errors match.
- The `ByteBudget` memory accounting is not modelled.
- `VqLookup` is flattened: `vq_kind` 0 None, 1 Dense, 2 Implicit, 3 Explicit; `vq_values` holds the
  dense vectors (kind 1) or the scaled multiplicands (kinds 2 and 3).
"""

from rune_audio.vorbis.bits import BitReader, float32_unpack, ilog, is_finite_f32, lookup1_values

comptime CODEBOOK_SYNC: Int = 0x564342
comptime MAX_CODE_LEN: Int = 32
comptime LUT_BITS: Int = 10
comptime DENSE_VQ_MAX_FLOATS: Int = 16384
comptime MAX_DENSE_LATTICE_VALUES: Int = 90
comptime MAX_CODEBOOK_ENTRIES: Int = 65536
comptime MAX_CODEBOOK_MULTIPLICANDS: Int = 262144
comptime VQ_NONE: Int = 0
comptime VQ_DENSE: Int = 1
comptime VQ_IMPLICIT: Int = 2
comptime VQ_EXPLICIT: Int = 3


@fieldwise_init
struct HuffTree(Copyable):
    """Flattened trie: `nodes[2*i + b]` is 0 (empty), a positive node index, or `!symbol` (< 0)."""

    var nodes: List[Int]
    var has_tree: Bool


def insert_codeword(mut nodes: List[Int], symbol: Int, length: Int, codeword: Int) raises:
    var cursor = 0
    var shift = length - 1
    while shift >= 0:
        var bit = (codeword >> shift) & 1
        if shift == 0:
            if nodes[2 * cursor + bit] != 0:
                raise Error("InvalidCodebook")
            nodes[2 * cursor + bit] = -(symbol + 1)
        else:
            var nxt = nodes[2 * cursor + bit]
            if nxt == 0:
                var idx = len(nodes) // 2
                nodes.append(0)
                nodes.append(0)
                nodes[2 * cursor + bit] = idx
                cursor = idx
            elif nxt < 0:
                raise Error("InvalidCodebook")
            else:
                cursor = nxt
        shift -= 1


def huffman_from_lengths(lengths: List[Int]) raises -> HuffTree:
    """`HuffmanTree::from_lengths_with_budget`."""
    if len(lengths) > MAX_CODEBOOK_ENTRIES:
        raise Error("LimitExceeded")
    var used = 0
    var single_len = 0
    var kraft = 0
    for ln in lengths:
        if ln > MAX_CODE_LEN:
            raise Error("InvalidCodebook")
        if ln > 0:
            used += 1
            single_len = ln
            kraft += 1 << (MAX_CODE_LEN - ln)
    if used == 0:
        return HuffTree(List[Int](), False)
    if used == 1:
        if single_len != 1:
            raise Error("InvalidCodebook")
    elif kraft != (1 << MAX_CODE_LEN):
        raise Error("InvalidCodebook")

    var nodes = List[Int]()
    nodes.append(0)
    nodes.append(0)
    var marker = List[Int]()
    for _ in range(MAX_CODE_LEN + 1):
        marker.append(0)
    for sym in range(len(lengths)):
        var ln = lengths[sym]
        if ln == 0:
            continue
        var entry = marker[ln]
        if entry >= (1 << ln):
            raise Error("InvalidCodebook")
        insert_codeword(nodes, sym, ln, entry)
        var j = ln
        while j >= 1:
            if (marker[j] & 1) != 0:
                if j == 1:
                    marker[1] += 1
                else:
                    marker[j] = marker[j - 1] << 1
                break
            marker[j] += 1
            j -= 1
        var shadowed = entry
        var k = ln + 1
        while k <= MAX_CODE_LEN:
            if (marker[k] >> 1) == shadowed:
                shadowed = marker[k]
                marker[k] = marker[k - 1] << 1
            else:
                break
            k += 1

    if used == 1:
        nodes[1] = nodes[0]
    else:
        for bits in range(1, MAX_CODE_LEN + 1):
            if (marker[bits] & ((1 << bits) - 1)) != 0:
                raise Error("InvalidCodebook")

    # build_lut validity: every 10-bit prefix must walk without hitting an empty node.
    for idx in range(1 << LUT_BITS):
        var cur = 0
        var step = 0
        while step < LUT_BITS:
            var bit = (idx >> step) & 1
            var nxt = nodes[2 * cur + bit]
            step += 1
            if nxt < 0:
                break
            if nxt == 0:
                raise Error("InvalidCodebook")
            cur = nxt
    return HuffTree(nodes^, True)


def huffman_decode(tree: HuffTree, mut reader: BitReader) raises -> Int:
    """`decode_or_eof`: the next symbol, or -1 at end of data."""
    if not tree.has_tree:
        raise Error("InvalidPacket")
    var cursor = 0
    while True:
        var bit = reader.read_bit_or_eof()
        if bit < 0:
            return -1
        var nxt = tree.nodes[2 * cursor + bit]
        if nxt < 0:
            return -nxt - 1
        if nxt == 0:
            raise Error("InvalidPacket")
        cursor = nxt


@fieldwise_init
struct Codebook(Copyable):
    var dimensions: Int
    var entries: Int
    var tree: HuffTree
    var vq_kind: Int
    var vq_sequence_p: Bool
    var vq_values: List[Float32]

    def has_vq(self) -> Bool:
        return self.vq_kind != VQ_NONE


def parse_vq(
    mut reader: BitReader,
    lookup_type: Int,
    entries: Int,
    dimensions: Int,
    lookup_values: Int,
    value_bits: Int,
    minimum: Float32,
    delta: Float32,
    sequence_p: Bool,
) raises -> Tuple[Int, List[Float32]]:
    """Returns (vq_kind, values)."""
    var empty = List[Float32]()
    if entries == 0:
        return (VQ_DENSE, empty^)
    var total = entries * dimensions
    if total <= DENSE_VQ_MAX_FLOATS:
        if lookup_type == 2 or dimensions == 1:
            var vectors = List[Float32]()
            for _ in range(entries):
                var last = Float32(0.0)
                for _ in range(dimensions):
                    var raw = reader.read_bits(value_bits)
                    var val = Float32(raw) * delta + minimum + last
                    if sequence_p:
                        last = val
                    vectors.append(val)
            return (VQ_DENSE, vectors^)
        if lookup_values > 0 and lookup_values <= MAX_DENSE_LATTICE_VALUES:
            var mults = List[Int]()
            for _ in range(lookup_values):
                mults.append(reader.read_bits(value_bits))
            var vectors2 = List[Float32]()
            for entry in range(entries):
                var idx = entry
                var last2 = Float32(0.0)
                for _ in range(dimensions):
                    var raw2 = mults[idx % lookup_values]
                    idx //= lookup_values
                    var val2 = Float32(raw2) * delta + minimum + last2
                    if sequence_p:
                        last2 = val2
                    vectors2.append(val2)
            return (VQ_DENSE, vectors2^)

    var scaled = List[Float32]()
    for _ in range(lookup_values):
        var raw3 = reader.read_bits(value_bits)
        scaled.append(Float32(raw3) * delta + minimum + Float32(0.0))
    if lookup_type == 1:
        return (VQ_IMPLICIT, scaled^)
    return (VQ_EXPLICIT, scaled^)


def parse_codebook(
    mut reader: BitReader, mut remaining_entries: Int, mut remaining_multiplicands: Int
) raises -> Codebook:
    """`Codebook::parse`. The remaining counters are the per-setup totals; they are updated in place
    (the caller passes `var` locals that persist across codebooks)."""
    if reader.read_bits(24) != CODEBOOK_SYNC:
        raise Error("InvalidCodebook")
    var dimensions = reader.read_bits(16)
    var entries = reader.read_bits(24)
    if entries > MAX_CODEBOOK_ENTRIES:
        raise Error("LimitExceeded")
    remaining_entries -= entries
    if remaining_entries < 0:
        raise Error("LimitExceeded")

    var lengths = List[Int]()
    for _ in range(entries):
        lengths.append(0)
    var ordered = reader.read_bit()
    if ordered:
        var current_entry = 0
        var current_length = reader.read_bits(5) + 1
        while current_entry < entries:
            if current_length > MAX_CODE_LEN:
                raise Error("InvalidCodebook")
            var remaining = entries - current_entry
            var count = reader.read_bits(ilog(remaining))
            if count > remaining:
                raise Error("InvalidCodebook")
            for i in range(current_entry, current_entry + count):
                lengths[i] = current_length
            current_entry += count
            current_length += 1
    else:
        var sparse = reader.read_bit()
        for i in range(entries):
            if sparse:
                if not reader.read_bit():
                    continue
            lengths[i] = reader.read_bits(5) + 1

    var tree = huffman_from_lengths(lengths)
    var lookup_type = reader.read_bits(4)
    var vq_kind = VQ_NONE
    var vq_seq = False
    var vq_values = List[Float32]()
    if lookup_type == 0:
        pass
    elif lookup_type == 1 or lookup_type == 2:
        if dimensions == 0:
            raise Error("InvalidCodebook")
        var minimum = float32_unpack(reader.read_bits(32))
        var delta = float32_unpack(reader.read_bits(32))
        if not is_finite_f32(minimum) or not is_finite_f32(delta):
            raise Error("InvalidCodebook")
        var value_bits = reader.read_bits(4) + 1
        var sequence_p = reader.read_bit()
        var lookup_values: Int
        if lookup_type == 1:
            lookup_values = lookup1_values(entries, dimensions)
        else:
            var total = entries * dimensions
            if total > MAX_CODEBOOK_MULTIPLICANDS:
                raise Error("LimitExceeded")
            lookup_values = total
        remaining_multiplicands -= lookup_values
        if remaining_multiplicands < 0:
            raise Error("LimitExceeded")
        var pv = parse_vq(
            reader,
            lookup_type,
            entries,
            dimensions,
            lookup_values,
            value_bits,
            minimum,
            delta,
            sequence_p,
        )
        vq_kind = pv[0]
        vq_values = pv[1].copy()
        vq_seq = sequence_p
    else:
        raise Error("InvalidCodebook")
    return Codebook(dimensions, entries, tree^, vq_kind, vq_seq, vq_values^)


def _apply_row(
    mut dst: List[Float32],
    dst_off: Int,
    dst_len: Int,
    row: List[Float32],
    row_lo: Int,
    row_n: Int,
    stride: Int,
    sequence_p: Bool,
):
    """`apply_row`: adds `row` (identity, or prefix-summed when `sequence_p`) into the strided slice
    `dst[dst_off : dst_off + dst_len]`."""
    var last = Float32(0.0)
    if stride == 1 and dst_len >= row_n:
        for i in range(row_n):
            var v = row[row_lo + i]
            if sequence_p:
                v = v + last
                last = v
            dst[dst_off + i] += v
    elif stride > 0:
        var slot = 0
        var j = 0
        while slot < dst_len and j < row_n:
            var v2 = row[row_lo + j]
            if sequence_p:
                v2 = v2 + last
                last = v2
            dst[dst_off + slot] += v2
            slot += stride
            j += 1
    elif dst_len > 0:
        for j2 in range(row_n):
            var v3 = row[row_lo + j2]
            if sequence_p:
                v3 = v3 + last
                last = v3
            dst[dst_off] += v3


def _slice_row_ok(table_len: Int, entry: Int, dimensions: Int, n: Int) raises -> Int:
    """Start index of the row for `entry`; raises InvalidPacket when `[base, base + n)` is out of range."""
    var base = entry * dimensions
    if base + n > table_len:
        raise Error("InvalidPacket")
    return base


def decode_vq_add(
    cb: Codebook,
    mut reader: BitReader,
    mut dst: List[Float32],
    dst_off: Int,
    dst_len: Int,
    count: Int,
    stride: Int,
) raises -> Bool:
    """`Codebook::decode_vq_add`: decodes one vector and adds it into `dst` (a strided slice).
    Returns false at end of data."""
    var entry = huffman_decode(cb.tree, reader)
    if entry < 0:
        return False
    var n = count if count < cb.dimensions else cb.dimensions
    if cb.vq_kind == VQ_NONE:
        raise Error("InvalidPacket")
    if cb.vq_kind == VQ_DENSE:
        var base = _slice_row_ok(len(cb.vq_values), entry, cb.dimensions, n)
        _apply_row(dst, dst_off, dst_len, cb.vq_values, base, n, stride, False)
    elif cb.vq_kind == VQ_IMPLICIT:
        var lv = len(cb.vq_values)
        if lv == 0:
            raise Error("InvalidPacket")
        var idx = entry
        var last = Float32(0.0)
        if stride == 1 and dst_len >= n:
            for i in range(n):
                var val = cb.vq_values[idx % lv]
                if cb.vq_sequence_p:
                    val = val + last
                    last = val
                idx //= lv
                dst[dst_off + i] += val
        elif stride > 0:
            var slot = 0
            var taken = 0
            while slot < dst_len and taken < n:
                var val2 = cb.vq_values[idx % lv]
                if cb.vq_sequence_p:
                    val2 = val2 + last
                    last = val2
                idx //= lv
                dst[dst_off + slot] += val2
                slot += stride
                taken += 1
        elif dst_len > 0:
            for _ in range(n):
                var val3 = cb.vq_values[idx % lv]
                if cb.vq_sequence_p:
                    val3 = val3 + last
                    last = val3
                idx //= lv
                dst[dst_off] += val3
    else:
        var base2 = _slice_row_ok(len(cb.vq_values), entry, cb.dimensions, n)
        _apply_row(dst, dst_off, dst_len, cb.vq_values, base2, n, stride, cb.vq_sequence_p)
    return True
