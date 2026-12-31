# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/path_stroke/stroker.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Path stroke stroker golden driver (step 69.7): prints the same text as src/main.rs; run.sh diffs them."""

from std.memory import bitcast

from rune_svg.geom import CAP_BUTT, CAP_ROUND, CAP_SQUARE, JOIN_BEVEL, JOIN_MITER, JOIN_ROUND, Point
from rune_svg.path_data import PathBuf, PathBuilder, SEG_CLOSE, SEG_CONIC, SEG_CUBIC, SEG_LINE, SEG_MOVE, SEG_QUAD
from rune_svg.path_stroke.stroker.core import PathStroker
from rune_svg.path_stroke.stroker.mod import Stroke, stroke_into

comptime N: Int = 1000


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


def main() raises:
    var widths = List[Float32]()
    widths.append(2.0)
    widths.append(1.0)
    widths.append(0.0)
    widths.append(-1.0)
    widths.append(8.0)
    widths.append(0.5)
    var res_list = List[Float32]()
    res_list.append(1.0)
    res_list.append(0.5)
    res_list.append(2.0)
    res_list.append(0.0)
    res_list.append(-1.0)
    res_list.append(4.0)
    var miters = List[Float32]()
    miters.append(4.0)
    miters.append(1.0)
    miters.append(0.5)
    miters.append(10.0)
    var caps = List[Int]()
    caps.append(CAP_BUTT)
    caps.append(CAP_SQUARE)
    caps.append(CAP_ROUND)
    var joins = List[Int]()
    joins.append(JOIN_BEVEL)
    joins.append(JOIN_MITER)
    joins.append(JOIN_ROUND)

    var s: UInt64 = 0x9E3779B97F4A7C15
    var st = PathStroker()
    for ci in range(N):
        var pb = PathBuilder()
        var x0 = _coord(s)
        var y0 = _coord(s)
        pb.move_to(x0, y0)
        var nsegs = 1 + Int(_next(s) % 5)
        for _ in range(nsegs):
            var kind = Int(_next(s) % 5)
            if kind == 0:
                var x = _coord(s)
                var y = _coord(s)
                pb.line_to(x, y)
            elif kind == 1:
                var x1 = _coord(s)
                var y1 = _coord(s)
                var x = _coord(s)
                var y = _coord(s)
                pb.quad_to(x1, y1, x, y)
            elif kind == 2:
                var x1 = _coord(s)
                var y1 = _coord(s)
                var x2 = _coord(s)
                var y2 = _coord(s)
                var x = _coord(s)
                var y = _coord(s)
                pb.cubic_to(x1, y1, x2, y2, x, y)
            elif kind == 3:
                var x1 = _coord(s)
                var y1 = _coord(s)
                var x = _coord(s)
                var y = _coord(s)
                var w = Float32(Int(_next(s) % 16) + 1) / 8.0
                pb.conic_to(x1, y1, x, y, w)
            else:
                pb.close()
        var fin = pb^.finish()
        if not fin:
            print("case " + String(ci) + " empty")
            continue
        var path = fin.value().copy()
        var width = widths[Int(_next(s) % 6)]
        var res = res_list[Int(_next(s) % 6)]
        var miter_limit = miters[Int(_next(s) % 4)]
        var cap = caps[Int(_next(s) % 3)]
        var join = joins[Int(_next(s) % 3)]
        var style = Stroke(width)
        style.miter_limit = miter_limit
        style.cap = cap
        style.join = join
        var out = PathBuf()
        var ok = stroke_into(st, path, style, res, out)
        var line = "case " + String(ci) + (" ok" if ok else " fail")
        var it = out.segments()
        while True:
            var seg_opt = it.next()
            if not seg_opt:
                break
            var seg = seg_opt.value()
            if seg.kind == SEG_MOVE:
                line += " M " + _p(seg.p0)
            elif seg.kind == SEG_LINE:
                line += " L " + _p(seg.p0)
            elif seg.kind == SEG_QUAD:
                line += " Q " + _p(seg.p0) + " " + _p(seg.p1)
            elif seg.kind == SEG_CUBIC:
                line += " C " + _p(seg.p0) + " " + _p(seg.p1) + " " + _p(seg.p2)
            elif seg.kind == SEG_CONIC:
                line += " K " + _p(seg.p0) + " " + _p(seg.p1) + " " + _h(seg.weight)
            elif seg.kind == SEG_CLOSE:
                line += " Z"
        print(line)
