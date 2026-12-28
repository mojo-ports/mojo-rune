# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/effects_pod.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for effects_pod.

Prints the same records as the Rust scratch harness (xorshift64 generator, identical call order,
f32 bit patterns). Diff the two outputs.
Run from crates/:
    pixi run mojo run --Werror --fp-mode contract=off -I . -I ../port rune_paint/golden/effects_pod/golden.mojo
"""
from std.memory import bitcast
from rune_paint.effects_pod import *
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

    def fl(mut self, r: Float64) -> Float32:
        var sel = self.pick(14)
        if sel == 0:
            return nan_f32()
        if sel == 1:
            return inf_f32()
        if sel == 2:
            return Float32(-0.0)
        if sel == 3:
            return Float32(0.0)
        if sel == 4:
            return -inf_f32()
        return self.range(r)

    def fpos(mut self) -> Float32:
        return Float32(self.u01() * 300.0)


def nan_f32() -> Float32:
    return bitcast[DType.float32](UInt32(0x7FC00000))


def inf_f32() -> Float32:
    return bitcast[DType.float32](UInt32(0x7F800000))


def f(b: Float32) -> String:
    return String(bitcast[DType.uint32](b))


def d(b: UInt64) -> String:
    return String(b)


def v2(a: SIMD[DType.float32, 2]) -> String:
    return f(a[0]) + " " + f(a[1])


def v4(a: V4) -> String:
    return f(a[0]) + " " + f(a[1]) + " " + f(a[2]) + " " + f(a[3])


def tf(b: Bool) -> String:
    if b:
        return "true"
    return "false"


def main() raises:
    var r = Rng(0x123456789ABCDEF1)
    for _ in range(3000):
        # LayerMaskDraw
        var box_rect = V4(r.fl(400.0), r.fl(400.0), r.fl(400.0), r.fl(400.0))
        var angle = r.fl(7.0)
        var n = Int(r.pick(20))
        var stops = List[SIMD[DType.float32, 2]]()
        for _ in range(n):
            var t = r.fl(1.5)
            var a = r.fl(1.5)
            stops.append(SIMD[DType.float32, 2](t, a))
        var m = LayerMaskDraw.new(UInt32(r.pick(50)), box_rect, angle, stops)
        var line = "mask " + String(m.layer_instance) + " " + v4(m.box_rect) + " " + f(m.angle) + " " + String(m.stop_count) + " " + d(m.state_hash)
        for k in range(16):
            line += " " + f(m.stops[2 * k]) + " " + f(m.stops[2 * k + 1])
        print(line)
        var ca = m.center_and_axis()
        print("axis " + v2(ca[0]) + " " + v2(ca[1]))
        var dx = r.fl(50.0)
        var dy = r.fl(50.0)
        m.translate(dx, dy)
        print("mask_t " + v4(m.box_rect) + " " + d(m.state_hash))
        for _ in range(4):
            var p = SIMD[DType.float32, 2](r.fpos(), r.fpos())
            print("alpha " + v2(p) + " " + f(m.eval_alpha(p)))

        # LayerMotionBlurDraw
        var mb_box = V4(r.fl(300.0), r.fl(300.0), r.fl(300.0), r.fl(300.0))
        var pivot = SIMD[DType.float32, 2](r.fl(300.0), r.fl(300.0))
        var off = SIMD[DType.float32, 2](r.fl(5.0), r.fl(5.0))
        var lin = V4(r.fl(1.0), r.fl(1.0), r.fl(1.0), r.fl(1.0))
        var maxr = r.fl(200.0)
        var smooth = r.pick(2) == 0
        var mb_opt = LayerMotionBlurDraw.new(UInt32(r.pick(40)), mb_box, pivot, off, lin, maxr, smooth)
        if not mb_opt:
            print("mb N")
        else:
            var b = mb_opt.value()
            print(
                "mb " + String(b.layer_instance) + " " + v4(b.box_rect) + " " + v2(b.pivot) + " " + v2(b.offset)
                + " " + v4(b.linear) + " " + f(b.max_radius) + " " + tf(b.smooth_shutter) + " " + v2(b.reach_px)
                + " " + d(b.state_hash) + " "
            )
            var p = SIMD[DType.float32, 2](r.fpos(), r.fpos())
            print("mb_vel " + v2(b.velocity_at(p)) + " " + String(b.tap_count_at(p)) + " " + f(b.eval_box_coverage(p)))
            print("mb_smear " + v4(b.smear_bounds()))
            var t1 = r.fl(10.0)
            var t2 = r.fl(10.0)
            b.translate(t1, t2)
            print("mb_t " + v2(b.pivot) + " " + d(b.state_hash))
        var pp = SIMD[DType.float32, 2](r.fl(9.0), r.fl(9.0))
        var po = SIMD[DType.float32, 2](r.fl(3.0), r.fl(3.0))
        var pl = V4(r.fl(1.0), 0.5, -0.5, r.fl(1.0))
        var cp = SIMD[DType.float32, 2](r.fl(9.0), r.fl(9.0))
        var co_ = SIMD[DType.float32, 2](r.fl(3.0), r.fl(3.0))
        var cl_ = V4(r.fl(1.0), 0.5, -0.5, r.fl(1.0))
        var comp = LayerMotionBlurDraw.compose_fields(pp, po, pl, cp, co_, cl_)
        print("compose " + v2(comp[0]) + " " + v4(comp[1]))

        # LayerScrollFadeBlurDraw
        var clip = V4(r.fl(300.0), r.fl(300.0), r.fl(300.0), r.fl(300.0))
        var edges = List[ScrollFadeBlurEdge]()
        for _ in range(4):
            var sw = r.fl(100.0)
            var se = r.fl(70.0)
            edges.append(ScrollFadeBlurEdge(sw, se))
        var sf_layer = UInt32(r.pick(30))
        var sf_opt = LayerScrollFadeBlurDraw.new(sf_layer, clip, edges)
        if not sf_opt:
            print("sf N")
        else:
            var s = sf_opt.take()
            var ex1_start = UInt32(r.pick(10))
            var ex1_end = UInt32(r.pick(40))
            var ex1_mask = UInt8(r.pick(16))
            s.exempt_ranges.append(ScrollFadeExemptRange(ex1_start, ex1_end, ex1_mask))
            s.exempt_ranges.append(ScrollFadeExemptRange(20, 5, 3))
            s.refresh_hash()
            print("sf " + String(s.layer_instance) + " " + v4(s.clip_rect) + " " + d(s.state_hash))
            for k in range(4):
                print("sfe " + f(s.edges[k].strip_width_px) + " " + f(s.edges[k].sigma_edge_px))
            for k in range(4):
                var p = SIMD[DType.float32, 2](r.fpos(), r.fpos())
                print("sig " + String(k) + " " + v2(p) + " " + f(s.eval_sigma(k, p)))
            var t1 = r.fl(20.0)
            var t2 = r.fl(20.0)
            s.translate(t1, t2)
            var at = UInt32(r.pick(30))
            var delta = UInt32(r.pick(10))
            s.shift_instances_from(at, delta)
            print("sf_t " + v4(s.clip_rect) + " " + String(s.layer_instance) + " " + d(s.state_hash))
            for k in range(len(s.exempt_ranges)):
                var e = s.exempt_ranges[k]
                print("ex " + String(e.start) + " " + String(e.end) + " " + String(e.edge_mask))

        # DropShadow
        var nent = Int(r.pick(20))
        var ent = List[DropShadowEntry]()
        for _ in range(nent):
            var o0 = r.fl(20.0)
            var o1 = r.fl(20.0)
            var sg = r.fl(80.0)
            var c0 = r.fl(1.2)
            var c1 = r.fl(1.2)
            var c2 = r.fl(1.2)
            var c3 = r.fl(1.2)
            ent.append(DropShadowEntry(SIMD[DType.float32, 2](o0, o1), sg, V4(c0, c1, c2, c3)))
        if len(ent) > 0:
            var sz = ent[0].sanitized()
            if not sz:
                print("sh N")
            else:
                var x = sz.value()
                print("sh " + v2(x.offset_px) + " " + f(x.sigma_px) + " " + v4(x.color))
        var box_r = V4(r.fl(300.0), r.fl(300.0), r.fl(300.0), r.fl(300.0))
        var ds_layer = UInt32(r.pick(30))
        var ds_opt = LayerDropShadowDraw.new(ds_layer, box_r, ent)
        if not ds_opt:
            print("ds N")
        else:
            var ds = ds_opt.take()
            print("ds " + String(ds.layer_instance) + " " + v4(ds.box_rect) + " " + String(ds.count) + " " + v4(ds.reach_px) + " " + d(ds.state_hash))
            for k in range(16):
                var e = ds.shadows[k]
                print("dse " + v2(e.offset_px) + " " + f(e.sigma_px) + " " + v4(e.color))
            var sl = ds.resolve_sigma_slots()
            var sline = "slots " + String(sl[1])
            for k in range(16):
                sline += " " + f(sl[0][k])
            for k in range(16):
                sline += " " + String(Int(sl[2][k]))
            print(sline)
            var o0 = r.fl(100.0)
            var o1 = r.fl(100.0)
            var h = Fx()
            ds.hash_relative(SIMD[DType.float32, 2](o0, o1), h)
            print("hr " + d(h.finish()))
            var t1 = r.fl(10.0)
            var t2 = r.fl(10.0)
            ds.translate(t1, t2)
            var at = UInt32(r.pick(30))
            var delta = UInt32(r.pick(10))
            ds.shift_instances_from(at, delta)
            print("ds_t " + v4(ds.box_rect) + " " + String(ds.layer_instance) + " " + d(ds.state_hash))
