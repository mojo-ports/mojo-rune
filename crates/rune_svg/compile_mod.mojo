# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/compile/mod.rs (entry points)
# and the sizing helpers of crates/rune-svg/src/lib.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Public compile API: compile_svg, icon plans, render-transform resolution and hairline checks.

Deviation: rasterization (`render`, `render_rgba`, `render_icon_rgba`) is step 69 and raises. The
Canvas 2D export lives in compile_canvas.mojo.
"""

from rune_svg.compile_ir import CompiledSvg, IconPlan, CMD_DRAW_PATH
from rune_svg.compile_scratch import compile_fragment, compile_svg_at_depth
from rune_svg.compile_shapes import concat_tf
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget, MAX_SVG_SIDE, SvgOptions
from rune_svg.xml_mod import view_box_transform


def _fin(v: Float32) -> Bool:
    return v == v and abs(v) <= Float32(3.4028234663852886e38)


def _round_half_away64(x: Float64) -> Float64:
    """Rust f64::round: nearest integer, ties away from zero (x >= 0 in our callers)."""
    if x < 0.0:
        return -_round_half_away64(-x)
    var t = Float64(Int(x))
    var frac = x - t
    if frac >= 0.5:
        return t + 1.0
    return t


def compile_svg(bytes: List[UInt8], options: SvgOptions) raises -> CompiledSvg:
    var budget = options.budget.copy()
    return compile_svg_at_depth(bytes, options, budget)


def compiled_from_fragment(body: String, default_view_box: SIMD[DType.float32, 4], opts: SvgOptions) raises -> CompiledSvg:
    return compile_fragment(body, default_view_box, opts)


def fitted_svg_dimensions(iw: Float32, ih: Float32, px: UInt32) raises -> Tuple[UInt32, UInt32, Float32]:
    """Fitted raster size (w, h) and uniform scale k for intrinsic size (iw, ih) (lib.rs)."""
    if not (_fin(iw) and _fin(ih)) or iw <= 0.0 or ih <= 0.0:
        raise Error("SVG has invalid or zero dimensions")
    var iw64 = Float64(iw)
    var ih64 = Float64(ih)
    var longest = max(iw64, ih64)
    var target: UInt32
    if px == 0:
        var v = longest * 2.0
        var c = Float64(Int(v))
        if c < v:
            c += 1.0
        if c < 1.0:
            c = 1.0
        if c > Float64(MAX_SVG_SIDE):
            c = Float64(MAX_SVG_SIDE)
        target = UInt32(c)
    else:
        target = min(px, MAX_SVG_SIDE)
    var target64 = Float64(target)
    var k = Float32(target64 / longest)
    if not _fin(k) or k <= 0.0:
        raise Error("SVG has invalid or zero dimensions")
    var w = UInt32(_clamp64(_round_half_away64((iw64 / longest) * target64), 1.0, Float64(target)))
    var h = UInt32(_clamp64(_round_half_away64((ih64 / longest) * target64), 1.0, Float64(target)))
    return (w, h, k)


def _clamp64(v: Float64, lo: Float64, hi: Float64) -> Float64:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


def resolve_render_transform(c: CompiledSvg, tw: UInt32, th: UInt32) raises -> Tuple[UInt32, UInt32, Transform]:
    """Output size and root transform for an explicit target size (tw, th); (0, 0) means 2x intrinsic."""
    var iw = c.intrinsic[0]
    var ih = c.intrinsic[1]
    var w: UInt32
    var h: UInt32
    if tw == 0 and th == 0:
        var fd = fitted_svg_dimensions(iw, ih, 0)
        w = fd[0]
        h = fd[1]
    else:
        if tw == 0 or th == 0 or tw > MAX_SVG_SIDE or th > MAX_SVG_SIDE:
            raise Error("invalid SVG raster size")
        w = tw
        h = th
    var vb_tf: Transform
    if c.has_root_view_box:
        vb_tf = view_box_transform(c.root_view_box, 0.0, 0.0, Float32(w), Float32(h), c.root_par)
    else:
        if not (_fin(iw) and _fin(ih)) or iw <= 0.0 or ih <= 0.0:
            raise Error("SVG has invalid or zero dimensions")
        var sx = Float32(Float64(w) / Float64(iw))
        var sy = Float32(Float64(h) / Float64(ih))
        if not (_fin(sx) and _fin(sy)) or sx <= 0.0 or sy <= 0.0:
            raise Error("SVG has invalid or zero dimensions")
        vb_tf = Transform(sx, 0.0, 0.0, sy, 0.0, 0.0)
    return (w, h, vb_tf)


def compile_icon_plan(
    body: String,
    view_box: SIMD[DType.float32, 4],
    px: UInt32,
    current_color: SIMD[DType.uint8, 4],
    stroke_scale: Float32,
) raises -> IconPlan:
    """Icon plan for a fragment body (Rust compile_icon_plan): compile with stroke_scale 1, keep the caller's scale."""
    if px == 0 or px > MAX_SVG_SIDE:
        raise Error("invalid SVG icon raster size")
    var opts = SvgOptions.default()
    opts.current_color = current_color
    opts.stroke_scale = 1.0
    var compiled = compile_fragment(body, view_box, opts)
    var ss = Float32(1.0)
    if _fin(stroke_scale) and stroke_scale > 0.0:
        ss = stroke_scale
    return IconPlan(compiled^, px, current_color, ss)


def has_hairline(c: CompiledSvg, scale: Float32) -> Bool:
    """True if any stroked path has a device width <= 1 + 1/256 px at uniform scale."""
    for cmd in c.cmds:
        if cmd.kind == CMD_DRAW_PATH and cmd.has_stroke:
            var device: Float32
            if cmd.stroke.non_scaling:
                device = cmd.stroke.width
            else:
                var det = abs(cmd.ctm.xx * cmd.ctm.yy - cmd.ctm.xy * cmd.ctm.yx)
                device = cmd.stroke.width * scale * sqrt_f32(det)
            if device <= Float32(1.0) + Float32(1.0) / Float32(256.0):
                return True
    return False


def sqrt_f32(x: Float32) -> Float32:
    from std.math import sqrt

    return sqrt(x)


def render_unsupported() raises:
    raise Error("SVG rasterization is not ported yet (step 69)")
