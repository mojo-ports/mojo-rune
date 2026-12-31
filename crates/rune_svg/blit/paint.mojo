# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/blit/paint.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Fill and stroke path rasterization and paint compositing (solid, gradient, pattern).

A pattern paint cannot be composited here: it needs its tile rendered first. The run_* functions
return a PatternSpawn describing that tile (the tile pixmap, the saved coverage and the dirty rect),
and blit/mod.mojo renders the tile and finishes the composite, as the Rust RenderSession does.

Deviation: the Rust code returns a child RenderSession and pauses the parent; here the caller
renders the child recursively. Pools are plain fields of BlitPools (no thread-local cache).
"""

from rune_svg.aaa.raster import Scratch
from rune_svg.blit.gradient import GradientLut, GradientSampler
from rune_svg.blit.mask import RULE_NONZERO, rasterize_path_mask_tight
from rune_svg.blit.pattern import PatternSampler, PreparedPattern, prepare_pattern
from rune_svg.blit.pixmap import Pixmap, Rgba, mul255, premul_rgba, round_half_away, scale_premul, src_over_pixel
from rune_svg.compile_ir import Arena, FillStyle, PK_CURRENT, PK_GRADIENT, PK_PATTERN, PK_SOLID, Paint, StrokeStyle
from rune_svg.geom import Transform
from rune_svg.limits import CompileBudget
from rune_svg.path_data import PathBuf
from rune_svg.path_geom import transform_is_identity
from rune_svg.path_stroke.dash import DashScratch, EMIT_DASHED, emit_dashed, measure_contours
from rune_svg.path_stroke.geom import compute_resolution_scale
from rune_svg.path_stroke.stroker.core import PathStroker
from rune_svg.path_stroke.stroker.mod import Stroke, stroke_into
from rune_svg.path_data import PathBuilder

comptime MAX_DASH_SEGMENTS: Int = 65536


struct BlitPools(Movable):
    """Scratch buffers reused across paths (Rust ScratchPools without the caps and the TLS cache)."""

    var scratch: Scratch
    var stroker: PathStroker
    var dash_scratch: DashScratch
    var dash_intervals: List[Float32]
    var mask_buf: List[UInt8]
    var dev_path: PathBuf
    var path_builder: PathBuilder
    var stroke_out: PathBuf
    var dashed_out: PathBuf
    var grad_lut: GradientLut

    def __init__(out self):
        self.scratch = Scratch()
        self.stroker = PathStroker()
        self.dash_scratch = DashScratch()
        self.dash_intervals = List[Float32]()
        self.mask_buf = List[UInt8]()
        self.dev_path = PathBuf()
        self.path_builder = PathBuilder()
        self.stroke_out = PathBuf()
        self.dashed_out = PathBuf()
        self.grad_lut = GradientLut()


struct PatternSpawn(Copyable, Movable):
    """A pattern tile still to render, with the coverage to composite it through."""

    var prep: PreparedPattern
    var pidx: Int
    var tile: Pixmap
    var mask: List[UInt8]
    var mask_bytes: UInt64
    var x0: Int
    var y0: Int
    var x1: Int
    var y1: Int

    def __init__(
        out self,
        var prep: PreparedPattern,
        pidx: Int,
        var tile: Pixmap,
        var mask: List[UInt8],
        mask_bytes: UInt64,
        x0: Int,
        y0: Int,
        x1: Int,
        y1: Int,
    ):
        self.prep = prep^
        self.pidx = pidx
        self.tile = tile^
        self.mask = mask^
        self.mask_bytes = mask_bytes
        self.x0 = x0
        self.y0 = y0
        self.x1 = x1
        self.y1 = y1


def _rgba(c: SIMD[DType.uint8, 4]) -> Rgba:
    return Rgba(c[0], c[1], c[2], c[3])


def run_fill_or_spawn(
    mut pm: Pixmap,
    path: PathBuf,
    dev_ctm: Transform,
    object_bbox: SIMD[DType.float32, 4],
    fill: FillStyle,
    crisp_edges: Bool,
    vp: SIMD[DType.float32, 2],
    current_color: SIMD[DType.uint8, 4],
    mut pools: BlitPools,
    imm arena: Arena,
    mut budget: CompileBudget,
) raises -> Optional[PatternSpawn]:
    """Rasterizes a fill of `path` under dev_ctm and composites it, or returns a pattern tile."""
    var w = Int(pm.width)
    var h = Int(pm.height)
    var rect: Optional[Tuple[Int, Int, Int, Int]]
    if transform_is_identity(dev_ctm):
        rect = rasterize_path_mask_tight(path, fill.rule, w, h, crisp_edges, pools.scratch, pools.mask_buf)
    else:
        pools.dev_path.copy_from(path)
        if not pools.dev_path.transform_in_place(dev_ctm):
            return None
        rect = rasterize_path_mask_tight(pools.dev_path, fill.rule, w, h, crisp_edges, pools.scratch, pools.mask_buf)
    if not rect:
        return None
    var r = rect.value()
    return _composite_or_spawn(
        pm,
        pools.mask_buf,
        r,
        fill.paint,
        fill.opacity,
        object_bbox,
        dev_ctm,
        vp,
        current_color,
        pools.grad_lut,
        arena,
        budget,
    )


def run_stroke_or_spawn(
    mut pm: Pixmap,
    path: PathBuf,
    dev_ctm: Transform,
    object_bbox: SIMD[DType.float32, 4],
    st: StrokeStyle,
    crisp_edges: Bool,
    vp: SIMD[DType.float32, 2],
    current_color: SIMD[DType.uint8, 4],
    stroke_scale: Float32,
    mut pools: BlitPools,
    imm arena: Arena,
    mut budget: CompileBudget,
) raises -> Optional[PatternSpawn]:
    """Strokes `path` (dashes, then the Skia-matched stroker) and composites it, or returns a tile."""
    var effective_width = st.width if st.non_scaling else st.width * stroke_scale
    if not (effective_width == effective_width) or effective_width <= 0.0 or abs(effective_width) > 3.4028234663852886e38:
        return None
    var spec = Stroke(effective_width)
    spec.miter_limit = st.miter_limit
    spec.cap = st.cap
    spec.join = st.join

    # src: 0 = path, 1 = dev_path (transformed copy). res_scale and post_tf follow the Rust tuple.
    var use_dev = False
    var res_scale = Float32(1.0)
    var post_tf = Transform.identity()
    if st.non_scaling:
        if not transform_is_identity(dev_ctm):
            pools.dev_path.copy_from(path)
            if not pools.dev_path.transform_in_place(dev_ctm):
                return None
            use_dev = True
    else:
        res_scale = compute_resolution_scale(dev_ctm)
        post_tf = dev_ctm

    # to_stroke: 0 = src, 1 = dashed_out.
    var use_dashed = False
    if len(st.dasharray) > 0:
        var seg_budget = MAX_DASH_SEGMENTS
        var measured: Optional[Float64]
        if use_dev:
            measured = measure_contours(pools.dev_path, res_scale, seg_budget, pools.dash_scratch)
        else:
            measured = measure_contours(path, res_scale, seg_budget, pools.dash_scratch)
        if measured:
            # An odd dash list is doubled (Rust extend_from_within), an even one is used as is.
            var intervals = st.dasharray.copy()
            if len(st.dasharray) % 2 != 0:
                for v in st.dasharray:
                    intervals.append(v)
            var code = emit_dashed(pools.dash_scratch, intervals, st.dashoffset, MAX_DASH_SEGMENTS, pools.dashed_out)
            if code != EMIT_DASHED:
                return None
            use_dashed = True

    var ok: Bool
    if use_dashed:
        ok = stroke_into(pools.stroker, pools.dashed_out, spec, res_scale, pools.stroke_out)
    elif use_dev:
        ok = stroke_into(pools.stroker, pools.dev_path, spec, res_scale, pools.stroke_out)
    else:
        ok = stroke_into(pools.stroker, path, spec, res_scale, pools.stroke_out)
    if not ok:
        return None
    if not pools.stroke_out.transform_in_place(post_tf):
        return None

    var w = Int(pm.width)
    var h = Int(pm.height)
    var rect = rasterize_path_mask_tight(
        pools.stroke_out, RULE_NONZERO, w, h, crisp_edges, pools.scratch, pools.mask_buf
    )
    if not rect:
        return None
    var r = rect.value()
    return _composite_or_spawn(
        pm,
        pools.mask_buf,
        r,
        st.paint,
        st.opacity,
        object_bbox,
        dev_ctm,
        vp,
        current_color,
        pools.grad_lut,
        arena,
        budget,
    )


def _composite_or_spawn(
    mut pm: Pixmap,
    mask: List[UInt8],
    rect: Tuple[Int, Int, Int, Int],
    paint: Paint,
    opacity: Float32,
    object_bbox: SIMD[DType.float32, 4],
    dev_ctm: Transform,
    vp: SIMD[DType.float32, 2],
    current_color: SIMD[DType.uint8, 4],
    mut grad_lut: GradientLut,
    imm arena: Arena,
    mut budget: CompileBudget,
) raises -> Optional[PatternSpawn]:
    """Composites a solid or gradient paint through the tight coverage mask, or prepares a pattern."""
    var w = Int(pm.width)
    var h = Int(pm.height)
    var rx0 = rect[0]
    var ry0 = rect[1]
    var rx1 = rect[2]
    var ry1 = rect[3]
    var x0 = min(rx0, w)
    var y0 = min(ry0, h)
    var x1 = min(rx1, w)
    var y1 = min(ry1, h)
    if x1 <= x0 or y1 <= y0:
        return None
    var op_u8 = Int(round_half_away(min(max(opacity, 0.0), 1.0) * 255.0))
    if op_u8 == 0:
        return None
    var mask_stride = rx1 - rx0
    var sub_w = x1 - x0

    if paint.kind == PK_CURRENT or paint.kind == PK_SOLID:
        var col = current_color if paint.kind == PK_CURRENT else paint.color
        if op_u8 < 255:
            col[3] = UInt8(mul255(Int(col[3]), op_u8))
        if col[3] == 0:
            return None
        var premul = premul_rgba(Int(col[0]), Int(col[1]), Int(col[2]), Int(col[3]))
        var opaque = premul[3] == 255
        for y in range(y0, y1):
            var row = y * w
            var src_row = (y - y0) * mask_stride
            for x in range(x0, x1):
                var cov = Int(mask[src_row + (x - x0)])
                if cov == 0:
                    continue
                var off = (row + x) * 4
                if opaque and cov == 255:
                    pm.data[off] = premul[0]
                    pm.data[off + 1] = premul[1]
                    pm.data[off + 2] = premul[2]
                    pm.data[off + 3] = premul[3]
                elif opaque:
                    src_over_pixel(pm.data, off, scale_premul(premul, cov))
                elif cov == 255:
                    src_over_pixel(pm.data, off, premul)
                else:
                    src_over_pixel(pm.data, off, scale_premul(premul, cov))
        return None

    if paint.kind == PK_GRADIENT:
        var sampler_opt = GradientSampler.new(
            arena.gradients[paint.idx],
            object_bbox,
            dev_ctm,
            opacity,
            _rgba(current_color),
            vp,
            grad_lut,
        )
        if not sampler_opt:
            return None
        var sampler = sampler_opt.value().copy()
        for y in range(y0, y1):
            var row = y * w
            var src_row = (y - y0) * mask_stride
            var mask_row = List[UInt8]()
            for i in range(sub_w):
                mask_row.append(mask[src_row + i])
            sampler.composite_row(UInt32(y), UInt32(x0), mask_row, pm.data, (row + x0) * 4)
        return None

    # PK_PATTERN: the tile is rendered by the caller.
    var prep_opt = prepare_pattern(arena.patterns[paint.idx], dev_ctm, opacity, budget)
    if not prep_opt:
        return None
    var prep = prep_opt.value().copy()
    var tile_opt = Pixmap.new(prep.pw, prep.ph)
    if not tile_opt:
        budget.release_bytes(prep.charged_bytes)
        return None
    var sub_h = y1 - y0
    var mask_bytes = UInt64(sub_w * sub_h)
    try:
        budget.charge_bytes(mask_bytes)
    except e:
        budget.release_bytes(prep.charged_bytes)
        raise e^
    var saved = List[UInt8]()
    for y in range(sub_h):
        var src_row = y * mask_stride
        for i in range(sub_w):
            saved.append(mask[src_row + i])
    return Optional(PatternSpawn(prep^, paint.idx, tile_opt.value().copy(), saved^, mask_bytes, x0, y0, x1, y1))


def composite_pattern_mask(
    mut pm: Pixmap,
    mask: List[UInt8],
    x0: Int,
    y0: Int,
    x1: Int,
    y1: Int,
    sampler: PatternSampler,
):
    """Composites a rendered pattern through the saved coverage (compact rows of width x1 - x0)."""
    var w = Int(pm.width)
    var h = Int(pm.height)
    var cx0 = min(x0, w)
    var cy0 = min(y0, h)
    var cx1 = min(x1, w)
    var cy1 = min(y1, h)
    if cx1 <= cx0 or cy1 <= cy0:
        return
    var sub_w = cx1 - cx0
    if len(mask) < (cy1 - cy0 - 1) * sub_w + sub_w:
        return
    for y in range(cy0, cy1):
        var row = y * w
        var sub_row = (y - cy0) * sub_w
        for x in range(cx0, cx1):
            var cov = Int(mask[sub_row + (x - cx0)])
            if cov == 0:
                continue
            var sp = scale_premul(sampler.sample(UInt32(x), UInt32(y)), cov)
            src_over_pixel(pm.data, (row + x) * 4, sp)
