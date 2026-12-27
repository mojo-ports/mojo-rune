# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/stroke.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints generated stroke meshes in the same text format as the Rust twin.

Run: pixi run mojo run --Werror --fp-mode contract=off -I shape_stroke -I alloc \
        shape_stroke/stroke_golden.mojo LO HI
"""
from std.math import cos, sin
from std.memory import bitcast
from std.sys import argv
from rune_shape.stroke_core import Tri, F2, StrokeStyle, LineCap, LineJoin
from rune_shape.stroke_expand import expand_stroke, expand_stroke_into_impl, expand_opaque_dashed_stroke_into_impl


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


def main() raises:
    var args = argv()
    var lo = Int(args[1])
    var hi = Int(args[2])
    var stats = len(args) > 3
    var counts: List[Int] = [0, 0, 0]
    for cs in range(lo, hi):
        var r = Rng(UInt64(cs) * UInt64(2654435761) + UInt64(88172645463325252))
        for _ in range(4):
            _ = r.next()
        var kind = r.below(6)
        var n: Int
        if kind == 0:
            n = 2 + r.below(4)
        elif kind == 1:
            n = 3 + r.below(20)
        elif kind == 2:
            n = 16 + r.below(120)
        elif kind == 3:
            n = 8 + r.below(60)
        elif kind == 4:
            n = 2 + r.below(10)
        else:
            n = 3 + r.below(30)
        var scales: List[Float32] = [1.0, 10.0, 100.0, 1000.0]
        var scale = scales[r.below(4)]
        var offs: List[Float32] = [0.0, 0.0, 123.5, 100000.0, -4000.25]
        var off = offs[r.below(5)]
        var pts = List[F2]()
        if kind == 2 or kind == 3:
            var rad = scale * (0.5 + r.unit())
            var noises: List[Float32] = [0.0, 0.01, 0.3, 2.0]
            var noise = noises[r.below(4)]
            for i in range(n):
                var a = Float32(6.2831855) * Float32(i) / Float32(n)
                var nz = (r.unit() - 0.5) * noise * rad
                pts.append(F2(off + (rad + nz) * cos(a), off + (rad + nz) * sin(a)))
        elif kind == 4:
            var x = off
            var y = off
            for _ in range(n):
                pts.append(F2(x, y))
                var d = r.below(3)
                if d == 0:
                    x += scale * 0.25
                elif d == 1:
                    y += scale * 0.25
                else:
                    x -= scale * 0.125
        else:
            var x = off
            var y = off
            for _ in range(n):
                pts.append(F2(x, y))
                if r.below(8) == 0:
                    continue
                x += (r.unit() - 0.5) * scale
                y += (r.unit() - 0.5) * scale
                if r.below(10) == 0:
                    x = rround(x * 4.0) / 4.0
                    y = rround(y * 4.0) / 4.0
        if r.below(12) == 0:
            pts.append(pts[0])
        var closed = r.below(3) == 0
        var ws: List[Float32] = [0.5, 1.0, 2.66, 5.0, 20.0, 0.01, scale * 0.3]
        var w = ws[r.below(7)]
        var caps: List[LineCap] = [LineCap.Butt, LineCap.Round, LineCap.Square]
        var cap = caps[r.below(3)]
        var joins: List[LineJoin] = [LineJoin.Miter, LineJoin.Round, LineJoin.Bevel]
        var join = joins[r.below(3)]
        var mls: List[Float32] = [1.0, 2.0, 4.0, 10.0]
        var ml = mls[r.below(4)]
        var style = StrokeStyle().with_cap(cap).with_join(join).with_miter_limit(ml)
        if r.below(3) == 0:
            var k = 1 + r.below(4)
            var d = List[Float32]()
            var dvals: List[Float32] = [0.0, 1.0, 3.0, 6.0, 0.5]
            var wm = w if w > 1.0 else Float32(1.0)
            for _ in range(k):
                d.append(dvals[r.below(5)] * wm)
            var offset = (r.unit() - 0.3) * 10.0
            style = style^.with_dash_array(d).with_dash_offset(offset)
        var has_clip = r.below(2) == 0
        var clip = SIMD[DType.float32, 4](0.0)
        if has_clip:
            var c = pts[0]
            var ca = scale * (0.2 + r.unit())
            var cb = scale * (0.2 + r.unit())
            clip = SIMD[DType.float32, 4](c[0] - ca, c[1] - cb, c[0] + cb, c[1] + ca)
        if not stats:
            var cv = List[F2]()
            var ct = List[Tri]()
            var md0 = 0
            var culled = expand_stroke_into_impl(pts, closed, w, style, cv, ct, has_clip, clip, md0)
            var kl = String("k", cs, " ", 1 if culled else 0, " v", len(cv), " t", len(ct))
            for i in range(len(cv)):
                kl += String(" ", hex8(cv[i][0]), ",", hex8(cv[i][1]))
            kl += " |"
            for i in range(len(ct)):
                kl += String(" ", ct[i].a, ",", ct[i].b, ",", ct[i].c, ",", ct[i].mask)
            print(kl)
            var cv2 = List[F2]()
            var ct2 = List[Tri]()
            var segs = List[F2]()
            var cul2 = False
            var ok = expand_opaque_dashed_stroke_into_impl(
                pts, closed, w, cap, join, ml, style.dash_array, style.dash_offset, segs, cv2, ct2,
                has_clip, clip, cul2,
            )
            var ol = String("o", cs, " ", 1 if ok else 0, " ", 1 if cul2 else 0, " s", len(segs) // 2, " v", len(cv2), " t", len(ct2))
            for i in range(0, len(segs), 2):
                ol += String(" ", hex8(segs[i][0]), ",", hex8(segs[i][1]), ",", hex8(segs[i + 1][0]), ",", hex8(segs[i + 1][1]))
            for i in range(len(cv2)):
                ol += String(" ", hex8(cv2[i][0]), ",", hex8(cv2[i][1]))
            ol += " |"
            for i in range(len(ct2)):
                ol += String(" ", ct2[i].a, ",", ct2[i].b, ",", ct2[i].c, ",", ct2[i].mask)
            print(ol)
        var res = expand_stroke(pts, closed, w, style)
        if stats:
            var v2 = List[F2]()
            var t2 = List[Tri]()
            var md = 0
            _ = expand_stroke_into_impl(pts, closed, w, style, v2, t2, False, SIMD[DType.float32, 4](0.0), md)
            counts[md] += 1
            continue
        var line = String("c", cs, " v", len(res[0]), " t", len(res[1]))
        for i in range(len(res[0])):
            line += String(" ", hex8(res[0][i][0]), ",", hex8(res[0][i][1]))
        line += " |"
        for i in range(len(res[1])):
            var t = res[1][i]
            line += String(" ", t.a, ",", t.b, ",", t.c, ",", t.mask)
        print(line)
    if stats:
        print("direct", counts[0], "hybrid", counts[1], "planar", counts[2])
