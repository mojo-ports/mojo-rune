# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/mask.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Non-recursive path coverage rasterization (aaa + analytic fallback + crispEdges), <clipPath>
alpha masks, and <mask> luminance/alpha application.

Deviations from Rust:
- Rule is an Int: RULE_NONZERO 0, RULE_EVENODD 1, RULE_INV_NONZERO 2, RULE_INV_EVENODD 3 (the
  Rust Rule enum in declaration order). rule_non_inverse maps the inverse forms to the plain ones.
- ClipPlan and MaskPlan refer to their parents and children by index into the arena lists
  (NONE_IDX = -1 for None), so apply_clip_plan takes the clip list and a root index instead of
  a reference tree. Its frame stack is a List, not a Vec of borrowed frames.
- Rust writes into `&mut out[a..b]` sub-slices. Mojo has no slice views, so the bounded and tight
  renders copy the target range into a temporary list, render into it, and copy it back.
- The #[cfg(test)] helpers (ensure_zeroed_mask, clear_mask_rect) are not ported here.
"""

from std.math import ceil, floor, isfinite

from rune_svg.aaa.mod import (
    MAX_AAA_COORD,
    AaaFillScratch,
    fill_bounded_with_scratch,
    fill_tight_with_scratch,
)
from rune_svg.aaa.raster import Scratch, fill_style, mask_opts, render_into, source_path
from rune_svg.blit.pixmap import Pixmap, mul255
from rune_svg.compile_defs import MASK_ALPHA, UNITS_OBJECT_BBOX, bbox_to_user_tf
from rune_svg.compile_ir import NONE_IDX, ClipPlan
from rune_svg.compile_shapes import concat_tf, transform_rect_aabb
from rune_svg.geom import FILL_EVEN_ODD, FILL_NON_ZERO, Point, Transform
from rune_svg.limits import CompileBudget
from rune_svg.path_data import PathBuf
from rune_svg.path_geom import transform_is_identity
from rune_svg.xml_mod import PreserveAspectRatio

comptime RULE_NONZERO: Int = 0
comptime RULE_EVENODD: Int = 1
comptime RULE_INV_NONZERO: Int = 2
comptime RULE_INV_EVENODD: Int = 3

comptime ERR_CLIP_DEPTH: String = "SVG clip path nesting is too deep"
comptime ERR_PIXEL_BUDGET: String = "SVG exceeds decoded pixel budget"

# Eval target of a clip frame (Rust EvalTarget).
comptime EVAL_ROOT: Int = 0
comptime EVAL_CHILD_SHAPE: Int = 1
comptime EVAL_PARENT: Int = 2

# Clipped integer rectangle [x0, y0, x1, y1] (Rust [u32; 4] as Int).
comptime IRect = Tuple[Int, Int, Int, Int]


def rule_is_inverse(rule: Int) -> Bool:
    return rule == RULE_INV_NONZERO or rule == RULE_INV_EVENODD


def rule_non_inverse(rule: Int) -> Int:
    """Strips the inverse bit (Rust Rule::non_inverse)."""
    if rule == RULE_EVENODD or rule == RULE_INV_EVENODD:
        return RULE_EVENODD
    return RULE_NONZERO


def ensure_mask_len(mut buf: List[UInt8], n: Int):
    """Grows buf with zeros to at least n bytes, keeping its existing prefix."""
    if len(buf) < n:
        buf.resize(n, UInt8(0))


@fieldwise_init
struct _ClipBounds(Copyable, Movable):
    var x0: Int
    var y0: Int
    var x1: Int
    var y1: Int
    var use_aaa: Bool


def _clamp_to(v: Float64, hi: Float64) -> Int:
    """Rust `v.clamp(0.0, hi) as usize` for an integral, finite v."""
    var c = min(max(v, 0.0), hi)
    return Int(c)


def _clipped_mask_bounds(path: PathBuf, w: Int, h: Int, crisp_edges: Bool) -> Optional[_ClipBounds]:
    if w == 0 or h == 0 or len(path.verbs) == 0:
        return None
    var b = path.bounds
    var x0_f = floor(Float64(b.left))
    var y0_f = floor(Float64(b.top))
    var x1_f = ceil(Float64(b.right))
    var y1_f = ceil(Float64(b.bottom))
    if not (isfinite(x0_f) and isfinite(y0_f) and isfinite(x1_f) and isfinite(y1_f)):
        return None
    var max_x = Float64(min(w, 2147483647))
    var max_y = Float64(min(h, 2147483647))
    var x0 = _clamp_to(x0_f, max_x)
    var y0 = _clamp_to(y0_f, max_y)
    var x1 = _clamp_to(x1_f, max_x)
    var y1 = _clamp_to(y1_f, max_y)
    if x1 <= x0 or y1 <= y0:
        return None
    var coords_ok = (
        abs(b.left) <= MAX_AAA_COORD
        and abs(b.top) <= MAX_AAA_COORD
        and abs(b.right) <= MAX_AAA_COORD
        and abs(b.bottom) <= MAX_AAA_COORD
    )
    var use_aaa = (
        not crisp_edges
        and x1_f - x0_f <= 4096.0
        and y1_f - y0_f <= 4096.0
        and coords_ok
    )
    if use_aaa:
        for k in range(len(path.points)):
            var p = path.points[k]
            if not (abs(p.x) <= MAX_AAA_COORD and abs(p.y) <= MAX_AAA_COORD):
                use_aaa = False
                break
    return Optional(_ClipBounds(x0, y0, x1, y1, use_aaa))


def _render_clipped(
    path: PathBuf,
    fill: Int,
    x0: Int,
    y0: Int,
    cw: Int,
    ch: Int,
    crisp_edges: Bool,
    mut scratch: Scratch,
    mut buf: List[UInt8],
    pitch: Int,
) -> Bool:
    """Mask::from_path(..).offset(-x0, -y0).size(cw, ch).render_into(buf, pitch); true when the
    placement is non-empty."""
    var opts = mask_opts(fill_style(fill))
    opts.offset = Point(-Float32(x0), -Float32(y0))
    opts.has_size = True
    opts.width = cw
    opts.height = ch
    opts.crisp_edges = crisp_edges
    var placed = render_into(source_path(path), opts, scratch, buf, pitch)
    return Int(placed.width) > 0 and Int(placed.height) > 0


def _fill_for(rule: Int) -> Int:
    if rule_non_inverse(rule) == RULE_EVENODD:
        return FILL_EVEN_ODD
    return FILL_NON_ZERO


def rasterize_path_mask_bounded(
    path: PathBuf,
    rule: Int,
    w: Int,
    h: Int,
    crisp_edges: Bool,
    mut scratch: Scratch,
    mut out: List[UInt8],
) -> Optional[IRect]:
    """Rasterizes path (layer-local device pixels) into out (w * h bytes, zeroed on entry),
    returning the clipped dirty rectangle when a region may have been written. Pixels outside
    that rectangle are left untouched."""
    var needed = w * h
    if len(out) < needed:
        return None
    if rule_is_inverse(rule):
        if w == 0 or h == 0:
            return None
        for i in range(needed):
            out[i] = 0
        _ = rasterize_path_mask_bounded(path, rule_non_inverse(rule), w, h, crisp_edges, scratch, out)
        for i in range(needed):
            out[i] = UInt8(255) - out[i]
        return Optional((0, 0, w, h))
    var cb = _clipped_mask_bounds(path, w, h, crisp_edges)
    if not cb:
        return None
    var c = cb.value().copy()
    if c.use_aaa:
        var sc = AaaFillScratch()
        return fill_bounded_with_scratch(path, rule, w, h, sc, out)
    var cw = c.x1 - c.x0
    var ch = c.y1 - c.y0
    var off = c.y0 * w + c.x0
    var tmp = List[UInt8]()
    for i in range(needed - off):
        tmp.append(out[off + i])
    var ok = _render_clipped(path, _fill_for(rule), c.x0, c.y0, cw, ch, crisp_edges, scratch, tmp, w)
    for i in range(len(tmp)):
        out[off + i] = tmp[i]
    if ok:
        return Optional((c.x0, c.y0, c.x1, c.y1))
    return None


def rasterize_path_mask_tight(
    path: PathBuf,
    rule: Int,
    w: Int,
    h: Int,
    crisp_edges: Bool,
    mut scratch: Scratch,
    mut out: List[UInt8],
) -> Optional[IRect]:
    """Rasterizes path into a tightly packed row-major mask of size (x1 - x0) * (y1 - y0) at the
    start of out, growing out only when shorter. Does not require zeroed input bytes; on Some, every
    byte of out[..cw * ch] is overwritten and trailing bytes are untouched."""
    if rule_is_inverse(rule):
        var needed = w * h
        if needed == 0:
            return None
        ensure_mask_len(out, needed)
        return rasterize_path_mask_bounded(path, rule, w, h, crisp_edges, scratch, out)
    var cb = _clipped_mask_bounds(path, w, h, crisp_edges)
    if not cb:
        return None
    var c = cb.value().copy()
    if c.use_aaa:
        var sc = AaaFillScratch()
        return fill_tight_with_scratch(path, rule, w, h, sc, out)
    var cw = c.x1 - c.x0
    var ch = c.y1 - c.y0
    var tight_len = cw * ch
    ensure_mask_len(out, tight_len)
    var tmp = List[UInt8]()
    for i in range(tight_len):
        tmp.append(out[i])
    var ok = _render_clipped(path, _fill_for(rule), c.x0, c.y0, cw, ch, crisp_edges, scratch, tmp, 0)
    for i in range(tight_len):
        out[i] = tmp[i]
    if ok:
        return Optional((c.x0, c.y0, c.x1, c.y1))
    return None


@fieldwise_init
struct _ClipFrame(Copyable, Movable):
    """One level of the clip evaluation stack (Rust ClipEvalFrame)."""

    var clip: Int
    var base_tf: Transform
    var level_mask: List[UInt8]
    var next_shape: Int
    var has_pending: Bool
    var pending_mask: List[UInt8]
    var parent_done: Bool
    var target: Int


def _alloc_mask(mut budget: CompileBudget, total: Int, mask_bytes: UInt64) raises -> List[UInt8]:
    budget.charge_bytes(mask_bytes)
    return List[UInt8](length=total, fill=UInt8(0))


def _make_eval(
    clips: List[ClipPlan],
    idx: Int,
    target: Int,
    layer_tf: Transform,
    mut budget: CompileBudget,
    total: Int,
    mask_bytes: UInt64,
) raises -> _ClipFrame:
    var level = _alloc_mask(budget, total, mask_bytes)
    var unit_tf = Transform.identity()
    if clips[idx].units == UNITS_OBJECT_BBOX and clips[idx].has_owner_bbox:
        unit_tf = bbox_to_user_tf(clips[idx].owner_bbox, Transform.identity())
    var base_tf = concat_tf(
        concat_tf(layer_tf, clips[idx].owner_ctm),
        concat_tf(clips[idx].clip_tf, unit_tf),
    )
    return _ClipFrame(idx, base_tf, level^, 0, False, List[UInt8](), False, target)


def _release_all(mut frames: List[_ClipFrame], mut budget: CompileBudget, mask_bytes: UInt64):
    budget.release_bytes(mask_bytes)
    for i in range(len(frames)):
        if frames[i].has_pending:
            budget.release_bytes(mask_bytes)
        budget.release_bytes(mask_bytes)
    frames.clear()


def _clip_loop(
    mut layer: Pixmap,
    clips: List[ClipPlan],
    layer_tf: Transform,
    mut scratch: Scratch,
    mut dev_path: PathBuf,
    mut tmp_mask: List[UInt8],
    mut budget: CompileBudget,
    mut frames: List[_ClipFrame],
    total: Int,
    mask_bytes: UInt64,
) raises:
    var w = Int(layer.width)
    var h = Int(layer.height)
    while len(frames) > 0:
        var depth = len(frames)
        var ti = depth - 1
        var ci = frames[ti].clip
        if frames[ti].next_shape < len(clips[ci].shapes):
            var si = frames[ti].next_shape
            frames[ti].next_shape += 1
            var tf = concat_tf(frames[ti].base_tf, clips[ci].shapes[si].ctm)
            var p: PathBuf
            if transform_is_identity(tf):
                p = clips[ci].shapes[si].path.copy()
            else:
                dev_path.copy_from(clips[ci].shapes[si].path)
                if not dev_path.transform_in_place(tf):
                    continue
                p = dev_path.copy()
            var rule = clips[ci].shapes[si].rule
            var sub = clips[ci].shapes[si].child_clip
            if sub != NONE_IDX:
                if depth >= budget.max_xml_depth:
                    raise Error(ERR_CLIP_DEPTH)
                var shape_mask = _alloc_mask(budget, total, mask_bytes)
                _ = rasterize_path_mask_bounded(p, rule, w, h, False, scratch, shape_mask)
                frames[ti].pending_mask = shape_mask^
                frames[ti].has_pending = True
                var sub_frame = _make_eval(clips, sub, EVAL_CHILD_SHAPE, layer_tf, budget, total, mask_bytes)
                frames.append(sub_frame^)
            else:
                var r = rasterize_path_mask_tight(p, rule, w, h, False, scratch, tmp_mask)
                if r:
                    var rect = r.value()
                    var x0 = rect[0]
                    var y0 = rect[1]
                    var x1 = rect[2]
                    var y1 = rect[3]
                    var cw = x1 - x0
                    for y in range(y0, y1):
                        var dst_row = y * w + x0
                        var src_row = (y - y0) * cw
                        for k in range(cw):
                            var s = tmp_mask[src_row + k]
                            if s > frames[ti].level_mask[dst_row + k]:
                                frames[ti].level_mask[dst_row + k] = s
            continue

        if not frames[ti].parent_done:
            frames[ti].parent_done = True
            var pc = clips[ci].parent_clip
            if pc != NONE_IDX:
                if depth >= budget.max_xml_depth:
                    raise Error(ERR_CLIP_DEPTH)
                var parent_frame = _make_eval(clips, pc, EVAL_PARENT, layer_tf, budget, total, mask_bytes)
                frames.append(parent_frame^)
                continue

        var done = frames.pop()
        if done.target == EVAL_ROOT:
            layer.apply_alpha_mask(done.level_mask)
            budget.release_bytes(mask_bytes)
            budget.release_bytes(mask_bytes)
            return
        var pi = len(frames) - 1
        if done.target == EVAL_CHILD_SHAPE:
            if frames[pi].has_pending:
                var sm = frames[pi].pending_mask.copy()
                frames[pi].has_pending = False
                for i in range(total):
                    var clipped = mul255(Int(sm[i]), Int(done.level_mask[i]))
                    if clipped > Int(frames[pi].level_mask[i]):
                        frames[pi].level_mask[i] = UInt8(clipped)
                budget.release_bytes(mask_bytes)
            budget.release_bytes(mask_bytes)
        else:
            for i in range(total):
                frames[pi].level_mask[i] = UInt8(mul255(Int(frames[pi].level_mask[i]), Int(done.level_mask[i])))
            budget.release_bytes(mask_bytes)
    budget.release_bytes(mask_bytes)


def apply_clip_plan(
    mut layer: Pixmap,
    clips: List[ClipPlan],
    root: Int,
    layer_tf: Transform,
    mut scratch: Scratch,
    mut dev_path: PathBuf,
    mut tmp_mask: List[UInt8],
    mut budget: CompileBudget,
) raises:
    """Evaluates clips[root] (with its parent_clip chain and per-shape child clips) iteratively,
    unioning siblings within each clipPath and intersecting nested clips, then applies the
    result to layer as an alpha mask. Reuses dev_path and tmp_mask."""
    var w = Int(layer.width)
    var h = Int(layer.height)
    var total = w * h
    var mask_bytes = UInt64(w) * UInt64(h)

    budget.charge_bytes(mask_bytes)
    var frames = List[_ClipFrame]()
    try:
        var root_frame = _make_eval(clips, root, EVAL_ROOT, layer_tf, budget, total, mask_bytes)
        frames.append(root_frame^)
        _clip_loop(layer, clips, layer_tf, scratch, dev_path, tmp_mask, budget, frames, total, mask_bytes)
    except e:
        _release_all(frames, budget, mask_bytes)
        raise e^


def _apply_factor(mut data: List[UInt8], o: Int, factor: Int):
    """Scales the premultiplied pixel at byte offset o by factor/255 (Rust apply_mask_factor)."""
    if factor == 0:
        data[o] = 0
        data[o + 1] = 0
        data[o + 2] = 0
        data[o + 3] = 0
    elif factor < 255:
        for c in range(4):
            data[o + c] = UInt8(mul255(Int(data[o + c]), factor))


def apply_rendered_mask(
    mut layer: Pixmap,
    mask_pm: Pixmap,
    mask_type: Int,
    has_rect_user: Bool,
    rect_user: SIMD[DType.float32, 4],
    owner_ctm: Transform,
    layer_tf: Transform,
):
    """Applies an already-rendered <mask> pixmap to layer with mask-type alpha or luminance:
    factor = div255(54*r + 183*g + 18*b + 127), the Rust sum and bias."""
    var w = Int(layer.width)
    var h = Int(layer.height)
    var has_clip = False
    var aabb = SIMD[DType.float32, 4](0.0, 0.0, 0.0, 0.0)
    if has_rect_user:
        var rx = rect_user[0]
        var ry = rect_user[1]
        var rw = rect_user[2]
        var rh = rect_user[3]
        if not (
            isfinite(rx)
            and isfinite(ry)
            and isfinite(rw)
            and isfinite(rh)
            and isfinite(rx + rw)
            and isfinite(ry + rh)
            and rw > 0.0
            and rh > 0.0
        ):
            layer.clear()
            return
        var full_tf = concat_tf(layer_tf, owner_ctm)
        aabb = transform_rect_aabb(full_tf, SIMD[DType.float32, 4](rx, ry, rx + rw, ry + rh))
        if not (isfinite(aabb[0]) and isfinite(aabb[1]) and isfinite(aabb[2]) and isfinite(aabb[3])) or aabb[2] <= aabb[0] or aabb[3] <= aabb[1]:
            layer.clear()
            return
        has_clip = True

    var x_lo = 0
    var x_hi = w
    var y_lo = 0
    var y_hi = h
    if has_clip:
        var xr = clip_axis_range(aabb[0], aabb[2], UInt32(w))
        var yr = clip_axis_range(aabb[1], aabb[3], UInt32(h))
        x_lo = xr[0]
        x_hi = xr[1]
        y_lo = yr[0]
        y_hi = yr[1]
        if x_lo == x_hi or y_lo == y_hi:
            layer.clear()
            return

    var row_bytes = w * 4
    if y_lo > 0:
        for i in range(y_lo * row_bytes):
            layer.data[i] = 0
    if y_hi < h:
        for i in range(y_hi * row_bytes, h * row_bytes):
            layer.data[i] = 0
    var x_lo_bytes = x_lo * 4
    var x_hi_bytes = x_hi * 4
    for y in range(y_lo, y_hi):
        var row_off = y * row_bytes
        for i in range(row_off, row_off + x_lo_bytes):
            layer.data[i] = 0
        for i in range(row_off + x_hi_bytes, row_off + row_bytes):
            layer.data[i] = 0
        for x in range(x_lo, x_hi):
            var o = row_off + x * 4
            if (
                layer.data[o] == 0
                and layer.data[o + 1] == 0
                and layer.data[o + 2] == 0
                and layer.data[o + 3] == 0
            ):
                continue
            if mask_type == MASK_ALPHA:
                _apply_factor(layer.data, o, Int(mask_pm.data[o + 3]))
            else:
                var sum = (
                    54 * UInt32(mask_pm.data[o])
                    + 183 * UInt32(mask_pm.data[o + 1])
                    + 18 * UInt32(mask_pm.data[o + 2])
                    + 127
                )
                _apply_factor(layer.data, o, Int(div255_u32(sum)))


def clip_axis_range(c0: Float32, c1: Float32, length: UInt32) -> Tuple[Int, Int]:
    """Half-open index range [lo, hi) of i in 0..length where i + 0.5 lies in [c0, c1), or
    (0, 0) when empty or either bound is NaN."""
    if length == 0 or c0 != c0 or c1 != c1 or c0 >= c1:
        return (0, 0)
    if length <= (UInt32(1) << 23):
        var limit = Float64(length)
        var lo = Int(min(max(ceil(Float64(c0) - 0.5), 0.0), limit))
        var hi = Int(min(max(ceil(Float64(c1) - 0.5), 0.0), limit))
        if lo < hi:
            return (lo, hi)
        return (0, 0)
    # Above 2^23 the f32 index + 0.5 rounds, so partition on the monotone f32 predicate.
    var lo = _clip_lower_bound(c0, UInt32(0), length)
    var hi = _clip_lower_bound(c1, lo, length)
    if lo < hi:
        return (Int(lo), Int(hi))
    return (0, 0)


def _clip_lower_bound(bound: Float32, start_lo: UInt32, start_hi: UInt32) -> UInt32:
    var lo = start_lo
    var hi = start_hi
    while lo < hi:
        var mid = lo + (hi - lo) // 2
        if Float32(mid) + 0.5 < bound:
            lo = mid + 1
        else:
            hi = mid
    return lo


def div255_u32(sum: UInt32) -> UInt32:
    """Exact integer quotient sum / 255 for every sum <= 65535 without hardware division."""
    var t = sum + 1
    return (t + (t >> 8)) >> 8
