# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/mask.rs and blit/layer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Blit mask golden driver (step 69.11): prints the same text as src/main.rs; run.sh diffs them.

Each case index picks one of nine kinds from the shared xorshift64 stream (T tight mask, B bounded
mask, M rendered mask, R rect clip, L layer rect, D draw image, A axis range, C clip plan, V div255
table). Outputs are integers and FNV-1a hashes of byte buffers only, so no float is printed.
"""

from rune_svg.aaa.raster import Scratch
from rune_svg.blit.layer import apply_rect_clip, compute_layer_rect, draw_image
from rune_svg.blit.mask import (
    apply_clip_plan,
    apply_rendered_mask,
    clip_axis_range,
    div255_u32,
    rasterize_path_mask_bounded,
    rasterize_path_mask_tight,
)
from rune_svg.blit.pixmap import Pixmap
from rune_svg.compile_defs import MASK_ALPHA, MASK_LUMINANCE, UNITS_OBJECT_BBOX, UNITS_USER_SPACE
from rune_svg.compile_ir import ClipPlan, ClipShape
from rune_svg.filter.plan import FilterPlan, FilterPrim
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget
from rune_svg.path_data import PathBuf, PathBuilder
from rune_svg.xml_mod import PreserveAspectRatio

comptime N: Int = 900
comptime IRect = Tuple[Int, Int, Int, Int]


def _next(mut s: UInt64) -> UInt64:
    var x = s
    x ^= x << 13
    x ^= x >> 7
    x ^= x << 17
    s = x
    return x


def _cd(mut s: UInt64) -> Float32:
    """Path coordinate in [-10, 30) with step 1/8."""
    return (Float32(Int(_next(s) % 321)) - 80.0) / 8.0


def _dy(mut s: UInt64) -> Float32:
    """Box or offset value in [-16, 16] with step 1/4."""
    return (Float32(Int(_next(s) % 129)) - 64.0) / 4.0


def _tf_pick(mut s: UInt64) -> Transform:
    var k = Int(_next(s) % 6)
    if k == 0:
        return Transform.identity()
    elif k == 1:
        return Transform(2.0, 0.0, 0.0, 2.0, 0.0, 0.0)
    elif k == 2:
        return Transform(0.5, 0.0, 0.0, 0.5, 3.0, -2.0)
    elif k == 3:
        return Transform(0.0, 1.0, -1.0, 0.0, 5.0, 5.0)
    elif k == 4:
        return Transform(1.5, 0.0, 0.0, 0.75, 0.0, 0.0)
    return Transform(1.0, 0.0, 0.0, 1.0, -4.0, 2.5)


def _rule_pick(mut s: UInt64) -> Int:
    """0 NonZero, 1 EvenOdd, 2 inverse NonZero, 3 inverse EvenOdd (the Rust Rule order)."""
    return Int(_next(s) % 4)


def _pat(n: Int, seed: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n):
        out.append(UInt8((i * 37 + seed * 11 + 5) % 256))
    return out^


def _fnv(data: List[UInt8]) -> UInt64:
    var h: UInt64 = 0xcbf29ce484222325
    for k in range(len(data)):
        h ^= UInt64(data[k])
        h = h * 0x100000001b3
    return h


def _fmt_rect(r: Optional[IRect]) -> String:
    if not r:
        return "none"
    var t = r.value()
    return String(t[0]) + "," + String(t[1]) + "," + String(t[2]) + "," + String(t[3])


def _gen_path(mut s: UInt64) -> PathBuf:
    var b = PathBuilder()
    var nops = 1 + Int(_next(s) % 6)
    for _ in range(nops):
        var k = Int(_next(s) % 5)
        if k == 0:
            var x = _cd(s)
            var y = _cd(s)
            b.move_to(x, y)
        elif k == 1:
            var x = _cd(s)
            var y = _cd(s)
            b.line_to(x, y)
        elif k == 2:
            var x1 = _cd(s)
            var y1 = _cd(s)
            var x = _cd(s)
            var y = _cd(s)
            b.quad_to(x1, y1, x, y)
        elif k == 3:
            var x1 = _cd(s)
            var y1 = _cd(s)
            var x2 = _cd(s)
            var y2 = _cd(s)
            var x = _cd(s)
            var y = _cd(s)
            b.cubic_to(x1, y1, x2, y2, x, y)
        else:
            b.close()
    var r = b^.finish()
    if r:
        return r.value().copy()
    return PathBuf()


def _gen_clip(mut s: UInt64, depth: Int, mut arena: List[ClipPlan]) -> Int:
    """Builds a clip plan into arena and returns its index (the Rust gen_clip, in the same order)."""
    var nshapes = 1 + Int(_next(s) % 3)
    var shapes = List[ClipShape]()
    for _ in range(nshapes):
        var path = _gen_path(s)
        var ctm = _tf_pick(s)
        var rule = _rule_pick(s)
        var child = -1
        if _next(s) % 3 == 0 and depth < 2:
            child = _gen_clip(s, depth + 1, arena)
        shapes.append(ClipShape(path^, ctm, rule, child))
    var units = UNITS_OBJECT_BBOX if _next(s) % 2 == 0 else UNITS_USER_SPACE
    var has_bbox = _next(s) % 2 == 0
    var bx0 = _dy(s)
    var by0 = _dy(s)
    var bw = _dy(s)
    var bh = _dy(s)
    var owner_bbox = SIMD[DType.float32, 4](bx0, by0, bx0 + bw, by0 + bh)
    var clip_tf = _tf_pick(s)
    var owner_ctm = _tf_pick(s)
    var parent = -1
    if _next(s) % 3 == 0 and depth < 2:
        parent = _gen_clip(s, depth + 1, arena)
    arena.append(ClipPlan(shapes^, units, clip_tf, owner_ctm, has_bbox, owner_bbox, parent))
    return len(arena) - 1


def _len_pick(k: Int) -> UInt32:
    if k == 0:
        return 0
    elif k == 1:
        return 1
    elif k == 2:
        return 5
    elif k == 3:
        return 40
    elif k == 4:
        return UInt32(1) << 23
    elif k == 5:
        return (UInt32(1) << 23) + 1
    elif k == 6:
        return (UInt32(1) << 24) + 3
    return 4294967295


def main() raises:
    var s: UInt64 = 88172645463325252
    for i in range(N):
        var kind = Int(_next(s) % 9)
        if kind == 0:
            # rasterize_path_mask_tight: out starts with residue, which may grow.
            var w = Int(_next(s) % 25)
            var h = Int(_next(s) % 25)
            var rule = _rule_pick(s)
            var crisp = _next(s) % 4 == 0
            var path = _gen_path(s)
            var ln = Int(_next(s) % 51)
            var out = _pat(ln, i)
            var sc = Scratch()
            var r = rasterize_path_mask_tight(path, rule, w, h, crisp, sc, out)
            print("T", i, _fmt_rect(r), len(out), _fnv(out))
        elif kind == 1:
            # rasterize_path_mask_bounded: out is zero in the w*h prefix, with residue after it.
            var w = Int(_next(s) % 25)
            var h = Int(_next(s) % 25)
            var rule = _rule_pick(s)
            var crisp = _next(s) % 4 == 0
            var path = _gen_path(s)
            var extra = Int(_next(s) % 4)
            var out = List[UInt8]()
            for _ in range(w * h):
                out.append(0)
            var tail = _pat(extra, i)
            for k in range(len(tail)):
                out.append(tail[k])
            var sc = Scratch()
            var r = rasterize_path_mask_bounded(path, rule, w, h, crisp, sc, out)
            print("B", i, _fmt_rect(r), len(out), _fnv(out))
        elif kind == 2:
            # apply_rendered_mask with a luminance or alpha mask and an optional rect.
            var w = 1 + Int(_next(s) % 16)
            var h = 1 + Int(_next(s) % 16)
            var layer = Pixmap.from_premul_vec(UInt32(w), UInt32(h), _pat(w * h * 4, i)).value().copy()
            var mask_pm = Pixmap.from_premul_vec(UInt32(w), UInt32(h), _pat(w * h * 4, i + 7)).value().copy()
            var mask_type = MASK_LUMINANCE if _next(s) % 2 == 0 else MASK_ALPHA
            var has_rect = _next(s) % 2 == 0
            var r0 = _dy(s)
            var r1 = _dy(s)
            var r2 = _dy(s)
            var r3 = _dy(s)
            var rect = SIMD[DType.float32, 4](r0, r1, r2, r3)
            var owner_ctm = _tf_pick(s)
            var layer_tf = _tf_pick(s)
            apply_rendered_mask(layer, mask_pm, mask_type, has_rect, rect, owner_ctm, layer_tf)
            print("M", i, _fnv(layer.data))
        elif kind == 3:
            # apply_rect_clip on a fresh pixmap with an empty mask buffer.
            var w = 1 + Int(_next(s) % 20)
            var h = 1 + Int(_next(s) % 20)
            var pm = Pixmap.from_premul_vec(UInt32(w), UInt32(h), _pat(w * h * 4, i)).value().copy()
            var x0 = _dy(s)
            var y0 = _dy(s)
            var x1 = _dy(s)
            var y1 = _dy(s)
            var tf = _tf_pick(s)
            var sc = Scratch()
            var mask_buf = List[UInt8]()
            var builder = PathBuilder()
            var dev_path = PathBuf()
            apply_rect_clip(
                pm,
                SIMD[DType.float32, 4](x0, y0, x1, y1),
                tf,
                sc,
                mask_buf,
                builder,
                dev_path,
            )
            print("R", i, _fnv(pm.data), len(mask_buf))
        elif kind == 4:
            # compute_layer_rect with an optional bbox, filter region and max side.
            var has_root = _next(s) % 4 != 0
            var r0 = _dy(s)
            var r1 = _dy(s)
            var r2 = _dy(s)
            var r3 = _dy(s)
            var root_tf = _tf_pick(s)
            var ox = Int(_next(s) % 17) - 8
            var oy = Int(_next(s) % 17) - 8
            var pw = UInt32(_next(s) % 21)
            var ph = UInt32(_next(s) % 21)
            var has_filter = _next(s) % 2 == 0
            var has_region = _next(s) % 2 == 0
            var g0 = _dy(s)
            var g1 = _dy(s)
            var g2 = _dy(s)
            var g3 = _dy(s)
            var fowner = _tf_pick(s)
            var max_side = 8 + Int(_next(s) % 64)
            var budget = CompileBudget.root()
            budget.max_side = UInt32(max_side)
            var filt = Optional[FilterPlan]()
            if has_filter:
                var reg = Optional[SIMD[DType.float32, 4]]()
                if has_region:
                    reg = Optional(SIMD[DType.float32, 4](g0, g1, g2, g3))
                filt = Optional(FilterPlan(reg, fowner, UNITS_USER_SPACE, None, List[FilterPrim]()))
            var bbox = Optional[SIMD[DType.float32, 4]]()
            if has_root:
                bbox = Optional(SIMD[DType.float32, 4](r0, r1, r2, r3))
            try:
                var res = compute_layer_rect(bbox, root_tf, ox, oy, pw, ph, filt, budget)
                if not res:
                    print("L", i, "none")
                else:
                    var v = res.value()
                    print("L", i, String(v[0]) + "," + String(v[1]) + "," + String(v[2]) + "," + String(v[3]))
            except e:
                print("L", i, "err", String(e))
        elif kind == 5:
            # draw_image: bilinear composite of a small source into a destination.
            var dw_px = 1 + Int(_next(s) % 16)
            var dh_px = 1 + Int(_next(s) % 16)
            var sw = 1 + Int(_next(s) % 8)
            var sh = 1 + Int(_next(s) % 8)
            var dst = Pixmap.from_premul_vec(UInt32(dw_px), UInt32(dh_px), _pat(dw_px * dh_px * 4, i)).value().copy()
            var src = Pixmap.from_premul_vec(UInt32(sw), UInt32(sh), _pat(sw * sh * 4, i + 3)).value().copy()
            var r0 = _dy(s)
            var r1 = _dy(s)
            var r2 = _dy(s)
            var r3 = _dy(s)
            var dev_ctm = _tf_pick(s)
            var opacity = Float32(Int(_next(s) % 5)) / 4.0
            var align = Int(_next(s) % 10)
            var par = PreserveAspectRatio(align, _next(s) % 2 == 0)
            draw_image(dst, src, SIMD[DType.float32, 4](r0, r1, r2, r3), dev_ctm, opacity, par)
            print("D", i, _fnv(dst.data))
        elif kind == 6:
            # clip_axis_range over small and large lengths, with f32 bounds up to 2^23 and beyond.
            var len32 = _len_pick(Int(_next(s) % 8))
            var c0 = Float32(Int(_next(s) % 65537)) * 128.0 + Float32(Int(_next(s) % 4)) * 0.25
            var c1 = c0 + Float32(Int(_next(s) % 65537)) * 0.5 - 1024.0
            var rng = clip_axis_range(c0, c1, len32)
            print("A", i, rng[0], rng[1])
        elif kind == 7:
            # apply_clip_plan over nested child clips and parent chains, with a depth limit.
            var w = 1 + Int(_next(s) % 20)
            var h = 1 + Int(_next(s) % 20)
            var layer = Pixmap.from_premul_vec(UInt32(w), UInt32(h), _pat(w * h * 4, i)).value().copy()
            var layer_tf = _tf_pick(s)
            var clips = List[ClipPlan]()
            var root = _gen_clip(s, 0, clips)
            var depth_limit = 1 + Int(_next(s) % 4)
            var budget = CompileBudget.root()
            budget.max_xml_depth = depth_limit
            var sc = Scratch()
            var dev_path = PathBuf()
            var tmp = List[UInt8]()
            var status = String("ok")
            try:
                apply_clip_plan(layer, clips, root, layer_tf, sc, dev_path, tmp, budget)
            except e:
                status = "err " + String(e)
            print("C", i, status, _fnv(layer.data), budget.live_alloc_bytes, budget.alloc_bytes_used)
        else:
            # div255 over every sum in 0..=65535, folded into one hash line.
            var h: UInt64 = 0xcbf29ce484222325
            for sum in range(65536):
                h ^= UInt64(div255_u32(UInt32(sum)))
                h = h * 0x100000001b3
            print("V", i, h)
