# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/gradient.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for Gradient, rounded_rect_points and Area (twin of gold/src/bin/sgold.rs).

Run: pixi run mojo run --Werror --fp-mode contract=off -I shape_stroke -I alloc -I core -I shape \
        shape_stroke/shape_golden.mojo LO HI
"""
from std.math import cos, sin, inf, nan
from std.memory import bitcast
from std.sys import argv
from rune_core.color import Color
from rune_shape.path import Path
from rune_shape.stroke_core import FillRule, Tri
from rune_shape.shape_gradient import Gradient, InlineArrayF6, F2, F4, rounded_rect_points, KIND_LINEAR, KIND_LINEAR_ANGLE, PI32, TAU32, FRAC_PI_2_32
from rune_shape.shape_area import Area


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


def h(v: Float32) -> String:
    var b = bitcast[DType.uint32](v)
    var digits = "0123456789abcdef"
    var out = String("")
    for i in range(7, -1, -1):
        out += String(digits[byte=Int((b >> UInt32(i * 4)) & 15)])
    return out


def pc(c: Color) -> String:
    return String(h(c.r), ",", h(c.g), ",", h(c.b), ",", h(c.a))


def spec(mut r: Rng) -> Float32:
    var k = r.below(12)
    if k == 0:
        return nan[DType.float32]()
    if k == 1:
        return inf[DType.float32]()
    if k == 2:
        return 0.0
    if k == 3:
        return 1.0
    if k == 4:
        return -0.5
    if k == 5:
        return 1.5
    return r.unit()


def affine(mut r: Rng) -> InlineArrayF6:
    var k = r.below(6)
    if k == 0:
        return InlineArrayF6.of(1.0, 0.0, 0.0, 1.0, 0.0, 0.0)
    if k == 1:
        var q = Float32(r.below(4)) * FRAC_PI_2_32
        var s = sin(q)
        var c = cos(q)
        var tx = r.unit() * 10.0
        var ty = r.unit() * 10.0
        return InlineArrayF6.of(c, s, -s, c, tx, ty)
    if k == 2:
        var a = r.unit() * 3.0 - 1.5
        var b = r.unit() * 2.0 - 1.0
        var c = r.unit() * 2.0 - 1.0
        var d = r.unit() * 3.0 - 1.5
        var tx = r.unit() * 10.0
        var ty = r.unit() * 10.0
        return InlineArrayF6.of(a, b, c, d, tx, ty)
    if k == 3:
        return InlineArrayF6.of(2.0, 0.0, 0.0, -1.0, 5.0, 5.0)
    if k == 4:
        return InlineArrayF6.of(1.0, 2.0, 2.0, 4.0, 0.0, 0.0)
    var a = 0.5 + r.unit()
    var d = 0.5 + r.unit()
    return InlineArrayF6.of(a, 0.0, 0.0, d, 0.0, 0.0)


def pg(g: Gradient) -> String:
    var s: String
    if g.kind == KIND_LINEAR:
        s = String("L ", h(g.start[0]), " ", h(g.start[1]), " ", h(g.end[0]), " ", h(g.end[1]))
    elif g.kind == KIND_LINEAR_ANGLE:
        s = String("A ", h(g.angle))
    else:
        s = String("R ", h(g.center[0]), " ", h(g.center[1]), " ", h(g.radius[0]), " ", h(g.radius[1]), " ", h(g.rotation))
    s += String(" n", len(g.positions))
    for i in range(len(g.positions)):
        s += String(" ", h(g.positions[i]), ":", pc(g.colors[i]))
    for k in range(7):
        s += String(" |", pc(g.sample(Float32(k) / 6.0 * 1.2 - 0.1)))
    return s^


def ring(mut r: Rng, n: Int, cx: Float32, cy: Float32, rad: Float32) -> List[F2]:
    var v = List[F2]()
    for i in range(n):
        var a = TAU32 * Float32(i) / Float32(n)
        var rr = rad * (0.5 + r.unit())
        v.append(F2(cx + rr * cos(a), cy + rr * sin(a)))
    return v^


def dump(name: String, cs: Int, a: Area, mut q: Rng):
    var line = String(name, cs, " e", 1 if a.is_empty() else 0, " v", len(a.verts), " t", len(a.tris), " b")
    if a.has_bounds:
        var b = a.bounds_v
        line += String('Some(["', h(b[0]), '", "', h(b[1]), '", "', h(b[2]), '", "', h(b[3]), '"])')
    else:
        line += "None"
    for i in range(len(a.verts)):
        line += String(" ", h(a.verts[i][0]), ",", h(a.verts[i][1]))
    line += " |"
    for i in range(len(a.tris)):
        line += String(" ", a.tris[i].a, ",", a.tris[i].b, ",", a.tris[i].c, ",", a.tris[i].mask)
    line += String(" |c", a.contour_count())
    for i in range(a.contour_count()):
        line += String(" ", len(a.contour(i)))
    line += " |"
    for _ in range(24):
        var px = q.unit() * 80.0
        var py = q.unit() * 80.0
        line += "1" if a.contains(F2(px, py)) else "0"
    print(line)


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
            var n = r.below(9)
            var pos = List[Float32]()
            var col = List[Color]()
            for _ in range(n):
                var t = spec(r)
                var cr = r.unit()
                var cg = r.unit()
                var cb = r.unit()
                var ca = Float32(0.0) if r.below(4) == 0 else r.unit()
                pos.append(t)
                col.append(Color(cr, cg, cb, ca))
            var gk = r.below(3)
            var g: Gradient
            if gk == 0:
                var s0 = r.unit() * 50.0
                var s1 = r.unit() * 50.0
                var e0 = r.unit() * 50.0
                var e1 = r.unit() * 50.0
                g = Gradient.linear(F2(s0, s1), F2(e0, e1), pos, col)
            elif gk == 1:
                var ak = r.below(5)
                var ang: Float32
                if ak == 0:
                    ang = PI32
                elif ak == 1:
                    ang = FRAC_PI_2_32
                elif ak == 2:
                    ang = 0.0
                else:
                    ang = r.unit() * 7.0
                g = Gradient.linear_angle(ang, pos, col)
            else:
                var c0 = r.unit() * 50.0
                var c1 = r.unit() * 50.0
                var rx = r.unit() * 20.0 + 0.1
                var ry = r.unit() * 20.0 + 0.1
                g = Gradient.radial(F2(c0, c1), F2(rx, ry), pos, col)
            print(String("g", cs, " ", pg(g)))
            var al = spec(r)
            print(String("ga", cs, " ", pg(g.with_alpha(al))))
            var rad = r.unit() * 8.0 - 4.0
            var p0 = r.unit() * 30.0
            var p1 = r.unit() * 30.0
            print(String("gr", cs, " ", pg(g.rotated(rad, F2(p0, p1)))))
            var af = affine(r)
            print(String("gt", cs, " ", pg(g.transformed(af))))
            print(String("gk", cs, " ", pg(Gradient.from_kind_and_stops(g, pos, col))))
        elif mode == 1:
            var rx = r.unit() * 20.0 - 10.0
            var ry = r.unit() * 20.0
            var rw = r.unit() * 100.0 - 10.0
            var rh = r.unit() * 100.0
            var q0 = r.unit() * 40.0 - 5.0
            var q1 = r.unit() * 40.0
            var q2 = r.unit() * 40.0
            var q3 = nan[DType.float32]() if r.below(5) == 0 else r.unit() * 40.0
            var rect = F4(rx, ry, rw, rh)
            var radii = F4(q0, q1, q2, q3)
            var p = rounded_rect_points(rect, radii)
            var line = String("p", cs, " n", len(p))
            for i in range(len(p)):
                line += String(" ", h(p[i][0]), ",", h(p[i][1]))
            print(line)
            var a = Area.from_rounded_rect(rect, radii, FillRule.NonZero)
            var l2 = String("rr", cs, " v", len(a.verts), " t", len(a.tris), " e", 1 if a.is_empty() else 0)
            for i in range(len(a.tris)):
                l2 += String(" ", a.tris[i].a, ",", a.tris[i].b, ",", a.tris[i].c, ",", a.tris[i].mask)
            print(l2)
        else:
            var nc = 1 + r.below(4)
            var path = Path.new()
            for _ in range(nc):
                var n = r.below(14)
                var cx = 30.0 + r.unit() * 30.0
                var cy = 30.0 + r.unit() * 30.0
                var rad = 5.0 + r.unit() * 25.0
                path = path^.polygon(ring(r, n, cx, cy, rad))
            var rule = FillRule.NonZero if r.below(2) == 0 else FillRule.EvenOdd
            var area = Area.new(path, rule)
            var q = Rng(UInt64(cs + 7))
            dump("a", cs, area, q)
            var rad = r.unit() * 8.0 - 4.0
            var p0 = r.unit() * 30.0
            var p1 = r.unit() * 30.0
            dump("ar", cs, area.rotated(rad, F2(p0, p1)), q)
            var af = affine(r)
            dump("at", cs, area.transformed(af), q)
