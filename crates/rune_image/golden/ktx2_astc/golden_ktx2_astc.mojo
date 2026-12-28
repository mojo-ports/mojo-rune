# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as golden/ktx2_astc/rust_driver (upstream ktx2/astc.rs, step 73.15).

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
  crates/rune_image/golden/ktx2_astc/golden_ktx2_astc.mojo
Each line `astc WxH srgb=B blocks=64 fnv=HEX` is FNV-1a 64 over the RGBA bytes of 64 generated
blocks per footprint and sRGB flag (xorshift64 blocks; every 8th block is void-extent, zero or 0xFF).
Diff against the Rust driver output; the golden diff must be empty.
"""

from rune_image.ktx2.astc import decode_block


comptime BLOCKS_PER_CASE: Int = 64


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


def run_case(bw: Int, bh: Int, srgb: Bool) -> UInt64:
    var seed = UInt64(0x9E3779B97F4A7C15)
    seed ^= UInt64(bw) << UInt64(8)
    seed ^= UInt64(bh)
    if srgb:
        seed ^= UInt64(1) << UInt64(40)
    var state = seed
    var h: UInt64 = 0xCBF29CE484222325
    for k in range(BLOCKS_PER_CASE):
        var block = List[UInt8](length=16, fill=0)
        var r0 = next_rand(state)
        var r1 = next_rand(state)
        for i in range(8):
            block[i] = UInt8((r0 >> UInt64(8 * i)) & UInt64(0xFF))
            block[8 + i] = UInt8((r1 >> UInt64(8 * i)) & UInt64(0xFF))
        var phase = k % 8
        if phase == 0:
            # void-extent constant colour block: low 9 bits become 0x1FC
            block[0] = UInt8(0xFC)
            block[1] = (block[1] & UInt8(0xFE)) | UInt8(0x01)
        elif phase == 1:
            for i in range(16):
                block[i] = 0
        elif phase == 2:
            for i in range(16):
                block[i] = 0xFF
        var out = List[SIMD[DType.uint8, 4]](length=bw * bh, fill=SIMD[DType.uint8, 4](0))
        decode_block(block, 0, bw, bh, srgb, out)
        fnv_update(h, out, bw * bh)
    return h


def main() raises:
    var footprints = List[Tuple[Int, Int]]()
    footprints.append((4, 4))
    footprints.append((5, 4))
    footprints.append((6, 6))
    footprints.append((8, 5))
    footprints.append((10, 10))
    footprints.append((12, 12))
    footprints.append((3, 3))
    footprints.append((12, 10))
    for fp in footprints:
        var bw = fp[0]
        var bh = fp[1]
        for s in range(2):
            var srgb = s == 1
            var h = run_case(bw, bh, srgb)
            print(
                "astc " + String(bw) + "x" + String(bh) + " srgb=" + String(1 if srgb else 0)
                + " blocks=" + String(BLOCKS_PER_CASE) + " fnv=" + hex64(h)
            )
