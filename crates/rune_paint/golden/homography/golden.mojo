# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/homography.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints homography results as integer bit patterns.

Diff against the Rust scratch harness (same xorshift64 generator and call order). Run from crates/:
    pixi run mojo run --Werror --fp-mode contract=off -I . -I ../port rune_paint/golden/homography/golden.mojo
"""
from std.memory import bitcast
from rune_paint.homography import *
from rune_paint.types import V4


struct Rng(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next(mut self) -> UInt64:
        var x = self.s
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        self.s = x
        return x

    def u01(mut self) -> Float64:
        return Float64(self.next() >> 11) / 9007199254740992.0

    def range(mut self, r: Float64) -> Float32:
        return Float32(-r + 2.0 * r * self.u01())

    def pick(mut self, n: UInt64) -> UInt64:
        return self.next() % n


def f(b: Float32) -> String:
    return String(bitcast[DType.uint32](b))


def d(b: Float64) -> String:
    return String(bitcast[DType.uint64](b))


def m32(m: Mat9f) -> String:
    var out = String()
    for k in range(9):
        if k > 0:
            out += ","
        out += f(m[k])
    return out


def m64(m: Mat9d) -> String:
    var out = String()
    for k in range(9):
        if k > 0:
            out += ","
        out += d(m[k])
    return out


def gen_h(mut r: Rng) -> Mat9f:
    var sel = r.pick(8)
    if sel == 0:
        var a = r.range(3.0)
        var b = r.range(3.0)
        var c = r.range(300.0)
        var dd = r.range(3.0)
        var e = r.range(3.0)
        var f2 = r.range(300.0)
        return m9f(a, b, c, dd, e, f2, 0.0, 0.0, 1.0)
    if sel == 1:
        return Mat9f(0)
    if sel == 2:
        var a = r.range(2.0)
        return m9f(a, 0.0, 0.0, 0.0, a, 0.0, 0.0, 0.0, a)
    if sel == 3:
        var g = r.range(1.0)
        return m9f(1.0, 2.0, 3.0, 2.0, 4.0, 6.0, g, 0.0, 1.0)
    var a0 = r.range(4.0)
    var a1 = r.range(4.0)
    var a2 = r.range(500.0)
    var a3 = r.range(4.0)
    var a4 = r.range(4.0)
    var a5 = r.range(500.0)
    var a6 = r.range(0.01)
    var a7 = r.range(0.01)
    var a8 = 1.0 + r.range(0.9)
    return m9f(a0, a1, a2, a3, a4, a5, a6, a7, a8)


def gen_rect(mut r: Rng) -> V4:
    var x0 = r.range(400.0)
    var y0 = r.range(400.0)
    var w: Float32
    if r.pick(10) == 0:
        w = Float32(-r.u01()) * 10.0
    else:
        w = Float32(r.u01() * 500.0)
    var h: Float32
    if r.pick(10) == 0:
        h = Float32(-r.u01()) * 10.0
    else:
        h = Float32(r.u01() * 500.0)
    return V4(x0, y0, x0 + w, y0 + h)


def opt32(o: Optional[SIMD[DType.float32, 2]]) -> String:
    if o:
        var v = o.value()
        return "S " + f(v[0]) + " " + f(v[1])
    return "N"


def opt64(o: Optional[Mat9d]) -> String:
    if o:
        return "S " + m64(o.value())
    return "N"


def opt4(o: Optional[V4]) -> String:
    if o:
        var v = o.value()
        return "S " + f(v[0]) + " " + f(v[1]) + " " + f(v[2]) + " " + f(v[3])
    return "N"


def to_f64(h: Mat9f) -> Mat9d:
    var out = Mat9d(0)
    for k in range(9):
        out[k] = Float64(h[k])
    return out


def main() raises:
    var r = Rng(0x9E3779B97F4A7C15)
    for _ in range(6000):
        var h = gen_h(r)
        print("inv " + opt64(invert_homography_3x3(h)))
        var q_x = r.range(600.0)
        var q_y = r.range(600.0)
        print("unturn " + opt32(unturn_point_3x3(h, q_x, q_y)))
        var rect = gen_rect(r)
        var pb = perspective_bounds(rect, h)
        print("pb " + f(pb[0]) + "," + f(pb[1]) + "," + f(pb[2]) + "," + f(pb[3]))
        print("hb " + opt4(homography_bounds_f64(rect, to_f64(h))))
        var hm = gen_h(r)
        print("mul " + m32(mul_homography_3x3(h, hm)))
        var dx = r.range(300.0)
        var dy = r.range(300.0)
        print("tr " + m32(translate_homography_3x3(h, dx, dy)))
        var px = r.range(600.0)
        var py = r.range(600.0)
        var j = homography_jacobian_2x2(h, px, py)
        print("jac " + d(j[0]) + " " + d(j[1]) + " " + d(j[2]) + " " + d(j[3]))
        var a = perspective_approx_affine(h)
        var parts = String()
        for k in range(6):
            if k > 0:
                parts += ","
            parts += f(a[k])
        print("aff " + parts)
    print("const " + f(LAYER_PERSPECTIVE_PARAM) + " " + d(PERSPECTIVE_W_EPS))
