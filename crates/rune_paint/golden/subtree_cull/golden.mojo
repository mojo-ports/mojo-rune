# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/subtree_capture/cull.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for the subtree cull: the same RNG, captures and tiles as the Rust `cullgold` bin.

Each line summarizes `shifted_tile` and `tile_culler().shifted_tile` for one tile with Fx hashes
over the kept instances and every sidecar list. Element shaders are not generated (their hash is
BLAKE3 in Rust and ShaderSpec is not ported).

Run from crates/ (writes to stdout; compare with the Rust output with a plain diff):
    pixi run mojo run --Werror --fp-mode contract=off -I . -I ../port rune_paint/golden/subtree_cull/golden.mojo 300
"""
from std.sys import argv
from std.memory import bitcast
from rune_core.blend_mode import Blend, BlendMode
from rune_core.color_matrix import ColorMatrix
from rune_paint.instance import (
    Instance, Kind, NO_CLIP, KIND_RECT, KIND_SHADOW, KIND_GLYPH, KIND_INSET, KIND_GRADIENT,
    KIND_SEGMENT, KIND_TRIANGLE, KIND_IMAGE, KIND_DASHED, KIND_RADIAL, KIND_EFFECT, KIND_BACKDROP_BLUR,
)
from rune_paint.layer import ClipCurve, LayerFilter, LayerSpec
from rune_paint.effects_pod import (
    DropShadowEntry, Fx, LayerDropShadowDraw, LayerMaskDraw, LayerMotionBlurDraw,
    LayerScrollFadeBlurDraw, ScrollFadeBlurEdge, ScrollFadeExemptRange,
)
from rune_paint.backdrop_math import BackdropFilterDraw, EffectBackdropDraw
from rune_paint.pack import pack_u64_f32
from rune_paint.types import V4
from rune_paint.subtree_capture.capture import ElementShaderDraw, SubtreeCapture
from rune_paint.subtree_capture.cull.mod import shifted_tile, tile_culler


struct Rng(Movable):
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next(mut self) -> UInt64:
        self.s ^= self.s << 13
        self.s ^= self.s >> 7
        self.s ^= self.s << 17
        return self.s

    def rnd(mut self, n: UInt64) -> UInt64:
        return self.next() % n

    def ri(mut self, lo: Int, hi: Int) -> Float32:
        return Float32(lo + Int(self.next() % UInt64(hi - lo)))

    def coin(mut self, n: UInt64) -> Bool:
        return self.rnd(n) == 0


def rect_box(mut r: Rng, wmin: Int, wmax: Int) -> V4:
    var x = r.ri(-50, 450)
    var y = r.ri(-50, 450)
    var w = r.ri(wmin, wmax)
    var h = r.ri(wmin, wmax)
    return V4(x, y, w, h)


def closed_clip(mut r: Rng) -> V4:
    var x = r.ri(-50, 450)
    var y = r.ri(-50, 450)
    var x1 = x + r.ri(1, 200)
    var y1 = y + r.ri(1, 200)
    return V4(x, y, x1, y1)


def noclip() -> V4:
    return NO_CLIP


def hash_inst(mut h: Fx, i: Instance):
    var fields = List[V4]()
    fields.append(i.rect)
    fields.append(i.radii)
    fields.append(i.fill)
    fields.append(i.border)
    fields.append(i.params)
    fields.append(i.uv)
    fields.append(i.clip)
    for k in range(len(fields)):
        for lane in range(4):
            h.write_u32(bitcast[DType.uint32](fields[k][lane]))
    for lane in range(4):
        h.write_u32(UInt32(i.fade[lane]))


def hash_box(mut h: Fx, b: V4):
    for lane in range(4):
        h.write_u32(bitcast[DType.uint32](b[lane]))


def summary(cap: SubtreeCapture[UInt8]) -> String:
    var hi = Fx()
    for k in range(len(cap.instances)):
        hash_inst(hi, cap.instances[k])
    var hm = Fx()
    for k in range(len(cap.layer_masks)):
        hm.write_u32(cap.layer_masks[k].layer_instance)
        hm.add(cap.layer_masks[k].state_hash)
        hash_box(hm, cap.layer_masks[k].box_rect)
    var hmo = Fx()
    for k in range(len(cap.layer_motion_blurs)):
        hmo.write_u32(cap.layer_motion_blurs[k].layer_instance)
        hmo.add(cap.layer_motion_blurs[k].state_hash)
    var hs = Fx()
    for k in range(len(cap.layer_scroll_fade_blurs)):
        hs.write_u32(cap.layer_scroll_fade_blurs[k].layer_instance)
        hs.add(cap.layer_scroll_fade_blurs[k].state_hash)
        hash_box(hs, cap.layer_scroll_fade_blurs[k].clip_rect)
        for x in range(len(cap.layer_scroll_fade_blurs[k].exempt_ranges)):
            var rg = cap.layer_scroll_fade_blurs[k].exempt_ranges[x]
            hs.write_u32(rg.start)
            hs.write_u32(rg.end)
            hs.write_u32(UInt32(rg.edge_mask))
    var hd = Fx()
    for k in range(len(cap.layer_drop_shadows)):
        hd.write_u32(cap.layer_drop_shadows[k].layer_instance)
        hd.add(cap.layer_drop_shadows[k].state_hash)
        hash_box(hd, cap.layer_drop_shadows[k].reach_px)
    var hb = Fx()
    for k in range(len(cap.backdrop_filters)):
        hb.write_u32(cap.backdrop_filters[k].instance)
        hb.add(cap.backdrop_filters[k].state_hash)
    var he = Fx()
    for k in range(len(cap.effect_backdrops)):
        var e = cap.effect_backdrops[k]
        he.write_u32(e.at)
        he.write_u32(UInt32(1) if e.has_rect else UInt32(0))
        if e.has_rect:
            hash_box(he, e.rect_px)
        he.write_u32(UInt32(1) if e.coalesce else UInt32(0))
    return (
        "n " + String(len(cap.instances)) + " " + String(hi.finish())
        + " m " + String(len(cap.layer_masks)) + " " + String(hm.finish())
        + " t " + String(len(cap.layer_motion_blurs)) + " " + String(hmo.finish())
        + " s " + String(len(cap.layer_scroll_fade_blurs)) + " " + String(hs.finish())
        + " d " + String(len(cap.layer_drop_shadows)) + " " + String(hd.finish())
        + " b " + String(len(cap.backdrop_filters)) + " " + String(hb.finish())
        + " e " + String(len(cap.effect_backdrops)) + " " + String(he.finish())
    )


def _kind_list() -> List[Float32]:
    var k = List[Float32]()
    k.append(KIND_RECT)
    k.append(KIND_SHADOW)
    k.append(KIND_GLYPH)
    k.append(KIND_INSET)
    k.append(KIND_GRADIENT)
    k.append(KIND_SEGMENT)
    k.append(KIND_TRIANGLE)
    k.append(KIND_IMAGE)
    k.append(KIND_DASHED)
    k.append(KIND_RADIAL)
    k.append(KIND_EFFECT)
    k.append(KIND_BACKDROP_BLUR)
    return k^


def main() raises:
    var cases = 300
    var args = argv()
    if len(args) > 1:
        cases = Int(String(args[1]))
    var r = Rng(0x7A11CAFE0BAD0001)
    var kinds = _kind_list()
    for cs in range(cases):
        var w = 1 + Int(r.rnd(400))
        var h = 1 + Int(r.rnd(400))
        var n = Int(r.rnd(140))
        var insts = List[Instance]()
        var open_n = 0
        var tagged_idx = List[Int]()
        var tagged_tag = List[Float32]()
        for i in range(n):
            var t = r.rnd(100)
            if t < 8 and open_n < 4:
                var bounds = rect_box(r, 1, 200)
                var clip: V4
                if r.coin(3):
                    clip = noclip()
                else:
                    clip = closed_clip(r)
                var blur: Float32 = 5.0 if r.coin(6) else 0.0
                var spec = LayerSpec(1.0, Blend.SourceOver, blur, 0.0, ClipCurve.Circular)
                var inst = Instance.begin_layer(bounds, clip, spec)
                var bm = r.rnd(6)
                if bm == 0:
                    inst = inst.with_blend_mode(BlendMode.Multiply)
                elif bm == 1:
                    inst = inst.with_blend_mode(BlendMode.Darken)
                elif bm == 2:
                    inst = inst.with_blend_mode(BlendMode.SrcIn)
                elif bm == 3:
                    inst = inst.with_blend_mode(BlendMode.DstIn)
                var tg = r.rnd(12)
                if tg == 0:
                    inst.params[3] = 1.0
                elif tg == 1:
                    inst = inst.with_layer_mips(True)
                elif tg == 2:
                    inst = inst.with_layer_filter(LayerFilter.Sharp)
                elif tg == 3:
                    inst.params[3] = 4.0
                    tagged_idx.append(i)
                    tagged_tag.append(4.0)
                elif tg == 4:
                    inst.params[3] = 6.0
                    tagged_idx.append(i)
                    tagged_tag.append(6.0)
                elif tg == 5:
                    inst.params[3] = 7.0
                    tagged_idx.append(i)
                    tagged_tag.append(7.0)
                elif tg == 6:
                    inst.params[3] = 8.0
                    tagged_idx.append(i)
                    tagged_tag.append(8.0)
                elif tg == 7:
                    inst.params[3] = 2.0
                insts.append(inst)
                open_n += 1
            elif t < 16 and open_n > 0:
                insts.append(Instance.end_layer())
                open_n -= 1
            elif t < 18:
                insts.append(Instance.end_layer())
            else:
                var kind: Float32
                if r.coin(16):
                    kind = 99.0
                else:
                    kind = kinds[Int(r.rnd(12))]
                var rect = rect_box(r, -5, 120)
                var clip: V4
                if r.coin(4):
                    clip = closed_clip(r)
                else:
                    clip = noclip()
                var border: Float32 = r.ri(0, 4) if r.coin(3) else 0.0
                var sigma: Float32 = 0.0
                if kind == KIND_SHADOW:
                    sigma = r.ri(0, 25)
                var gl: Float32 = 0.0
                if kind == KIND_GLYPH and r.coin(4):
                    gl = 0.5
                var uv = V4(0)
                if kind == KIND_SHADOW and r.coin(3):
                    var a0 = r.ri(-60, 10)
                    var a1 = r.ri(-10, 10)
                    var a2 = r.ri(-30, 10)
                    var a3 = r.ri(-30, 30)
                    uv = V4(a0, a1, a2, a3)
                var inst = Instance.zeroed()
                inst.rect = rect
                inst.fill = V4(Float32(i), 0.5, 0.25, 1.0)
                inst.border = V4(border, 0.0, 0.0, 0.0)
                inst.params = V4(border, kind, sigma, gl)
                inst.uv = uv
                inst.clip = clip
                if r.coin(20):
                    inst = inst.with_spatial_id(UInt16(1 + Int(r.rnd(3))))
                insts.append(inst)

        var masks = List[LayerMaskDraw]()
        var motions = List[LayerMotionBlurDraw]()
        var scrolls = List[LayerScrollFadeBlurDraw]()
        var shadows = List[LayerDropShadowDraw]()
        for q in range(len(tagged_idx)):
            var idx = tagged_idx[q]
            var tag = tagged_tag[q]
            if r.rnd(10) == 0:
                continue
            var bx = rect_box(r, 1, 200)
            var li = UInt32(idx)
            if tag == 4.0:
                var stops = List[SIMD[DType.float32, 2]]()
                var two = r.coin(2)
                if two:
                    stops.append(SIMD[DType.float32, 2](0.0, 1.0))
                    stops.append(SIMD[DType.float32, 2](1.0, 0.5))
                else:
                    stops.append(SIMD[DType.float32, 2](0.0, 0.2))
                    stops.append(SIMD[DType.float32, 2](0.5, 1.0))
                    stops.append(SIMD[DType.float32, 2](1.0, 0.0))
                var angle: Float32 = 0.0 if r.coin(2) else 0.3
                var d = LayerMaskDraw.new(li, bx, angle, stops)
                insts[idx].uv = pack_u64_f32(d.state_hash)
                masks.append(d^)
            elif tag == 6.0:
                var p0 = r.ri(-20, 80)
                var p1 = r.ri(-20, 80)
                var pivot = SIMD[DType.float32, 2](p0, p1)
                var o0 = r.ri(-40, 40)
                var o1 = r.ri(-40, 40)
                var offset = SIMD[DType.float32, 2](o0, o1)
                var l0 = r.ri(-3, 4) * 0.25
                var lin = V4(l0, 0.0, 0.0, 0.0)
                var mr = r.ri(0, 64)
                var sm = r.coin(2)
                var od = LayerMotionBlurDraw.new(li, bx, pivot, offset, lin, mr, sm)
                if od:
                    var d = od.value().copy()
                    insts[idx].uv = pack_u64_f32(d.state_hash)
                    motions.append(d^)
            elif tag == 7.0:
                var edges = List[ScrollFadeBlurEdge]()
                for _ in range(4):
                    var sw = r.ri(0, 40)
                    var se = r.ri(0, 12)
                    edges.append(ScrollFadeBlurEdge(sw, se))
                var clip = closed_clip(r)
                var od = LayerScrollFadeBlurDraw.new(li, clip, edges)
                if od:
                    var d = od.value().copy()
                    var nr = Int(r.rnd(3))
                    var ranges = List[ScrollFadeExemptRange]()
                    for _ in range(nr):
                        var s = UInt32(idx) + UInt32(r.rnd(6))
                        var e = s + UInt32(r.rnd(4))
                        var em = UInt8(r.rnd(16))
                        ranges.append(ScrollFadeExemptRange(s, e, em))
                    d.exempt_ranges = ranges^
                    d.refresh_hash()
                    insts[idx].uv = pack_u64_f32(d.state_hash)
                    scrolls.append(d^)
            elif tag == 8.0:
                var ne = 1 + Int(r.rnd(3))
                var entries = List[DropShadowEntry]()
                for _ in range(ne):
                    var sigma: Float32 = 0.0 if r.coin(2) else r.ri(1, 20)
                    var o0 = r.ri(-20, 20)
                    var o1 = r.ri(-20, 20)
                    entries.append(DropShadowEntry(SIMD[DType.float32, 2](o0, o1), sigma, V4(0.0, 0.0, 0.0, 1.0)))
                var od = LayerDropShadowDraw.new(li, bx, entries)
                if od:
                    var d = od.value().copy()
                    insts[idx].uv = pack_u64_f32(d.state_hash)
                    shadows.append(d^)

        var len_insts = len(insts)
        var cap = SubtreeCapture[UInt8](
            insts^, UInt32(w), UInt32(h), True, SIMD[DType.float32, 2](0.25, 0.75), UInt8(3),
            r.coin(2), List[ElementShaderDraw](), masks^, motions^, scrolls^, shadows^,
            List[BackdropFilterDraw](), List[EffectBackdropDraw](),
        )
        # Decoy sidecar keyed to an arbitrary index (may break sortedness).
        if len_insts > 0 and r.coin(5):
            var didx = UInt32(r.rnd(UInt64(len_insts)))
            cap.layer_masks.append(LayerMaskDraw.new(didx, rect_box(r, 1, 80), 0.0, _one_stop()))
        # Backdrop and effect records on primitives of the matching kind.
        for idx in range(len_insts):
            var k = cap.instances[idx].params[1]
            if k == KIND_BACKDROP_BLUR and r.coin(2):
                var amt = 1.0 + r.ri(-2, 3) * 0.25
                cap.backdrop_filters.append(BackdropFilterDraw(UInt32(idx), ColorMatrix.brightness(amt)))
            if k == KIND_EFFECT and r.coin(2):
                var has = r.coin(2)
                var rect = V4(0)
                if has:
                    rect = closed_clip(r)
                var coalesce = r.coin(2)
                cap.effect_backdrops.append(EffectBackdropDraw.new(UInt32(idx), has, rect, coalesce))
        # Shuffle some sidecar lists so binary search is not used.
        if r.coin(3) and len(cap.layer_masks) > 1:
            var m = len(cap.layer_masks)
            for k in range(m):
                var j = Int(r.rnd(UInt64(m)))
                var tmp = cap.layer_masks[k].copy()
                cap.layer_masks[k] = cap.layer_masks[j].copy()
                cap.layer_masks[j] = tmp^
        if r.coin(3) and len(cap.layer_drop_shadows) > 1:
            var m = len(cap.layer_drop_shadows)
            for k in range(m):
                var j = Int(r.rnd(UInt64(m)))
                var tmp = cap.layer_drop_shadows[k].copy()
                cap.layer_drop_shadows[k] = cap.layer_drop_shadows[j].copy()
                cap.layer_drop_shadows[j] = tmp^
        var tiles = List[SIMD[DType.uint32, 4]]()
        tiles.append(SIMD[DType.uint32, 4](0, 0, UInt32(w), UInt32(h)))
        for _ in range(8):
            var tx = UInt32(r.rnd(UInt64(w + 60)))
            var ty = UInt32(r.rnd(UInt64(h + 60)))
            var tw = UInt32(r.rnd(260))
            var th = UInt32(r.rnd(260))
            tiles.append(SIMD[DType.uint32, 4](tx, ty, tw, th))
        var culler = tile_culler(cap.copy())
        for ti in range(len(tiles)):
            var q = tiles[ti]
            var a = shifted_tile(cap, q[0], q[1], q[2], q[3])
            var b = culler.shifted_tile(q[0], q[1], q[2], q[3])
            var line = (
                "c " + String(cs) + " t " + String(ti) + " tile " + String(q[0]) + " " + String(q[1])
                + " " + String(q[2]) + " " + String(q[3]) + " size " + String(a.size_w) + " " + String(a.size_h)
                + " f " + String(1 if a.srgb_blend else 0) + " " + String(1 if a.has_surfaces else 0)
                + " | " + summary(a) + " || cull " + summary(b)
            )
            print(line)


def _one_stop() -> List[SIMD[DType.float32, 2]]:
    var out = List[SIMD[DType.float32, 2]]()
    out.append(SIMD[DType.float32, 2](0.0, 1.0))
    return out^
