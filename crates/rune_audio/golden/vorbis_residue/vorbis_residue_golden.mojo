# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same lines as the Rust golden driver (`rust/src/main.rs` in this directory) for the
Vorbis residue header parser, residue decode (formats 0, 1, 2) and inverse square-polar coupling
(part 153.25).

Usage (from the repo root):
  CARGO_TARGET_DIR=<scratch> cargo run --release --quiet \
      --manifest-path crates/rune_audio/golden/vorbis_residue/rust/Cargo.toml > <scratch>/vr_rust.txt
  pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
      crates/rune_audio/golden/vorbis_residue/vorbis_residue_golden.mojo > <scratch>/vr_mojo.txt
  diff <scratch>/vr_rust.txt <scratch>/vr_mojo.txt

Float32 values print as their IEEE bit patterns (8 lowercase hex digits), as the Rust driver does.
Error lines print the Rust `VorbisError` variant name; the Mojo `Error` message uses the same name.
"""

from std.memory import bitcast

from rune_audio.vorbis.bits import BitReader, ilog, lookup1_values
from rune_audio.vorbis.codebook import (
    MAX_CODEBOOK_ENTRIES,
    MAX_CODEBOOK_MULTIPLICANDS,
    parse_codebook,
)
from rune_audio.vorbis.residue import parse_residue, residue_decode
from rune_audio.vorbis.shared_types_153_22 import (
    Codebook,
    Residue,
    inverse_couple,
)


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


def spec_hex(v: List[Float32]) -> String:
    var parts = List[String]()
    for x in v:
        parts.append(f32_hex(x))
    return " ".join(parts)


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


def residue_setup(
    kind: Int,
    begin: Int,
    end: Int,
    psize_m1: Int,
    class_m1: Int,
    classbook: Int,
    cascades: List[Int],
    book_ids: List[Int],
) -> List[UInt8]:
    var bw = LsbWriter()
    bw.write(kind, 16)
    bw.write(begin, 24)
    bw.write(end, 24)
    bw.write(psize_m1, 24)
    bw.write(class_m1, 6)
    bw.write(classbook, 8)
    for c in cascades:
        bw.write(c & 7, 3)
        if c >= 8:
            bw.write(1, 1)
            bw.write(c >> 3, 5)
        else:
            bw.write(0, 1)
    for b in book_ids:
        bw.write(b, 8)
    return bw.finish()


def parse_book(var bytes: List[UInt8]) raises -> Codebook:
    var br = BitReader(bytes^, 0)
    var rem_e = MAX_CODEBOOK_ENTRIES
    var rem_m = MAX_CODEBOOK_MULTIPLICANDS
    return parse_codebook(br, rem_e, rem_m)


def residue_case(
    mut out: String, name: String, var setup: List[UInt8], books: List[Codebook], packet: List[UInt8]
):
    var br = BitReader(setup^, 0)
    try:
        var res = parse_residue(br, books)
        out += name + " parse ok\n"
        var spectrum = List[Float32]()
        for _ in range(32):
            spectrum.append(0.0)
        var scratch_class = List[Int]()
        var scratch_inter = List[Float32]()
        var pr = BitReader(packet.copy(), 0)
        try:
            residue_decode(
                res, pr, books, [0, 1], [False, False], 16, 16, spectrum, scratch_class, scratch_inter
            )
            out += name + " spec " + spec_hex(spectrum) + "\n"
        except e:
            out += name + " decode err " + String(e) + "\n"
    except e:
        out += name + " err " + String(e) + "\n"


def main() raises:
    var out = String()

    # Section A: inverse square-polar coupling over a pseudo-random spectrum.
    var st: UInt64 = 0x243F6A8885A308D3
    var spec = List[Float32]()
    for _ in range(32):
        spec.append(Float32(Int(xorshift(st) & 0xFFFF) - 32768) / 1024.0)
    inverse_couple([0, 2], [1, 3], 8, 8, spec)
    out += "couple " + spec_hex(spec) + "\n"

    # Section B: residue headers and decode over three VQ-capable codebooks.
    var b0 = encode_uniform(2, 2, 0, 0, 0, 1, False, List[Int]())
    var b1_mults = List[Int]()
    for _ in range(2):
        b1_mults.append(Int(xorshift(st) & 0xF))
    var b1 = encode_uniform(
        2, 3, 1, pack_vorbis_f32(True, 13, 785), pack_vorbis_f32(False, 7, 784), 4, False, b1_mults
    )
    var b2_mults = List[Int]()
    for _ in range(16):
        b2_mults.append(Int(xorshift(st) & 0xF))
    var b2 = encode_uniform(
        2, 3, 2, pack_vorbis_f32(False, 19301, 777), pack_vorbis_f32(True, 123457, 780), 4, True, b2_mults
    )
    var books = List[Codebook]()
    books.append(parse_book(b0^))
    books.append(parse_book(b1^))
    books.append(parse_book(b2^))

    var pst: UInt64 = 0x9E3779B97F4A7C15
    var packet = List[UInt8]()
    for _ in range(24):
        packet.append(UInt8(Int(xorshift(pst) & 0xFF)))

    var cascades: List[Int] = [1, 3]
    var ids: List[Int] = [1, 1, 2]
    residue_case(out, "f0", residue_setup(0, 0, 16, 3, 1, 0, cascades.copy(), ids.copy()), books, packet)
    residue_case(out, "f1", residue_setup(1, 0, 16, 3, 1, 0, cascades.copy(), ids.copy()), books, packet)
    residue_case(out, "f2", residue_setup(2, 0, 16, 3, 1, 0, cascades.copy(), ids.copy()), books, packet)
    residue_case(out, "bad_kind", residue_setup(3, 0, 16, 3, 1, 0, cascades.copy(), ids.copy()), books, packet)
    residue_case(out, "bad_range", residue_setup(1, 10, 4, 3, 1, 0, cascades.copy(), ids.copy()), books, packet)
    var bad_ids: List[Int] = [7, 1, 2]
    residue_case(out, "bad_book", residue_setup(1, 0, 16, 3, 1, 0, cascades.copy(), bad_ids), books, packet)

    print(out, end="")
