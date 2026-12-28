# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-image (verification driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Prints the same text as golden/ktx2_zstd_tables/rust_driver (upstream ktx2/zstd/mod.rs, step 73.18).

Usage: pixi run mojo run --Werror --fp-mode contract=off -I crates -I port \
  crates/rune_image/golden/ktx2_zstd_tables/golden_ktx2_zstd_tables.mojo
Each case in fixtures/cases.txt prints `case NAME ok len=N fnv=HEX` (FNV-1a 64 of the output) or
`case NAME err ImageError("...")`. Diff against the Rust driver output; the golden diff must be empty.
"""

from std.pathlib import Path

from rune_image.ktx2.zstd.mod import decompress_into


comptime DIR: String = "crates/rune_image/golden/ktx2_zstd_tables/fixtures/"
comptime DST_CAP: Int = 4 << 20


def hex64(u: UInt64) -> String:
    var h = String("0123456789abcdef")
    var o = String("")
    for k in range(16):
        var shift = 4 * (15 - k)
        o += String(h[byte=Int((u >> UInt64(shift)) & UInt64(0xF))])
    return o


def fnv(dst: List[UInt8], n: Int) -> UInt64:
    var h: UInt64 = 0xCBF29CE484222325
    for i in range(n):
        h ^= UInt64(dst[i])
        h *= UInt64(0x00000100000001B3)
    return h


def main() raises:
    var manifest = Path(DIR + "cases.txt").read_text()
    for raw in manifest.split("\n"):
        var name = String(raw.strip())
        if name == "":
            continue
        var input = Path(DIR + name).read_bytes()
        var dst = List[UInt8](length=DST_CAP, fill=0)
        try:
            var n = decompress_into(input, dst)
            print("case " + name + " ok len=" + String(n) + " fnv=" + hex64(fnv(dst, n)))
        except e:
            print("case " + name + " err " + String(e))
