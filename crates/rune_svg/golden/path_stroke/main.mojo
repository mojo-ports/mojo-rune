# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/dash.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Path stroke dash golden driver (step 69.6): prints the same text as src/main.rs; run.sh diffs them."""

from std.memory import bitcast

from rune_svg.geom import Point
from rune_svg.path_data import PathBuf, PathBuilder, Rect
from rune_svg.path_stroke.dash import DashScratch, emit_dashed, measure_contours

comptime N: Int = 1000
comptime BUDGET_FIRST: Int = 3


def _next(mut s: UInt64) -> UInt64:
    var x = s
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    s = x
    return x


def _coord(mut s: UInt64) -> Float32:
    return (Float32(Int(_next(s) % 2001)) - 1000.0) / 8.0


def _hex(bits: UInt64, width: Int) -> String:
    var out = String()
    for i in range(width):
        var shift = UInt64(4 * (width - 1 - i))
        var nib = Int((bits >> shift) & UInt64(15))
        var c = nib + 48 if nib < 10 else nib + 87
        out += chr(c)
    return out


def _h(x: Float32) -> String:
    return _hex(UInt64(bitcast[DType.uint32](x)), 8)


def _p(q: Point) -> String:
    return _h(q.x) + "," + _h(q.y)


def _res_value(i: Int) -> Float32:
    if i == 0:
        return 0.5
    if i == 1:
        return 1.0
    if i == 2:
        return 2.0
    if i == 3:
        return 0.0
    if i == 4:
        return -1.0
    if i == 5:
        return 0.00001
    if i == 6:
        return 100000.0
    return 3.7


def _interval_value(i: Int) -> Float32:
    if i == 0:
        return 0.0
    if i == 1:
        return 0.5
    if i == 2:
        return 1.0
    if i == 3:
        return 1.5
    if i == 4:
        return 2.0
    if i == 5:
        return 3.0
    if i == 6:
        return 4.0
    if i == 7:
        return 6.0
    if i == 8:
        return 8.0
    return 10.0


def _offset_value(i: Int) -> Float32:
    if i == 0:
        return 0.0
    if i == 1:
        return 0.25
    if i == 2:
        return 1.0
    if i == 3:
        return 2.0
    if i == 4:
        return 3.5
    if i == 5:
        return 5.0
    if i == 6:
        return -2.0
    return 100.0


def _budget_value(i: Int) -> Int:
    if i == 0:
        return 3
    if i == 1:
        return 50
    return 100000


def main():
    var s: UInt64 = 0x9E3779B97F4A7C15
    var scratch = DashScratch()
    for ci in range(N):
        var pb = PathBuilder()
        var x0 = _coord(s)
        var y0 = _coord(s)
        pb.move_to(x0, y0)
        var nsegs = 1 + Int(_next(s) % 5)
        for _ in range(nsegs):
            var k = Int(_next(s) % 4)
            if k == 0:
                var x = _coord(s)
                var y = _coord(s)
                pb.line_to(x, y)
            elif k == 1:
                var x1 = _coord(s)
                var y1 = _coord(s)
                var x = _coord(s)
                var y = _coord(s)
                pb.quad_to(x1, y1, x, y)
            elif k == 2:
                var x1 = _coord(s)
                var y1 = _coord(s)
                var x2 = _coord(s)
                var y2 = _coord(s)
                var x = _coord(s)
                var y = _coord(s)
                pb.cubic_to(x1, y1, x2, y2, x, y)
            else:
                pb.close()
                var x = _coord(s)
                var y = _coord(s)
                pb.move_to(x, y)
        var opt = pb.copy().finish()
        if not opt:
            print("case " + String(ci) + " nopath")
            continue
        var path = opt.value().copy()
        var res = _res_value(Int(_next(s) % 8))
        var budget = _budget_value(Int(_next(s) % 3))
        var total = measure_contours(path, res, budget, scratch)
        var m = String("none")
        if total:
            m = _hex(bitcast[DType.uint64](total.value()), 16)
        print(
            "case " + String(ci) + " res " + _h(res) + " budget " + String(BUDGET_FIRST)
            + " measure " + m + " left " + String(budget)
        )
        for e in range(3):
            var ilen = 2 if Int(_next(s) % 2) == 0 else 4
            var ints = List[Float32]()
            for _ in range(ilen):
                ints.append(_interval_value(Int(_next(s) % 10)))
            var off = _offset_value(Int(_next(s) % 8))
            var maxs = _budget_value(Int(_next(s) % 3))
            var out = PathBuf()
            var code = emit_dashed(scratch, ints, off, maxs, out)
            var ints_s = String()
            for i in range(len(ints)):
                if i > 0:
                    ints_s += ","
                ints_s += _h(ints[i])
            var verbs_s = String()
            for i in range(len(out.verbs)):
                if i > 0:
                    verbs_s += ","
                verbs_s += String(out.verbs[i])
            var pts_s = String()
            for i in range(len(out.points)):
                if i > 0:
                    pts_s += ";"
                pts_s += _p(out.points[i])
            var b = out.bounds
            print(
                "case " + String(ci) + " emit " + String(e) + " ints " + ints_s + " off " + _h(off)
                + " max " + String(maxs) + " code " + String(code) + " verbs " + verbs_s
                + " points " + pts_s + " bounds " + _h(b.left) + " " + _h(b.top) + " " + _h(b.right)
                + " " + _h(b.bottom)
            )
