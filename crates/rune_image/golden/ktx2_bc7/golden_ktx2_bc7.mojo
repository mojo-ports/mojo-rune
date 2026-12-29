# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as golden/ktx2_bc7/rust_driver (upstream ktx2/bc7.rs, step 73.15).

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
  crates/rune_image/golden/ktx2_bc7/golden_ktx2_bc7.mojo
Each line `bc7 case=I blocks=N fnv=HEX` is FNV-1a 64 over the RGBA bytes of 4096 decoded blocks per
seed (xorshift64 bytes; every 16th block is all zero). Diff against the Rust driver output; the
golden diff must be empty.
"""

from rune_image.ktx2.bc7 import decode_block


comptime BLOCKS_PER_CASE: Int = 4096


def hex64(u: UInt64) -> String:
    var h = String("0123456789abcdef")
    var o = String("")
    for k in range(16):
        var shift = 4 * (15 - k)
        o += String(h[byte=Int((u >> UInt64(shift)) & UInt64(0xF))])
    return o


def next_rand(mut state: UInt64) -> UInt64:
    var x = state
    x ^= x << UInt64(13)
    x ^= x >> UInt64(7)
    x ^= x << UInt64(17)
    state = x
    return x


def fnv_update(mut h: UInt64, pixels: List[SIMD[DType.uint8, 4]], n: Int):
    for i in range(n):
        var px = pixels[i]
        for c in range(4):
            h ^= UInt64(px[c])
            h *= UInt64(0x00000100000001B3)


def run_case(seed: UInt64) -> UInt64:
    var state = seed
    var h: UInt64 = 0xCBF29CE484222325
    for k in range(BLOCKS_PER_CASE):
        var block = List[UInt8](length=16, fill=0)
        var r0 = next_rand(state)
        var r1 = next_rand(state)
        for i in range(8):
            block[i] = UInt8((r0 >> UInt64(8 * i)) & UInt64(0xFF))
            block[8 + i] = UInt8((r1 >> UInt64(8 * i)) & UInt64(0xFF))
        if k % 16 == 0:
            for i in range(16):
                block[i] = 0
        var out = decode_block(block, 0)
        fnv_update(h, out, 16)
    return h


def main() raises:
    var seeds = List[UInt64]()
    seeds.append(UInt64(0x9E3779B97F4A7C15))
    seeds.append(UInt64(0x0123456789ABCDEF))
    seeds.append(UInt64(0xDEADBEEFF00D1234))
    for i in range(len(seeds)):
        var h = run_case(seeds[i])
        print("bc7 case=" + String(i) + " blocks=" + String(BLOCKS_PER_CASE) + " fnv=" + hex64(h))
