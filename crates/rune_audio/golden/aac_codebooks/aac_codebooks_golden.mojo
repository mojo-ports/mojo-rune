# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-audio (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same lines as the Rust golden driver (`rust/src/main.rs` in this directory) for the
AAC codebook tables (`rune_audio.aac.codebooks`), part 153.3.

Usage (from the repo root):
  CARGO_TARGET_DIR=<scratch> cargo run --release --quiet \
      --manifest-path crates/rune_audio/golden/aac_codebooks/rust/Cargo.toml > <scratch>/aac_cb_rust.txt
  pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
      crates/rune_audio/golden/aac_codebooks/aac_codebooks_golden.mojo > <scratch>/aac_cb_mojo.txt
  diff <scratch>/aac_cb_rust.txt <scratch>/aac_cb_mojo.txt

Output values are the f32 bit patterns in decimal (Rust `f32::to_bits`). Not covered: `decode_symbol`
(the Rust driver's BitReader stand-in always fails).
"""

from std.memory import bitcast

from rune_audio.aac.codebooks import (
    NUM_CODEBOOKS,
    build_codebooks,
    dequant,
    packed_table,
    sample_rates_table,
    subband_info,
    swb_long,
    swb_short,
)


def _join(v: List[Int]) -> String:
    var s = String()
    for i in range(len(v)):
        if i > 0:
            s += " "
        s += String(v[i])
    return s


def main() raises:
    var out = String()
    for r in sample_rates_table():
        var info = subband_info(r)
        out += (
            "rate " + String(r) + " long " + _join(swb_long(info.long_tier)) + " short "
            + _join(swb_short(info.short_tier)) + " tns " + String(info.tns_max_long) + " "
            + String(info.tns_max_short) + "\n"
        )
    var cb = build_codebooks()
    out += "build ok " + String(NUM_CODEBOOKS) + "\n"
    for i in range(NUM_CODEBOOKS):
        var t = packed_table(i)
        var total = 0
        for e in t:
            total += e
        out += "table " + String(i) + " len " + String(len(t)) + " sum " + String(total) + "\n"
    var qs = List[Int]()
    for q in range(-300, 301):
        qs.append(q)
    for q in [8191, 8192, 8200, 20000, -8191, -8192, -8200]:
        qs.append(q)
    for q in qs:
        var bits = UInt32(bitcast[DType.uint32](dequant(cb, q)))
        out += "dq " + String(q) + " " + String(bits) + "\n"
    for i in range(256):
        var bits = UInt32(bitcast[DType.uint32](cb.normal_scf[i]))
        out += "ns " + String(i) + " " + String(bits) + "\n"
    for i in range(256):
        var bits = UInt32(bitcast[DType.uint32](cb.intensity_scf[i]))
        out += "is " + String(i) + " " + String(bits) + "\n"
    print(out, end="")
