# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/aaa/scan.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Aaa scan golden driver (step 69.1): prints the same text as src/main.rs; run.sh diffs them."""

from rune_svg.aaa.scan import RenderPlan, ScanScratch, Segment, clear_surface, rasterize_segments
from rune_svg.geom import (
    FILL_EVEN_ODD,
    FILL_NON_ZERO,
    FORMAT_ALPHA,
    FORMAT_SUBPIXEL,
    ORIGIN_BOTTOM_LEFT,
    ORIGIN_TOP_LEFT,
    Placement,
)

comptime N_CASES: Int = 48


def _next(mut s: UInt64) -> UInt64:
    s ^= s << 13
    s ^= s >> 7
    s ^= s << 17
    return s


def _hx(d: List[UInt8]) -> String:
    var digits = "0123456789abcdef"
    var out = String()
    var bytes = digits.as_bytes()
    for i in range(len(d)):
        var v = Int(d[i])
        out += chr(Int(bytes[v >> 4]))
        out += chr(Int(bytes[v & 15]))
    return out


def _coord(mut s: UInt64) -> Float32:
    return Float32(Int(_next(s) % 1600)) / 100.0 - 2.0


def main() raises:
    var s: UInt64 = 88172645463325252
    for i in range(N_CASES):
        var w = 1 + Int(_next(s) % 12)
        var h = 1 + Int(_next(s) % 10)
        var subpixel = _next(s) % 2 == 1
        var bottom = _next(s) % 2 == 1
        var nonzero = _next(s) % 2 == 0
        var crisp = _next(s) % 2 == 0
        var cell = _next(s) % 2 == 0
        var embolden = _next(s) % 2 == 0
        var shift_x = Float32(Int(_next(s) % 5)) - 2.0
        var shift_y = Float32(Int(_next(s) % 5)) - 2.0
        var pitch_mode = _next(s) % 3
        var pitch_extra = Int(_next(s) % 4)
        var nseg = 1 + Int(_next(s) % 8)
        var segs = List[Segment]()
        for _ in range(nseg):
            var a = _coord(s)
            var b = _coord(s)
            var c = _coord(s)
            var d = _coord(s)
            segs.append(Segment(a, b, c, d))
        var channels = 3 if subpixel else 1
        var row_bytes = w * channels
        var pitch = 0
        if pitch_mode != 0:
            pitch = row_bytes + pitch_extra
        var stride = max(pitch, row_bytes)
        var format = FORMAT_SUBPIXEL if subpixel else FORMAT_ALPHA
        var origin = ORIGIN_BOTTOM_LEFT if bottom else ORIGIN_TOP_LEFT
        var fill = FILL_NON_ZERO if nonzero else FILL_EVEN_ODD
        var plan = RenderPlan(
            Placement(Int32(0), Int32(0), UInt32(w), UInt32(h)),
            format,
            origin,
            fill,
            shift_x,
            shift_y,
            crisp,
            embolden,
            cell,
        )
        var buf = List[UInt8](length=stride * h, fill=UInt8(0))
        var scratch = ScanScratch()
        rasterize_segments(segs, plan, scratch, buf, pitch)
        print("case " + String(i) + " " + _hx(buf))

        var buf2 = List[UInt8](length=stride * h, fill=UInt8(0xAA))
        clear_surface(buf2, w, h, channels, pitch)
        print("clear " + String(i) + " " + _hx(buf2))
