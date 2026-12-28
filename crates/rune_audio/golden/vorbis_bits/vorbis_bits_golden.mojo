# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same lines as the Rust golden driver (`rust/src/main.rs` in this directory) for the
Vorbis bit reader and its scalar helpers (part 153.23).

Usage (from the repo root):
  CARGO_TARGET_DIR=<scratch> cargo run --release --quiet \
      --manifest-path crates/rune_audio/golden/vorbis_bits/rust/Cargo.toml > <scratch>/vb_rust.txt
  pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
      crates/rune_audio/golden/vorbis_bits/vorbis_bits_golden.mojo > <scratch>/vb_mojo.txt
  diff <scratch>/vb_rust.txt <scratch>/vb_mojo.txt

Rust `Err(VorbisError::X)` prints as `err X`; Mojo raises `Error("X")` and prints `err X`.
Rust `None` prints as `none`; the Mojo `-1` sentinel prints as `none`.
"""

from std.memory import bitcast

from rune_audio.vorbis.bits import (
    BitReader,
    advance_checked,
    checked_pow_le,
    float32_unpack,
    ilog,
    lookup1_values,
    read_u32_le,
)


def make_data() -> List[UInt8]:
    """80 bytes, `data[i] = i * 59 + 0xA3` (mod 256), as in the Rust driver."""
    var data = List[UInt8](capacity=80)
    for i in range(80):
        data.append(UInt8((i * 59 + 0xA3) & 0xFF))
    return data^


def hex8(v: UInt32) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    var i = 7
    while i >= 0:
        var nib = Int((v >> UInt32(i * 4)) & 0xF)
        out += digits[byte=nib]
        i -= 1
    return out


def read_or_err(mut br: BitReader, count: Int) -> String:
    try:
        return String(br.read_bits(count))
    except e:
        return "err " + String(e)


def bit_or_none(mut br: BitReader) -> String:
    var b = br.read_bit_or_eof()
    if b < 0:
        return "none"
    return String(b)


def main() raises:
    var out = String()
    var data = make_data()

    # Section A: reservoir reads across widths, peek and the tail.
    var br = BitReader(data.copy(), 3)
    out += "r33 " + read_or_err(br, 33) + "\n"
    for w in range(33):
        out += "r" + String(w) + " " + read_or_err(br, w) + "\n"
    var peek = br.peek_u10()
    if peek < 0:
        out += "peek10 none\n"
    else:
        out += "peek10 " + String(peek) + "\n"
    out += "r10 " + read_or_err(br, 10) + "\n"
    for i in range(9):
        out += "t" + String(i) + " " + read_or_err(br, 8) + "\n"
    out += "tail8 " + read_or_err(br, 8) + "\n"
    out += "tailbit " + bit_or_none(br) + "\n"
    out += "tail1 " + read_or_err(br, 1) + "\n"

    # Section B: past the end of the slice.
    var past = BitReader(data.copy(), 85)
    out += "past bit " + bit_or_none(past) + "\n"
    out += "past r8 " + read_or_err(past, 8) + "\n"

    # Section C: single bits from the start, then mixed widths.
    var bits1 = BitReader(data.copy(), 0)
    var line = String("bits")
    for _ in range(16):
        line += " " + bit_or_none(bits1)
    out += line + "\n"
    var mix = BitReader(data.copy(), 0)
    out += "mix5 " + read_or_err(mix, 5) + "\n"
    out += "mix0 " + read_or_err(mix, 0) + "\n"
    out += "mix32 " + read_or_err(mix, 32) + "\n"
    out += "mix3 " + read_or_err(mix, 3) + "\n"

    # Section D: scalar helpers.
    var ilog_in: List[Int] = [-3, 0, 1, 2, 3, 4, 255, 256, 2147483647]
    for x in ilog_in:
        out += "ilog " + String(x) + " " + String(ilog(x)) + "\n"
    var lk_e: List[Int] = [0, 5, 10, 10, 100, 1000, 81, 3, 1]
    var lk_d: List[Int] = [2, 0, 1, 2, 3, 2, 4, 5, 7]
    for i in range(len(lk_e)):
        out += (
            "lookup1 " + String(lk_e[i]) + " " + String(lk_d[i]) + " "
            + String(lookup1_values(lk_e[i], lk_d[i])) + "\n"
        )
    var pw_b: List[Int] = [2, 2, 1, 0, 3]
    var pw_e: List[Int] = [10, 10, 50, 3, 40]
    var pw_l: List[Int] = [1024, 1023, 1, 0, 9223372036854775807]
    for i in range(len(pw_b)):
        var ok = checked_pow_le(pw_b[i], pw_e[i], pw_l[i])
        out += (
            "pow " + String(pw_b[i]) + " " + String(pw_e[i]) + " " + String(pw_l[i]) + " "
            + ("true" if ok else "false") + "\n"
        )

    # Section E: little-endian u32 and checked advance.
    var starts: List[Int] = [0, 76, 77]
    for s in starts:
        var p = s
        try:
            var v = read_u32_le(data.copy(), p)
            out += "u32 " + String(s) + " " + String(v) + " pos " + String(p) + "\n"
        except e:
            out += "u32 " + String(s) + " err " + String(e) + " pos " + String(p) + "\n"
    var adv_p: List[Int] = [0, 0, 5, 6]
    var adv_d: List[Int] = [80, 81, 3, 3]
    for i in range(len(adv_p)):
        try:
            var v = advance_checked(adv_p[i], adv_d[i], 80 if i < 2 else 8)
            out += (
                "adv " + String(adv_p[i]) + " " + String(adv_d[i]) + " "
                + String(80 if i < 2 else 8) + " " + String(v) + "\n"
            )
        except e:
            out += (
                "adv " + String(adv_p[i]) + " " + String(adv_d[i]) + " "
                + String(80 if i < 2 else 8) + " err " + String(e) + "\n"
            )

    # Section F: custom float unpack, as IEEE bits.
    var fl: List[Int] = [0, 1, 0x60A01234, 0xE0A00001, 0x40000000, 0x60000001, 0x7FFFFFFF, 0x00100000, 0x80000000]
    for v in fl:
        var f = float32_unpack(v)
        out += "f32 " + hex8(UInt32(v)) + " " + hex8(bitcast[DType.uint32](f)) + "\n"

    print(out, end="")
