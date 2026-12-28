# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as golden/mips_srgb/rust_driver (upstream mips/srgb.rs, step 72.4).

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
  crates/rune_image/golden/mips_srgb/golden_mips_srgb.mojo
Floats are printed as raw bit patterns (8 hex digits, matching Rust `to_bits()`). Diff the two
outputs; the golden diff must be empty.
"""

from std.memory import bitcast

from rune_image.mips.srgb import srgb_table


def hex32(u: UInt64) -> String:
    var h = String("0123456789abcdef")
    var o = String("")
    for k in range(8):
        var shift = 4 * (7 - k)
        o += String(h[byte=Int((u >> UInt64(shift)) & UInt64(0xF))])
    return o


def f32_bits(x: Float32) -> String:
    return hex32(UInt64(bitcast[DType.uint32](x)))


def main() raises:
    var t = srgb_table()
    for i in range(256):
        print("decode", i, f32_bits(t.decode[i]))
    for i in range(256):
        print("decode_u16", i, t.decode_u16[i])
    for i in range(20001):
        var v = (Float32(i) - Float32(2000.0)) / Float32(16384.0)
        print("encode_opaque", f32_bits(v), t.encode_opaque(v))
        print("encode_linear", f32_bits(v), t.encode_linear_clamped(v))
    for a in range(0, 256, 3):
        for i in range(0, 20001, 37):
            var v = (Float32(i) - Float32(2000.0)) / Float32(16384.0)
            print("encode", f32_bits(v), a, t.encode(v, UInt8(a)))
    for v in range(0, 65536, 7):
        print("encode_u16_opaque", v, t.encode_u16_opaque(UInt16(v)))
    for a in range(0, 256, 5):
        for v in range(0, 65536, 97):
            print("encode_u16", v, a, t.encode_u16(UInt16(v), UInt8(a)))
