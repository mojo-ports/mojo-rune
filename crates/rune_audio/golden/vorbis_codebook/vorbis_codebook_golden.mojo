# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same lines as the Rust golden driver (`rust/src/main.rs` in this directory) for the
Vorbis codebook parser, Huffman trie and VQ decode (part 153.24).

Usage (from the repo root):
  CARGO_TARGET_DIR=<scratch> cargo run --release --quiet \
      --manifest-path crates/rune_audio/golden/vorbis_codebook/rust/Cargo.toml > <scratch>/vc_rust.txt
  pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
      crates/rune_audio/golden/vorbis_codebook/vorbis_codebook_golden.mojo > <scratch>/vc_mojo.txt
  diff <scratch>/vc_rust.txt <scratch>/vc_mojo.txt

Float32 values print as their IEEE bit patterns (8 lowercase hex digits), as the Rust driver does.
Rust `None` prints as `none`; the Mojo `-1` end-of-data sentinel prints as `none`.
"""

from std.memory import bitcast

from rune_audio.vorbis.bits import BitReader, ilog, lookup1_values
from rune_audio.vorbis.codebook import (
    MAX_CODEBOOK_ENTRIES,
    MAX_CODEBOOK_MULTIPLICANDS,
    decode_vq_add,
    huffman_decode,
    huffman_from_lengths,
    parse_codebook,
)
from rune_audio.vorbis.shared_types_153_22 import Codebook


def hex8(v: Int) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    var i = 7
    while i >= 0:
        var nib = (v >> (i * 4)) & 0xF
        out += digits[byte=nib]
        i -= 1
    return out


def f32_hex(x: Float32) -> String:
    return hex8(Int(bitcast[DType.uint32](x)))


def pack_vorbis_f32(neg: Bool, mant: Int, exp: Int) -> Int:
    var sign = 1 if neg else 0
    return (sign << 31) | ((exp & 0x3FF) << 21) | (mant & 0x1FFFFF)


def xorshift(mut st: UInt64) -> UInt64:
    var x = st
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    st = x
    return x


struct LsbWriter(Copyable):
    var buf: List[UInt8]
    var cur: Int
    var used: Int

    def __init__(out self):
        self.buf = List[UInt8]()
        self.cur = 0
        self.used = 0

    def write(mut self, val: Int, bits: Int):
        for shift in range(bits):
            if ((val >> shift) & 1) != 0:
                self.cur |= 1 << self.used
            self.used += 1
            if self.used == 8:
                self.buf.append(UInt8(self.cur))
                self.cur = 0
                self.used = 0

    def finish(mut self) -> List[UInt8]:
        if self.used > 0:
            self.buf.append(UInt8(self.cur))
        return self.buf.copy()


def write_vq_tail(
    mut bw: LsbWriter,
    lookup_type: Int,
    min_raw: Int,
    delta_raw: Int,
    value_bits: Int,
    sequence_p: Bool,
    mults: List[Int],
):
    bw.write(lookup_type, 4)
    if lookup_type == 0:
        return
    bw.write(min_raw, 32)
    bw.write(delta_raw, 32)
    bw.write(value_bits - 1, 4)
    bw.write(1 if sequence_p else 0, 1)
    for m in mults:
        bw.write(m, value_bits)


def encode_uniform(
    dims: Int,
    entries_exp: Int,
    lookup_type: Int,
    min_raw: Int,
    delta_raw: Int,
    value_bits: Int,
    sequence_p: Bool,
    mults: List[Int],
) -> List[UInt8]:
    var entries = 1 << entries_exp
    var bw = LsbWriter()
    bw.write(0x564342, 24)
    bw.write(dims, 16)
    bw.write(entries, 24)
    bw.write(1, 1)  # ordered
    bw.write(max(entries_exp, 1) - 1, 5)
    bw.write(entries, ilog(entries))
    write_vq_tail(bw, lookup_type, min_raw, delta_raw, value_bits, sequence_p, mults)
    return bw.finish()


def encode_unordered_scalar(lengths: List[Int]) -> List[UInt8]:
    var bw = LsbWriter()
    bw.write(0x564342, 24)
    bw.write(1, 16)
    bw.write(len(lengths), 24)
    bw.write(0, 1)  # unordered
    bw.write(0, 1)  # not sparse
    for l in lengths:
        bw.write(l - 1, 5)
    write_vq_tail(bw, 0, 0, 0, 1, False, List[Int]())
    return bw.finish()


def encode_sparse(
    dims: Int,
    entries: Int,
    active: List[Int],
    lookup_type: Int,
    min_raw: Int,
    delta_raw: Int,
    value_bits: Int,
    sequence_p: Bool,
    mults: List[Int],
) -> List[UInt8]:
    var bw = LsbWriter()
    bw.write(0x564342, 24)
    bw.write(dims, 16)
    bw.write(entries, 24)
    bw.write(0, 1)  # unordered
    bw.write(1, 1)  # sparse
    for idx in range(entries):
        if idx in active:
            bw.write(1, 1)
            bw.write(1, 5)  # length 2
        else:
            bw.write(0, 1)
    write_vq_tail(bw, lookup_type, min_raw, delta_raw, value_bits, sequence_p, mults)
    return bw.finish()


def parse_book(var bytes: List[UInt8]) raises -> Codebook:
    var br = BitReader(bytes^, 0)
    var rem_e = MAX_CODEBOOK_ENTRIES
    var rem_m = MAX_CODEBOOK_MULTIPLICANDS
    return parse_codebook(br, rem_e, rem_m)


def print_book(mut out: String, n: Int, book: Codebook, packet: List[UInt8], vq: Bool) raises:
    out += "book " + String(n) + " dims " + String(book.dimensions) + " entries " + String(book.entries)
    out += " has_vq " + ("true" if book.has_vq() else "false") + "\n"
    var br = BitReader(packet.copy(), 0)
    for _ in range(200):
        var s = huffman_decode(book.tree, br)
        if s < 0:
            out += "sym none\n"
            break
        out += "sym " + String(s) + "\n"
    if not vq:
        return
    var br2 = BitReader(packet.copy(), 0)
    for _ in range(40):
        var dst = List[Float32]()
        for _ in range(8):
            dst.append(0.0)
        if not decode_vq_add(book, br2, dst, 0, 8, book.dimensions, 2):
            out += "vq none\n"
            break
        var parts = List[String]()
        for v in dst:
            parts.append(f32_hex(v))
        out += "vq " + " ".join(parts) + "\n"


def main() raises:
    var out = String()

    # Section A: Huffman trie from lengths (deep tree and single-symbol tree).
    var data: List[UInt8] = [
        0x00, 0x80, 0x00, 0xFF, 0x55, 0xAA, 0x01, 0x00, 0x00, 0x00, 0x80, 0x7F, 0x3C, 0xC3, 0x0F,
        0xF0, 0x12,
    ]
    var tree = huffman_from_lengths([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 16])
    var br = BitReader(data.copy(), 0)
    for _ in range(200):
        var s = huffman_decode(tree, br)
        if s < 0:
            out += "huff none\n"
            break
        out += "huff " + String(s) + "\n"
    var single = huffman_from_lengths([0, 0, 1, 0])
    var rs = BitReader([UInt8(0x5A), UInt8(0xC3)], 0)
    for _ in range(17):
        var s = huffman_decode(single, rs)
        if s < 0:
            out += "single none\n"
        else:
            out += "single " + String(s) + "\n"

    # Section B: codebooks parsed from encoded setup bytes, decoded on a fixed packet.
    var st: UInt64 = 0x9E3779B97F4A7C15
    var packet: List[UInt8] = [
        0x3A, 0xC5, 0x00, 0xFF, 0x91, 0x0E, 0x77, 0x2B, 0xE4, 0x18,
    ]

    var book = parse_book(encode_unordered_scalar([1, 2, 3, 4, 4]))
    print_book(out, 1, book, packet, False)

    book = parse_book(encode_uniform(1, 3, 0, 0, 0, 1, False, List[Int]()))
    print_book(out, 2, book, packet, False)

    var mults_d1 = List[Int]()
    for _ in range(lookup1_values(16, 4)):
        mults_d1.append(Int(xorshift(st) & 0x3FF))
    book = parse_book(
        encode_uniform(
            4, 4, 1, pack_vorbis_f32(True, 13, 785), pack_vorbis_f32(False, 7, 784), 10, True, mults_d1
        )
    )
    print_book(out, 3, book, packet, True)

    var mults_d2 = List[Int]()
    for _ in range(64):
        mults_d2.append(Int(xorshift(st) & 0x3FF))
    book = parse_book(
        encode_uniform(
            4, 4, 2, pack_vorbis_f32(False, 19301, 777), pack_vorbis_f32(True, 123457, 780), 10, False, mults_d2
        )
    )
    print_book(out, 4, book, packet, True)

    var active: List[Int] = [0, 13, 1024, 3276]
    var mults_i: List[Int] = [11, 42, 7, 199, 3]
    book = parse_book(
        encode_sparse(
            5, 3277, active, 1, pack_vorbis_f32(True, 17, 783), pack_vorbis_f32(False, 29, 781), 8, True, mults_i
        )
    )
    print_book(out, 5, book, packet, True)

    var mults_e = List[Int]()
    for i in range(16385):
        mults_e.append(i & 1)
    book = parse_book(
        encode_sparse(
            5, 3277, active, 2, pack_vorbis_f32(True, 17, 783), pack_vorbis_f32(False, 29, 781), 1, False, mults_e
        )
    )
    print_book(out, 6, book, packet, True)

    print(out, end="")
