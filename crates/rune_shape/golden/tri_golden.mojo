# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/triangulate.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for triangulate / triangulate_compound.

Run: pixi run mojo run --Werror --fp-mode contract=off -I shape_stroke -I alloc \
        shape_stroke/tri_golden.mojo LO HI
"""
from std.math import cos, sin
from std.memory import bitcast
from std.sys import argv
from rune_shape.stroke_core import F2, FillRule, Tri
from rune_shape.stroke_triangulate import triangulate, triangulate_compound


struct Rng(Copyable):
    var s: UInt64

    def __init__(out self, s: UInt64):
        self.s = s

    def next(mut self) -> UInt32:
        var x = self.s
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.s = x
        return UInt32(x >> 11)

    def below(mut self, n: Int) -> Int:
        return Int(self.next() % UInt32(n))

    def unit(mut self) -> Float32:
        return Float32(Int(self.next() % 65536)) / 65536.0


def hex8(v: Float32) -> String:
    var b = bitcast[DType.uint32](v)
    var digits = "0123456789abcdef"
    var out = String("")
    for i in range(7, -1, -1):
        var nib = Int((b >> UInt32(i * 4)) & 15)
        out += String(digits[byte=nib])
    return out


def rround(x: Float32) -> Float32:
    from std.math import floor
    var a = abs(x)
    var f = floor(a)
    var r = f + 1.0 if a - f >= 0.5 else f
    return -r if x < 0.0 else r


def ring(mut r: Rng, kind: Int, n: Int, cx: Float32, cy: Float32, rad: Float32) -> List[F2]:
    var v = List[F2]()
    for i in range(n):
        var a = Float32(6.2831855) * Float32(i) / Float32(n)
        var rr = rad
        if kind == 1:
            rr = rad * (0.4 + 0.6 * Float32(i % 2))
        elif kind == 2:
            rr = rad * (0.5 + r.unit())
        var x = cx + rr * cos(a)
        var y = cy + rr * sin(a)
        if kind == 3:
            x = rround(x * 2.0) / 2.0
            y = rround(y * 2.0) / 2.0
        v.append(F2(x, y))
    if kind == 4:
        v.reverse()
    return v^


def main() raises:
    var args = argv()
    var lo = Int(args[1])
    var hi = Int(args[2])
    for cs in range(lo, hi):
        var r = Rng(UInt64(cs) * UInt64(2654435761) + UInt64(88172645463325252))
        for _ in range(4):
            _ = r.next()
        var mode = r.below(3)
        if mode == 0:
            var n = 3 + r.below(60)
            var kind = r.below(5)
            var p = ring(r, kind, n, 50.0, 50.0, 40.0)
            var t = triangulate(p)
            var line = String("s", cs, " t", len(t))
            for i in range(len(t)):
                line += String(" ", t[i].a, ",", t[i].b, ",", t[i].c, ",", t[i].mask)
            print(line)
        else:
            var nc = 1 + r.below(5)
            var cl = List[List[F2]]()
            for _ in range(nc):
                var lim = 90 if r.below(3) == 0 else 12
                var n = 3 + r.below(lim)
                var kind = r.below(5)
                var cx = 50.0 + (r.unit() - 0.5) * 40.0
                var cy = 50.0 + (r.unit() - 0.5) * 40.0
                var rad = 5.0 + r.unit() * 45.0
                cl.append(ring(r, kind, n, cx, cy, rad))
            if r.below(4) == 0:
                var n = 3 + r.below(40)
                var h = ring(r, 0, n, 50.0, 50.0, 4.0 + r.unit() * 10.0)
                h.reverse()
                cl.append(h^)
            var rule = FillRule.NonZero if r.below(2) == 0 else FillRule.EvenOdd
            var m = triangulate_compound(cl, rule)
            var line = String("m", cs, " v", len(m.verts), " t", len(m.tris))
            for i in range(len(m.verts)):
                line += String(" ", hex8(m.verts[i][0]), ",", hex8(m.verts[i][1]))
            line += " |"
            for i in range(len(m.tris)):
                line += String(" ", m.tris[i].a, ",", m.tris[i].b, ",", m.tris[i].c, ",", m.tris[i].mask)
            print(line)
