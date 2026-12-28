# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio/src/vorbis/residue.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Vorbis residue (formats 0, 1 and 2): setup parsing, partition decoding and square-polar coupling.

Deviations from upstream `vorbis/residue.rs`:
- `books` is flattened: `books[classification * 8 + stage]` holds the codebook index or -1.
- Planes are `List`s addressed with an absolute base offset (Rust passes sub-slices).
- A plane index outside the spectrum raises `InvalidPacket`; upstream would panic (not reachable from
  headers that pass setup validation, as far as the port has checked).
"""

from rune_audio.vorbis.bits import BitReader, checked_pow_le
from rune_audio.vorbis.codebook import (
    Codebook,
    decode_vq_add,
    huffman_decode,
)

comptime RESIDUE_FORMAT0: Int = 0
comptime RESIDUE_FORMAT1: Int = 1
comptime RESIDUE_FORMAT2: Int = 2


@fieldwise_init
struct Residue(Copyable):
    var kind: Int
    var begin: Int
    var end: Int
    var partition_size: Int
    var classifications: Int
    var classbook: Int
    var pass_mask: Int
    var books: List[Int]


def parse_residue(mut reader: BitReader, codebooks: List[Codebook]) raises -> Residue:
    var kind_raw = reader.read_bits(16)
    var kind: Int
    if kind_raw == 0:
        kind = RESIDUE_FORMAT0
    elif kind_raw == 1:
        kind = RESIDUE_FORMAT1
    elif kind_raw == 2:
        kind = RESIDUE_FORMAT2
    else:
        raise Error("Unsupported")
    var begin = reader.read_bits(24)
    var end = reader.read_bits(24)
    if end < begin:
        raise Error("InvalidHeader")
    var partition_size = reader.read_bits(24) + 1
    var classifications = reader.read_bits(6) + 1
    var classbook = reader.read_bits(8)
    if classbook >= len(codebooks):
        raise Error("InvalidHeader")
    var cb_dims = codebooks[classbook].dimensions
    if cb_dims == 0 or not checked_pow_le(classifications, cb_dims, codebooks[classbook].entries):
        raise Error("InvalidHeader")

    var cascades = List[Int]()
    var pass_mask = 0
    for _ in range(classifications):
        var low = reader.read_bits(3)
        var high = 0
        if reader.read_bit():
            high = reader.read_bits(5)
        var cascade = high * 8 + low
        cascades.append(cascade)
        pass_mask |= cascade

    var books = List[Int]()
    for c in range(classifications):
        var cascade = cascades[c]
        for stage in range(8):
            if (cascade & (1 << stage)) != 0:
                var book_idx = reader.read_bits(8)
                if book_idx >= len(codebooks):
                    raise Error("InvalidHeader")
                if codebooks[book_idx].dimensions == 0 or not codebooks[book_idx].has_vq():
                    raise Error("InvalidHeader")
                books.append(book_idx)
            else:
                books.append(-1)
    return Residue(kind, begin, end, partition_size, classifications, classbook, pass_mask, books^)


def ensure_zeroed_i(mut buf: List[Int], n: Int):
    while len(buf) < n:
        buf.append(0)
    for i in range(n):
        buf[i] = 0


def ensure_zeroed_f(mut buf: List[Float32], n: Int):
    while len(buf) < n:
        buf.append(Float32(0.0))
    for i in range(n):
        buf[i] = Float32(0.0)


def decode_format0_partition(
    book: Codebook, mut reader: BitReader, mut planes: List[Float32], dst_off: Int, dst_len: Int
) raises -> Bool:
    var dims = book.dimensions
    var step = dst_len // dims
    for i in range(step):
        if not decode_vq_add(book, reader, planes, dst_off + i, dst_len - i, dims, step):
            return False
    return True


def decode_format1_partition(
    book: Codebook, mut reader: BitReader, mut planes: List[Float32], dst_off: Int, dst_len: Int
) raises -> Bool:
    var dims = book.dimensions
    var i = 0
    while i < dst_len:
        var take = dims if dims < dst_len - i else dst_len - i
        if not decode_vq_add(book, reader, planes, dst_off + i, dst_len - i, take, 1):
            return False
        i += dims
    return True


def decode_planar(
    res: Residue,
    mut reader: BitReader,
    codebooks: List[Codebook],
    kind: Int,
    channels: List[Int],
    dnd: List[Bool],
    max_n: Int,
    stride: Int,
    mut planes: List[Float32],
    base_off: Int,
    mut class_buf: List[Int],
) raises:
    """`decode_planar`. Plane `j` of `channels[j]` starts at `base_off + channels[j] * stride`."""
    var actual_begin = res.begin if res.begin < max_n else max_n
    var actual_end = res.end if res.end < max_n else max_n
    var n_to_read = actual_end - actual_begin
    if n_to_read < 0:
        n_to_read = 0
    var partitions_to_read = n_to_read // res.partition_size
    if partitions_to_read == 0:
        return
    var classwords = codebooks[res.classbook].dimensions
    if classwords == 0:
        raise Error("InvalidPacket")
    var ch = len(channels)
    var needed = ch * partitions_to_read
    ensure_zeroed_i(class_buf, needed)

    for pss in range(8):
        if pss != 0 and (res.pass_mask & (1 << pss)) == 0:
            continue
        var partition_count = 0
        while partition_count < partitions_to_read:
            if pss == 0:
                for j in range(ch):
                    if dnd[j]:
                        continue
                    var temp = huffman_decode(codebooks[res.classbook].tree, reader)
                    if temp < 0:
                        return
                    if res.classifications > 1:
                        var radix = res.classifications
                        var row = j * partitions_to_read
                        var i = classwords - 1
                        while i >= 0:
                            if temp == 0:
                                break
                            var digit = temp % radix
                            temp //= radix
                            var p_idx = partition_count + i
                            if p_idx < partitions_to_read:
                                class_buf[row + p_idx] = digit
                            i -= 1
            var word = 0
            while word < classwords and partition_count < partitions_to_read:
                var offset = actual_begin + partition_count * res.partition_size
                for j in range(ch):
                    if dnd[j]:
                        continue
                    var vqclass = class_buf[j * partitions_to_read + partition_count]
                    var book_idx = res.books[vqclass * 8 + pss]
                    if book_idx >= 0:
                        var plane_start = base_off + channels[j] * stride + offset
                        if plane_start < 0 or plane_start + res.partition_size > len(planes):
                            raise Error("InvalidPacket")
                        var ok: Bool
                        if kind == RESIDUE_FORMAT0:
                            ok = decode_format0_partition(codebooks[book_idx], reader, planes, plane_start, res.partition_size)
                        else:
                            ok = decode_format1_partition(codebooks[book_idx], reader, planes, plane_start, res.partition_size)
                        if not ok:
                            return
                partition_count += 1
                word += 1


def residue_decode(
    res: Residue,
    mut reader: BitReader,
    codebooks: List[Codebook],
    submap_channels: List[Int],
    dnd: List[Bool],
    half_block: Int,
    stride: Int,
    mut spectrum: List[Float32],
    mut scratch_class: List[Int],
    mut scratch_inter: List[Float32],
) raises:
    """`Residue::decode`: decodes one submap's residue into `spectrum`."""
    var ch = len(submap_channels)
    var all_skip = True
    for j in range(ch):
        if not dnd[j]:
            all_skip = False
    if ch == 0 or all_skip:
        return
    var one_false = List[Bool]()
    one_false.append(False)
    var zero_ch = List[Int]()
    zero_ch.append(0)
    if res.kind == RESIDUE_FORMAT2:
        if ch == 1:
            if half_block == 0:
                return
            var start = submap_channels[0] * stride
            if start < 0 or start + half_block > len(spectrum):
                raise Error("InvalidPacket")
            for i in range(half_block):
                spectrum[start + i] = Float32(0.0)
            decode_planar(
                res, reader, codebooks, RESIDUE_FORMAT1, zero_ch, one_false, half_block, half_block,
                spectrum, start, scratch_class,
            )
            return
        var total = half_block * ch
        ensure_zeroed_f(scratch_inter, total)
        decode_planar(
            res, reader, codebooks, RESIDUE_FORMAT1, zero_ch, one_false, total, total,
            scratch_inter, 0, scratch_class,
        )
        for i in range(half_block):
            var base = i * ch
            for c in range(ch):
                spectrum[submap_channels[c] * stride + i] = scratch_inter[base + c]
        return
    decode_planar(
        res, reader, codebooks, res.kind, submap_channels, dnd, half_block, stride,
        spectrum, 0, scratch_class,
    )


def inverse_couple(coupling_mag: List[Int], coupling_ang: List[Int], n2: Int, stride: Int, mut spectrum: List[Float32]):
    """Square-polar inverse coupling, applied in reverse step order (Vorbis I 4.3.6)."""
    var steps = len(coupling_mag)
    var s = steps - 1
    while s >= 0:
        var m_base = coupling_mag[s] * stride
        var a_base = coupling_ang[s] * stride
        for i in range(n2):
            var m = spectrum[m_base + i]
            var a = spectrum[a_base + i]
            var new_m: Float32
            var new_a: Float32
            if m > 0.0:
                if a > 0.0:
                    new_m = m
                    new_a = m - a
                else:
                    new_m = m + a
                    new_a = m
            elif a > 0.0:
                new_m = m
                new_a = m + a
            else:
                new_m = m - a
                new_a = m
            spectrum[m_base + i] = new_m
            spectrum[a_base + i] = new_a
        s -= 1
