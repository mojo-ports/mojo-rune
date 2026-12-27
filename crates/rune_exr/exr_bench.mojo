# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-exr/src/decode.rs (benchmark driver, step 65)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Usage: mojo run -I exr -I deflate exr/exr_bench.mojo <iters> <file>..."""

from std.sys import argv
from std.time import perf_counter_ns
from rune_exr.exr_decode import decode_rgba_f32_with_scratch
from rune_exr.exr_compress import DecodeScratch
from rune_exr.exr_error import ExrLimits


def main() raises:
    var args = argv()
    var iters = Int(String(args[1]))
    for a in range(2, len(args)):
        var path = String(args[a])
        var data: List[UInt8]
        with open(path, "r") as f:
            data = f.read_bytes()
        var sc = DecodeScratch()
        var lim = ExrLimits.unlimited()
        try:
            _ = decode_rgba_f32_with_scratch(data, lim, sc)
        except e:
            print(path + " ERR " + String(e))
            continue
        var t0 = perf_counter_ns()
        var h = 0
        for _ in range(iters):
            var d = decode_rgba_f32_with_scratch(data, lim, sc)
            h ^= len(d.pixels)
        var el = Float64(perf_counter_ns() - t0) / Float64(iters) / 1e6
        var parts = path.split("/")
        var name = String(parts[len(parts) - 1])
        print(name + " " + String(el) + " ms")
