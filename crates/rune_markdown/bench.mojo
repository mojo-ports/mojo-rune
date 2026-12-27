# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-markdown (timing driver, not an upstream file)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Timing driver: `bench <file> <iters>` parses the file with all options and prints best-of-N ms."""

from std.sys import argv
from std.time import perf_counter_ns

from rune_markdown.md_parser import parse_ext
from rune_markdown.md_types import Options


def main() raises:
    var args = argv()
    var path = String(args[1])
    var iters = Int(String(args[2]))
    var src: String
    with open(path, "r") as f:
        src = f.read()
    var best = 1 << 62
    var n = 0
    for _ in range(iters):
        var t0 = Int(perf_counter_ns())
        var r = parse_ext(src, Options.all())
        var dt = Int(perf_counter_ns()) - t0
        n = len(r.events)
        if dt < best:
            best = dt
    print("mojo", path, "bytes=", src.byte_length(), "events=", n, "best_ms=", Float64(best) / 1.0e6)
