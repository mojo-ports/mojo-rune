# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/layer.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Layer bounds computation, rectangular viewport clipping, and bilinear image compositing.

Deviations from Rust: Option is Optional; the i32 and u32 checked arithmetic is done on Int and
checked against the i32 or u32 range at each step (the same result as Rust's checked ops on
in-range operands); SvgError is raised as Error with the same message.
"""

from std.math import ceil, floor, isfinite

from rune_svg.aaa.raster import Scratch
from rune_svg.blit.mask import RULE_NONZERO, rasterize_path_mask_tight
from rune_svg.blit.pixmap import Pixmap, round_half_away, scale_premul, mul255
from rune_svg.filter.plan import FilterPlan
from rune_svg.compile_shapes import concat_tf, invert_tf, map_pt, transform_rect_aabb
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget
from rune_svg.path_data import PathBuf, PathBuilder, rect_from_points
from rune_svg.xml_mod import PreserveAspectRatio, ViewBox, view_box_transform

comptime I32_MIN: Int = -2147483648
comptime I32_MAX: Int = 2147483647
comptime U32_MAX: Int = 4294967295
comptime ERR_LAYER_BOUNDS: String = "SVG layer bounds are out of range"
comptime ERR_LAYER_SIZE: String = "SVG layer size is invalid"
comptime ERR_LAYER_MAX_SIDE: String = "SVG layer exceeds maximum side"


def _i32_checked(v: Int) raises -> Int:
    """Rust i32 checked result: raises when v is outside the i32 range."""
    if v < I32_MIN or v > I32_MAX:
        raise Error(ERR_LAYER_BOUNDS)
    return v


def _sat_i32(v: Float32) -> Int:
    """Rust `f32 as i32`: saturating, NaN to 0, truncation toward zero."""
    if v != v:
        return 0
    var f = Float64(v)
    if f <= -2147483648.0:
        return I32_MIN
    if f >= 2147483647.0:
        return I32_MAX
    return Int(f)


def _sat_u32(v: Float32) -> Int:
    """Rust `f32 as u32`: saturating, NaN to 0, truncation toward zero."""
    if v != v or v <= 0.0:
        return 0
    if v >= 4294967295.0:
        return U32_MAX
    return Int(v)


def _sat_clamp_i32(v: Int) -> Int:
    return min(max(v, I32_MIN), I32_MAX)


def compute_layer_rect(
    layer_bbox_root: Optional[SIMD[DType.float32, 4]],
    root_tf: Transform,
    parent_origin_x: Int,
    parent_origin_y: Int,
    parent_w: UInt32,
    parent_h: UInt32,
    filter: Optional[FilterPlan],
    budget: CompileBudget,
) raises -> Optional[SIMD[DType.int32, 4]]:
    """Integer device rectangle [x, y, w, h] of a layer, clipped to the parent surface, or None
    when the layer is empty. Filtered layers with no content keep the parent bounds."""
    var wi = Int(parent_w)
    var hi = Int(parent_h)
    if wi > I32_MAX or hi > I32_MAX:
        raise Error(ERR_LAYER_BOUNDS)
    var max_l = _i32_checked(parent_origin_x - _i32_checked(wi * 2))
    var max_t = _i32_checked(parent_origin_y - _i32_checked(hi * 2))
    var max_r = _i32_checked(max_l + _i32_checked(wi * 5))
    var max_b = _i32_checked(max_t + _i32_checked(hi * 5))

    if not layer_bbox_root:
        if filter:
            return SIMD[DType.int32, 4](
                Int32(parent_origin_x), Int32(parent_origin_y), Int32(wi), Int32(hi)
            )
        return None
    var root_b = layer_bbox_root.value()
    var dev_b = transform_rect_aabb(root_tf, root_b)
    if not (isfinite(dev_b[0]) and isfinite(dev_b[1]) and isfinite(dev_b[2]) and isfinite(dev_b[3])):
        raise Error(ERR_LAYER_SIZE)
    var bw = dev_b[2] - dev_b[0]
    var bh = dev_b[3] - dev_b[1]
    if not (isfinite(bw) and isfinite(bh)) or bw <= 0.0 or bh <= 0.0:
        if filter:
            return SIMD[DType.int32, 4](
                Int32(parent_origin_x), Int32(parent_origin_y), Int32(wi), Int32(hi)
            )
        return None

    # Non-filtered layers pad by 2 px, filtered layers by 0 px.
    var pad = 0 if filter else 2
    var grow = pad * 2
    var x0 = _i32_checked(_sat_i32(floor(dev_b[0])) - pad)
    var y0 = _i32_checked(_sat_i32(floor(dev_b[1])) - pad)
    var rw = max(_sat_u32(ceil(bw)), 1) + grow
    var rh = max(_sat_u32(ceil(bh)), 1) + grow
    if rw > U32_MAX or rh > U32_MAX:
        raise Error(ERR_LAYER_BOUNDS)
    var rw_i = _i32_checked(rw)
    var rh_i = _i32_checked(rh)
    var x1 = _i32_checked(x0 + rw_i)
    var y1 = _i32_checked(y0 + rh_i)

    var fx0 = x0
    var fy0 = y0
    var fx1 = x1
    var fy1 = y1
    if filter:
        var fp = filter.value().copy()
        if fp.region_user:
            var reg = fp.region_user.value()
            var rb = transform_rect_aabb(concat_tf(root_tf, fp.owner_ctm), reg)
            if isfinite(rb[0]) and isfinite(rb[1]) and isfinite(rb[2]) and isfinite(rb[3]):
                fx0 = min(x0, _sat_i32(floor(rb[0])))
                fy0 = min(y0, _sat_i32(floor(rb[1])))
                fx1 = max(x1, _sat_i32(ceil(rb[2])))
                fy1 = max(y1, _sat_i32(ceil(rb[3])))
        else:
            fx0 = _sat_clamp_i32(x0 - 16)
            fy0 = _sat_clamp_i32(y0 - 16)
            fx1 = _sat_clamp_i32(x1 + 16)
            fy1 = _sat_clamp_i32(y1 + 16)

    var fl = max(fx0, max_l)
    var ft = max(fy0, max_t)
    var fr = min(fx1, max_r)
    var fb = min(fy1, max_b)
    if fl >= fr or ft >= fb:
        return None
    var f_w = fr - fl
    var f_h = fb - ft
    if f_w > Int(budget.max_side) or f_h > Int(budget.max_side):
        raise Error(ERR_LAYER_MAX_SIDE)

    var cl = max(fl, parent_origin_x)
    var ct = max(ft, parent_origin_y)
    var cr = min(fr, parent_origin_x + wi)
    var cb = min(fb, parent_origin_y + hi)
    if cl >= cr or ct >= cb:
        return None
    return SIMD[DType.int32, 4](Int32(cl), Int32(ct), Int32(cr - cl), Int32(cb - ct))


def _finish_into(mut b: PathBuilder, mut out: PathBuf) -> Bool:
    """PathBuilder::finish_into: moves the finished geometry into out and resets b. False (with b
    and out both cleared) when b is empty, single-verb, or has non-finite bounds."""
    if len(b.verbs) <= 1:
        b.clear()
        out = PathBuf()
        return False
    var bounds = rect_from_points(b.points)
    if not bounds:
        b.clear()
        out = PathBuf()
        return False
    out.verbs = b.verbs.copy()
    out.points = b.points.copy()
    out.weights = b.weights.copy()
    out.bounds = bounds.value()
    b.clear()
    return True


def apply_rect_clip(
    mut pm: Pixmap,
    rect: SIMD[DType.float32, 4],
    tf: Transform,
    mut scratch: Scratch,
    mut mask_buf: List[UInt8],
    mut builder: PathBuilder,
    mut dev_path: PathBuf,
):
    """Clips pm to the axis-aligned rect (user space mapped by tf), antialiased, zeroing every
    pixel outside it."""
    builder.clear()
    builder.move_to(rect[0], rect[1])
    builder.line_to(rect[2], rect[1])
    builder.line_to(rect[2], rect[3])
    builder.line_to(rect[0], rect[3])
    builder.close()
    if not _finish_into(builder, dev_path):
        return
    if not dev_path.transform_in_place(tf):
        return
    var w = Int(pm.width)
    var h = Int(pm.height)
    var r = rasterize_path_mask_tight(dev_path, RULE_NONZERO, w, h, False, scratch, mask_buf)
    if not r:
        pm.clear()
        mask_buf.clear()
        return
    var rect_i = r.value()
    var x0 = rect_i[0]
    var y0 = rect_i[1]
    var x1 = rect_i[2]
    var y1 = rect_i[3]
    var cw = x1 - x0
    var row_bytes = w * 4
    if y0 > 0:
        for i in range(y0 * row_bytes):
            pm.data[i] = 0
    for y in range(y0, y1):
        var pm_row = y * row_bytes
        if x0 > 0:
            for i in range(pm_row, pm_row + x0 * 4):
                pm.data[i] = 0
        var src_row = (y - y0) * cw
        for k in range(cw):
            var m = Int(mask_buf[src_row + k])
            var o = pm_row + (x0 + k) * 4
            if m == 0:
                pm.data[o] = 0
                pm.data[o + 1] = 0
                pm.data[o + 2] = 0
                pm.data[o + 3] = 0
            elif m < 255:
                for c in range(4):
                    pm.data[o + c] = UInt8(mul255(Int(pm.data[o + c]), m))
        if x1 < w:
            for i in range(pm_row + x1 * 4, pm_row + row_bytes):
                pm.data[i] = 0
    if y1 < h:
        for i in range(y1 * row_bytes, h * row_bytes):
            pm.data[i] = 0
    # Length reset keeps capacity, so callers inspecting mask_buf see no residue.
    mask_buf.clear()


def draw_image(
    mut dst: Pixmap,
    src: Pixmap,
    dst_rect: SIMD[DType.float32, 4],
    dev_ctm: Transform,
    opacity: Float32,
    par: PreserveAspectRatio,
):
    """Composites src into dst_rect (fit by par, mapped by dev_ctm) with bilinear sampling and
    the given opacity."""
    var op_f = min(max(opacity, 0.0), 1.0) * 255.0
    var op_u8 = Int(round_half_away(op_f))
    if op_u8 == 0:
        return
    var dx = dst_rect[0]
    var dy = dst_rect[1]
    var dw = dst_rect[2]
    var dh = dst_rect[3]
    if dw <= 0.0 or dh <= 0.0:
        return
    var vb = ViewBox(0.0, 0.0, Float32(src.width), Float32(src.height))
    var fit = view_box_transform(vb, dx, dy, dw, dh, par)
    var img_to_dev = concat_tf(dev_ctm, fit)
    var dev_to_img_opt = invert_tf(img_to_dev)
    if not dev_to_img_opt:
        return
    var dev_to_local_opt = invert_tf(dev_ctm)
    if not dev_to_local_opt:
        return
    var dev_to_img = dev_to_img_opt.value()
    var dev_to_local = dev_to_local_opt.value()
    var bounds = transform_rect_aabb(dev_ctm, SIMD[DType.float32, 4](dx, dy, dx + dw, dy + dh))
    var dw_i = Int(dst.width)
    var dh_i = Int(dst.height)
    var x0 = max(_sat_i32(floor(bounds[0])), 0)
    var y0 = max(_sat_i32(floor(bounds[1])), 0)
    var x1 = min(max(_sat_i32(ceil(bounds[2])), 0), dw_i)
    var y1 = min(max(_sat_i32(ceil(bounds[3])), 0), dh_i)
    var sw = Float32(src.width)
    var sh = Float32(src.height)

    for y in range(y0, y1):
        for x in range(x0, x1):
            var px = Float32(x) + 0.5
            var py = Float32(y) + 0.5
            var local = map_pt(dev_to_local, px, py)
            var lx = local[0]
            var ly = local[1]
            if lx < dx or lx > dx + dw or ly < dy or ly > dy + dh:
                continue
            var img = map_pt(dev_to_img, px, py)
            var sx = img[0]
            var sy = img[1]
            if sx < 0.0 or sx > sw or sy < 0.0 or sy > sh:
                continue
            var sample = scale_premul(src.sample_bilinear(sx, sy), op_u8)
            dst.blend_pixel_over(UInt32(x), UInt32(y), sample)
