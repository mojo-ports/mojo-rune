# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shape/src/stroke/expand.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Chooses direct ribbon expansion, localized hybrid patching, or full contour triangulation."""
from std.math import hypot, isfinite
from rune_shape.stroke_core import (
    P2, F2, Tri, LineCap, LineJoin, StrokeStyle, GEOM_EPS, DASH_EPS, SQRT_2, MAX_MITER_LIMIT,
    MAX_STROKE_COORD, MAX_STROKE_SPAN, MAX_STROKE_WIDTH, fmin, fmax, clamp64,
)
from rune_shape.stroke_joins import cluster_aabbs_into, f32_ulp_at
from rune_shape.stroke_dash import (
    DashScratch, B4, DASH_SOLID, DASH_EMPTY, DASH_PIECES, STRAIGHT_DONE, dash_polyline_into,
    dash_straight_segment,
)
from rune_shape.stroke_ribbon import (
    RibbonScratch, DIRECT_DONE, DIRECT_NEED_HYBRID, try_expand_direct_ribbon,
)
from rune_shape.stroke_hybrid import HybridScratch, try_expand_hybrid_ribbon
from rune_shape.stroke_contours import expand_piece_contours, triangulate_snapped_contours

comptime MODE_DIRECT: Int = 0
comptime MODE_HYBRID: Int = 1
comptime MODE_PLANAR: Int = 2


struct ExpandStats(Copyable, ImplicitlyCopyable):
    """Mode plus hybrid segment counts (upstream `ExpandMode`; counts are 0 unless mode is HYBRID)."""
    var mode: Int
    var direct_segs: Int
    var patch_segs: Int

    def __init__(out self):
        self.mode = MODE_PLANAR
        self.direct_segs = 0
        self.patch_segs = 0


def clip_pad_scale(cap: LineCap, join: LineJoin, miter_limit: Float64) -> Float64:
    if join == LineJoin.Miter:
        return fmax(miter_limit, SQRT_2)
    if cap == LineCap.Square:
        return SQRT_2
    return 1.0


def recenter_padded_clip(
    has_lc: Bool, lc: SIMD[DType.float32, 4], bbox: B4, anchor: P2, clip_pad: Float64,
    mut out_clip: B4,
) -> Bool:
    """Returns has_clip; writes the rect to out_clip."""
    if not has_lc:
        return False
    var cx0 = Float64(lc[0])
    var cy0 = Float64(lc[1])
    var cx1 = Float64(lc[2])
    var cy1 = Float64(lc[3])
    if not isfinite(cx0) or not isfinite(cy0) or not isfinite(cx1) or not isfinite(cy1) or not isfinite(clip_pad):
        return False
    if cx0 >= cx1 or cy0 >= cy1:
        out_clip = B4(0.0, 0.0, 0.0, 0.0)
        return True
    if bbox[0] - clip_pad >= cx0 and bbox[1] - clip_pad >= cy0 and bbox[2] + clip_pad <= cx1 and bbox[3] + clip_pad <= cy1:
        return False
    var rect = B4(
        cx0 - clip_pad - anchor[0], cy0 - clip_pad - anchor[1],
        cx1 + clip_pad - anchor[0], cy1 + clip_pad - anchor[1],
    )
    if isfinite(rect[0]) and isfinite(rect[1]) and isfinite(rect[2]) and isfinite(rect[3]):
        out_clip = rect
        return True
    return False


def append_direct_world_mesh(
    world_verts: List[F2], tris: List[Tri], mut out_verts: List[F2], mut out_tris: List[Tri]
):
    if len(tris) == 0:
        return
    var base = len(out_verts)
    for i in range(len(world_verts)):
        out_verts.append(world_verts[i])
    for i in range(len(tris)):
        var t = tris[i]
        out_tris.append(Tri(t.a + base, t.b + base, t.c + base, t.mask))


def expand_single_piece_into(
    pts: List[P2], closed: Bool, dot_dir: P2, anchor: P2, hw: Float64, cap: LineCap, join: LineJoin,
    miter_limit: Float64, mut ribbon: RibbonScratch, mut hy: HybridScratch, mut out_verts: List[F2],
    mut out_tris: List[Tri], mut stats: ExpandStats,
) -> Bool:
    """False when fallback triangulation failed closed."""
    var r = try_expand_direct_ribbon(pts, closed, anchor, hw, cap, join, miter_limit, ribbon)
    if r.kind == DIRECT_DONE:
        append_direct_world_mesh(ribbon.verts, ribbon.tris, out_verts, out_tris)
        stats.mode = MODE_DIRECT
        return True
    if r.kind == DIRECT_NEED_HYBRID:
        var res = try_expand_hybrid_ribbon(closed, anchor, hw, cap, join, miter_limit, r.failed_seg, ribbon, hy)
        if res:
            append_direct_world_mesh(ribbon.verts, ribbon.tris, out_verts, out_tris)
            stats.mode = MODE_HYBRID
            stats.direct_segs = res.value()[0]
            stats.patch_segs = res.value()[1]
            return True
    var raw = List[List[P2]]()
    expand_piece_contours(pts, closed, dot_dir, hw, cap, join, miter_limit, raw)
    if len(raw) > 0 and not triangulate_snapped_contours(raw, anchor, out_verts, out_tris):
        return False
    stats.mode = MODE_PLANAR
    return True


def _slice(pts: List[P2], start: Int, n: Int) -> List[P2]:
    var o = List[P2]()
    for i in range(start, start + n):
        o.append(pts[i])
    return o^


def expand_stroke_into_impl(
    points: List[F2], closed: Bool, width: Float32, style: StrokeStyle, mut out_verts: List[F2],
    mut out_tris: List[Tri], has_clip: Bool, local_clip: SIMD[DType.float32, 4], mut mode_out: Int,
) -> Bool:
    """Returns clip_culled. `mode_out` receives MODE_DIRECT / MODE_HYBRID / MODE_PLANAR."""
    var stats = ExpandStats()
    var clipped = expand_stroke_stats_into(points, closed, width, style, out_verts, out_tris, has_clip, local_clip, stats)
    mode_out = stats.mode
    return clipped


def expand_stroke_stats_into(
    points: List[F2], closed: Bool, width: Float32, style: StrokeStyle, mut out_verts: List[F2],
    mut out_tris: List[Tri], has_clip: Bool, local_clip: SIMD[DType.float32, 4], mut stats: ExpandStats,
) -> Bool:
    """Returns clip_culled; `stats` receives the mode and, for HYBRID, the summed segment counts."""
    out_verts.clear()
    out_tris.clear()
    stats = ExpandStats()
    if len(points) < 2 or not isfinite(width) or width <= 0.0 or width > MAX_STROKE_WIDTH:
        return False
    var inf64 = Float64.max_finite * 10.0
    var min_x = inf64
    var max_x = -inf64
    var min_y = inf64
    var max_y = -inf64
    for i in range(len(points)):
        var x = points[i][0]
        var y = points[i][1]
        if not isfinite(x) or not isfinite(y) or abs(x) > MAX_STROKE_COORD or abs(y) > MAX_STROKE_COORD:
            return False
        min_x = fmin(min_x, Float64(x))
        max_x = fmax(max_x, Float64(x))
        min_y = fmin(min_y, Float64(y))
        max_y = fmax(max_y, Float64(y))
    var span = fmax(max_x - min_x, max_y - min_y)
    if not isfinite(span) or span > Float64(MAX_STROKE_SPAN):
        return False
    var anchor = P2(min_x + (max_x - min_x) * 0.5, min_y + (max_y - min_y) * 0.5)
    var hw = Float64(width) * 0.5
    var miter_limit = Float64(min(max(style.miter_limit, Float32(1.0)), MAX_MITER_LIMIT))
    var pad_scale = clip_pad_scale(style.cap, style.join, miter_limit)
    var max_abs_world = fmax(fmax(abs(min_x), abs(max_x)), fmax(abs(min_y), abs(max_y))) + hw * pad_scale
    var coord_ulp = f32_ulp_at(max_abs_world)

    var local = List[P2]()
    for i in range(len(points)):
        local.append(P2(Float64(points[i][0]) - anchor[0], Float64(points[i][1]) - anchor[1]))
    var dash = DashScratch()
    var ribbon = RibbonScratch()
    var hy = HybridScratch()
    var clipped_any = False
    var outcome = DASH_SOLID
    if len(style.dash_array) > 0:
        var pc = B4(0.0, 0.0, 0.0, 0.0)
        var hc = recenter_padded_clip(has_clip, local_clip, B4(min_x, min_y, max_x, max_y), anchor, hw * pad_scale + 4.0, pc)
        outcome = dash_polyline_into(
            local, closed, style.dash_array, style.dash_offset, style.cap, hc, pc, clipped_any, dash,
        )
    if outcome == DASH_EMPTY:
        stats.mode = MODE_PLANAR
    elif outcome == DASH_SOLID:
        if not expand_single_piece_into(
            local, closed, P2(1.0, 0.0), anchor, hw, style.cap, style.join, miter_limit, ribbon, hy,
            out_verts, out_tris, stats,
        ):
            stats = ExpandStats()
    else:
        if len(dash.pieces) == 1:
            var p = dash.pieces[0]
            var pts = _slice(dash.pts, p.start, p.len)
            if not expand_single_piece_into(
                pts, p.closed, p.dot_dir, anchor, hw, style.cap, style.join, miter_limit, ribbon, hy,
                out_verts, out_tris, stats,
            ):
                stats = ExpandStats()
            return clipped_any
        var pad = hw * pad_scale + 1e-3
        dash.boxes.clear()
        for pi in range(len(dash.pieces)):
            var p = dash.pieces[pi]
            var b = B4(inf64, inf64, -inf64, -inf64)
            for k in range(p.start, p.start + p.len):
                var q = dash.pts[k]
                b[0] = fmin(b[0], q[0] - pad)
                b[1] = fmin(b[1], q[1] - pad)
                b[2] = fmax(b[2], q[0] + pad)
                b[3] = fmax(b[3], q[1] + pad)
            dash.boxes.append(b)
        cluster_aabbs_into(dash, 2.0 * coord_ulp)
        var all_direct = len(dash.group_ranges) > 0
        var any_planar = False
        var hybrid_direct = 0
        var hybrid_patch = 0
        for gi in range(len(dash.group_ranges)):
            var g_start = dash.group_ranges[gi][0]
            var g_len = dash.group_ranges[gi][1]
            if g_len == 1:
                var idx = dash.group_members[g_start]
                var p = dash.pieces[idx]
                var pts = _slice(dash.pts, p.start, p.len)
                var r = try_expand_direct_ribbon(pts, p.closed, anchor, hw, style.cap, style.join, miter_limit, ribbon)
                if r.kind == DIRECT_DONE:
                    append_direct_world_mesh(ribbon.verts, ribbon.tris, out_verts, out_tris)
                    continue
                elif r.kind == DIRECT_NEED_HYBRID:
                    var res = try_expand_hybrid_ribbon(
                        p.closed, anchor, hw, style.cap, style.join, miter_limit, r.failed_seg, ribbon, hy,
                    )
                    if res:
                        all_direct = False
                        hybrid_direct += res.value()[0]
                        hybrid_patch += res.value()[1]
                        append_direct_world_mesh(ribbon.verts, ribbon.tris, out_verts, out_tris)
                        continue
            all_direct = False
            any_planar = True
            var raw = List[List[P2]]()
            for m_off in range(g_start, g_start + g_len):
                var idx = dash.group_members[m_off]
                var p = dash.pieces[idx]
                var pts = _slice(dash.pts, p.start, p.len)
                expand_piece_contours(pts, p.closed, p.dot_dir, hw, style.cap, style.join, miter_limit, raw)
            if len(raw) == 0:
                continue
            if not triangulate_snapped_contours(raw, anchor, out_verts, out_tris):
                stats = ExpandStats()
                return clipped_any
        if all_direct:
            stats.mode = MODE_DIRECT
        elif not any_planar and hybrid_direct > 0:
            stats.mode = MODE_HYBRID
            stats.direct_segs = hybrid_direct
            stats.patch_segs = hybrid_patch
        else:
            stats.mode = MODE_PLANAR
    return clipped_any


def expand_stroke(points: List[F2], closed: Bool, width: Float32, style: StrokeStyle) -> Tuple[List[F2], List[Tri]]:
    var v = List[F2]()
    var t = List[Tri]()
    var st = ExpandStats()
    _ = expand_stroke_stats_into(points, closed, width, style, v, t, False, SIMD[DType.float32, 4](0.0), st)
    return (v^, t^)


def expand_stroke_with_stats(
    points: List[F2], closed: Bool, width: Float32, style: StrokeStyle
) -> Tuple[List[F2], List[Tri], ExpandStats]:
    """Like `expand_stroke`, also returning the mode with hybrid segment counts (upstream
    `expand_stroke_with_stats`)."""
    var v = List[F2]()
    var t = List[Tri]()
    var st = ExpandStats()
    _ = expand_stroke_stats_into(points, closed, width, style, v, t, False, SIMD[DType.float32, 4](0.0), st)
    return (v^, t^, st)


def _w32(p: P2, anchor: P2) -> F2:
    return F2(Float32(p[0] + anchor[0]), Float32(p[1] + anchor[1]))


def collinear_straight_endpoints(pts: List[P2], start: Int, n: Int) -> Optional[Tuple[P2, P2]]:
    if n < 3:
        return None
    var first = pts[start]
    var last = pts[start + n - 1]
    var cx = last[0] - first[0]
    var cy = last[1] - first[1]
    var chord_len = hypot(cx, cy)
    if chord_len <= GEOM_EPS:
        return None
    var dx = cx / chord_len
    var dy = cy / chord_len
    var prev = first
    for i in range(1, n):
        var p = pts[start + i]
        var sx = p[0] - prev[0]
        var sy = p[1] - prev[1]
        var seg_len = hypot(sx, sy)
        if seg_len > GEOM_EPS:
            var ux = sx / seg_len
            var uy = sy / seg_len
            var cross = abs(dx * uy - dy * ux)
            var dot = dx * ux + dy * uy
            if cross > GEOM_EPS or dot <= 0.0:
                return None
        var perp = abs((p[0] - first[0]) * dy - (p[1] - first[1]) * dx)
        if perp > 1e-6:
            return None
        prev = p
    return Optional[Tuple[P2, P2]]((first, last))


def polyline_is_zero_length(pts: List[P2], closed: Bool) -> Bool:
    var n = len(pts)
    var edge_count = n if closed else (n - 1 if n > 0 else 0)
    var total = Float64(0.0)
    for i in range(edge_count):
        var a = pts[i]
        var b = pts[(i + 1) % n]
        var d = hypot(b[0] - a[0], b[1] - a[1])
        if not isfinite(d):
            return False
        total += d
        if total > DASH_EPS:
            return False
    return True


def expand_opaque_dashed_stroke_into_impl(
    points: List[F2], closed: Bool, width: Float32, cap: LineCap, join: LineJoin, miter_limit: Float32,
    dash_array: List[Float32], dash_offset: Float32, mut segs: List[F2], mut out_verts: List[F2],
    mut out_tris: List[Tri], has_clip: Bool, local_clip: SIMD[DType.float32, 4], mut clipped_out: Bool,
) -> Bool:
    """Returns `ok`; straight segments/dots are appended to `segs` as (a, b) pairs (two entries
    each) in place of upstream's `on_segment` closure; `clipped_out` is the clip_culled flag."""
    out_verts.clear()
    out_tris.clear()
    clipped_out = False
    if len(points) < 2 or cap == LineCap.Square or not isfinite(width) or width <= 0.0 or width > MAX_STROKE_WIDTH:
        return True
    var inf64 = Float64.max_finite * 10.0
    if not closed and len(points) == 2:
        var p0 = points[0]
        var p1 = points[1]
        if (
            not isfinite(p0[0]) or not isfinite(p0[1]) or not isfinite(p1[0]) or not isfinite(p1[1])
            or abs(p0[0]) > MAX_STROKE_COORD or abs(p0[1]) > MAX_STROKE_COORD
            or abs(p1[0]) > MAX_STROKE_COORD or abs(p1[1]) > MAX_STROKE_COORD
        ):
            return True
        var x0 = Float64(p0[0])
        var y0 = Float64(p0[1])
        var x1 = Float64(p1[0])
        var y1 = Float64(p1[1])
        var mnx = fmin(x0, x1)
        var mxx = fmax(x0, x1)
        var mny = fmin(y0, y1)
        var mxy = fmax(y0, y1)
        var span = fmax(mxx - mnx, mxy - mny)
        if not isfinite(span) or span > Float64(MAX_STROKE_SPAN):
            return True
        var anchor = P2(mnx + (mxx - mnx) * 0.5, mny + (mxy - mny) * 0.5)
        var pc = B4(0.0, 0.0, 0.0, 0.0)
        var hc = recenter_padded_clip(has_clip, local_clip, B4(mnx, mny, mxx, mxy), anchor, Float64(width) * 0.5 + 4.0, pc)
        var clipped = False
        var r = dash_straight_segment(p0, p1, dash_array, dash_offset, cap, hc, pc, clipped, segs)
        if r == STRAIGHT_DONE:
            clipped_out = clipped
            return True
        return False

    var min_x = inf64
    var max_x = -inf64
    var min_y = inf64
    var max_y = -inf64
    for i in range(len(points)):
        var x = points[i][0]
        var y = points[i][1]
        if not isfinite(x) or not isfinite(y) or abs(x) > MAX_STROKE_COORD or abs(y) > MAX_STROKE_COORD:
            return True
        min_x = fmin(min_x, Float64(x))
        max_x = fmax(max_x, Float64(x))
        min_y = fmin(min_y, Float64(y))
        max_y = fmax(max_y, Float64(y))
    var span = fmax(max_x - min_x, max_y - min_y)
    if not isfinite(span) or span > Float64(MAX_STROKE_SPAN):
        return True
    var anchor = P2(min_x + (max_x - min_x) * 0.5, min_y + (max_y - min_y) * 0.5)
    var hw = Float64(width) * 0.5
    var ml = Float64(min(max(miter_limit, Float32(1.0)), MAX_MITER_LIMIT))
    var pad_scale = clip_pad_scale(cap, join, ml)
    var clipped_any = False
    var local = List[P2]()
    for i in range(len(points)):
        local.append(P2(Float64(points[i][0]) - anchor[0], Float64(points[i][1]) - anchor[1]))
    var dash = DashScratch()
    var ribbon = RibbonScratch()
    var hy = HybridScratch()
    var outcome = DASH_SOLID
    if len(dash_array) > 0:
        var pc = B4(0.0, 0.0, 0.0, 0.0)
        var hc = recenter_padded_clip(has_clip, local_clip, B4(min_x, min_y, max_x, max_y), anchor, hw * pad_scale + 4.0, pc)
        outcome = dash_polyline_into(local, closed, dash_array, dash_offset, cap, hc, pc, clipped_any, dash)
    if outcome == DASH_EMPTY:
        pass
    elif outcome == DASH_SOLID:
        if polyline_is_zero_length(local, closed):
            if cap == LineCap.Round:
                segs.append(points[0])
                segs.append(points[0])
            clipped_out = clipped_any
            return True
        if not closed:
            var ce = collinear_straight_endpoints(local, 0, len(local))
            if ce:
                segs.append(_w32(ce.value()[0], anchor))
                segs.append(_w32(ce.value()[1], anchor))
                clipped_out = clipped_any
                return True
        var md = ExpandStats()
        _ = expand_single_piece_into(
            local, closed, P2(1.0, 0.0), anchor, hw, cap, join, ml, ribbon, hy, out_verts, out_tris, md,
        )
    else:
        for pi in range(len(dash.pieces)):
            var p = dash.pieces[pi]
            if p.len == 1:
                if cap == LineCap.Round:
                    var pt = _w32(dash.pts[p.start], anchor)
                    segs.append(pt)
                    segs.append(pt)
                continue
            if p.len == 2 and not p.closed:
                segs.append(_w32(dash.pts[p.start], anchor))
                segs.append(_w32(dash.pts[p.start + 1], anchor))
                continue
            var pts = _slice(dash.pts, p.start, p.len)
            if not p.closed:
                var ce = collinear_straight_endpoints(pts, 0, len(pts))
                if ce:
                    segs.append(_w32(ce.value()[0], anchor))
                    segs.append(_w32(ce.value()[1], anchor))
                    continue
            var md = ExpandStats()
            if not expand_single_piece_into(
                pts, p.closed, p.dot_dir, anchor, hw, cap, join, ml, ribbon, hy, out_verts, out_tris, md,
            ):
                clipped_out = clipped_any
                return True
    clipped_out = clipped_any
    return True
