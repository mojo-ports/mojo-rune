# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-paint/src/subtree_capture.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for the subtree_capture helpers (tile grid, capture planning, predicates, resident
check, blit). Mirrors the Rust `modgold` bin draw for draw: same xorshift64 stream, same order of
RNG calls, same output line format. Compare with a plain diff.

    pixi run mojo run --Werror --fp-mode contract=off -I crates -I port crates/rune_paint/golden/subtree_mod/golden.mojo 4000
"""
from std.sys import argv
from std.memory import bitcast
from rune_paint.instance import Instance, Kind, pack_kind_spatial
from rune_paint.effects_pod import Fx
from rune_paint.types import V4
from rune_paint.subtree_capture.capture import CaptureTile
from rune_paint.subtree_capture.mod import (
    CaptureTilePlan, ResidentTileEntry, TileGrid, all_visible_tiles_resident, blit_capture_tile,
    can_tile_cache_bounds, checked_capture_bytes, corner_extent, is_promotable_unit_image,
    is_scissor_clip, is_unit_aligned_image, pack_tile_coord, plan_capture_tiles, tiled_cache_resident,
)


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

    def ri(mut self, lo: Int, hi: Int) -> Int:
        return lo + Int(self.next() % UInt64(hi - lo))

    def q(mut self, lo: Int, hi: Int) -> Float32:
        return Float32(self.ri(lo, hi)) / 4.0

    def coin(mut self, n: UInt64) -> Bool:
        return self.rnd(n) == 0


def hb(mut h: Fx, b: V4):
    for lane in range(4):
        h.write_u32(bitcast[DType.uint32](b[lane]))


def _opt_u32(o: Optional[UInt32]) -> String:
    if o:
        return "Some(" + String(o.value()) + ")"
    return "None"


def main() raises:
    var cases = 4000
    var args = argv()
    if len(args) > 1:
        cases = Int(String(args[1]))
    var r = Rng(0x51DE0F00D00D0001)
    var tile_sizes = List[UInt32]()
    for v in [64, 128, 256, 512, 320, 100, 63, 0, 448, 1024, 96]:
        tile_sizes.append(UInt32(v))
    var max_dims = List[UInt32]()
    for v in [0, 1, 64, 100, 256, 512, 1024, 4096, 8192]:
        max_dims.append(UInt32(v))
    var max_bytes = List[UInt64]()
    for v in [0, 1000, 1 << 20, 1 << 26, 1 << 28, 1 << 40]:
        max_bytes.append(UInt64(v))
    max_bytes.append(UInt64(0xFFFFFFFFFFFFFFFF))
    for it in range(cases):
        var kind = Int(r.rnd(13))
        if kind == 0 or kind == 1:
            var e0 = r.q(-300, 300)
            var e1 = r.q(-300, 300)
            var e2 = r.q(-300, 300)
            var e3 = r.q(-300, 300)
            var v0 = r.q(-300, 300)
            var v1 = r.q(-300, 300)
            var v2 = r.q(-300, 300)
            var v3 = r.q(-300, 300)
            var edges = V4(e0, e1, e2, e3)
            var vis = V4(v0, v1, v2, v3)
            if r.coin(10):
                vis[0] = bitcast[DType.float32](UInt32(0x7FC00000))
            if not r.coin(3):
                edges[2] = edges[0] + r.q(0, 200)
                edges[3] = edges[1] + r.q(0, 200)
            if not r.coin(2):
                vis[2] = vis[0] + r.q(0, 400)
                vis[3] = vis[1] + r.q(0, 400)
            var t = tile_sizes[Int(r.rnd(UInt64(len(tile_sizes))))]
            var g_opt = TileGrid.compute(edges, vis, t)
            if not g_opt:
                print(String(it) + " G none")
            else:
                var g = g_opt.value()
                var h = Fx()
                var tiles = g.visible_tiles()
                for p in tiles:
                    h.write_u32(p.col)
                    h.write_u32(p.row)
                    hb(h, p.rect)
                    h.write_u32(p.bucket[0])
                    h.write_u32(p.bucket[1])
                print(
                    String(it) + " G " + String(bitcast[DType.uint32](g.origin[0])) + " "
                    + String(bitcast[DType.uint32](g.origin[1])) + " " + String(g.layer_size[0]) + " "
                    + String(g.layer_size[1]) + " " + String(g.tile_size) + " " + String(g.col_start) + " "
                    + String(g.col_end) + " " + String(g.row_start) + " " + String(g.row_end) + " vis "
                    + String(g.visible_count()) + " " + String(h.finish())
                )
        elif kind == 2:
            var w = UInt32(r.rnd(3000))
            var h2 = UInt32(r.rnd(3000))
            var md = max_dims[Int(r.rnd(UInt64(len(max_dims))))]
            var mb = max_bytes[Int(r.rnd(UInt64(len(max_bytes))))]
            try:
                var plan = plan_capture_tiles(w, h2, md, mb)
                var h = Fx()
                for t in plan.tiles:
                    h.write_u32(t.x)
                    h.write_u32(t.y)
                    h.write_u32(t.width)
                    h.write_u32(t.height)
                print(
                    String(it) + " P ok " + String(len(plan.tiles)) + " " + String(plan.total_bytes) + " "
                    + String(h.finish())
                )
            except e:
                print(String(it) + " P err " + String(e))
        elif kind == 3:
            var w = UInt32(r.rnd(5000))
            var h2 = UInt32(r.rnd(5000))
            var mb = max_bytes[Int(r.rnd(UInt64(len(max_bytes))))]
            var b = checked_capture_bytes(w, h2, mb)
            if b:
                print(String(it) + " B Some(" + String(b.value()) + ")")
            else:
                print(String(it) + " B None")
        elif kind == 4:
            var e = List[Float32]()
            for _k in range(4):
                if r.coin(3):
                    e.append(r.q(-2400000, 2400000))
                else:
                    e.append(r.q(-2000, 2000))
            if r.coin(20):
                e[1] = bitcast[DType.float32](UInt32(0x7F800000))
            var ok = can_tile_cache_bounds(V4(e[0], e[1], e[2], e[3]))
            print(String(it) + " T " + ("true" if ok else "false"))
        elif kind == 5:
            var c = UInt32(r.rnd(1 << 32))
            var rw = UInt32(r.rnd(1 << 32))
            print(String(it) + " K " + String(pack_tile_coord(c, rw)))
        elif kind == 6:
            var m = max_dims[Int(r.rnd(UInt64(len(max_dims))))]
            print(String(it) + " E " + _opt_u32(TileGrid.effective_tile_size(m)))
        elif kind == 7:
            var clip: V4
            if r.coin(4):
                clip = V4(-1e6, -1e6, 1e6, 1e6)
            else:
                var c0 = r.q(-40, 40)
                var c1 = r.q(-40, 40)
                var c2 = r.q(-40, 40)
                var c3 = r.q(-40, 40)
                clip = V4(c0, c1, c2, c3)
            var fade = SIMD[DType.uint32, 4](0)
            if not r.coin(2):
                var f0 = UInt32(r.rnd(3))
                var f3 = UInt32(r.rnd(2))
                fade = SIMD[DType.uint32, 4](f0, 0, 0, f3)
            print(String(it) + " S " + ("true" if is_scissor_clip(clip, fade) else "false"))
        elif kind == 8:
            var rad: Float32
            if r.coin(2):
                rad = r.q(-80, 80)
            else:
                rad = r.q(0, 40)
            print(String(it) + " X " + String(bitcast[DType.uint32](corner_extent(rad))))
        elif kind == 9:
            var inst = Instance.zeroed()
            var ks = List[Float32]()
            ks.append(7.0)
            ks.append(7.0)
            ks.append(0.0)
            ks.append(23.0)
            var kv = ks[Int(r.rnd(4))]
            var sid: UInt16 = 0
            if r.coin(3):
                sid = UInt16(1 + Int(r.rnd(3)))
            if sid != 0:
                inst.params[1] = pack_kind_spatial(Kind.Image, sid)
            else:
                inst.params[1] = kv
            var p2 = List[Float32]()
            for v in [0.0, 1.0, 2.0, 4.0, 5.0, 255.0, 256.0, -1.0, 3.5, 0.5]:
                p2.append(Float32(v))
            inst.params[2] = p2[Int(r.rnd(UInt64(len(p2))))]
            var p3 = List[Float32]()
            for v in [0.0, 1.0, 2.0, 3.0, 16.0, 17.0, -0.0, 0.5]:
                p3.append(Float32(v))
            inst.params[3] = p3[Int(r.rnd(UInt64(len(p3))))]
            for k in range(4):
                var a: Float32
                if r.coin(4):
                    a = r.q(-80, 80)
                else:
                    var ua = Float32(r.ri(-80, 80))
                    var m6: Float32 = 1.0 if r.coin(6) else 0.0
                    var c2: Float32 = 0.0 if r.coin(2) else 1.0
                    var ub = Float32(r.ri(-10, 10))
                    a = ua * m6 + c2 * ub
                inst.uv[k] = a
                var rs: Float32 = Float32(r.ri(-5000, 5000)) * (Float32(0.0625) if r.coin(5) else Float32(1.0))
                inst.rect[k] = rs
                var bs: Float32 = Float32(r.ri(-20, 40)) * (Float32(0.5) if r.coin(4) else Float32(1.0))
                inst.border[k] = bs
            if r.coin(3):
                inst.rect[2] = Float32(r.ri(-5, 40))
                inst.rect[3] = Float32(r.ri(-5, 40))
            if r.coin(3):
                inst.uv[2] = inst.border[2]
                inst.uv[3] = inst.border[3]
            if r.coin(2):
                inst.params[1] = Float32(7.0)
                inst.params[2] = Float32(r.ri(0, 256))
                inst.params[3] = Float32(r.ri(0, 17))
                inst.uv[0] = Float32(r.ri(0, 50))
                inst.uv[1] = Float32(r.ri(0, 50))
                inst.rect[0] = Float32(r.ri(-50, 50))
                inst.rect[1] = Float32(r.ri(-50, 50))
                inst.rect[2] = Float32(r.ri(1, 300))
                inst.rect[3] = Float32(r.ri(1, 300))
                inst.uv[2] = inst.rect[2]
                inst.uv[3] = inst.rect[3]
                inst.border[0] = Float32(r.ri(-50, 50))
                inst.border[1] = Float32(r.ri(-50, 50))
                inst.border[2] = Float32(r.ri(1, 300))
                inst.border[3] = Float32(r.ri(1, 300))
            if r.coin(5):
                inst.uv[2] = bitcast[DType.float32](UInt32(0x7FC00000))
            var a1 = "true" if is_unit_aligned_image(inst) else "false"
            var a2 = "true" if is_promotable_unit_image(inst) else "false"
            print(String(it) + " I " + a1 + " " + a2)
        elif kind == 10:
            var e = V4(r.q(-60, 60), r.q(-60, 60), r.q(-60, 60), r.q(-60, 60))
            var vis = V4(r.q(-60, 60), r.q(-60, 60), r.q(-60, 60), r.q(-60, 60))
            var tsz = List[UInt32]()
            for v in [64, 128, 256, 0]:
                tsz.append(UInt32(v))
            var t = tsz[Int(r.rnd(4))]
            var g_opt = TileGrid.compute(e, vis, t)
            if not g_opt:
                print(String(it) + " R none")
            else:
                var g = g_opt.value()
                var coords = List[UInt64]()
                for row in range(Int(g.row_start), Int(g.row_end)):
                    for col in range(Int(g.col_start), Int(g.col_end)):
                        if not r.coin(12):
                            coords.append(pack_tile_coord(UInt32(col), UInt32(row)))
                var extra = Int(r.rnd(3))
                for _x in range(extra):
                    var cc = UInt32(r.rnd(6))
                    var rr = UInt32(r.rnd(6))
                    coords.append(pack_tile_coord(cc, rr))
                # sort + dedup like the Rust driver
                var sorted_c = List[UInt64]()
                var srt = coords^
                for i in range(len(srt)):
                    var best = i
                    for j in range(i + 1, len(srt)):
                        if srt[j] < srt[best]:
                            best = j
                    var tmp = srt[i]
                    srt[i] = srt[best]
                    srt[best] = tmp
                for i in range(len(srt)):
                    if len(sorted_c) == 0 or sorted_c[len(sorted_c) - 1] != srt[i]:
                        sorted_c.append(srt[i])
                var res = "true" if all_visible_tiles_resident(sorted_c, g) else "false"
                print(String(it) + " R " + res)
        elif kind == 11:
            var sig = r.rnd(3)
            var t = UInt32(64) if r.coin(2) else UInt32(128)
            var e = V4(r.q(-40, 40), r.q(-40, 40), r.q(-40, 40), r.q(-40, 40))
            var vis = V4(r.q(-40, 40), r.q(-40, 40), r.q(-40, 40), r.q(-40, 40))
            var map = Dict[UInt64, ResidentTileEntry]()
            var g_opt = TileGrid.compute(e, vis, t)
            if g_opt:
                var g = g_opt.value()
                var coords = List[UInt64]()
                for row in range(Int(g.row_start), Int(g.row_end)):
                    for col in range(Int(g.col_start), Int(g.col_end)):
                        if not r.coin(8):
                            coords.append(pack_tile_coord(UInt32(col), UInt32(row)))
                # sort (selection sort; the driver's coordinate sets are small)
                for i in range(len(coords)):
                    var best = i
                    for j in range(i + 1, len(coords)):
                        if coords[j] < coords[best]:
                            best = j
                    var tmp = coords[i]
                    coords[i] = coords[best]
                    coords[best] = tmp
                var res: SIMD[DType.uint32, 2]
                if r.coin(4):
                    res = SIMD[DType.uint32, 2](g.layer_size[0] + 1, g.layer_size[1])
                else:
                    res = g.layer_size
                map[UInt64(1)] = ResidentTileEntry(sig, t, res, coords^)
            var qsig = sig + r.rnd(2)
            var a = "true" if tiled_cache_resident(map, UInt64(1), qsig, e, vis) else "false"
            var b = "true" if tiled_cache_resident(map, UInt64(2), qsig, e, vis) else "false"
            print(String(it) + " H " + a + " " + b)
        else:
            var fw = UInt32(1 + r.rnd(8))
            var fh = UInt32(1 + r.rnd(8))
            var dst = List[UInt8]()
            for _x in range(Int(fw * fh * 4)):
                dst.append(UInt8(r.rnd(256)))
            var tx = UInt32(r.rnd(UInt64(fw)))
            var ty = UInt32(r.rnd(UInt64(fh)))
            var tw = UInt32(r.rnd(UInt64(fw - tx + 1)))
            var th = UInt32(r.rnd(UInt64(fh - ty + 1)))
            var tile = CaptureTile(tx, ty, tw, th)
            var need = Int(tw * th * 4)
            var n = need + 1 if r.coin(5) else need
            var src = List[UInt8]()
            for _x in range(n):
                src.append(UInt8(r.rnd(256)))
            var ok = blit_capture_tile(dst, fw, fh, tile, src)
            var h = Fx()
            for b in dst:
                h.write_u8(b)
            print(String(it) + " L " + ("true" if ok else "false") + " " + String(h.finish()))
