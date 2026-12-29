# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/aaa/blit.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Aaa blit golden driver (step 69.9): prints the same text as src/main.rs; run.sh diffs them."""

from rune_svg.aaa.blit import AaaMask, blit_trapezoid_row

comptime N: Int = 1000


def _next(mut s: UInt64) -> UInt64:
    var x = s
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    s = x
    return x


def _coord(mut s: UInt64) -> Int:
    return Int(_next(s) % 2228224) - 131072


def _slope(mut s: UInt64) -> Int:
    if _next(s) % 8 == 0:
        return 2147483647
    return Int(_next(s) % 131073) - 65536


def main() raises:
    var s: UInt64 = 88172645463325252
    var w = 24
    var h = 3
    for i in range(N):
        var data = List[UInt8]()
        for _ in range(w * h + 2):
            data.append(0)
        var left = Int(_next(s) % 5) - 2
        var top = 0
        var calls = 1 + Int(_next(s) % 4)
        var mask = AaaMask(w, left, top, data^)
        for _ in range(calls):
            var y = Int(_next(s) % 5) - 1
            var ul = _coord(s)
            var ur = _coord(s)
            var ll = _coord(s)
            var lr = _coord(s)
            var l_dy = _slope(s)
            var r_dy = _slope(s)
            var full = 255
            if _next(s) % 2 != 0:
                full = Int(_next(s) % 256)
            var no_real = _next(s) % 4 == 0
            blit_trapezoid_row(mask, y, ul, ur, ll, lr, l_dy, r_dy, full, no_real)
        var line = String("case ") + String(i)
        for k in range(len(mask.data)):
            line += " " + String(Int(mask.data[k]))
        print(line)
