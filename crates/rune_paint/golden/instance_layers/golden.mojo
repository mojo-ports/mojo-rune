# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/{instance,bounds}.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: packed layer instances (perspective, affine, turned, plain) and their bounds.

Prints the 32 words of `Instance` plus `quad_bounds`, `layer_bounds` and `pixel_bounds` in the
same format as the Rust scratch harness (release build). Run from crates/:
    pixi run mojo run --Werror --fp-mode contract=off -I . -I ../port rune_paint/golden/instance_layers/golden.mojo
"""
from std.memory import bitcast
from rune_paint.bounds import quad_bounds, layer_bounds, pixel_bounds
from rune_paint.homography import m9f
from rune_paint.instance import Instance, Kind, Affine2x3
from rune_paint.types import V4, U4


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

    def fl(mut self, r: Float64) -> Float32:
        var sel = self.pick(14)
        if sel == 0:
            return bitcast[DType.float32](UInt32(0x7FC00000))
        if sel == 1:
            return bitcast[DType.float32](UInt32(0x7F800000))
        if sel == 2:
            return Float32(-0.0)
        if sel == 3:
            return Float32(0.0)
        return self.range(r)


def main() raises:
    var r = Rng(0x0BADF00DCAFE1234)
    for _ in range(3000):
        var rect = V4(r.fl(200.0), r.fl(200.0), r.fl(150.0), r.fl(150.0))
        var clip: V4
        if r.pick(3) == 0:
            clip = V4(r.fl(300.0), r.fl(300.0), r.fl(300.0), r.fl(300.0))
        else:
            clip = V4(-1e6, -1e6, 1e6, 1e6)
        var i = Instance(rect, V4(0), V4(0), V4(0), V4(0.0, Kind.Layer.as_f32(), 0.0, 0.0), V4(0), clip, U4(0))
        i.fill[3] = r.fl(1.0)
        var mode = r.pick(4)
        var h0 = r.fl(2.0)
        var h1 = r.fl(2.0)
        var h2 = r.fl(300.0)
        var h3 = r.fl(2.0)
        var h4 = r.fl(2.0)
        var h5 = r.fl(300.0)
        var h6 = r.fl(0.01)
        var h7 = r.fl(0.01)
        var h8 = 1.0 + r.fl(0.5)
        var h = m9f(h0, h1, h2, h3, h4, h5, h6, h7, h8)
        var m0 = r.fl(2.0)
        var m1 = r.fl(2.0)
        var m2 = r.fl(2.0)
        var m3 = r.fl(2.0)
        var m4 = r.fl(300.0)
        var m5 = r.fl(300.0)
        var mat = Affine2x3(SIMD[DType.float32, 8](m0, m1, m2, m3, m4, m5, 0.0, 0.0))
        var j: Instance
        if mode == 0:
            j = i.perspective(h)
        elif mode == 1:
            j = i.affine(mat)
        elif mode == 2:
            var ang = r.fl(3.0)
            var px = r.fl(200.0)
            var py = r.fl(200.0)
            j = i.turned(ang, SIMD[DType.float32, 2](px, py))
        else:
            j = i.copy()
        var words = j.words()
        var line = String("w ")
        for k in range(32):
            line += String(words[k]) + " "
        print(line)
        var qb = quad_bounds(j)
        if qb.some:
            var b = qb.b
            print("qb Some([" + String(bitcast[DType.uint32](b[0])) + ", " + String(bitcast[DType.uint32](b[1])) + ", " + String(bitcast[DType.uint32](b[2])) + ", " + String(bitcast[DType.uint32](b[3])) + "])")
        else:
            print("qb None")
        var lb = layer_bounds(j)
        print("lb [" + String(bitcast[DType.uint32](lb[0])) + ", " + String(bitcast[DType.uint32](lb[1])) + ", " + String(bitcast[DType.uint32](lb[2])) + ", " + String(bitcast[DType.uint32](lb[3])) + "]")
        var pb = pixel_bounds(j, 300, 300)
        print("pb [" + String(pb[0]) + ", " + String(pb[1]) + ", " + String(pb[2]) + ", " + String(pb[3]) + "]")
