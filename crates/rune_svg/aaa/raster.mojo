# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-svg/src/aaa/raster.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Exact analytic area anti-aliasing mask rasterizer (Mask, Scratch and Style of raster.rs).

Deviations: the Rust `Mask` builder becomes a `MaskOpts` value filled in by `mask_opts` and the
`set_*` helpers, and `render_vec` / `render_into` are the two render entry points. Rust's
`Option<usize>` pitch is an Int where 0 means None. `Scratch` keeps the same buffers as Rust
except the PathBuilder, which is created fresh per stroke because Mojo's `finish` consumes it.
`Scratch::heap_bytes`, `shrink_to_cap` and the `reset` path are not ported (no allocator
accounting in Mojo). Rust's `Option` returns map to `Bool` and `Optional`.
"""

from std.math import ceil, floor, isfinite

from rune_svg.geom import (
    CMD_CLOSE,
    CMD_CURVE_TO,
    CMD_LINE_TO,
    CMD_MOVE_TO,
    CMD_QUAD_TO,
    FILL_NON_ZERO,
    FORMAT_SUBPIXEL,
    JOIN_MITER,
    ORIGIN_TOP_LEFT,
    Command,
    Placement,
    Point,
    Transform,
    format_channels,
)
from rune_svg.path_data import PathBuf, PathBuilder, SEG_CLOSE, SEG_CONIC, SEG_CUBIC, SEG_LINE, SEG_MOVE, SEG_QUAD
from rune_svg.path_stroke.dash import DashScratch, EMIT_DASHED, emit_dashed, measure_contours
from rune_svg.path_stroke.geom import compute_resolution_scale
from rune_svg.path_stroke.stroker.core import PathStroker
from rune_svg.path_stroke.stroker.mod import Stroke, stroke_into
from rune_svg.aaa.flatten import BoundsAcc, FlatSeg, flatten_commands, flatten_path_buf
from rune_svg.aaa.scan import RenderPlan, ScanScratch, Segment, rasterize_segments, clear_surface

comptime MAX_AUTO_SIDE: Int = 16384
comptime MAX_MASK_BYTES: Int = 64 * 1024 * 1024
comptime STYLE_FILL: Int = 0
comptime STYLE_STROKE: Int = 1
comptime STYLE_EMBOLDEN: Int = 2
comptime I32_MIN: Int = -2147483648
comptime I32_MAX: Int = 2147483647
comptime DASH_BUDGET: Int = 65536


def _finite(v: Float32) -> Bool:
    return isfinite(v)


def _checked_mask_bytes(width: Int, height: Int, fmt: Int) -> Int:
    """Byte size of a width x height mask, or -1 when it is zero-sized over the ceiling."""
    if width < 0 or height < 0:
        return -1
    if width > MAX_MASK_BYTES or height > MAX_MASK_BYTES:
        return -1
    var bytes = width * height * format_channels(fmt)
    if bytes > MAX_MASK_BYTES:
        return -1
    return bytes


def _sat_i32(v: Float32) -> Int:
    """Rust's saturating float to i32 cast."""
    if v >= Float32(I32_MAX):
        return I32_MAX
    if v <= Float32(I32_MIN):
        return I32_MIN
    return Int(v)


def _fits_i32(v: Int) -> Bool:
    return v >= I32_MIN and v <= I32_MAX


@fieldwise_init
struct MaskStyle(Copyable, Movable):
    """Painting style of raster.rs's Style: fill rule, stroke, or synthetic embolden."""

    var kind: Int
    var fill: Int
    var stroke: Stroke
    var dashes: List[Float32]
    var dash_offset: Float32


def fill_style(fill: Int) -> MaskStyle:
    return MaskStyle(STYLE_FILL, fill, Stroke(1.0), List[Float32](), 0.0)


def stroke_style(stroke: Stroke) -> MaskStyle:
    return MaskStyle(STYLE_STROKE, FILL_NON_ZERO, stroke, List[Float32](), 0.0)


def embolden_style(width: Float32) -> MaskStyle:
    """Synthetic embolden: miter join, miter limit 4.0, width `width` (Stroke::default())."""
    var s = Stroke(width)
    s.join = JOIN_MITER
    return MaskStyle(STYLE_EMBOLDEN, FILL_NON_ZERO, s, List[Float32](), 0.0)


@fieldwise_init
struct MaskOpts(Copyable, Movable):
    """The options of the Rust Mask builder, with its defaults from `mask_opts`."""

    var style: MaskStyle
    var format: Int
    var origin: Int
    var has_size: Bool
    var width: Int
    var height: Int
    var offset: Point
    var render_offset: Point
    var has_tf: Bool
    var tf: Transform
    var crisp_edges: Bool
    var cell_accumulation: Bool


def mask_opts(style: MaskStyle) -> MaskOpts:
    return MaskOpts(
        style.copy(),
        0,
        ORIGIN_TOP_LEFT,
        False,
        0,
        0,
        Point.zero(),
        Point.zero(),
        False,
        Transform.identity(),
        False,
        False,
    )


@fieldwise_init
struct MaskSource(Copyable, Movable):
    """Either a command list (Rust MaskSource::Commands) or a PathBuf (MaskSource::Path)."""

    var is_path: Bool
    var cmds: List[Command]
    var path: PathBuf


def source_commands(cmds: List[Command]) -> MaskSource:
    return MaskSource(False, cmds.copy(), PathBuf())


def source_path(path: PathBuf) -> MaskSource:
    return MaskSource(True, List[Command](), path.copy())


struct Scratch(Movable):
    """Reusable buffers for steady-state rasterization (raster.rs Scratch)."""

    var segments: List[FlatSeg]
    var aux_segments: List[FlatSeg]
    var scan: ScanScratch
    var aux_mask: List[UInt8]
    var path: PathBuf
    var dashed: PathBuf
    var stroked: PathBuf
    var stroker: PathStroker
    var dash_scratch: DashScratch
    var dash_intervals: List[Float32]

    def __init__(out self):
        self.segments = List[FlatSeg]()
        self.aux_segments = List[FlatSeg]()
        self.scan = ScanScratch()
        self.aux_mask = List[UInt8]()
        self.path = PathBuf()
        self.dashed = PathBuf()
        self.stroked = PathBuf()
        self.stroker = PathStroker()
        self.dash_scratch = DashScratch()
        self.dash_intervals = List[Float32]()

    def clear(mut self):
        self.segments.clear()
        self.aux_segments.clear()
        self.scan.clear()
        self.aux_mask.clear()
        self.stroker.clear_scratch()
        self.dash_scratch.clear()
        self.dash_intervals.clear()


def _empty_placement(opts: MaskOpts) -> Placement:
    if opts.has_size and _checked_mask_bytes(opts.width, opts.height, opts.format) >= 0:
        return Placement(0, 0, UInt32(opts.width), UInt32(opts.height))
    return Placement(0, 0, 0, 0)


def _flatten_source(
    src: MaskSource, opts: MaskOpts, mut out: List[FlatSeg], mut bounds: BoundsAcc
) -> Bool:
    if src.is_path:
        return flatten_path_buf(src.path, opts.has_tf, opts.tf, out, bounds)
    return flatten_commands(src.cmds, opts.has_tf, opts.tf, out, bounds)


def _build_stroked(
    src: MaskSource,
    res_scale_in: Float32,
    stroke: Stroke,
    dashes: List[Float32],
    dash_offset: Float32,
    mut s: Scratch,
) -> Bool:
    var res = res_scale_in
    if not (_finite(res) and res > 0.0):
        res = 1.0
    var b = PathBuilder()
    b.set_keep_conics(False)
    b.set_conic_tolerance(max(0.25 / res, 1e-4))

    if not src.is_path:
        for k in range(len(src.cmds)):
            var cmd = src.cmds[k]
            if cmd.kind == CMD_MOVE_TO:
                b.move_to(cmd.p0.x, cmd.p0.y)
            elif cmd.kind == CMD_LINE_TO:
                b.line_to(cmd.p0.x, cmd.p0.y)
            elif cmd.kind == CMD_QUAD_TO:
                b.quad_to(cmd.p0.x, cmd.p0.y, cmd.p1.x, cmd.p1.y)
            elif cmd.kind == CMD_CURVE_TO:
                b.cubic_to(cmd.p0.x, cmd.p0.y, cmd.p1.x, cmd.p1.y, cmd.p2.x, cmd.p2.y)
            elif cmd.kind == CMD_CLOSE:
                b.close()
    else:
        var it = src.path.segments()
        while True:
            var seg_opt = it.next()
            if not seg_opt:
                break
            var seg = seg_opt.value()
            if seg.kind == SEG_MOVE:
                b.move_to(seg.p0.x, seg.p0.y)
            elif seg.kind == SEG_LINE:
                b.line_to(seg.p0.x, seg.p0.y)
            elif seg.kind == SEG_QUAD:
                b.quad_to(seg.p0.x, seg.p0.y, seg.p1.x, seg.p1.y)
            elif seg.kind == SEG_CUBIC:
                b.cubic_to(seg.p0.x, seg.p0.y, seg.p1.x, seg.p1.y, seg.p2.x, seg.p2.y)
            elif seg.kind == SEG_CONIC:
                b.conic_to(seg.p0.x, seg.p0.y, seg.p1.x, seg.p1.y, seg.weight)
            elif seg.kind == SEG_CLOSE:
                b.close()
    var built = b^.finish()
    if not built:
        return False
    s.path = built.value().copy()

    var use_dashed = False
    if len(dashes) > 0:
        var budget = DASH_BUDGET
        if not measure_contours(s.path, res, budget, s.dash_scratch):
            return False
        var intervals = dashes.copy()
        if len(dashes) % 2 != 0:
            # Rust doubles an odd-length pattern so that it has on/off pairs.
            s.dash_intervals.clear()
            for i in range(len(dashes)):
                s.dash_intervals.append(dashes[i])
            for i in range(len(dashes)):
                s.dash_intervals.append(dashes[i])
            intervals = s.dash_intervals.copy()
        var r = emit_dashed(s.dash_scratch, intervals, dash_offset, DASH_BUDGET, s.dashed)
        if r != EMIT_DASHED:
            return False
        use_dashed = True

    var src_path = s.path.copy()
    if use_dashed:
        src_path = s.dashed.copy()
    return stroke_into(s.stroker, src_path, stroke, res, s.stroked)


def _prepare(src: MaskSource, opts: MaskOpts, mut s: Scratch, mut plan: RenderPlan) -> Bool:
    """prepare_mask: fills `s.segments` (and `s.aux_segments`), returns the render plan."""
    var off = opts.offset
    var roff = opts.render_offset
    if not (_finite(off.x) and _finite(off.y) and _finite(roff.x) and _finite(roff.y)):
        return False
    if opts.has_size:
        if opts.width == 0 or opts.height == 0:
            return False
        if _checked_mask_bytes(opts.width, opts.height, opts.format) < 0:
            return False

    s.segments.clear()
    s.aux_segments.clear()
    var bounds = BoundsAcc()
    var embolden_aux = False
    var style = opts.style.copy()

    if style.kind == STYLE_FILL:
        if not _flatten_source(src, opts, s.segments, bounds):
            return False
    elif style.kind == STYLE_STROKE:
        if not (_finite(style.stroke.width) and style.stroke.width > 0.0):
            return False
        var res: Float32 = 1.0
        if opts.has_tf:
            res = compute_resolution_scale(opts.tf)
        if not _build_stroked(src, res, style.stroke, style.dashes, style.dash_offset, s):
            return False
        if not flatten_path_buf(s.stroked, opts.has_tf, opts.tf, s.segments, bounds):
            return False
    else:
        if not _flatten_source(src, opts, s.aux_segments, bounds):
            return False
        var res: Float32 = 1.0
        if opts.has_tf:
            res = compute_resolution_scale(opts.tf)
        var empty_dashes = List[Float32]()
        if _finite(style.stroke.width) and style.stroke.width > 0.0 and _build_stroked(
            src, res, style.stroke, empty_dashes, 0.0, s
        ):
            if not flatten_path_buf(s.stroked, opts.has_tf, opts.tf, s.segments, bounds):
                return False
            embolden_aux = len(s.aux_segments) > 0
        else:
            # Rust swaps the two buffers: the source outline becomes the fill.
            s.segments = s.aux_segments.copy()
            s.aux_segments.clear()

    if len(s.segments) == 0 and (not embolden_aux or len(s.aux_segments) == 0):
        return False

    var total = off + roff
    var placement: Placement
    var shift_x: Float32
    var shift_y: Float32
    if opts.has_size:
        var sy: Float32
        if opts.origin == ORIGIN_TOP_LEFT:
            sy = total.y
        else:
            sy = Float32(opts.height) - total.y
        placement = Placement(0, 0, UInt32(opts.width), UInt32(opts.height))
        shift_x = total.x
        shift_y = sy
    else:
        bounds.include_segments(s.segments)
        if embolden_aux:
            bounds.include_segments(s.aux_segments)
        var fin = bounds.finish()
        if not fin:
            return False
        var bb = fin.value()
        var min_x = bb[0] + off.x
        var min_y = bb[1] + off.y
        var max_x = bb[2] + off.x
        var max_y = bb[3] + off.y
        if not (_finite(min_x) and _finite(min_y) and _finite(max_x) and _finite(max_y)):
            return False
        var pad = 1 if opts.format == FORMAT_SUBPIXEL else 0
        var left = _sat_i32(floor(min_x)) - pad
        var right = _sat_i32(ceil(max_x)) + pad
        if not (_fits_i32(left) and _fits_i32(right)):
            return False
        var width = right - left
        if width < 0:
            return False
        var top: Int
        var height: Int
        if opts.origin == ORIGIN_TOP_LEFT:
            top = _sat_i32(floor(min_y))
            var bottom = _sat_i32(ceil(max_y))
            if not (_fits_i32(top) and _fits_i32(bottom)):
                return False
            height = bottom - top
            shift_y = total.y - Float32(top)
        else:
            var bottom = _sat_i32(floor(min_y))
            top = _sat_i32(ceil(max_y))
            if not (_fits_i32(top) and _fits_i32(bottom)):
                return False
            height = top - bottom
            shift_y = Float32(top) - total.y
        if height < 0:
            return False
        if width == 0 or height == 0 or width > MAX_AUTO_SIDE or height > MAX_AUTO_SIDE:
            return False
        if _checked_mask_bytes(width, height, opts.format) < 0:
            return False
        placement = Placement(Int32(left), Int32(top), UInt32(width), UInt32(height))
        shift_x = total.x - Float32(left)

    plan = RenderPlan(
        placement,
        opts.format,
        opts.origin,
        style.fill if style.kind == STYLE_FILL else FILL_NON_ZERO,
        shift_x,
        shift_y,
        opts.crisp_edges,
        embolden_aux,
        opts.cell_accumulation,
    )
    return True


def _to_segments(src: List[FlatSeg]) -> List[Segment]:
    var out = List[Segment]()
    for i in range(len(src)):
        out.append(Segment(src[i].x0, src[i].y0, src[i].x1, src[i].y1))
    return out^


def _execute(plan: RenderPlan, mut s: Scratch, mut buffer: List[UInt8], pitch: Int):
    rasterize_segments(_to_segments(s.segments), plan, s.scan, buffer, pitch)
    if plan.embolden_aux and len(s.aux_segments) > 0:
        var w = Int(plan.placement.width)
        var h = Int(plan.placement.height)
        var aux_len = _checked_mask_bytes(w, h, plan.format)
        if aux_len < 0:
            return
        var row_bytes = w * format_channels(plan.format)
        s.aux_mask.clear()
        s.aux_mask.resize(aux_len, UInt8(0))
        rasterize_segments(_to_segments(s.aux_segments), plan, s.scan, s.aux_mask, 0)
        var stride = max(pitch, row_bytes) if pitch > 0 else row_bytes
        for row in range(h):
            var start = row * stride
            var end = start + row_bytes
            if end > len(buffer):
                break
            for k in range(row_bytes):
                var src_v = s.aux_mask[row * row_bytes + k]
                if src_v > buffer[start + k]:
                    buffer[start + k] = src_v


def render_vec(src: MaskSource, opts: MaskOpts, mut s: Scratch, mut out: List[UInt8]) -> Placement:
    """Mask::render_into_vec: resizes `out` to the mask (zeroed) and rasterizes into it."""
    var plan = RenderPlan(Placement(0, 0, 0, 0), 0, 0, 0, 0.0, 0.0, False, False, False)
    if not _prepare(src, opts, s, plan):
        out.clear()
        var empty = _empty_placement(opts)
        var n = _checked_mask_bytes(Int(empty.width), Int(empty.height), opts.format)
        if n > 0:
            out.resize(n, UInt8(0))
            return empty
        return Placement(0, 0, 0, 0)
    var n = _checked_mask_bytes(Int(plan.placement.width), Int(plan.placement.height), opts.format)
    if n < 0:
        out.clear()
        return Placement(0, 0, 0, 0)
    out.clear()
    out.resize(n, UInt8(0))
    _execute(plan, s, out, 0)
    return plan.placement


def render_into(
    src: MaskSource, opts: MaskOpts, mut s: Scratch, mut buffer: List[UInt8], pitch: Int
) -> Placement:
    """Mask::render_into: rasterizes into the caller's buffer with byte row `pitch` (0 = tight)."""
    var plan = RenderPlan(Placement(0, 0, 0, 0), 0, 0, 0, 0.0, 0.0, False, False, False)
    if not _prepare(src, opts, s, plan):
        var empty = _empty_placement(opts)
        if _checked_mask_bytes(Int(empty.width), Int(empty.height), opts.format) >= 0 and empty.width > 0 and empty.height > 0:
            clear_surface(buffer, Int(empty.width), Int(empty.height), format_channels(opts.format), pitch)
            return empty
        return Placement(0, 0, 0, 0)
    _execute(plan, s, buffer, pitch)
    return plan.placement
