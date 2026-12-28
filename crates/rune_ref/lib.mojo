# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-ref/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Ported: NO_CLIP, Primitive, Atlas (with load), Scene, Frame (new, render, blame, hash), the
# `render_range` scalar scene walk with inline and offscreen layers, and encode/decode.
# DEFERRED: the `pub use` re-exports of `blame` (see blame/scan.mojo for `blame_pixel`), and the
# `compare`, `generate`, `json` and `gpu` modules, which are separate files in this crate.

from std.math import isfinite
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_core.blake3.mod import hash as blake3_hash
from rune_libm.libm_bits import ceilf, floorf, roundf
from rune_libm.libm_pow import powf
from rune_libm.libm_trig import sinf, cosf
from rune_ref.layer import (
    D9,
    F6,
    F9,
    LayerCtx,
    PlannedScope,
    affine_bounds,
    find_layer_close,
    invert_homography,
    is_inline_layer,
    layer_perspective,
    perspective_bounds,
    plan_scope,
    turned_bounds,
    unturn_perspective,
)
from rune_ref.shader.mod import fragment, layer_clip_coverage
from rune_ref.shader.sdf import F2, F4, clamp01, clampf


def NO_CLIP() -> SIMD[DType.float32, 4]:
    """Unclipped rectangle, matching `rune_ref::NO_CLIP` `[-1e6, -1e6, 1e6, 1e6]`."""
    return SIMD[DType.float32, 4](-1e6, -1e6, 1e6, 1e6)


struct Primitive(Copyable, Movable):
    """Same payload as rune::render::Instance; independent so the CPU lane has no window, GPU,
    system-font or platform dependency. Source metadata is a sidecar.

    `Option<[f32; N]>` fields become `Optional` SIMD values. `fade_origin` is 4 lanes and
    `clip_radii` is 4 lanes; `turn` is `[turn, pivot_x, pivot_y]`, so it is 3 lanes."""

    var node: UInt32
    var source: String
    var rect: SIMD[DType.float32, 4]
    var radii: SIMD[DType.float32, 4]
    var fill: SIMD[DType.float32, 4]
    var border: SIMD[DType.float32, 4]
    var params: SIMD[DType.float32, 4]
    var uv: SIMD[DType.float32, 4]
    var clip: SIMD[DType.float32, 4]
    var fade: SIMD[DType.float32, 4]
    var fade_origin: Optional[SIMD[DType.float32, 4]]
    var turn: Optional[SIMD[DType.float32, 4]]
    var clip_radii: Optional[SIMD[DType.float32, 4]]

    def __init__(
        out self,
        node: UInt32,
        var source: String,
        rect: SIMD[DType.float32, 4],
        radii: SIMD[DType.float32, 4],
        fill: SIMD[DType.float32, 4],
        border: SIMD[DType.float32, 4],
        params: SIMD[DType.float32, 4],
        uv: SIMD[DType.float32, 4],
        clip: SIMD[DType.float32, 4],
        fade: SIMD[DType.float32, 4],
        fade_origin: Optional[SIMD[DType.float32, 4]],
        turn: Optional[SIMD[DType.float32, 4]],
        clip_radii: Optional[SIMD[DType.float32, 4]],
    ):
        self.node = node
        self.source = source^
        self.rect = rect
        self.radii = radii
        self.fill = fill
        self.border = border
        self.params = params
        self.uv = uv
        self.clip = clip
        self.fade = fade
        self.fade_origin = fade_origin
        self.turn = turn
        self.clip_radii = clip_radii


struct Atlas(Copyable, Movable):
    """Greyscale atlas, `width` x `height` bytes, row-major."""

    var width: UInt32
    var height: UInt32
    var data: List[UInt8]

    def __init__(out self, width: UInt32, height: UInt32, var data: List[UInt8]):
        self.width = width
        self.height = height
        self.data = data^

    def load(self, x: Int32, y: Int32) -> Float32:
        """Texel at (x, y) as 0..1; 0 outside the atlas (Rust `Atlas::load`)."""
        if x < 0 or y < 0:
            return 0.0
        var ux = Int(x)
        var uy = Int(y)
        if ux >= Int(self.width) or uy >= Int(self.height):
            return 0.0
        var i = uy * Int(self.width) + ux
        if i < 0 or i >= len(self.data):
            return 0.0
        return Float32(Int(self.data[i])) / 255.0


struct Scene(Copyable, Movable):
    var width: UInt32
    var height: UInt32
    var clear: SIMD[DType.float32, 4]
    var primitives: List[Primitive]
    var atlas: Atlas

    def __init__(
        out self,
        width: UInt32,
        height: UInt32,
        clear: SIMD[DType.float32, 4],
        var primitives: List[Primitive],
        var atlas: Atlas,
    ):
        self.width = width
        self.height = height
        self.clear = clear
        self.primitives = primitives^
        self.atlas = atlas^


# The deepest nesting of layer scopes `validate` accepts.
comptime MAX_LAYER_DEPTH: Int = 16
# Maximum width or height (in device pixels) of a single offscreen layer target.
comptime MAX_LAYER_TARGET_DIM: Int = 8192


struct Frame(Copyable, Movable):
    """Rendered frame. `owners` is `None` (Rust `Option::None`) when provenance is off, else one
    entry per pixel: the last contributing primitive index, or `-1` for clear."""

    var width: UInt32
    var height: UInt32
    var rgba: List[UInt8]
    var owners: Optional[List[Int]]

    def __init__(out self, width: UInt32, height: UInt32, var rgba: List[UInt8], var owners: Optional[List[Int]]):
        self.width = width
        self.height = height
        self.rgba = rgba^
        self.owners = owners^

    @staticmethod
    def new(width: UInt32, height: UInt32, provenance: Bool) raises -> Frame:
        """Rust `Frame::new`: asserts `0 < w, h <= 4096`."""
        assert_true(width > 0 and height > 0 and width <= 4096 and height <= 4096)
        var n = Int(width) * Int(height)
        var rgba = List[UInt8](length=n * 4, fill=0)
        var owners: Optional[List[Int]] = None
        if provenance:
            owners = List[Int](length=n, fill=-1)
        return Frame(width, height, rgba^, owners^)

    def blame(self, scene: Scene, x: UInt32, y: UInt32) -> Optional[Int]:
        """Index into `scene.primitives` of the last primitive that wrote pixel (x, y), or `None`
        (Rust `Frame::blame` returns `Option<&Primitive>`; this returns the index)."""
        if x >= self.width or y >= self.height:
            return None
        if not self.owners:
            return None
        var index = self.owners.value()[Int(y) * Int(self.width) + Int(x)]
        if index < 0 or index >= len(scene.primitives):
            return None
        return index

    def render(mut self, scene: Scene):
        """Rust `Frame::render`: clears to the scene's clear colour, then walks the primitives."""
        var clear = encode(scene.clear)
        var n = Int(self.width) * Int(self.height)
        for i in range(n):
            for c in range(4):
                self.rgba[i * 4 + c] = clear[c]
        var has_owners = Bool(self.owners)
        var owners = List[Int]()
        if has_owners:
            owners = self.owners.value().copy()
            for i in range(len(owners)):
                owners[i] = -1
        var target = Target(0, 0, Int(self.width), Int(self.height), False, self.rgba.copy(), List[F4]())
        render_range(
            target,
            owners,
            has_owners,
            scene,
            RBox(0, 0, Int(self.width), Int(self.height)),
            0,
            len(scene.primitives),
            LayerCtx.root(self.width, self.height),
            False,
        )
        self.rgba = target.srgb.copy()
        if has_owners:
            self.owners = owners.copy()

    def hash(self) -> String:
        """Hex BLAKE3 of the RGBA bytes."""
        return String(blake3_hash(self.rgba).to_hex())


def encode(c: F4) -> SIMD[DType.uint8, 4]:
    """Linear RGBA to sRGB RGBA8 (Rust `encode`): alpha is only clamped."""
    var out = SIMD[DType.uint8, 4](0)
    for i in range(4):
        var v = clamp01(c[i])
        if i != 3:
            if v <= 0.0031308:
                v = v * 12.92
            else:
                v = 1.055 * powf(v, 1.0 / 2.4) - 0.055
        out[i] = UInt8(Int(roundf(v * 255.0)))
    return out


def decode(c: SIMD[DType.uint8, 4]) -> F4:
    """Decodes sRGB RGBA8 to linear RGBA (Rust `decode`)."""
    var out = F4(0.0)
    for i in range(4):
        var v = Float32(c[i]) / 255.0
        if i == 3:
            out[i] = v
        elif v <= 0.04045:
            out[i] = v / 12.92
        else:
            out[i] = powf((v + 0.055) / 1.055, 2.4)
    return out


struct RBox(Copyable, ImplicitlyCopyable):
    """Pixel rectangle `[x0, y0, x1, y1)` in target coordinates (Rust `[u32; 4]` scissor)."""

    var x0: Int
    var y0: Int
    var x1: Int
    var y1: Int

    def __init__(out self, x0: Int, y0: Int, x1: Int, y1: Int):
        self.x0 = x0
        self.y0 = y0
        self.x1 = x1
        self.y1 = y1


struct LayerTarget(Copyable, ImplicitlyCopyable):
    var ok: Bool
    var lx: Int
    var ly: Int
    var rx: Int
    var ry: Int
    var lw: Int
    var lh: Int

    def __init__(out self, ok: Bool, lx: Int, ly: Int, rx: Int, ry: Int, lw: Int, lh: Int):
        self.ok = ok
        self.lx = lx
        self.ly = ly
        self.rx = rx
        self.ry = ry
        self.lw = lw
        self.lh = lh


struct Target(Movable):
    """Pixel sink: sRGB RGBA8 bytes for the frame, or linear float RGBA for an offscreen layer.
    `ox`/`oy` is the device-pixel origin of the buffer."""

    var ox: Int
    var oy: Int
    var tw: Int
    var th: Int
    var linear: Bool
    var srgb: List[UInt8]
    var lin: List[F4]

    def __init__(
        out self,
        ox: Int,
        oy: Int,
        tw: Int,
        th: Int,
        linear: Bool,
        var srgb: List[UInt8],
        var lin: List[F4],
    ):
        self.ox = ox
        self.oy = oy
        self.tw = tw
        self.th = th
        self.linear = linear
        self.srgb = srgb^
        self.lin = lin^

    def blend(mut self, at: Int, col: F4, additive: Bool):
        """Source-over (or additive) blend of premultiplied `col` onto pixel `at`."""
        if self.linear:
            var dst = self.lin[at]
            self.lin[at] = _combine(col, dst, additive)
            return
        var px = SIMD[DType.uint8, 4](
            self.srgb[at * 4], self.srgb[at * 4 + 1], self.srgb[at * 4 + 2], self.srgb[at * 4 + 3]
        )
        var enc = encode(_combine(col, decode(px), additive))
        for c in range(4):
            self.srgb[at * 4 + c] = enc[c]


def _combine(col: F4, dst: F4, additive: Bool) -> F4:
    if additive:
        return col + dst
    return col + dst * F4(1.0 - col[3])


def _edge_px(v: Float32, o: Int, mx: Int) -> Int:
    """Rust `(v - o as f32).clamp(0.0, max as f32) as u32`."""
    return Int(clampf(v - Float32(o), 0.0, Float32(mx)))


def pixel_box(quad: F4, ox: Int, oy: Int, tw: Int, th: Int, scissor: RBox) -> RBox:
    """Device-pixel bounds of `quad` in a target at `(ox, oy)` of `tw x th`, floored and ceiled
    outward, clamped to the target and then to `scissor`."""
    return RBox(
        max(_edge_px(floorf(quad[0]), ox, tw), scissor.x0),
        max(_edge_px(floorf(quad[1]), oy, th), scissor.y0),
        min(_edge_px(ceilf(quad[2]), ox, tw), scissor.x1),
        min(_edge_px(ceilf(quad[3]), oy, th), scissor.y1),
    )


def checked_layer_target(scope: PlannedScope) -> LayerTarget:
    if not scope.visible:
        return LayerTarget(False, 0, 0, 0, 0, 0, 0)
    var tw = Float64(scope.target_edges[2]) - Float64(scope.target_edges[0])
    var th = Float64(scope.target_edges[3]) - Float64(scope.target_edges[1])
    var max_f = Float64(MAX_LAYER_TARGET_DIM)
    if not (isfinite(tw) and isfinite(th)) or tw <= 0.0 or th <= 0.0 or tw > max_f or th > max_f:
        return LayerTarget(False, 0, 0, 0, 0, 0, 0)
    var lx = Int(scope.target[0])
    var ly = Int(scope.target[1])
    var rx = Int(scope.target[2])
    var ry = Int(scope.target[3])
    var lw = rx - lx
    var lh = ry - ly
    if lw <= 0 or lh <= 0 or lw > MAX_LAYER_TARGET_DIM or lh > MAX_LAYER_TARGET_DIM:
        return LayerTarget(False, 0, 0, 0, 0, 0, 0)
    return LayerTarget(True, lx, ly, rx, ry, lw, lh)


def _texel(layer: Target, lw: Int, lh: Int, tx: Int, ty: Int, additive: Bool) -> F4:
    if tx < 0 or ty < 0 or tx >= lw or ty >= lh:
        return F4(0.0)
    var c = layer.lin[ty * lw + tx]
    if additive:
        return F4(clamp01(c[0]), clamp01(c[1]), clamp01(c[2]), clamp01(c[3]))
    return c


def _pick_owner(owners: List[Int], lw: Int, lh: Int, tx: Int, ty: Int) -> Int:
    if tx < 0 or ty < 0 or tx >= lw or ty >= lh:
        return -1
    return owners[ty * lw + tx]


def render_range(
    mut t: Target,
    mut owners: List[Int],
    has_owners: Bool,
    scene: Scene,
    scissor: RBox,
    start: Int,
    end: Int,
    ctx: LayerCtx,
    additive: Bool,
):
    """Scalar scene walk over `[start, end)` into `t` (Rust `Frame::render_range`)."""
    var cursor = start
    var ox = t.ox
    var oy = t.oy
    var tw = t.tw
    var th = t.th
    while cursor < end:
        ref p = scene.primitives[cursor]
        if p.params[1] == 8.0:
            var close = find_layer_close(scene.primitives, cursor, end)
            if is_inline_layer(p, additive):
                var sub = scissor
                if p.clip != NO_CLIP():
                    sub = pixel_box(p.clip, ox, oy, tw, th, scissor)
                if sub.x1 > sub.x0 and sub.y1 > sub.y0:
                    render_range(t, owners, has_owners, scene, sub, cursor + 1, close, ctx.inline_child(p.clip), False)
            elif p.fill[3] > 0.0:
                var scope = plan_scope(scene.primitives, cursor, close, ctx)
                var lt = checked_layer_target(scope)
                if lt.ok:
                    var lw = lt.lw
                    var lh = lt.lh
                    # Isolated layers accumulate in linear float (matching GPU Rgba16Float);
                    # PlusLighter blends children additively inside and saturates before compositing.
                    var layer_additive = p.params[0] == 1.0
                    var n = lw * lh
                    var layer_buf = Target(
                        lt.lx, lt.ly, lw, lh, True, List[UInt8](), List[F4](length=n, fill=F4(0.0))
                    )
                    var layer_owners = List[Int](length=n, fill=-1) if has_owners else List[Int]()
                    render_range(
                        layer_buf,
                        layer_owners,
                        has_owners,
                        scene,
                        RBox(0, 0, lw, lh),
                        cursor + 1,
                        close,
                        scope.child_ctx,
                        layer_additive,
                    )
                    var perspective = layer_perspective(p)
                    var has_persp = Bool(perspective)
                    var persp = perspective.value() if perspective else F9(0.0)
                    var persp_inv: Optional[SIMD[DType.float64, 16]] = None
                    if has_persp:
                        persp_inv = invert_homography(persp)
                    var has_affine = p.params[3] == 3.0
                    var affine = F6(p.border[0], p.border[1], p.border[2], p.border[3], p.uv[0], p.uv[1], 0.0, 0.0)
                    var has_turn = False
                    var turn_angle: Float32 = 0.0
                    var turn_sn: Float32 = 0.0
                    var turn_cs: Float32 = 1.0
                    var pivot = F2(0.0)
                    if not (has_affine or has_persp) and Bool(p.turn) and p.turn.value()[0] != 0.0:
                        var tv = p.turn.value()
                        has_turn = True
                        turn_angle = tv[0]
                        turn_sn = sinf(tv[0])
                        turn_cs = cosf(tv[0])
                        pivot = F2(tv[1], tv[2])
                    var quad_in = F4(
                        Float32(lt.lx) - 1.0,
                        Float32(lt.ly) - 1.0,
                        Float32(lt.rx) + 1.0,
                        Float32(lt.ry) + 1.0,
                    )
                    var box: RBox
                    if has_persp:
                        box = pixel_box(perspective_bounds(quad_in, persp), ox, oy, tw, th, scissor)
                    elif has_affine:
                        box = pixel_box(affine_bounds(quad_in, affine), ox, oy, tw, th, scissor)
                    elif has_turn:
                        box = pixel_box(turned_bounds(quad_in, turn_angle, pivot), ox, oy, tw, th, scissor)
                    else:
                        box = RBox(
                            max(min(max(lt.lx - ox, 0), tw), scissor.x0),
                            max(min(max(lt.ly - oy, 0), th), scissor.y0),
                            min(min(max(lt.rx - ox, 0), tw), scissor.x1),
                            min(min(max(lt.ry - oy, 0), th), scissor.y1),
                        )
                    var alpha = clamp01(p.fill[3])
                    for y in range(box.y0, box.y1):
                        var sy = Float32(oy + y) + 0.5
                        for x in range(box.x0, box.x1):
                            var sx = Float32(ox + x) + 0.5
                            var cov = alpha * layer_clip_coverage(p, F2(sx, sy))
                            if cov <= 0.0:
                                continue
                            var at = y * tw + x
                            var has_uv = False
                            var ux: Float32 = 0.0
                            var uy: Float32 = 0.0
                            if has_persp:
                                if not Bool(persp_inv):
                                    continue
                                var uvo = unturn_perspective(persp_inv.value(), sx, sy)
                                if not Bool(uvo):
                                    continue
                                var uv = uvo.value()
                                has_uv = True
                                ux = uv[0] - Float32(lt.lx) - 0.5
                                uy = uv[1] - Float32(lt.ly) - 0.5
                            elif has_affine:
                                var a = Float64(affine[0])
                                var b = Float64(affine[1])
                                var c = Float64(affine[2])
                                var d = Float64(affine[3])
                                var tx = Float64(affine[4])
                                var ty = Float64(affine[5])
                                var det = a * d - b * c
                                var norm_sq = a * a + b * b + c * c + d * d
                                if not isfinite(det) or abs(det) <= 1e-12 * max(norm_sq, 1.0):
                                    continue
                                var qx = Float64(sx) - tx
                                var qy = Float64(sy) - ty
                                ux = Float32((d * qx - b * qy) / det) - Float32(lt.lx) - 0.5
                                uy = Float32((-c * qx + a * qy) / det) - Float32(lt.ly) - 0.5
                                has_uv = True
                            elif has_turn:
                                var qx = sx - pivot[0]
                                var qy = sy - pivot[1]
                                ux = pivot[0] + turn_cs * qx + turn_sn * qy - Float32(lt.lx) - 0.5
                                uy = pivot[1] + turn_cs * qy - turn_sn * qx - Float32(lt.ly) - 0.5
                                has_uv = True
                            var src: F4
                            var src_owner = -1
                            if has_uv:
                                var bx = floorf(ux)
                                var by = floorf(uy)
                                if not (bx >= -1.0 and by >= -1.0 and bx < Float32(lw) and by < Float32(lh)):
                                    src = F4(0.0)
                                else:
                                    var fx = ux - bx
                                    var fy = uy - by
                                    var ix = Int(bx)
                                    var iy = Int(by)
                                    var ta = _texel(layer_buf, lw, lh, ix, iy, layer_additive)
                                    var tb = _texel(layer_buf, lw, lh, ix + 1, iy, layer_additive)
                                    var tc = _texel(layer_buf, lw, lh, ix, iy + 1, layer_additive)
                                    var td = _texel(layer_buf, lw, lh, ix + 1, iy + 1, layer_additive)
                                    src = F4(0.0)
                                    for k in range(4):
                                        var top = ta[k] * (1.0 - fx) + tb[k] * fx
                                        var bottom = tc[k] * (1.0 - fx) + td[k] * fx
                                        src[k] = top * (1.0 - fy) + bottom * fy
                                    if has_owners:
                                        var nx = Int(roundf(ux))
                                        var ny = Int(roundf(uy))
                                        var o = _pick_owner(layer_owners, lw, lh, nx, ny)
                                        if o < 0:
                                            o = _pick_owner(layer_owners, lw, lh, ix, iy)
                                        if o < 0:
                                            o = _pick_owner(layer_owners, lw, lh, ix + 1, iy)
                                        if o < 0:
                                            o = _pick_owner(layer_owners, lw, lh, ix, iy + 1)
                                        if o < 0:
                                            o = _pick_owner(layer_owners, lw, lh, ix + 1, iy + 1)
                                        src_owner = o
                            else:
                                var l_at = (oy + y - lt.ly) * lw + (ox + x - lt.lx)
                                var cl = layer_buf.lin[l_at]
                                src = cl
                                if layer_additive:
                                    src = F4(clamp01(cl[0]), clamp01(cl[1]), clamp01(cl[2]), clamp01(cl[3]))
                                if has_owners:
                                    src_owner = layer_owners[l_at]
                            var col = src * F4(cov)
                            if col[3] <= 0.0:
                                continue
                            t.blend(at, col, additive)
                            if has_owners:
                                owners[at] = src_owner if src_owner >= 0 else cursor
            cursor = close + 1
            continue
        if p.params[1] == 9.0:
            cursor += 1
            continue
        for y in range(scissor.y0, scissor.y1):
            var sy = Float32(oy + y) + 0.5
            for x in range(scissor.x0, scissor.x1):
                var sx = Float32(ox + x) + 0.5
                var col = fragment(p, scene.atlas, F2(sx, sy))
                if col[3] <= 0.0:
                    continue
                var at = y * tw + x
                t.blend(at, col, additive)
                if has_owners:
                    owners[at] = cursor
        cursor += 1


