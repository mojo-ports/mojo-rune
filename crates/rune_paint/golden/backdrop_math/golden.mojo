# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/backdrop_math.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for backdrop_math.

Prints the same records as the Rust scratch harness (release build, xorshift64, identical call
order, f32 bit patterns). Diff the two outputs. Run from crates/:
    pixi run mojo run --Werror --fp-mode contract=off -I . -I ../port rune_paint/golden/backdrop_math/golden.mojo
"""
from std.memory import bitcast
from rune_core.color_matrix import ColorMatrix
from rune_paint.backdrop_math import *
from rune_paint.instance import Instance, Kind, pack_kind_spatial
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
        var sel = self.pick(16)
        if sel == 0:
            return bitcast[DType.float32](UInt32(0x7FC00000))
        if sel == 1:
            return bitcast[DType.float32](UInt32(0x7F800000))
        if sel == 2:
            return Float32(-0.0)
        if sel == 3:
            return Float32(0.0)
        if sel == 4:
            return bitcast[DType.float32](UInt32(0xFF800000))
        return self.range(r)


def f(b: Float32) -> String:
    return String(bitcast[DType.uint32](b))


def v4(a: V4) -> String:
    return f(a[0]) + " " + f(a[1]) + " " + f(a[2]) + " " + f(a[3])


def ov4(has: Bool, a: V4) -> String:
    if has:
        return "S " + v4(a)
    return "N"


def tf(b: Bool) -> String:
    if b:
        return "true"
    return "false"


def kind_inst(mut r: Rng) -> Instance:
    var k = UInt8(r.pick(14))
    var rect = V4(r.fl(200.0), r.fl(200.0), r.fl(150.0), r.fl(150.0))
    if r.pick(4) == 0:
        rect[2] = Float32(r.u01() * 150.0)
        rect[3] = Float32(r.u01() * 150.0)
    var clip: V4
    if r.pick(5) == 0:
        clip = V4(r.fl(300.0), r.fl(300.0), r.fl(300.0), r.fl(300.0))
    else:
        clip = V4(0.0, 0.0, 600.0, 600.0)
    var p0 = r.fl(20.0)
    var p2 = r.fl(5.0)
    var i = Instance(rect, V4(0), V4(0), V4(0), V4(p0, 0.0, p2, 1.0), V4(0), clip, U4(0))
    var kind = Kind.from_u8(k).value()
    if r.pick(6) == 0:
        i.params[1] = pack_kind_spatial(kind, UInt16(1 + r.pick(500)))
    else:
        i.params[1] = kind.as_f32()
    if r.pick(10) == 0:
        i.params[1] = r.fl(20.0)
    if r.pick(3) == 0:
        i.params[0] = r.fl(100.0)
    else:
        i.params[0] = Float32(r.u01() * 40.0)
    return i^


def main() raises:
    var r = Rng(0xDEADBEEF12345678)
    for _ in range(2000):
        var t = List[V4]()
        for _ in range(13):
            t.append(V4(r.fl(2.0), r.fl(2.0), r.fl(2.0), r.fl(2.0)))
        print("jim " + v4(jimenez_down13(t)))
        var sig = r.fl(200.0)
        var top = Int(r.pick(9))
        var lv = levels(sig, top)
        print("lev " + String(bitcast[DType.uint32](sig)) + " " + String(lv[0]) + " " + f(lv[1]))
        var inst = kind_inst(r)
        var vw = UInt32(100 + r.pick(900))
        var vh = UInt32(100 + r.pick(900))
        var pl = plan_region(inst, vw, vh)
        if not pl:
            print("plan N")
        else:
            var p = pl.value()
            print(
                "plan " + String(p.levels) + " " + f(p.share) + " " + v4(p.region) + " " + f(p.origin[0]) + " "
                + f(p.origin[1]) + " " + String(p.size[0]) + " " + String(p.size[1])
            )
        var bsr = blur_source_reach(inst)
        if bsr:
            print("bsr S " + v4(bsr.value()))
        else:
            print("bsr N")
        var region = V4(r.fl(300.0), r.fl(300.0), r.fl(300.0), r.fl(300.0))
        var origin = SIMD[DType.float32, 2](r.fl(100.0), r.fl(100.0))
        var pyr = SIMD[DType.uint32, 2](UInt32(1 + r.pick(4000)), UInt32(1 + r.pick(4000)))
        var m = Int(r.pick(7))
        var ls = level_scissor(region, origin, pyr, m)
        print("ls " + String(ls[0]) + " " + String(ls[1]) + " " + String(ls[2]) + " " + String(ls[3]))
        var mat_vals = List[Float32]()
        for _ in range(20):
            mat_vals.append(r.fl(2.0))
        var mat = ColorMatrix(mat_vals^)
        var place = V4(r.fl(50.0), r.fl(50.0), r.fl(50.0), r.fl(50.0))
        var u = BackdropCompositeUniform.from_matrix(place, mat)
        print(
            "cu " + v4(u.place) + " " + v4(u.r_row) + " " + v4(u.g_row) + " " + v4(u.b_row) + " " + v4(u.a_row)
            + " " + v4(u.bias) + " " + tf(u.preserves_alpha())
        )
        var fd = BackdropFilterDraw(UInt32(r.pick(20)), mat)
        print("fd " + String(fd.instance) + " " + String(fd.state_hash))
        var has_rp = r.pick(2) == 0
        var rp = V4(0)
        if has_rp:
            rp = V4(r.fl(200.0), r.fl(200.0), r.fl(200.0), r.fl(200.0))
        var eb_at = UInt32(r.pick(50))
        var eb_co = r.pick(2) == 0
        var eb = EffectBackdropDraw.new(eb_at, has_rp, rp, eb_co)
        print("eb " + String(eb.at) + " " + ov4(eb.has_rect, eb.rect_px) + " " + tf(eb.coalesce))
        var eb2 = eb.copy()
        var tdx = r.fl(20.0)
        var tdy = r.fl(20.0)
        eb2.translate(tdx, tdy)
        print("ebt " + ov4(eb2.has_rect, eb2.rect_px))
        var sus = slot_unclipped_rect_px(inst, eb)
        if sus:
            print("sus S " + v4(sus.value()))
        else:
            print("sus N")
        var origin2 = SIMD[DType.float32, 2](r.fl(50.0), r.fl(50.0))
        var size = SIMD[DType.uint32, 2](UInt32(1 + r.pick(400)), UInt32(1 + r.pick(400)))
        var has_outer = r.pick(2) == 0
        var outer = SIMD[DType.uint32, 4](0)
        if has_outer:
            outer = SIMD[DType.uint32, 4](UInt32(r.pick(50)), UInt32(r.pick(50)), UInt32(r.pick(400)), UInt32(r.pick(400)))
        var has_bound = r.pick(2) == 0
        var bound = SIMD[DType.uint32, 4](0)
        if has_bound:
            bound = SIMD[DType.uint32, 4](UInt32(r.pick(50)), UInt32(r.pick(50)), UInt32(r.pick(400)), UInt32(r.pick(400)))
        var has_d = r.pick(2) == 0
        var ss = slot_scissor(inst, has_d, eb, origin2, size, has_outer, outer, has_bound, bound)
        if not ss:
            print("ss N")
        else:
            var s = ss.value()
            var sc = s.scissor
            var cp = ov4(s.has_copy, s.copy_px)
            print("ss " + String(sc[0]) + " " + String(sc[1]) + " " + String(sc[2]) + " " + String(sc[3]) + " " + cp)

    for _ in range(1500):
        var n = Int(1 + r.pick(60))
        var instances = List[Instance]()
        for _ in range(n):
            instances.append(kind_inst(r))
        var surfaces = List[UInt32]()
        var ns = Int(r.pick(3))
        for _ in range(ns):
            surfaces.append(UInt32(r.pick(UInt64(n + 2))))
        var table = List[LayerStep]()
        for _ in range(n):
            var sel = r.pick(6)
            if sel == 0:
                table.append(LayerStep(UInt8(4), 0, V4(0)))
            elif sel == 1:
                table.append(LayerStep(UInt8(0), UInt32(r.pick(UInt64(n))), V4(0)))
            elif sel == 2:
                table.append(LayerStep(UInt8(1), 0, V4(0)))
            elif sel == 3:
                var e = UInt32(r.pick(UInt64(n)))
                var b = V4(r.fl(300.0), r.fl(300.0), r.fl(300.0), r.fl(300.0))
                table.append(LayerStep(UInt8(2), e, b))
            elif sel == 4:
                table.append(LayerStep(UInt8(3), 0, V4(0)))
            else:
                table.append(LayerStep(UInt8(1), 0, V4(0)))
        var mcount = Int(1 + r.pick(12))
        var inputs = List[EffectBackdropInput]()
        var at: UInt32 = 0
        for _ in range(mcount):
            at += UInt32(r.pick(8))
            var tgt = -1
            if r.pick(4) != 0:
                tgt = Int(r.pick(2))
            var rect = V4(r.fl(300.0), r.fl(300.0), r.fl(300.0), r.fl(300.0))
            var rg: V4
            if r.pick(3) == 0:
                rg = rect
            else:
                var a0 = Float32(r.u01() * 300.0)
                var a1 = Float32(r.u01() * 300.0)
                var a2 = Float32(r.u01() * 300.0) + 300.0
                var a3 = Float32(r.u01() * 300.0) + 300.0
                rg = V4(a0, a1, a2, a3)
            var co = r.pick(3) != 0
            inputs.append(EffectBackdropInput(at, tgt, rg, co))
            at += 1
        var batches = plan_effect_backdrop_batches(inputs, instances, surfaces, table)
        var line = String()
        for b in range(len(batches)):
            if b > 0:
                line += " "
            line += "["
            for q in range(len(batches[b])):
                if q > 0:
                    line += ","
                line += String(batches[b][q])
            line += "]"
        print("batch " + line)
