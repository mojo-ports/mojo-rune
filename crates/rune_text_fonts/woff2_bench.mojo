# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-fonts/src/fonts/woff2/mod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Speed benchmark: best of 40 decodes per file. `mojo run -I brotli brotli/woff2_bench.mojo <files>`."""

from std.pathlib import Path
from std.sys import argv
from std.time import perf_counter_ns

from rune_text_fonts.woff2_decode import decode_woff2


def main() raises:
    var args = argv()
    for a in range(1, len(args)):
        var p = String(args[a])
        var d = List[UInt8](Path(p).read_bytes())
        var best = 1 << 62
        var n = 0
        for _ in range(40):
            var t = perf_counter_ns()
            var o = decode_woff2(d)
            var e = Int(perf_counter_ns() - t)
            n = len(o)
            if e < best:
                best = e
        print(p, "out=" + String(n), "best_ms=" + String(Float64(best) / 1e6))
